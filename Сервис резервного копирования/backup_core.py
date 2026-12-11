"""
Логика микросервиса резервного копирования (вызывается из backup_api.py).

* копия создаётся pg_dump (custom-формат) под служебной ролью os_backup,
  у которой есть только чтение всех данных (pg_read_all_data + BYPASSRLS);
* вывод pg_dump пишется в файл средствами Python — путь к папке может
  содержать кириллицу, которую утилиты PostgreSQL в Windows не открывают;
* проверка восстановления разворачивает копию в отдельную БД
  (рабочая БД из панели не перезаписывается — это делает DBA вручную
  сценарием restore.ps1 с ключом -Force), сравнивает число строк
  ключевых таблиц и удаляет проверочную БД.
"""
import hashlib
import os
import re
import shutil
import subprocess
import time
from datetime import datetime
from pathlib import Path

import psycopg

DUMP_NAME_RE = re.compile(r"^[a-z0-9_]+_\d{8}_\d{6}\.dump$")
CHECK_TABLES = ["users", "user_roles", "courses", "lessons", "enrollments",
                "homework_submissions", "certificates", "payments", "refunds", "audit_log"]


class BackupError(Exception):
    pass


def _tool(cfg, name):
    exe = name + (".exe" if os.name == "nt" else "")
    if cfg.PG_BIN:
        path = Path(cfg.PG_BIN) / exe
        if path.exists():
            return str(path)
    found = shutil.which(exe)
    if found:
        return found
    for base in (Path("C:/Program Files/PostgreSQL"),):
        if base.exists():
            for ver in sorted(base.iterdir(), reverse=True):
                if (ver / "bin" / exe).exists():
                    return str(ver / "bin" / exe)
    raise BackupError(f"Не найдена утилита {exe}: задайте PANEL_PG_BIN")


def _env(cfg):
    env = os.environ.copy()
    env["PGCLIENTENCODING"] = "UTF8"
    if cfg.BACKUP_DB_PASSWORD:
        env["PGPASSWORD"] = cfg.BACKUP_DB_PASSWORD
    return env


def list_dumps(cfg):
    cfg.BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    items = []
    for f in sorted(cfg.BACKUP_DIR.glob("*.dump"), reverse=True):
        if DUMP_NAME_RE.match(f.name):
            st = f.stat()
            items.append({"name": f.name, "size": st.st_size,
                          "mtime": datetime.fromtimestamp(st.st_mtime)})
    return items


def dump_path(cfg, name):
    if not DUMP_NAME_RE.match(name or ""):
        raise BackupError("Недопустимое имя файла")
    path = cfg.BACKUP_DIR / name
    if not path.is_file():
        raise BackupError("Файл копии не найден")
    return path


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def create_backup(cfg):
    """Возвращает dict(name, size, checksum, started, ok, error)."""
    cfg.BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    started = datetime.now().astimezone()
    name = f"{cfg.DB_NAME}_{started:%Y%m%d_%H%M%S}.dump"
    path = cfg.BACKUP_DIR / name
    cmd = [_tool(cfg, "pg_dump"), "-h", cfg.DB_HOST, "-p", str(cfg.DB_PORT),
           "-U", cfg.BACKUP_DB_USER, "-d", cfg.DB_NAME,
           "--format=custom", "--compress=6", "--no-password"]
    with open(path, "wb") as out:
        proc = subprocess.run(cmd, stdout=out, stderr=subprocess.PIPE, env=_env(cfg), timeout=600)
    if proc.returncode != 0:
        path.unlink(missing_ok=True)
        return {"name": name, "size": None, "checksum": None, "started": started, "ok": False,
                "error": proc.stderr.decode("utf-8", "replace").strip()}
    checksum = sha256(path)
    (cfg.BACKUP_DIR / (name + ".sha256")).write_text(f"{checksum}  {name}\n", encoding="ascii")
    return {"name": name, "size": path.stat().st_size, "checksum": checksum,
            "started": started, "ok": True, "error": None}


def _count(conninfo, table):
    with psycopg.connect(**conninfo) as c:
        return c.execute(f"SELECT COUNT(*) FROM {table}").fetchone()[0]


def _drop_check_db(admin_dsn, target, attempts=30):
    """Удаляет проверочную БД. Сразу после pg_restore её обрабатывает autovacuum (ANALYZE
    свежих таблиц), а его процесс служебная роль завершить не вправе — DROP ... WITH (FORCE)
    отвечает «permission denied to terminate process». Поэтому сначала закрываем БД для
    новых подключений (autovacuum такие БД не обрабатывает) и повторяем, пока воркер не закончит."""
    with psycopg.connect(autocommit=True, **admin_dsn) as c:
        if c.execute("SELECT 1 FROM pg_database WHERE datname = %s", (target,)).fetchone() is None:
            return
        try:
            c.execute(f'ALTER DATABASE "{target}" WITH ALLOW_CONNECTIONS false')
        except psycopg.Error:
            pass                                    # не владелец — просто пробуем удалить
        for attempt in range(attempts):
            try:
                c.execute(f'DROP DATABASE IF EXISTS "{target}" WITH (FORCE)')
                return
            except (psycopg.errors.InsufficientPrivilege, psycopg.errors.ObjectInUse):
                if attempt == attempts - 1:
                    raise
                time.sleep(1)


def restore_check(cfg, name):
    """Разворачивает копию в проверочную БД и сравнивает число строк."""
    path = dump_path(cfg, name)
    started = datetime.now().astimezone()
    side = cfg.BACKUP_DIR / (name + ".sha256")
    if side.exists():
        expected = side.read_text(encoding="ascii").split()[0]
        if expected != sha256(path):
            return {"ok": False, "started": started, "rows": [],
                    "error": "Контрольная сумма не совпадает — файл повреждён"}

    pwd = cfg.BACKUP_DB_PASSWORD or None
    admin_dsn = cfg.dsn(user=cfg.BACKUP_DB_USER, password=pwd, dbname="postgres")
    admin_dsn = {k: v for k, v in admin_dsn.items() if v is not None}
    target = cfg.RESTORE_CHECK_DB
    _drop_check_db(admin_dsn, target)
    with psycopg.connect(autocommit=True, **admin_dsn) as c:
        c.execute(f"CREATE DATABASE \"{target}\" ENCODING 'UTF8' TEMPLATE template0")

    cmd = [_tool(cfg, "pg_restore"), "-h", cfg.DB_HOST, "-p", str(cfg.DB_PORT),
           "-U", cfg.BACKUP_DB_USER, "-d", target, "--no-owner", "--no-privileges", "--no-password"]
    with open(path, "rb") as src:
        proc = subprocess.run(cmd, stdin=src, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                              env=_env(cfg), timeout=900)
    stderr = proc.stderr.decode("utf-8", "replace")
    # расширение pg_stat_statements может создать только суперпользователь —
    # для проверки данных оно не требуется, такие сообщения не считаются ошибкой
    errors = [ln for ln in stderr.splitlines()
              if "error:" in ln and "pg_stat_statements" not in ln
              and "errors ignored on restore" not in ln]
    # строка с текстом команды после «error:» — тоже про расширение
    errors = [ln for ln in errors if "Command was:" not in ln]

    rows = []
    if not errors:
        src_dsn = {k: v for k, v in cfg.dsn(user=cfg.BACKUP_DB_USER, password=pwd).items() if v is not None}
        dst_dsn = dict(src_dsn, dbname=target)
        for t in CHECK_TABLES:
            try:
                rows.append({"table": t, "source": _count(src_dsn, t), "restored": _count(dst_dsn, t)})
            except psycopg.Error as e:
                errors.append(f"{t}: {e.diag.message_primary or e}")

    try:
        _drop_check_db(admin_dsn, target)
    except psycopg.Error as e:                      # данные уже сверены — БД удалится при следующей проверке
        errors_note = f"проверочная БД {target} не удалена: {e.diag.message_primary or e}"
        if not errors:
            return {"ok": True, "started": started, "rows": rows, "error": None, "warning": errors_note}
        errors.append(errors_note)

    return {"ok": not errors, "started": started, "rows": rows,
            "error": "\n".join(errors[:10]) if errors else None}
