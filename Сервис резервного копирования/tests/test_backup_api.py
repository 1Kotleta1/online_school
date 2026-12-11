"""
Автотесты микросервиса резервного копирования (Flask test client + реальная БД).

Проверяет: состояние сервиса, служебный токен, проверку администратора в СУБД,
создание копии, контрольную сумму, проверку восстановления, скачивание, защиту
от обхода пути, формат ошибок JSON, запись в backup_history.

Запуск (переменные BACKUP_SVC_* как в run_backup_service.bat):
    python tests\\test_backup_api.py
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
os.environ.setdefault("BACKUP_SVC_TOKEN", "test-service-token")

import backup_api  # noqa: E402

TOKEN = backup_api.cfg.TOKEN
ADMIN_ID, STUDENT_ID = 1, 5
results = []


def check(name, cond, extra=""):
    results.append(bool(cond))
    print(("  OK   " if cond else "  FAIL ") + name + (f"  ->  {extra}" if extra and not cond else ""))


def main():
    c = backup_api.app.test_client()
    auth = {"Authorization": f"Bearer {TOKEN}"}
    admin = dict(auth, **{"X-Actor-Id": str(ADMIN_ID)})

    r = c.get("/health")
    body = r.get_json()
    check("GET /health без токена: сервис и БД доступны", r.status_code == 200 and body["status"] == "ok",
          body)
    check("health: подключение под ролью os_backup", body.get("db_user") == "os_backup")

    r = c.get("/api/v1/backups")
    check("без токена — 401", r.status_code == 401 and r.get_json()["error"]["code"] == "unauthorized")
    r = c.get("/api/v1/backups", headers={"Authorization": "Bearer wrong"})
    check("неверный токен — 401", r.status_code == 401)
    r = c.get("/api/v1/backups", headers=auth)
    check("список копий с токеном — 200", r.status_code == 200 and "items" in r.get_json())

    r = c.post("/api/v1/backups", headers=auth)
    check("создание без X-Actor-Id — 400", r.status_code == 400
          and r.get_json()["error"]["code"] == "actor_required")
    r = c.post("/api/v1/backups", headers=dict(auth, **{"X-Actor-Id": str(STUDENT_ID)}))
    check("создание от имени не администратора — 403 (проверка в СУБД)", r.status_code == 403,
          r.get_json())

    before = len(c.get("/api/v1/backups", headers=auth).get_json()["items"])
    r = c.post("/api/v1/backups", headers=admin)
    body = r.get_json()
    check("копия создана — 201", r.status_code == 201 and body.get("name", "").endswith(".dump"), body)
    name = body.get("name", "")
    check("у копии есть SHA-256", len(body.get("checksum") or "") == 64)
    items = c.get("/api/v1/backups", headers=auth).get_json()["items"]
    check("копия появилась в списке", len(items) == before + 1 and items[0]["name"] == name)

    r = c.get(f"/api/v1/backups/{name}/file", headers=auth)
    check("скачивание файла копии", r.status_code == 200 and r.data[:5] == b"PGDMP")
    r.close()
    r = c.get("/api/v1/backups/..%2F..%2Fbackup_api.py/file", headers=auth)
    check("обход пути при скачивании запрещён — 404", r.status_code == 404)
    r = c.post("/api/v1/backups/nofile_20260101_000000.dump/restore-check", headers=admin)
    check("проверка несуществующей копии — 404", r.status_code == 404)

    r = c.post(f"/api/v1/backups/{name}/restore-check", headers=admin)
    body = r.get_json()
    check("проверка восстановления пройдена", r.status_code == 200 and body.get("ok") is True, body)
    rows = body.get("rows") or []
    # audit_log пополняется записью BACKUP_CREATED уже после снятия копии — её не сравниваем
    check("число строк в копии совпадает с исходной БД",
          rows and all(x["source"] == x["restored"] for x in rows if x["table"] != "audit_log"), rows)

    with backup_api._connect() as conn:
        hist = conn.execute("SELECT kind, status, created_by FROM backup_history WHERE file_name = %s "
                            "ORDER BY id", (name,)).fetchall()
    check("операции записаны в backup_history от имени администратора",
          [(h[0], h[1], h[2]) for h in hist] == [("backup", "success", ADMIN_ID),
                                                  ("restore_check", "success", ADMIN_ID)], hist)

    r = c.get("/api/v1/unknown", headers=auth)
    check("неизвестный адрес — JSON-ошибка 404", r.status_code == 404 and r.is_json)
    r = c.delete("/api/v1/backups", headers=auth)
    check("неподдерживаемый метод — 405", r.status_code == 405)

    # убираем тестовую копию
    for suffix in ("", ".sha256"):
        (backup_api.cfg.BACKUP_DIR / (name + suffix)).unlink(missing_ok=True)

    print(f"\nИтого: {sum(results)} из {len(results)} проверок пройдено")
    return 0 if all(results) else 1


if __name__ == "__main__":
    sys.exit(main())
