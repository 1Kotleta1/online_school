"""
Автотесты ядра REST API (Flask test client + реальная БД + микросервис резервного копирования).

Проверяет: публичные методы, вход/ошибки входа, токены (подпись, отзыв, смена роли),
разграничение доступа по ролям (RBAC) и по строкам (RLS), бизнес-операции каждой
роли, статистику и CSV-отчёты (неделя 8), мгновенную блокировку токена после отключения учётной записи, обращение
ядра к микросервису резервного копирования, формат ошибок JSON, OpenAPI.

ВНИМАНИЕ: тест изменяет данные — запускать на учебной БД (install_db.ps1).

Запуск (переменные CORE_API_* как в run_core_api.bat; для проверки копий — BACKUP_SVC_*):
    python tests\\test_core_api.py
"""
import os
import sys
import threading
from datetime import datetime, timedelta, timezone

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
os.environ.setdefault("CORE_API_SECRET_KEY", "test-secret")

import core_api  # noqa: E402

PASSWORDS = {"admin@school.ru": "Admin#2026", "method@school.ru": "Method#2026",
             "teacher1@school.ru": "Teacher1#2026", "teacher2@school.ru": "Teacher2#2026",
             "student1@school.ru": "Student1#2026", "student2@school.ru": "Student2#2026",
             "parent1@school.ru": "Parent1#2026"}
results = []
c = core_api.app.test_client()


def check(name, cond, extra=""):
    results.append(bool(cond))
    print(("  OK   " if cond else "  FAIL ") + name + (f"  ->  {extra}" if extra and not cond else ""))


def login(email, role=None):
    payload = {"email": email, "password": PASSWORDS[email]}
    if role:
        payload["role"] = role
    r = c.post("/api/v1/auth/login", json=payload)
    return r.get_json().get("token") if r.status_code == 200 else None


def h(token):
    return {"Authorization": f"Bearer {token}"}


def start_backup_service():
    svc_dir = os.path.join(os.path.dirname(HERE), "Сервис резервного копирования")
    sys.path.insert(0, svc_dir)
    os.environ.setdefault("BACKUP_SVC_TOKEN", "core-test-token")
    import backup_api
    from waitress import create_server
    server = create_server(backup_api.app, host="127.0.0.1", port=0, threads=2)
    threading.Thread(target=server.run, daemon=True).start()
    core_api.cfg.BACKUP_SERVICE_URL = f"http://127.0.0.1:{server.effective_port}"
    core_api.cfg.BACKUP_SERVICE_TOKEN = backup_api.cfg.TOKEN
    return backup_api


def main():
    # ---------------- публичные методы
    r = c.get("/api/v1/health")
    check("GET /health — ядро и СУБД доступны", r.status_code == 200 and r.get_json()["database"] == "ok",
          r.get_json())
    r = c.get("/api/v1/catalog")
    check("каталог курсов доступен гостю", r.status_code == 200 and r.get_json()["count"] >= 1)
    course_id = r.get_json()["items"][0]["course_id"]
    check("поиск по каталогу", c.get("/api/v1/catalog?q=Python").get_json()["count"] >= 1)
    check("карточка курса", c.get(f"/api/v1/catalog/{course_id}").status_code == 200)
    check("несуществующий курс — 404 JSON", c.get("/api/v1/catalog/999999").status_code == 404)
    r = c.get("/api/v1/certificates/CERT-ENG-A2-000123/verify")
    check("проверка подлинного сертификата", r.status_code == 200 and r.get_json()["is_valid"] is True,
          r.get_json())
    r = c.get("/api/v1/certificates/FAKE-0001/verify")
    check("поддельный сертификат не проходит проверку", r.get_json()["is_valid"] is False)
    check("номер сертификата с недопустимыми символами — 400",
          c.get("/api/v1/certificates/a'b/verify").status_code == 400)

    # ---------------- вход
    r = c.post("/api/v1/auth/login", json={"email": "student1@school.ru", "password": "wrong"})
    check("неверный пароль — 401 invalid_credentials",
          r.status_code == 401 and r.get_json()["error"]["code"] == "invalid_credentials")
    r = c.post("/api/v1/auth/login", json={"email": "nobody@school.ru", "password": "x"})
    check("неизвестный email — тот же ответ 401 (нельзя перебрать email)", r.status_code == 401)
    r = c.post("/api/v1/auth/login", data="not json", content_type="application/json")
    check("некорректное тело — 400", r.status_code == 400)
    r = c.post("/api/v1/auth/login", json={"email": "student1@school.ru", "password": PASSWORDS["student1@school.ru"],
                                           "role": "admin"})
    check("вход с чужой ролью — 403", r.status_code == 403)

    st = login("student1@school.ru")
    check("вход ученика — токен выдан", bool(st))
    check("без токена — 401", c.get("/api/v1/me").status_code == 401)
    check("подделанный токен — 401", c.get("/api/v1/me", headers=h(st[:-3] + "abc")).status_code == 401)
    r = c.get("/api/v1/me", headers=h(st))
    check("профиль: роль и замаскированный телефон",
          r.status_code == 200 and r.get_json()["role"] == "student" and "*" in (r.get_json()["phone_masked"] or "*"),
          r.get_json())

    # ---------------- ученик
    r = c.get("/api/v1/student/schedule", headers=h(st))
    check("ученик: расписание", r.status_code == 200 and r.get_json()["count"] >= 1)
    r = c.get("/api/v1/student/homework", headers=h(st))
    hw = r.get_json()["items"]
    check("ученик: видит только свои домашние задания (RLS)", r.status_code == 200 and len(hw) == 2, hw)
    pending = [x for x in hw if x["status"] == "pending"]
    if pending:
        r = c.post(f"/api/v1/student/lessons/{pending[0]['lesson_id']}/submission", headers=h(st))
        check("ученик: сдал домашнее задание — 201", r.status_code == 201
              and r.get_json()["status"] in ("submitted", "late"), r.get_json())
    else:
        check("ученик: есть невыполненное задание", False, hw)
    r = c.post("/api/v1/student/lessons/4/submission", headers=h(st))
    check("ученик: нельзя сдать работу по чужому курсу", r.status_code in (403, 404, 422), r.get_json())
    r = c.get("/api/v1/student/enrollments", headers=h(st))
    enr = r.get_json()["items"]
    check("ученик: мои курсы", r.status_code == 200 and len(enr) == 1)
    r = c.get(f"/api/v1/student/enrollments/{enr[0]['id']}/eligibility", headers=h(st))
    check("ученик: право на сертификат", r.status_code == 200 and "is_eligible" in r.get_json())
    r = c.get("/api/v1/student/enrollments/3/eligibility", headers=h(st))
    check("ученик: чужое зачисление — 404", r.status_code == 404)
    check("ученик: баллы лояльности", c.get("/api/v1/student/loyalty", headers=h(st)).status_code == 200)
    check("ученик: сертификаты", c.get("/api/v1/student/certificates", headers=h(st)).status_code == 200)
    check("ученик: оплаты", c.get("/api/v1/student/payments", headers=h(st)).get_json()["count"] == 1)
    r = c.get("/api/v1/teacher/lessons", headers=h(st))
    check("ученик не может вызвать метод преподавателя — 403", r.status_code == 403
          and r.get_json()["error"]["code"] == "forbidden")
    check("ученик не может вызвать метод администратора — 403",
          c.get("/api/v1/admin/users", headers=h(st)).status_code == 403)

    # ---------------- родитель
    pt = login("parent1@school.ru")
    r = c.get("/api/v1/parent/children", headers=h(pt))
    kids = r.get_json()["items"]
    check("родитель: видит только своего ребёнка", r.status_code == 200 and [k["student_id"] for k in kids] == [5],
          kids)
    check("родитель: баллы ребёнка", c.get("/api/v1/parent/children/5/loyalty", headers=h(pt)).status_code == 200)
    check("родитель: чужой ребёнок — 404", c.get("/api/v1/parent/children/6/loyalty", headers=h(pt)).status_code == 404)
    r = c.get("/api/v1/parent/homework", headers=h(pt))
    check("родитель: домашние задания только своего ребёнка",
          r.status_code == 200 and all(x["student_id"] == 5 for x in r.get_json()["items"]))
    r = c.post("/api/v1/parent/enrollments", headers=h(pt),
               json={"student_id": 6, "course_id": course_id, "group_name": "PY-2026-B"})
    check("родитель: нельзя записать чужого ребёнка", r.status_code in (403, 422), r.get_json())
    taken = {e["course_id"] for e in enr}
    other = [x for x in c.get("/api/v1/catalog").get_json()["items"] if x["course_id"] not in taken]
    if other:
        r = c.post("/api/v1/parent/enrollments", headers=h(pt),
                   json={"student_id": 5, "course_id": other[0]["course_id"], "group_name": "API-1"})
        check("родитель: запись ребёнка на курс с оплатой — 201", r.status_code == 201
              and r.get_json()["enrollment_id"], r.get_json())
        r = c.post("/api/v1/parent/enrollments", headers=h(pt),
                   json={"student_id": 5, "course_id": other[0]["course_id"], "group_name": "API-1"})
        check("родитель: повторная запись отклонена бизнес-правилом — 422", r.status_code == 422, r.get_json())
    else:
        check("родитель: есть курс для записи", False)
    r = c.post("/api/v1/parent/enrollments", headers=h(pt), json={"student_id": 5})
    check("родитель: незаполненные поля — 400 validation_error", r.status_code == 400
          and r.get_json()["error"]["code"] == "validation_error")
    pays = c.get("/api/v1/parent/payments", headers=h(pt)).get_json()["items"]
    check("родитель: свои оплаты", len(pays) >= 1)
    r = c.get(f"/api/v1/parent/payments/{pays[0]['id']}/refund-quote", headers=h(pt))
    check("родитель: расчёт возврата", r.status_code == 200 and "refund_amount" in r.get_json(), r.get_json())
    check("родитель: чужая оплата — 404", c.get("/api/v1/parent/payments/2/refund-quote", headers=h(pt)).status_code == 404)

    # ---------------- преподаватель
    tt = login("teacher1@school.ru")
    r = c.get("/api/v1/teacher/lessons", headers=h(tt))
    lessons = r.get_json()["items"]
    check("преподаватель: свои уроки", r.status_code == 200 and len(lessons) == 3, lessons)
    planned = next(x for x in lessons if x["status"] == "planned")
    r = c.patch(f"/api/v1/teacher/lessons/{planned['id']}", headers=h(tt),
                json={"video_url": "https://video.school.ru/lesson-3"})
    check("преподаватель: изменил ссылку на видео (PATCH)", r.status_code == 200
          and r.get_json()["video_url"].endswith("lesson-3"), r.get_json())
    r = c.patch(f"/api/v1/teacher/lessons/{planned['id']}", headers=h(tt), json={"video_url": "http://x"})
    check("преподаватель: небезопасная ссылка отклонена — 400", r.status_code == 400)
    r = c.patch("/api/v1/teacher/lessons/4", headers=h(tt), json={"status": "cancelled"})
    check("преподаватель: чужой урок изменить нельзя (RLS) — 404", r.status_code == 404, r.get_json())
    deadline = (datetime.now(timezone.utc) + timedelta(days=7)).isoformat()
    r = c.post(f"/api/v1/teacher/lessons/{planned['id']}/homework", headers=h(tt), json={"deadline_at": deadline})
    check("преподаватель: выдал домашнее задание — 201", r.status_code == 201
          and r.get_json()["assigned_count"] >= 1, r.get_json())
    r = c.get("/api/v1/teacher/homework", headers=h(tt))
    sub = [x for x in r.get_json()["items"] if x["submitted_at"] and x["score"] is None]
    check("преподаватель: работы на проверку", r.status_code == 200 and len(sub) >= 1, sub)
    if sub:
        r = c.put(f"/api/v1/teacher/homework/{sub[0]['id']}/grade", headers=h(tt),
                  json={"score": 91, "feedback": "Отлично"})
        check("преподаватель: оценил работу", r.status_code == 200 and r.get_json()["status"] == "graded",
              r.get_json())
        r = c.put(f"/api/v1/teacher/homework/{sub[0]['id']}/grade", headers=h(tt), json={"score": 150})
        check("преподаватель: оценка вне 0–100 отклонена", r.status_code in (400, 422), r.get_json())
    t2 = login("teacher2@school.ru")
    r = c.put("/api/v1/teacher/homework/1/grade", headers=h(t2), json={"score": 10})
    check("преподаватель 2 не может оценить работу чужого урока", r.status_code in (403, 404, 422), r.get_json())
    check("преподаватель: нагрузка", c.get("/api/v1/teacher/workload", headers=h(tt)).status_code == 200)

    # ---------------- методист
    mt = login("method@school.ru")
    plans = c.get("/api/v1/methodist/study-plans", headers=h(mt)).get_json()["items"]
    check("методист: учебные планы", len(plans) >= 1)
    r = c.post("/api/v1/methodist/courses", headers=h(mt),
               json={"study_plan_id": plans[0]["id"], "title": "API-курс", "price": 1500, "loyalty_points": 20})
    check("методист: создал курс — 201 (черновик)", r.status_code == 201 and r.get_json()["status"] == "draft",
          r.get_json())
    new_course = r.get_json().get("id")
    r = c.patch(f"/api/v1/methodist/courses/{new_course}", headers=h(mt), json={"status": "published", "price": 1700})
    check("методист: опубликовал курс", r.status_code == 200 and r.get_json()["status"] == "published"
          and r.get_json()["price"] == 1700, r.get_json())
    r = c.patch(f"/api/v1/methodist/courses/{new_course}", headers=h(mt), json={"price": -5})
    check("методист: отрицательная цена отклонена (CHECK) — 422", r.status_code == 422, r.get_json())
    check("курс появился в публичном каталоге",
          any(x["course_id"] == new_course for x in c.get("/api/v1/catalog").get_json()["items"]))
    prog = c.get("/api/v1/methodist/progress", headers=h(mt)).get_json()["items"]
    check("методист: успеваемость", len(prog) >= 1)
    r = c.get("/api/v1/methodist/enrollments/1/eligibility", headers=h(mt))
    check("методист: проверка права на сертификат", r.status_code == 200)
    elig = r.get_json()
    r = c.post("/api/v1/methodist/certificates", headers=h(mt), json={"enrollment_id": 1})
    if elig.get("is_eligible"):
        check("методист: выдал сертификат", r.status_code == 201 and r.get_json()["certificate_no"], r.get_json())
    else:
        check("методист: без права на сертификат выдача отклонена", r.status_code == 422, r.get_json())
    check("методист: реестр сертификатов",
          c.get("/api/v1/methodist/certificates", headers=h(mt)).get_json()["count"] >= 1)
    check("методист не может создавать пользователей (метод администратора) — 403",
          c.get("/api/v1/admin/users", headers=h(mt)).status_code == 403)

    # ---------------- администратор и микросервис резервного копирования
    at = login("admin@school.ru")
    r = c.get("/api/v1/admin/dashboard", headers=h(at))
    check("администратор: сводка", r.status_code == 200 and isinstance(r.get_json(), dict))
    r = c.get("/api/v1/admin/users?role=student", headers=h(at))
    users = r.get_json()["items"]
    check("администратор: пользователи с ролью, ФИО замаскированы", r.status_code == 200
          and {5, 6} <= {u["id"] for u in users} and all(u["roles"] == ["student"] for u in users)
          and all("*" in (u["phone_masked"] or "*") for u in users), users[:3])
    if os.environ.get("CORE_SKIP_BACKUP") != "1":
        backup_api = start_backup_service()
        r = c.get("/api/v1/admin/services", headers=h(at))
        check("ядро видит микросервис копирования", r.get_json()["backup"]["status"] == "ok", r.get_json())
        r = c.post("/api/v1/admin/backups", headers=h(at))
        name = (r.get_json() or {}).get("name", "")
        check("копия создана через ядро → микросервис (201)", r.status_code == 201 and name.endswith(".dump"),
              r.get_json())
        r = c.get("/api/v1/admin/backups", headers=h(at))
        check("список копий через ядро", any(i["name"] == name for i in r.get_json()["items"]))
        for suffix in ("", ".sha256"):
            (backup_api.cfg.BACKUP_DIR / (name + suffix)).unlink(missing_ok=True)
        saved = core_api.cfg.BACKUP_SERVICE_TOKEN
        core_api.cfg.BACKUP_SERVICE_TOKEN = "wrong"
        r = c.get("/api/v1/admin/backups", headers=h(at))
        check("неверный служебный токен — микросервис отказывает (401)", r.status_code == 401)
        core_api.cfg.BACKUP_SERVICE_TOKEN = saved
        core_api.cfg.BACKUP_SERVICE_URL = "http://127.0.0.1:9"
        r = c.get("/api/v1/admin/backups", headers=h(at))
        check("микросервис недоступен — 502, ядро продолжает работать",
              r.status_code == 502 and c.get("/api/v1/catalog").status_code == 200)

    # ---------------- токены: отзыв, смена роли, блокировка
    r = c.post("/api/v1/auth/switch-role", headers=h(st), json={"role": "admin"})
    check("смена роли на неназначенную — 403", r.status_code == 403)
    r = c.post("/api/v1/auth/logout", headers=h(st))
    check("выход — 204", r.status_code == 204)
    r = c.get("/api/v1/me", headers=h(st))
    check("после выхода токен отозван — 401", r.status_code == 401 and r.get_json()["error"]["code"] == "token_revoked")

    s2 = login("student2@school.ru")
    with core_api.psycopg.connect(**core_api.cfg.dsn("admin"), autocommit=True) as conn:
        conn.execute("CALL sp_admin_set_active(1, 6, false, 'тест API')")
        r = c.get("/api/v1/student/schedule", headers=h(s2))
        check("учётная запись отключена — выданный токен сразу перестаёт работать",
              r.status_code == 401 and r.get_json()["error"]["code"] == "session_revoked", r.get_json())
        r = c.post("/api/v1/auth/login", json={"email": "student2@school.ru", "password": PASSWORDS["student2@school.ru"]})
        check("отключённый пользователь не может войти — 403", r.status_code == 403)
        conn.execute("CALL sp_admin_set_active(1, 6, true, NULL)")

    old = core_api.cfg.TOKEN_TTL
    core_api.cfg.TOKEN_TTL = -1
    r = c.get("/api/v1/me", headers=h(at))
    check("просроченный токен — 401 token_expired", r.get_json()["error"]["code"] == "token_expired")
    core_api.cfg.TOKEN_TTL = old

    # ---------------- статистика и отчёты (неделя 8)
    at, mt, tt = login("admin@school.ru"), login("method@school.ru"), login("teacher1@school.ru")
    st, pt = login("student1@school.ru"), login("parent1@school.ru")
    check("статистика без токена — 401", c.get("/api/v1/stats/dashboard").status_code == 401)
    r = c.get("/api/v1/stats/dashboard", headers=h(at))
    d = r.get_json()
    check("администратор: страница статистики — все разделы, 12 месяцев",
          r.status_code == 200 and {"overview", "revenue", "enrollments", "homework", "scores", "courses",
                                    "teachers", "funnel", "loyalty"} <= set(d) and len(d["revenue"]) == 12, d.keys())
    rev = c.get("/api/v1/stats/revenue", headers=h(at)).get_json()
    ov = {m["metric"]: m for m in d["overview"]}
    check("выручка в сводке = сумме выручки по месяцам",
          abs(ov["revenue"]["value"] - sum(m["revenue"] for m in rev["items"])) < 0.01, ov.get("revenue"))
    check("распределение оценок: 4 уровня, доли ≈ 100 %",
          len(d["scores"]) == 4 and abs(sum(s["pct"] for s in d["scores"]) - 100) < 0.5)
    r = c.get("/api/v1/stats/revenue?from=2026-01-01&to=2026-03-31", headers=h(at))
    check("произвольный период: январь–март — 3 месяца", r.status_code == 200
          and [m["month"] for m in r.get_json()["items"]] == ["2026-01-01", "2026-02-01", "2026-03-01"])
    r = c.get("/api/v1/stats/overview?from=2026-13-01", headers=h(at))
    check("неверная дата периода — 400", r.status_code == 400 and r.get_json()["error"]["code"] == "validation_error")
    check("начало периода позже конца — 400",
          c.get("/api/v1/stats/overview?from=2026-06-01&to=2026-01-01", headers=h(at)).status_code == 400)
    r = c.get("/api/v1/stats/overview?from=2000-01-01&to=2026-01-01", headers=h(at))
    check("период больше 10 лет — 400 (проверка в СУБД)", r.status_code == 400, r.get_json())

    r = c.get("/api/v1/stats/dashboard", headers=h(mt))
    d = r.get_json()
    check("методист: учебная статистика без финансов",
          r.status_code == 200 and "revenue" not in d and "funnel" in d
          and not {m["metric"] for m in d["overview"]} & {"revenue", "refunds", "avg_check"}
          and all(x["revenue"] is None for x in d["courses"]), [m["metric"] for m in d["overview"]])
    check("методист: выручка по месяцам — 403", c.get("/api/v1/stats/revenue", headers=h(mt)).status_code == 403)

    r = c.get("/api/v1/stats/dashboard", headers=h(tt))
    d = r.get_json()
    check("преподаватель: только своя строка в рейтинге, без воронки",
          r.status_code == 200 and [t["teacher_id"] for t in d["teachers"]] in ([3], [])
          and "funnel" not in d and "revenue" not in d, d.get("teachers"))
    check("преподаватель: воронка школы — 403", c.get("/api/v1/stats/funnel", headers=h(tt)).status_code == 403)
    check("преподаватель: прогресс отдельного ученика — 403",
          c.get("/api/v1/stats/students/5/progress", headers=h(tt)).status_code == 403)

    check("ученик: сводка школы — 403", c.get("/api/v1/stats/overview", headers=h(st)).status_code == 403)
    r = c.get("/api/v1/stats/students/5/progress", headers=h(st))
    check("ученик: свой прогресс — курсы и оценки", r.status_code == 200 and len(r.get_json()["courses"]) >= 1
          and "scores" in r.get_json(), r.get_json())
    r = c.get("/api/v1/stats/students/6/progress", headers=h(st))
    check("ученик: чужой прогресс — 403 (проверка в СУБД)", r.status_code == 403, r.get_json())
    check("родитель: прогресс своего ребёнка",
          c.get("/api/v1/stats/students/5/progress", headers=h(pt)).status_code == 200)
    check("родитель: прогресс чужого ребёнка — 403",
          c.get("/api/v1/stats/students/6/progress", headers=h(pt)).status_code == 403)

    names = {role: [x["name"] for x in c.get("/api/v1/reports", headers=h(tok)).get_json()["items"]]
             for role, tok in (("admin", at), ("methodist", mt), ("teacher", tt))}
    check("список отчётов по ролям: 8 / 7 / 6",
          (len(names["admin"]), len(names["methodist"]), len(names["teacher"])) == (8, 7, 6), names)
    r = c.get("/api/v1/reports/revenue_monthly.csv", headers=h(at))
    text = r.get_data(as_text=True)
    lines = text.strip("﻿").strip().split("\r\n")
    check("CSV-отчёт: UTF-8 с BOM, «;», заголовок и 12 строк месяцев",
          r.status_code == 200 and r.mimetype == "text/csv" and text.startswith("﻿")
          and "attachment" in r.headers.get("Content-Disposition", "")
          and lines[1].startswith("Месяц;Оплат;Выручка") and len(lines) == 14, lines[:3])
    with core_api.psycopg.connect(**core_api.cfg.dsn("admin"), autocommit=True) as conn:
        last = conn.execute("SELECT user_id, new_data->>'report' FROM audit_log WHERE action = 'REPORT_EXPORT' "
                            "ORDER BY id DESC LIMIT 1").fetchone()
    check("выгрузка отчёта записана в журнал аудита", last == (1, "revenue_monthly"), last)
    check("преподаватель: финансовый отчёт — 403",
          c.get("/api/v1/reports/revenue_monthly.csv", headers=h(tt)).status_code == 403)
    check("неизвестный отчёт — 404", c.get("/api/v1/reports/nope.csv", headers=h(at)).status_code == 404)

    # ---------------- общее
    check("неизвестный метод API — JSON 404", c.get("/api/v1/nope").is_json)
    check("неподдерживаемый HTTP-метод — 405", c.delete("/api/v1/catalog").status_code == 405)
    spec = c.get("/api/v1/openapi.json").get_json()
    check("OpenAPI 3: описаны все методы", spec["openapi"].startswith("3.")
          and len([1 for p in spec["paths"].values() for _ in p]) == len(core_api.API))
    r = c.get("/")
    check("веб-кабинет отдаётся ядром, заголовок CSP", r.status_code == 200
          and "default-src 'self'" in r.headers.get("Content-Security-Policy", ""))
    r.close()
    r = c.get("/api/docs")
    check("страница документации API", r.status_code == 200)
    r.close()

    print(f"\nИтого: {sum(results)} из {len(results)} проверок пройдено")
    return 0 if all(results) else 1


if __name__ == "__main__":
    sys.exit(main())
