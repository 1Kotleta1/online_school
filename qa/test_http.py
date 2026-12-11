"""HTTP contract tests for the project's own isolated QA database."""
import argparse
from contextlib import ExitStack, contextmanager
import hashlib
from http.cookiejar import CookieJar
import json
from pathlib import Path
import re
import sys
from threading import Thread
import time
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import HTTPCookieProcessor, Request, build_opener

from waitress import create_server

ROOT = Path(__file__).resolve().parents[1]
for folder in ("Ядро API", "Панель администратора", "Сервис резервного копирования"):
    sys.path.insert(0, str(ROOT / folder))

import backup_api
import core_api
import app as panel

ADMIN = ("admin@school.ru", "Admin#2026")
STUDENT = ("student1@school.ru", "Student1#2026")
PARENT = ("parent1@school.ru", "Parent1#2026")


@contextmanager
def start(app):
    server = create_server(app, host="127.0.0.1", port=0, threads=4)
    thread = Thread(target=server.run, daemon=True)
    thread.start()
    try:
        yield f"http://127.0.0.1:{server.effective_port}"
    finally:
        server.close()


class Response:
    def __init__(self, response):
        self.status = response.code
        self.headers = response.headers
        self.raw = response.read()

    def json(self):
        return json.loads(self.raw)

    def text(self):
        return self.raw.decode("utf-8")


class Http:
    def __init__(self, url):
        self.url = url
        self.opener = build_opener(HTTPCookieProcessor(CookieJar()))

    def send(self, path, *, method="GET", form=None, payload=None, bearer=None, headers=None):
        headers = dict(headers or {})
        body = None
        if form is not None:
            body = urlencode(form, doseq=True).encode()
            headers["Content-Type"] = "application/x-www-form-urlencoded"
        if payload is not None:
            body = json.dumps(payload).encode()
            headers["Content-Type"] = "application/json"
        if bearer is not None:
            headers["Authorization"] = "Bearer " + bearer
        request = Request(self.url + path, data=body, headers=headers, method=method)
        try:
            with self.opener.open(request, timeout=90) as response:
                return Response(response)
        except HTTPError as response:
            with response:
                return Response(response)

    def token(self, account, role=None):
        payload = dict(email=account[0], password=account[1])
        if role:
            payload["role"] = role
        response = self.send("/api/v1/auth/login", method="POST", payload=payload)
        if response.status != 200:
            raise RuntimeError(f"Вход {account[0]} вернул HTTP {response.status}")
        return response.json()["token"]

    def panel_login(self):
        page = self.send("/login").text()
        response = self.send("/login", method="POST", form={
            "email": ADMIN[0], "password": ADMIN[1], "csrf_token": csrf(page)
        })
        if "Резервные копии" not in response.text():
            raise RuntimeError("Вход в тестовую панель не выполнен")
        return csrf(response.text())


def csrf(page):
    return re.search(r'name="csrf_token" value="([^"]+)"', page)[1]


class Cases:
    def __init__(self):
        self.results = []

    def check(self, name, condition):
        self.results.append(bool(condition))
        print(f"{'OK' if condition else 'FAIL'} {name}", flush=True)


def integration(cases, core, admin, backup, backup_url):
    ticket = core.token(ADMIN)
    anti = admin.panel_login()
    svc_token = backup_api.cfg.TOKEN
    list_path = "/api/v1/backups"
    health = core.send("/api/v1/health").json()
    cases.check("I01 Ядро, PostgreSQL, панель и сервис копий доступны",
                health["database"] == "ok" and health["services"]["backup"] == "ok"
                and admin.send("/backups").status == 200 and backup.send("/health").status == 200)

    created = core.send("/api/v1/admin/backups", method="POST", bearer=ticket)
    name = created.json().get("name", "")
    cases.check("I02 Копия из ядра видна в панели и в сервисе",
                created.status == 201 and bool(name) and name in admin.send("/backups").text()
                and any(row["name"] == name for row in backup.send(list_path, bearer=svc_token).json()["items"]))

    time.sleep(1.1)  # The existing backup naming convention uses second precision.
    response = admin.send("/backups/create", method="POST", form={"csrf_token": anti})
    items = core.send("/api/v1/admin/backups", bearer=ticket).json().get("items", [])
    listed = next((row for row in items if row["name"] != name), {})
    second = listed.get("name", "")
    cases.check("I03 Копия из панели видна в ядре", response.status == 200 and bool(second)
                and second in response.text())

    downloaded = admin.send("/backups/download/" + second)
    cases.check("I04 Поток из панели совпадает с SHA-256 сервиса",
                downloaded.status == 200 and downloaded.raw.startswith(b"PGDMP")
                and hashlib.sha256(downloaded.raw).hexdigest() == listed.get("checksum"))

    restored = admin.send("/backups/check", method="POST", form={"csrf_token": anti, "name": second})
    with backup_api._connect() as conn:
        history = conn.execute("SELECT status FROM backup_history WHERE file_name = %s "
                               "AND kind = 'restore_check' ORDER BY id DESC LIMIT 1", (second,)).fetchone()
    cases.check("I05 Восстановление из панели прошло в сервисе и записано в БД",
                restored.status == 200 and "Проверка восстановления пройдена" in restored.text()
                and history == ("success",))

    export = core.send("/api/v1/reports/funnel.csv", bearer=ticket)
    cases.check("I06 CSV ядра оставляет событие в журнале панели",
                export.status == 200 and "text/csv" in export.headers.get("Content-Type", "")
                and "REPORT_EXPORT" in admin.send("/audit").text())

    view = core.send("/api/v1/admin/services", bearer=ticket).json()
    cases.check("I07 Ядро публикует адрес панели и состояние сервиса копий",
                view["panel"]["url"] == admin.url and view["backup"]["status"] == "ok"
                and admin.send("/").status == 200)

    denied = backup.send(list_path, method="POST", bearer=svc_token, headers={"X-Actor-Id": "5"})
    cases.check("I08 Сервис отклоняет создание копии от имени ученика, панели доступны",
                denied.status == 403 and admin.send("/backups").status == 200
                and core.send("/api/v1/catalog").status == 200)

    core_api.cfg.BACKUP_SERVICE_URL = panel.cfg.BACKUP_SERVICE_URL = "http://127.0.0.1:9"
    try:
        cases.check("I09 При недоступном сервисе копий каталог и панель продолжают работу",
                    "недоступен" in admin.send("/backups").text()
                    and core.send("/api/v1/catalog").status == 200
                    and core.send("/api/v1/admin/backups", bearer=ticket).status == 502)
    finally:
        core_api.cfg.BACKUP_SERVICE_URL = panel.cfg.BACKUP_SERVICE_URL = backup_url
    cases.check("I10 После восстановления связи оба клиента снова получают список копий",
                core.send("/api/v1/admin/backups", bearer=ticket).status == 200
                and second in admin.send("/backups").text())


def security(cases, core, admin, backup):
    saved = core.token(STUDENT)
    parent = core.token(PARENT)
    anti = admin.panel_login()
    cases.check("S01 Апостроф в поиске обрабатывается как данные",
                core.send("/api/v1/catalog?" + urlencode({"q": "О'Брайен"})).status == 200)
    cases.check("S02 Защищённый маршрут отвергает запрос без токена",
                core.send("/api/v1/me").status == 401)
    username = "student2@school.ru"
    bad = {"email": username, "password": "qa-invalid-password"}
    with backup_api._connect() as conn:
        # Read-only backup credentials cannot reset state. The existing panel
        # endpoint provides the ordinary admin reset operation.
        user = conn.execute("SELECT id FROM users WHERE email = %s", (username,)).fetchone()[0]
    admin.send(f"/users/{user}/unlock", method="POST", form={"csrf_token": anti})
    try:
        first = core.send("/api/v1/auth/login", method="POST", payload=bad)
        cases.check("S03 Ошибочный пароль возвращает общий отказ", first.status == 401
                    and first.json()["error"]["code"] == "invalid_credentials")
        for _ in range(4):
            core.send("/api/v1/auth/login", method="POST", payload=bad)
        blocked = core.send("/api/v1/auth/login", method="POST",
                            payload={"email": username, "password": "Student2#2026"})
        cases.check("S04 Пять ошибок блокируют вход тестового ученика", blocked.status in (401, 423)
                    and "lock" in blocked.json()["error"]["code"])
    finally:
        admin.send(f"/users/{user}/unlock", method="POST", form={"csrf_token": anti})

    cases.check("S05 Ученик не может открыть административный маршрут",
                core.send("/api/v1/admin/users", bearer=saved).status == 403)
    cases.check("S06 Ученик не видит прогресс другого ученика",
                core.send("/api/v1/stats/students/6/progress", bearer=saved).status == 403)
    with backup_api._connect() as conn:
        foreign_student = conn.execute(
            "SELECT u.id FROM users u JOIN user_roles ur ON ur.user_id = u.id "
            "JOIN roles r ON r.id = ur.role_id "
            "WHERE r.code = 'student' AND u.is_active AND NOT EXISTS ("
            "SELECT 1 FROM parent_student_links l JOIN users p ON p.id = l.parent_user_id "
            "WHERE p.email = %s AND l.student_user_id = u.id) ORDER BY u.id LIMIT 1",
            (PARENT[0],),
        ).fetchone()
    cases.check("S07 Родитель не видит прогресс существующего непривязанного ученика",
                foreign_student and core.send(f"/api/v1/stats/students/{foreign_student[0]}/progress",
                                              bearer=parent).status in (403, 404))
    cases.check("S08 Панель отклоняет изменение без CSRF-токена",
                admin.send("/backups/create", method="POST", form={}).status == 400)
    parts = saved.rsplit(".", 1)
    altered = parts[0] + "." + ("A" if parts[1][0] != "A" else "B") + parts[1][1:]
    cases.check("S09 API отклоняет токен с нарушенной подписью",
                core.send("/api/v1/me", bearer=altered).status == 401)
    old_ttl = core_api.cfg.TOKEN_TTL
    core_api.cfg.TOKEN_TTL = -1
    try:
        expired = core.send("/api/v1/me", bearer=saved)
        cases.check("S10 API отклоняет просроченный токен",
                    expired.status == 401 and expired.json()["error"]["code"] == "token_expired")
    finally:
        core_api.cfg.TOKEN_TTL = old_ttl
    core.send("/api/v1/auth/logout", method="POST", bearer=saved)
    cases.check("S11 Токен после выхода отвергается действующим процессом",
                core.send("/api/v1/me", bearer=saved).status == 401)
    text = admin.send("/users?" + urlencode({"q": "<b>Пример</b>"}))
    cases.check("S12 Текст с HTML-разметкой экранируется в панели, CSP задан",
                "&lt;b&gt;Пример&lt;/b&gt;" in text.text() and "<b>Пример</b>" not in text.text()
                and "script-src 'self'" in text.headers.get("Content-Security-Policy", ""))
    cases.check("S13 Сервис копий отвергает невалидный служебный токен",
                backup.send("/api/v1/backups", bearer="invalid").status == 401)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--suite", required=True, choices=("integration", "security"))
    args = parser.parse_args()
    if not core_api.cfg.DB_NAME.startswith("school_test_"):
        parser.error("Сценарии разрешены только на изолированной базе school_test_*")
    cases = Cases()
    with ExitStack() as stack:
        backup_url = stack.enter_context(start(backup_api.app))
        core_url = stack.enter_context(start(core_api.app))
        panel_url = stack.enter_context(start(panel.app))
        core_api.cfg.BACKUP_SERVICE_URL = panel.cfg.BACKUP_SERVICE_URL = backup_url
        core_api.cfg.BACKUP_SERVICE_TOKEN = panel.cfg.BACKUP_SERVICE_TOKEN = backup_api.cfg.TOKEN
        core_api.cfg.PANEL_URL = panel_url
        core, admin, backup = Http(core_url), Http(panel_url), Http(backup_url)
        if args.suite == "integration":
            integration(cases, core, admin, backup, backup_url)
        else:
            security(cases, core, admin, backup)
    return int(not all(cases.results))


if __name__ == "__main__":
    raise SystemExit(main())
