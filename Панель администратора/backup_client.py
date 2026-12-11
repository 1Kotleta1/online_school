"""
HTTP-клиент микросервиса резервного копирования (см. «Сервис резервного копирования»).

Панель не запускает pg_dump сама и не знает пароля роли os_backup: все операции
выполняет отдельный сервис, панель передаёт служебный токен (Authorization: Bearer)
и id вошедшего администратора (X-Actor-Id). Запись в backup_history и журнал аудита
делает сервис.
"""
import json
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime


class BackupError(Exception):
    pass


def _request(cfg, method, path, actor=None, timeout=30, raw=False):
    url = cfg.BACKUP_SERVICE_URL.rstrip("/") + path
    req = urllib.request.Request(url, method=method, data=b"" if method == "POST" else None)
    if cfg.BACKUP_SERVICE_TOKEN:
        req.add_header("Authorization", f"Bearer {cfg.BACKUP_SERVICE_TOKEN}")
    if actor is not None:
        req.add_header("X-Actor-Id", str(actor))
    req.add_header("Accept", "application/json")
    try:
        resp = urllib.request.urlopen(req, timeout=timeout)
    except urllib.error.HTTPError as e:
        try:
            message = json.loads(e.read().decode("utf-8"))["error"]["message"]
        except (ValueError, KeyError, TypeError):
            message = f"HTTP {e.code}"
        raise BackupError(message) from None
    except (urllib.error.URLError, TimeoutError, ConnectionError) as e:
        reason = getattr(e, "reason", e)
        raise BackupError(f"Сервис резервного копирования недоступен ({cfg.BACKUP_SERVICE_URL}): {reason}") from None
    if raw:
        return resp
    with resp:
        return json.loads(resp.read().decode("utf-8"))


def health(cfg):
    """Состояние сервиса: ok / degraded (ответил 503) / unavailable (не отвечает)."""
    url = cfg.BACKUP_SERVICE_URL.rstrip("/") + "/health"
    try:
        with urllib.request.urlopen(url, timeout=5) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        # /health отвечает 503 при отсутствии pg_dump или связи с БД — это тоже ответ сервиса
        try:
            return json.loads(e.read().decode("utf-8"))
        except ValueError:
            return {"status": "degraded"}
    except (urllib.error.URLError, TimeoutError, ConnectionError, ValueError) as e:
        return {"status": "unavailable", "message": str(getattr(e, "reason", e))}


def list_dumps(cfg):
    items = _request(cfg, "GET", "/api/v1/backups")["items"]
    for i in items:
        i["mtime"] = datetime.fromisoformat(i["modified_at"])
    return items


def create_backup(cfg, actor):
    return _request(cfg, "POST", "/api/v1/backups", actor=actor, timeout=660)


def restore_check(cfg, name, actor):
    return _request(cfg, "POST", f"/api/v1/backups/{urllib.parse.quote(name)}/restore-check",
                    actor=actor, timeout=960)


def open_download(cfg, name):
    """Поток файла копии (объект ответа urllib, закрывается вызывающим)."""
    return _request(cfg, "GET", f"/api/v1/backups/{urllib.parse.quote(name)}/file", timeout=60, raw=True)
