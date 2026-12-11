"""
Микросервис резервного копирования платформы онлайн-школы (REST, JSON).

Отдельный процесс со своим портом (по умолчанию 5002) и своими учётными данными СУБД:
работает под служебной ролью os_backup (pg_read_all_data + BYPASSRLS + CREATEDB).
Ни панель администратора, ни ядро REST API пароля этой роли не знают — они обращаются
к сервису по HTTP со служебным токеном (заголовок Authorization: Bearer <token>).

Эндпоинты:
  GET  /health                                  состояние сервиса (без токена)
  GET  /api/v1/backups                          список файлов копий
  POST /api/v1/backups                          создать копию (pg_dump)
  POST /api/v1/backups/<name>/restore-check     развернуть копию в проверочную БД и сверить
  GET  /api/v1/backups/<name>/file              скачать файл копии

Заголовок X-Actor-Id — id администратора, от имени которого выполняется операция
(вызывающий сервис уже проверил вход). СУБД повторно проверяет, что это администратор
(fn_admin_assert в sp_register_backup), и пишет запись в backup_history и журнал аудита.

Запуск: run_backup_service.bat (или python backup_api.py)
"""
import hmac
import os
import secrets
import shutil
import threading
from datetime import datetime
from pathlib import Path

import psycopg
from flask import Flask, jsonify, request, send_file

import backup_core

BASE_DIR = Path(__file__).resolve().parent
SERVICE = "backup-service"
VERSION = "1.0"


def _env(name, default=None):
    value = os.environ.get(name)
    return value if value not in (None, "") else default


class Config:
    DB_HOST = _env("BACKUP_SVC_DB_HOST", "localhost")
    DB_PORT = int(_env("BACKUP_SVC_DB_PORT", "5432"))
    DB_NAME = _env("BACKUP_SVC_DB_NAME", "online_school")
    BACKUP_DB_USER = _env("BACKUP_SVC_DB_USER", "os_backup")
    BACKUP_DB_PASSWORD = _env("BACKUP_SVC_DB_PASSWORD", "")
    PG_BIN = _env("BACKUP_SVC_PG_BIN", "")
    BACKUP_DIR = Path(_env("BACKUP_SVC_DIR", str(BASE_DIR / "backups")))
    RESTORE_CHECK_DB = _env("BACKUP_SVC_RESTORE_DB", "online_school_panel_check")
    TOKEN = _env("BACKUP_SVC_TOKEN", "")
    HOST = _env("BACKUP_SVC_HOST", "127.0.0.1")
    PORT = int(_env("BACKUP_SVC_PORT", "5002"))

    def dsn(self, user=None, password=None, dbname=None):
        return {"host": self.DB_HOST, "port": self.DB_PORT, "dbname": dbname or self.DB_NAME,
                "user": user or self.BACKUP_DB_USER,
                "password": password if password is not None else self.BACKUP_DB_PASSWORD,
                "application_name": SERVICE, "connect_timeout": 5}


cfg = Config()
app = Flask(__name__)
app.json.ensure_ascii = False
# pg_dump и проверочная БД — по одной операции за раз
_busy = threading.Lock()


class ApiError(Exception):
    def __init__(self, status, code, message):
        super().__init__(message)
        self.status, self.code, self.message = status, code, message


@app.errorhandler(ApiError)
def _api_error(e):
    return jsonify(error={"code": e.code, "message": e.message}), e.status


@app.errorhandler(404)
def _not_found(_e):
    return jsonify(error={"code": "not_found", "message": "Ресурс не найден"}), 404


@app.errorhandler(405)
def _not_allowed(_e):
    return jsonify(error={"code": "method_not_allowed", "message": "Метод не поддерживается"}), 405


@app.errorhandler(psycopg.Error)
def _db_error(e):
    diag = getattr(e, "diag", None)
    msg = (diag.message_primary if diag and diag.message_primary else str(e)).split("\n")[0]
    status = 403 if getattr(e, "sqlstate", "") == "42501" else 502
    return jsonify(error={"code": "database_error", "message": msg}), status


@app.after_request
def _headers(resp):
    resp.headers["X-Content-Type-Options"] = "nosniff"
    resp.headers["Cache-Control"] = "no-store"
    resp.headers["X-Service"] = f"{SERVICE}/{VERSION}"
    return resp


@app.before_request
def _auth():
    if request.path == "/health":
        return None
    if not cfg.TOKEN:
        raise ApiError(503, "not_configured", "Служебный токен сервиса не задан (BACKUP_SVC_TOKEN)")
    auth = request.headers.get("Authorization", "")
    supplied = auth[7:] if auth.startswith("Bearer ") else ""
    if not supplied or not hmac.compare_digest(supplied, cfg.TOKEN):
        raise ApiError(401, "unauthorized", "Неверный служебный токен")
    return None


def _connect():
    params = {k: v for k, v in cfg.dsn().items() if v not in (None, "")}
    return psycopg.connect(autocommit=True, **params)


def _actor():
    """id администратора из X-Actor-Id; роль проверяется в СУБД до начала операции."""
    raw = request.headers.get("X-Actor-Id", "")
    if not raw.isdigit():
        raise ApiError(400, "actor_required", "Не указан администратор (заголовок X-Actor-Id)")
    with _connect() as c:
        c.execute("SELECT fn_admin_assert(%s)", (int(raw),))
    return int(raw)


def _register(actor, kind, name, size, checksum, ok, started, comment):
    with _connect() as c:
        c.execute("CALL sp_register_backup(%s, %s, %s, %s, %s, %s, %s, %s)",
                  (actor, kind, name, size, checksum, "success" if ok else "failed", started,
                   (comment or "")[:500]))


def _dump_info(item):
    side = cfg.BACKUP_DIR / (item["name"] + ".sha256")
    checksum = side.read_text(encoding="ascii").split()[0] if side.exists() else None
    return {"name": item["name"], "size": item["size"], "modified_at": item["mtime"].astimezone().isoformat(),
            "checksum": checksum}


def _locked(fn):
    if not _busy.acquire(blocking=False):
        raise ApiError(409, "busy", "Уже выполняется другая операция резервного копирования")
    try:
        return fn()
    finally:
        _busy.release()


# ---------------------------------------------------------------------------
@app.get("/health")
def health():
    try:
        tool = backup_core._tool(cfg, "pg_dump")
    except backup_core.BackupError:
        tool = None
    db_ok = True
    try:
        with _connect() as c:
            c.execute("SELECT 1")
    except psycopg.Error:
        db_ok = False
    ok = bool(tool) and db_ok
    return jsonify(status="ok" if ok else "degraded", service=SERVICE, version=VERSION,
                   database=cfg.DB_NAME, db_user=cfg.BACKUP_DB_USER, db_connected=db_ok,
                   pg_dump=bool(tool), backup_dir=str(cfg.BACKUP_DIR),
                   busy=_busy.locked(), time=datetime.now().astimezone().isoformat()), 200 if ok else 503


@app.get("/api/v1/backups")
def list_backups():
    items = [_dump_info(i) for i in backup_core.list_dumps(cfg)]
    return jsonify(items=items, count=len(items))


@app.post("/api/v1/backups")
def create_backup():
    actor = _actor()

    def work():
        try:
            res = backup_core.create_backup(cfg)
        except (backup_core.BackupError, OSError) as e:
            raise ApiError(500, "backup_failed", str(e))
        _register(actor, "backup", res["name"], res["size"], res["checksum"], res["ok"], res["started"],
                  "Сервис резервного копирования" if res["ok"] else res["error"])
        if not res["ok"]:
            raise ApiError(500, "backup_failed", "Ошибка pg_dump: " + (res["error"] or ""))
        return res

    res = _locked(work)
    return jsonify(name=res["name"], size=res["size"], checksum=res["checksum"],
                   started_at=res["started"].isoformat()), 201


@app.post("/api/v1/backups/<name>/restore-check")
def restore_check(name):
    actor = _actor()
    try:
        backup_core.dump_path(cfg, name)
    except backup_core.BackupError as e:
        raise ApiError(404, "not_found", str(e))

    def work():
        try:
            return backup_core.restore_check(cfg, name)
        except (backup_core.BackupError, OSError) as e:
            raise ApiError(500, "restore_check_failed", str(e))

    res = _locked(work)
    _register(actor, "restore_check", name, None, None, res["ok"], res["started"],
              "Проверка восстановления в " + cfg.RESTORE_CHECK_DB)
    return jsonify(name=name, ok=res["ok"], rows=res["rows"], error=res["error"], warning=res.get("warning"))


@app.get("/api/v1/backups/<name>/file")
def download(name):
    try:
        path = backup_core.dump_path(cfg, name)
    except backup_core.BackupError as e:
        raise ApiError(404, "not_found", str(e))
    return send_file(path, as_attachment=True, download_name=name, mimetype="application/octet-stream")


if __name__ == "__main__":
    if not cfg.TOKEN:
        cfg.TOKEN = secrets.token_urlsafe(32)
        print("BACKUP_SVC_TOKEN не задан — сгенерирован временный токен:", cfg.TOKEN)
    if not shutil.which("pg_dump") and not cfg.PG_BIN:
        print("Внимание: pg_dump не найден в PATH, задайте BACKUP_SVC_PG_BIN")
    print(f"Сервис резервного копирования: http://{cfg.HOST}:{cfg.PORT}  (БД {cfg.DB_NAME} на {cfg.DB_HOST}:{cfg.DB_PORT})")
    from waitress import serve
    serve(app, host=cfg.HOST, port=cfg.PORT, threads=4)
