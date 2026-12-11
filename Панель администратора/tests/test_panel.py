"""
Сквозной (smoke) тест панели администратора через Flask test client.

Проверяет: вход/отказ во входе, CSRF, все страницы, основные действия
администратора (создание пользователя, блокировка, роли, сброс пароля,
просмотр телефона, ротация ключа, архив, политики, резервная копия и
проверка восстановления, экспорт аудита, статистика и CSV-отчёты недели 8,
экспорт и импорт таблиц в CSV и SQL).

ВНИМАНИЕ: тест изменяет данные — запускать на учебной БД,
после него БД пересоздаётся install_db.ps1.

Запуск (из папки «Панель администратора», переменные PANEL_* как в run_panel.bat):
    python tests\\test_panel.py
"""
import json
import os
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
os.environ.setdefault("PANEL_SECRET_KEY", "test")

from app import app, cfg  # noqa: E402

ADMIN_EMAIL = "admin@school.ru"
ADMIN_PASSWORD = os.environ.get("PANEL_TEST_ADMIN_PASSWORD", "Admin#2026")

results = []


def check(name, cond, extra=""):
    results.append(bool(cond))
    print(("  OK   " if cond else "  FAIL ") + name + (f"  ->  {extra}" if extra and not cond else ""))


def start_backup_service():
    """Поднимает микросервис резервного копирования в фоне (переменные BACKUP_SVC_*)."""
    import threading
    from waitress import create_server
    svc_dir = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))),
                           "Сервис резервного копирования")
    sys.path.insert(0, svc_dir)
    os.environ.setdefault("BACKUP_SVC_TOKEN", "panel-test-token")
    import backup_api
    server = create_server(backup_api.app, host="127.0.0.1", port=0, threads=2)
    threading.Thread(target=server.run, daemon=True).start()
    cfg.BACKUP_SERVICE_URL = f"http://127.0.0.1:{server.effective_port}"
    cfg.BACKUP_SERVICE_TOKEN = backup_api.cfg.TOKEN
    return backup_api


def token(html):
    m = re.search(r'name="csrf_token" value="([^"]+)"', html)
    return m.group(1) if m else ""


def flashes(html):
    return re.findall(r'<div class="flash (?:ok|error)">(.*?)</div>', html, re.S)


def main():
    app.config["TESTING"] = True
    c = app.test_client()

    # ---- вход
    r = c.get("/")
    check("неавторизованный пользователь перенаправляется на вход", r.status_code == 302 and "/login" in r.location)
    t = token(c.get("/login").get_data(as_text=True))
    r = c.post("/login", data={"email": ADMIN_EMAIL, "password": "wrong", "csrf_token": t})
    check("неверный пароль отклонён", "Неверный email или пароль" in r.get_data(as_text=True))
    r = c.post("/login", data={"email": "student1@school.ru", "password": "Student1#2026", "csrf_token": t})
    check("не-администратор не допускается", "только администраторам" in r.get_data(as_text=True))
    r = c.post("/login", data={"email": ADMIN_EMAIL, "password": ADMIN_PASSWORD})
    check("POST без CSRF-токена отклонён (400)", r.status_code == 400)
    r = c.post("/login", data={"email": ADMIN_EMAIL, "password": ADMIN_PASSWORD, "csrf_token": t})
    check("администратор вошёл", r.status_code == 302)

    # ---- страницы
    for url in ["/", "/users", "/users?status=active&role=teacher", "/users/new", "/users/1", "/roles",
                "/audit", "/audit?action=LOGIN", "/backups", "/archive", "/security", "/monitoring",
                "/monitoring?min_ms=0.5", "/account"]:
        r = c.get(url)
        check(f"страница {url} открывается", r.status_code == 200, r.status_code)
    r = c.get("/audit/export.csv")
    check("экспорт аудита CSV", r.status_code == 200 and r.mimetype == "text/csv")
    check("заголовок CSP установлен", "script-src 'self'" in c.get("/").headers.get("Content-Security-Policy", ""))

    html = c.get("/").get_data(as_text=True)
    t = token(html)

    # ---- журнал аудита: порядок сортировки
    def audit_ids(url):
        page_html = c.get(url).get_data(as_text=True)
        return [int(x) for x in re.findall(r'<tr>\s*<td class="muted">(\d+)</td>', page_html)], page_html

    ids, page_html = audit_ids("/audit")
    check("журнал аудита: по умолчанию сначала новые", len(ids) > 1 and ids == sorted(ids, reverse=True))
    check("журнал аудита: кнопка «сначала старые»", "order=asc" in page_html and "сначала новые" in page_html)
    ids, page_html = audit_ids("/audit?order=asc")
    check("журнал аудита: порядок от старых к новым", len(ids) > 1 and ids == sorted(ids)
          and "сначала старые" in page_html)
    ids2, _ = audit_ids("/audit?order=asc&page=2")
    check("журнал аудита: порядок сохраняется при листании", not ids2 or min(ids2) > max(ids))
    ids, _ = audit_ids("/audit?order=hack;DROP")
    check("журнал аудита: недопустимый порядок игнорируется", ids == sorted(ids, reverse=True))
    csv_text = c.get("/audit/export.csv?order=asc").get_data(as_text=True).splitlines()
    check("экспорт CSV в выбранном порядке", len(csv_text) > 2
          and int(csv_text[1].split(";")[0].lstrip("﻿")) < int(csv_text[2].split(";")[0]))

    # ---- шифрование ФИО в списке пользователей
    page_html = c.get("/users").get_data(as_text=True)
    check("список: ФИО замаскировано (фамилия и инициалы)",
          "Волков Н. А." in page_html and "Никита" not in page_html)
    check("список: поиск по зашифрованному имени", "Волков Н. А." in c.get("/users?q=никита").get_data(as_text=True))
    r = c.post("/users/reveal", data={"csrf_token": t, "q": "", "role": "", "status": ""})
    page_html = r.get_data(as_text=True)
    check("список: расшифровка ФИО и телефонов по кнопке",
          "Волков Никита Андреевич" in page_html and "+79005556677" in page_html and "Расшифровано" in page_html)
    total = int(re.search(r"Найдено: (\d+)", page_html).group(1))
    if total > 50:   # с демонстрационными данными недели 8 пользователей больше 200
        page_html = c.get("/users?page=2").get_data(as_text=True)
        check("список пользователей разбит на страницы по 50 записей",
              "страница 2 из" in page_html and len(re.findall(r'<td class="muted">\d+</td>', page_html)) == 50)
        r = c.post("/users/reveal", data={"csrf_token": t, "q": "", "role": "", "status": "", "page": "2"})
        check("расшифровка — только для текущей страницы", "Волков Никита Андреевич" not in r.get_data(as_text=True)
              and "Расшифровано записей: 50" in r.get_data(as_text=True))
    else:
        check("список пользователей помещается на одну страницу", "страница 1 из" not in page_html)
    with c.session_transaction() as s:
        check("расшифрованные данные не сохраняются в cookie сессии",
              "Никита" not in repr(dict(s)) and "79005556677" not in repr(dict(s)))
    check("после обновления страницы данные снова скрыты", "Никита" not in c.get("/users").get_data(as_text=True))

    # ---- создание пользователя
    email = f"panel.test.{int(time.time())}@school.ru"
    r = c.post("/users/new", data={"csrf_token": t, "email": email, "full_name": "Тестов Панель Иванович",
                                    "password": "short", "phone": "+79990001122", "roles": ["student"]})
    check("слабый пароль отклонён СУБД", r.status_code == 200 and flashes(r.get_data(as_text=True)))
    r = c.post("/users/new", data={"csrf_token": t, "email": email, "full_name": "Тестов Панель Иванович",
                                    "password": "Panel#2026x", "phone": "+79990001122", "roles": ["student"]})
    check("пользователь создан", r.status_code == 302 and "/users/" in r.location, r.status_code)
    uid = int(r.location.rstrip("/").split("/")[-1])
    page = c.get(f"/users/{uid}").get_data(as_text=True)
    check("телефон в карточке замаскирован", "+7999***1122" in page or "***" in page)

    def act(action, **data):
        data["csrf_token"] = t
        r = c.post(f"/users/{uid}/{action}", data=data, follow_redirects=True)
        return " | ".join(flashes(r.get_data(as_text=True)))

    check("ФИО в карточке замаскировано", "Тестов П. И." in page and "Панель Иванович" not in page)
    msg = act("phone")
    check("телефон расшифрован (с записью в аудит)", "расшифрован" in msg, msg)
    r = c.post(f"/users/{uid}/name", data={"csrf_token": t})
    page = r.get_data(as_text=True)
    check("ФИО расшифровано по кнопке (с записью в аудит)",
          "Тестов Панель Иванович" in page and "ФИО расшифровано" in page)
    page = c.get("/security").get_data(as_text=True)
    check("просмотр ФИО отражён на странице безопасности", "ФИО" in page and f"#{uid}" in page)
    msg = act("grant", role="parent")
    check("роль назначена", "Роль назначена" in msg, msg)
    msg = act("revoke", role="parent")
    check("роль снята", "Роль снята" in msg, msg)
    msg = act("block", reason="")
    check("блокировка без причины отклонена", "причину" in msg, msg)
    msg = act("block", reason="Проверка панели")
    check("пользователь заблокирован", "заблокирована" in msg, msg)
    msg = act("unblock")
    check("пользователь разблокирован", "разблокирована" in msg, msg)
    msg = act("password", password="NewPass#2026", password2="NewPass#2026")
    check("пароль сброшен", "сброшен" in msg, msg)
    msg = act("unlock")
    check("снятие блокировки входа", "снята" in msg, msg)
    r = c.post("/users/1/block", data={"csrf_token": t, "reason": "self"}, follow_redirects=True)
    check("администратор не может заблокировать сам себя", flashes(r.get_data(as_text=True)))

    # ---- безопасность
    r = c.post("/security/rotate", data={"csrf_token": t}, follow_redirects=True)
    msg = " | ".join(flashes(r.get_data(as_text=True)))
    check("ротация ключа шифрования", "перешифровано" in msg, msg)

    # ---- архив
    r = c.post("/archive/policy", data={"csrf_token": t, "entity": "audit_log", "retain_days": "400",
                                         "is_enabled": "on"}, follow_redirects=True)
    msg = " | ".join(flashes(r.get_data(as_text=True)))
    check("политика хранения изменена", "обновлена" in msg, msg)
    r = c.post("/archive/run", data={"csrf_token": t}, follow_redirects=True)
    msg = " | ".join(flashes(r.get_data(as_text=True)))
    check("политики архивирования применены", "применены" in msg, msg)

    # ---- мониторинг
    r = c.post("/monitoring/reset", data={"csrf_token": t}, follow_redirects=True)
    msg = " | ".join(flashes(r.get_data(as_text=True)))
    check("сброс статистики запросов", "сброшена" in msg, msg)

    # ---- статистика и отчёты (неделя 8)
    r = c.get("/stats")
    html = r.get_data(as_text=True)
    check("страница статистики открывается (период по умолчанию — 12 месяцев)",
          r.status_code == 200 and 'class="active">12 мес.' in html, r.status_code)
    check("статистика: финансовые показатели видны администратору", "Выручка" in html and "Средний чек" in html)
    check("статистика: 10 плиток показателей", html.count('<div class="kpi">') == 10, html.count('<div class="kpi">'))
    m = re.search(r'<script type="application/json" id="stats-data">(.*?)</script>', html, re.S)
    data = json.loads(m.group(1)) if m else {}
    check("статистика: данные графиков переданы JSON-блоком",
          set(data) == {"revenue", "enrollments", "homework", "scores", "funnel", "loyalty"}
          and len(data["revenue"]) == 12 and len(data["scores"]) == 4 and len(data["funnel"]) == 5)
    check("статистика: в JSON нет «</» (защита от закрытия тега)", m is not None and "</" not in m.group(1))
    check("статистика: графики строит внешний скрипт (CSP)", "charts.js" in html and "stats.js" in html
          and c.get("/static/charts.js").status_code == 200)
    r = c.get("/stats?from=2026-01-01&to=2026-03-31")
    html = r.get_data(as_text=True)
    m = re.search(r'id="stats-data">(.*?)</script>', html, re.S)
    check("статистика: произвольный период", r.status_code == 200 and "01.01.2026 – 31.03.2026" in html
          and m is not None and len(json.loads(m.group(1))["revenue"]) == 3)
    for bad, text in (("from=2026-13-01", "Неверная дата"), ("from=2026-05-01&to=2026-01-01", "позже"),
                      ("from=2000-01-01&to=2026-01-01", "10 лет")):
        r = c.get("/stats?" + bad)
        check(f"статистика: недопустимый период ({bad}) — сообщение и период по умолчанию",
              r.status_code == 200 and text in r.get_data(as_text=True))
    r = c.get("/stats/export/revenue_monthly.csv?from=2026-01-01&to=2026-06-30")
    lines = r.get_data(as_text=True).splitlines()
    check("выгрузка отчёта CSV (UTF-8 с BOM, «;», строка заголовка)",
          r.status_code == 200 and r.mimetype == "text/csv" and lines[0].startswith("\ufeffВыручка по месяцам")
          and lines[1].startswith("Месяц;Оплат;") and len(lines) == 8
          and "report_revenue_monthly_20260101_20260630.csv" in r.headers.get("Content-Disposition", ""))
    check("CSV: месяц ММ.ГГГГ и десятичная запятая", lines[2].startswith("01.2026;"))
    lines = c.get("/stats/export/courses.csv").get_data(as_text=True).splitlines()
    check("CSV: статусы курсов по-русски", len(lines) > 2 and "published" not in "".join(lines)
          and "опубликован" in "".join(lines))
    check("неизвестный отчёт — 404", c.get("/stats/export/users.csv").status_code == 404
          and c.get("/stats/export/..%2Fapp.csv").status_code == 404)
    r = c.get("/audit?action=REPORT_EXPORT")
    check("выгрузка отчёта записана в журнал аудита", "REPORT_EXPORT" in r.get_data(as_text=True)
          and "revenue_monthly" in r.get_data(as_text=True))

    # ---- резервное копирование через микросервис (переменные BACKUP_SVC_*)
    if os.environ.get("PANEL_SKIP_BACKUP") != "1":
        backup_api = start_backup_service()
        r = c.get("/backups")
        check("страница копий: микросервис отвечает", "работает" in r.get_data(as_text=True))
        r = c.post("/backups/create", data={"csrf_token": t}, follow_redirects=True)
        msg = " | ".join(flashes(r.get_data(as_text=True)))
        check("резервная копия создана", "создана" in msg, msg)
        m = re.search(r'name="name" value="([a-z0-9_]+\.dump)"', r.get_data(as_text=True))
        if m:
            r = c.post("/backups/check", data={"csrf_token": t, "name": m.group(1)}, follow_redirects=True)
            msg = " | ".join(flashes(r.get_data(as_text=True)))
            check("проверка восстановления пройдена", "пройдена" in msg and "не пройдена" not in msg, msg)
        else:
            check("файл копии появился в списке", False)
        if m:
            r = c.get(f"/backups/download/{m.group(1)}")
            check("скачивание копии через панель (поток из сервиса)", r.status_code == 200
                  and r.data[:5] == b"PGDMP")
            for suffix in ("", ".sha256"):
                (backup_api.cfg.BACKUP_DIR / (m.group(1) + suffix)).unlink(missing_ok=True)
        check("скачивание чужого пути запрещено", c.get("/backups/download/..%2Fapp.py").status_code == 404)
        cfg.BACKUP_SERVICE_URL = "http://127.0.0.1:9"
        r = c.get("/backups")
        check("сервис недоступен — панель работает и сообщает об этом",
              r.status_code == 200 and "недоступен" in r.get_data(as_text=True))

    # ---- обмен данными: экспорт и импорт CSV и SQL
    import io
    r = c.get("/data")
    html = r.get_data(as_text=True)
    check("страница «Обмен данными»", r.status_code == 200 and "loyalty_promos" in html and "только выгрузка" in html)
    r = c.get("/data/export/loyalty_rules.csv")
    lines = r.get_data(as_text=True).splitlines()
    check("экспорт CSV (UTF-8 с BOM, «;», имена столбцов)", r.status_code == 200 and r.mimetype == "text/csv"
          and lines[0] == "\ufeffcode;title;points;active" and len(lines) > 1)
    r = c.get("/data/export/loyalty_rules.sql")
    sql_dump = r.get_data()
    check("экспорт SQL (INSERT … VALUES в транзакции)", r.status_code == 200
          and b"INSERT INTO public.loyalty_rules (code, title, points, active) VALUES" in sql_dump
          and b"BEGIN;" in sql_dump and sql_dump.rstrip().endswith(b"COMMIT;"))
    check("экспорт таблицы вне белого списка — 404", c.get("/data/export/users.csv").status_code == 404)

    def upload(content, name, **form):
        data = {"csrf_token": t, "mode": "insert", **form, "file": (io.BytesIO(content), name)}
        r = c.post("/data/import", data=data, content_type="multipart/form-data", follow_redirects=True)
        return " | ".join(flashes(r.get_data(as_text=True)))

    msg = upload(sql_dump, "loyalty_rules.sql", mode="upsert", dry_run="1")
    check("импорт SQL своей выгрузки: проверка без сохранения", "Проверка пройдена" in msg, msg)
    title = f"Тест панели {int(time.time())}"
    csv_ok = f"id;title;multiplier;starts_on;ends_on;active\r\n;{title};1.5;2027-05-01;2027-05-31;true\r\n"
    msg = upload(("\ufeff" + csv_ok).encode("utf-8"), "promos.csv", table="loyalty_promos")
    check("импорт CSV: строка добавлена", "добавлено 1" in msg, msg)
    check("импортированная строка видна в выгрузке",
          title in c.get("/data/export/loyalty_promos.csv").get_data(as_text=True))
    bad = f"title;multiplier;starts_on;ends_on;active\r\n{title} A;2;2027-06-01;2027-06-30;true\r\n" \
          f"{title} B;50;2027-07-01;2027-07-31;true\r\n"
    msg = upload(bad.encode("cp1251"), "promos.csv", table="loyalty_promos")
    check("импорт CSV с ошибкой в строке — откат всего файла", "изменения отменены" in msg
          and f"{title} A" not in c.get("/data/export/loyalty_promos.csv").get_data(as_text=True), msg)
    msg = upload(b"DROP TABLE users;", "evil.sql")
    check("SQL-файл с DROP отклонён без выполнения", "не загружен" in msg and "не допускается" in msg, msg)
    msg = upload(b"INSERT INTO loyalty_rules (code, title, points, active) VALUES ('x', fn_x(), 1, true);", "f.sql")
    check("вызов функции в SQL-файле отклонён", "не загружен" in msg, msg)
    msg = upload(b"enrollment_id;amount\r\n1;1\r\n", "pay.csv", table="payments")
    check("импорт в таблицу «только выгрузка» запрещён", "не загружен" in msg and "только выгружать" in msg, msg)
    msg = upload(b"\x00\x01PGDMP", "dump.sql")
    check("двоичный файл отклонён", "не текстовый" in msg, msg)
    r = c.get("/audit?action=DATA_")
    html = r.get_data(as_text=True)
    check("экспорт и импорт в журнале аудита", "DATA_IMPORT" in html and "DATA_EXPORT" in html)

    # ---- выход
    r = c.post("/logout", data={"csrf_token": t})
    check("выход из панели", r.status_code == 302 and c.get("/").status_code == 302)

    print(f"\nИтого: {sum(results)} из {len(results)} проверок пройдено")
    return 0 if all(results) else 1


if __name__ == "__main__":
    sys.exit(main())
