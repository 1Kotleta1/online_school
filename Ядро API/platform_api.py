"""Методы REST API платформы (экраны пяти ролей и внешние сервисы).

Модуль подключается из core_api.py (переменная ``core`` указывает на ядро) и
регистрирует маршруты тем же декоратором ``@api``, поэтому они попадают в OpenAPI.
Вся бизнес-логика — в функциях СУБД ``fn_pl_*`` (SECURITY DEFINER): ядро лишь
проверяет токен и роль, разбирает параметры и передаёт их в СУБД; СУБД сама
проверяет пользователя, возрастное правило и матрицу прав.
"""
import csv
import io
import json
from datetime import date
import re

from flask import Response, g, jsonify, request, send_from_directory

core = globals()["core"]  # ядро подставляет загрузчик core_api._load_platform() до выполнения модуля
api, ApiError, body, field, arg, one, rows = (core.api, core.ApiError, core.body, core.field, core.arg,
                                              core.one, core.rows)
ROLES = core.ROLES
STUDENT, PARENT, TEACHER, METHODIST, ADMIN = ("student",), ("parent",), ("teacher",), ("methodist",), ("admin",)
PAYERS = ("student", "parent")


def call(fn, *params):
    """SELECT fn(%s::type, …) AS d → JSON. params — пары (значение, тип СУБД)."""
    placeholders = ", ".join(f"%s::{kind}" for _, kind in params)
    values = tuple(json.dumps(v, ensure_ascii=False) if kind == "jsonb" and v is not None else v
                   for v, kind in params)
    return one(f"SELECT {fn}({placeholders}) AS d", values)["d"]


def out(fn, *params):
    return jsonify(call(fn, *params))


def flag(data, name, default=None):
    value = data.get(name, default)
    if value is None:
        return default
    if isinstance(value, bool):
        return value
    if str(value).lower() in ("1", "true", "yes", "on"):
        return True
    if str(value).lower() in ("0", "false", "no", "off"):
        return False
    raise ApiError(400, "validation_error", f"Некорректное значение поля «{name}»")


def day(data, name, required=False):
    value = data.get(name) if isinstance(data, dict) else data
    if value in (None, ""):
        if required:
            raise ApiError(400, "validation_error", f"Не заполнено поле «{name}»")
        return None
    try:
        return date.fromisoformat(str(value)[:10])
    except ValueError:
        raise ApiError(400, "validation_error", f"Некорректная дата «{name}»") from None


# ===========================================================================
# Публичные методы: каталог, карточка курса, сервис проверки сертификатов
# ===========================================================================
@api("GET", "/courses", "Витрина курсов: модули, возраст, преподаватели (гость)")
def pl_catalog():
    return jsonify(items=call("fn_pl_catalog"))


@api("GET", "/courses/<int:course_id>", "Карточка курса: модули, уроки, похожие направления (гость)")
def pl_course_card(course_id):
    # Гость видит только опубликованные курсы. Методист открывает отсюда и архивные (кнопка «Просмотр»
    # в «Архиве курсов»), а раньше получал 404: метод публичный и токен не читал, поэтому СУБД видела гостя.
    # Если пришёл живой токен — подключаюсь под его ролью (как декоратор @api), плохой или просроченный
    # токен просто игнорирую и показываю карточку как гостю.
    if request.headers.get("Authorization", "").startswith("Bearer "):
        try:
            tok = core.read_token()
        except ApiError:
            tok = None
        if tok:
            # роль ставлю до первого запроса: подключение к СУБД создаётся один раз на запрос
            g.uid, g.role, g.jti = tok["uid"], tok["role"], tok["jti"]
            if not one("SELECT fn_api_session_valid(%s, %s) AS ok", (g.uid, g.role))["ok"]:
                core.revoke(g.jti)
                raise ApiError(401, "session_revoked", "Учётная запись заблокирована, отключена или роль отозвана")
    return out("fn_pl_course_card", (course_id, "int"))


@api("GET", "/public/certificates/<path:number>", "Сервис проверки сертификатов: публичная проверка по номеру")
def pl_verify(number):
    if len(number) > 40 or not re.fullmatch(r"[A-Za-z0-9-]+", number):
        raise ApiError(400, "validation_error", "Некорректный номер сертификата")
    return out("fn_pl_verify_certificate", (number, "text"))


# ===========================================================================
# Общие методы для всех ролей: главная, профиль, связи, почта, чат, видео
# ===========================================================================
@api("GET", "/home", "Персональная главная: моя дисциплина, занятия, похожие направления", roles=ROLES, tag="auth")
def pl_home():
    return out("fn_pl_home")


@api("GET", "/profile", "Профиль: возраст, связи «родитель — ребёнок», настройки", roles=ROLES, tag="auth")
def pl_profile():
    return out("fn_pl_profile")


@api("PUT", "/profile", "Настройки: темы, уведомления, дата рождения (один раз)", roles=ROLES, tag="auth",
     body={"birth_date": "string?", "preferences": "object?"})
def pl_profile_update():
    data = body()
    prefs = data.get("preferences")
    if prefs is not None and not isinstance(prefs, dict):
        raise ApiError(400, "validation_error", "Поле «preferences» должно быть объектом")
    return out("fn_pl_update_profile", (day(data, "birth_date"), "date"), (prefs, "jsonb"))


@api("POST", "/profile/links", "Запрос связи «родитель — ученик» по email", roles=("student", "parent"), tag="auth",
     status=201, body={"email": "string"})
def pl_link_request():
    return out("fn_pl_link_request", (field(body(), "email", str, maxlen=255), "text")), 201


@api("POST", "/profile/links/<int:link_id>", "Подтвердить или отклонить связь", roles=("student", "parent"),
     tag="auth", body={"accept": "boolean"})
def pl_link_confirm(link_id):
    return out("fn_pl_link_confirm", (link_id, "int"), (flag(body(), "accept", True), "boolean"))


@api("GET", "/student/parent-invite", "Код и ссылка для родителя (действующий или новый), заявки, ждущие родителя",
     roles=STUDENT)
def pl_parent_invite():
    return out("fn_pl_parent_invite", (False, "boolean"))


@api("POST", "/student/parent-invite", "Выдать новый код для родителя (прежний отменяется)", roles=STUDENT)
def pl_parent_invite_renew():
    return out("fn_pl_parent_invite", (True, "boolean"))


@api("POST", "/parent/children/link", "Привязать ребёнка по коду приглашения (связь подтверждается сразу)",
     roles=PARENT, body={"code": "string"})
def pl_link_by_code():
    res = call("fn_pl_link_by_code", (field(body(), "code", str, maxlen=20), "text"))
    if isinstance(res, dict) and res.get("error"):
        raise ApiError(404, "invite_not_found", res["error"])
    return jsonify(res)


@api("GET", "/mail", "Почтовый сервис: письма-уведомления пользователя", roles=ROLES, tag="auth")
def pl_mail():
    return jsonify(items=call("fn_pl_mailbox", (False, "boolean")))


@api("POST", "/mail/read", "Отметить письма прочитанными", roles=ROLES, tag="auth")
def pl_mail_read():
    return jsonify(items=call("fn_pl_mailbox", (True, "boolean")))


@api("GET", "/chat", "Чат: разрешённые собеседники и непрочитанные", roles=ROLES, tag="auth")
def pl_chat_contacts():
    return jsonify(items=call("fn_pl_chat_contacts"))


@api("GET", "/chat/<int:user_id>", "Переписка с собеседником", roles=ROLES, tag="auth")
def pl_chat_thread(user_id):
    return out("fn_pl_chat_thread", (user_id, "int"))


@api("POST", "/chat/<int:user_id>", "Отправить сообщение (kind: chat | review_request)", roles=ROLES, tag="auth",
     status=201, body={"body": "string", "kind": "string?", "lesson_id": "integer?"})
def pl_chat_send(user_id):
    data = body()
    kind = field(data, "kind", str, required=False, default="chat")
    return out("fn_pl_chat_send", (user_id, "int"), (field(data, "body", str, maxlen=4000), "text"),
               (kind, "text"), (field(data, "lesson_id", int, required=False), "int")), 201


@api("GET", "/video/<int:lesson_id>", "Видеохостинг: данные урока для плеера", roles=ROLES, tag="auth")
def pl_video(lesson_id):
    return out("fn_pl_video", (lesson_id, "int"))


@api("GET", "/requests", "Заявки на запись (свои или детей)", roles=PAYERS, tag="auth")
def pl_requests():
    return jsonify(items=call("fn_pl_requests"))


@api("GET", "/invoices", "Счета и история оплат с чеками", roles=PAYERS, tag="auth")
def pl_invoices():
    return jsonify(items=call("fn_pl_invoices"))


@api("GET", "/invoices/<int:invoice_id>", "Счёт (для платёжного шлюза)", roles=PAYERS, tag="auth")
def pl_invoice(invoice_id):
    return out("fn_pl_invoice", (invoice_id, "int"))


@api("POST", "/invoices/<int:invoice_id>/pay", "Платёжный шлюз: подтверждение оплаты счёта → зачисление",
     roles=PAYERS, tag="auth", body={"gateway_tx": "string?"})
def pl_invoice_pay(invoice_id):
    tx = field(body(), "gateway_tx", str, required=False, maxlen=64)
    return out("fn_pl_pay_invoice", (invoice_id, "int"), (tx, "text"))


@api("POST", "/invoices/<int:invoice_id>/cancel", "Отменить неоплаченный счёт", roles=PAYERS, tag="auth")
def pl_invoice_cancel(invoice_id):
    return out("fn_pl_cancel_invoice", (invoice_id, "int"))


# ===========================================================================
# Ученик
# ===========================================================================
@api("GET", "/student/dashboard", "Дашборд ученика: ближайший урок, прогресс, баллы, свежие оценки", roles=STUDENT)
def pl_student_dashboard():
    return out("fn_pl_student_dashboard")


@api("GET", "/student/timetable", "Расписание ученика с отметками просмотра и статусом ДЗ", roles=STUDENT)
def pl_student_timetable():
    return jsonify(items=call("fn_pl_student_schedule"))


@api("GET", "/student/courses/<int:course_id>", "Курс: модули, видеоуроки, задания, КОР", roles=STUDENT)
def pl_student_course(course_id):
    return out("fn_pl_course_learning", (course_id, "int"), (None, "int"))


@api("POST", "/student/lessons/<int:lesson_id>/progress", "Видеохостинг: прогресс просмотра (≥ 90 % — просмотрено)",
     roles=STUDENT, body={"progress": "integer"})
def pl_lesson_progress(lesson_id):
    return out("fn_pl_lesson_progress", (lesson_id, "int"), (field(body(), "progress", int), "int"))


@api("POST", "/student/lessons/<int:lesson_id>/answer", "Сдать ДЗ: текст и/или файл (повторно — после возврата)",
     roles=STUDENT, status=201, body={"text": "string?", "attachment": "string?"})
def pl_hw_submit(lesson_id):
    data = body()
    text = field(data, "text", str, required=False, maxlen=10000)
    attachment = field(data, "attachment", str, required=False, maxlen=255)
    return out("fn_pl_hw_submit", (lesson_id, "int"), (text, "text"), (attachment, "text")), 201


@api("GET", "/student/works", "Мои ДЗ: статусы, комментарии, разборы", roles=STUDENT)
def pl_student_works():
    return jsonify(items=call("fn_pl_student_homework", (None, "int")))


@api("GET", "/student/grades", "Журнал оценок по модулям, средний балл, допуск к КОР", roles=STUDENT)
def pl_student_grades():
    return out("fn_pl_grades", (None, "int"))


@api("GET", "/student/rewards", "Лояльность: баллы, уровень, бейджи, акции", roles=STUDENT)
def pl_student_rewards():
    return out("fn_pl_loyalty", (None, "int"))


@api("GET", "/student/diplomas", "Мои сертификаты со ссылкой проверки", roles=STUDENT)
def pl_student_diplomas():
    return jsonify(items=call("fn_pl_certificates", (None, "int")))


@api("POST", "/student/requests", "Заявка на курс: до 18 — родителю, 18+ — счёт на оплату", roles=STUDENT,
     status=201, body={"course_id": "integer", "parent_id": "integer?", "comment": "string?"})
def pl_student_request():
    data = body()
    return out("fn_pl_request_course", (field(data, "course_id", int), "int"),
               (field(data, "parent_id", int, required=False), "int"),
               (field(data, "comment", str, required=False), "text")), 201


@api("POST", "/student/kor/<int:enrollment_id>/start", "Начать итоговый контроль (КОР)", roles=STUDENT)
def pl_kor_start(enrollment_id):
    return out("fn_pl_kor_start", (enrollment_id, "int"))


@api("POST", "/student/kor/<int:enrollment_id>/submit", "Сдать итоговый контроль: ответы {номер: вариант}",
     roles=STUDENT, body={"answers": "object"})
def pl_kor_submit(enrollment_id):
    answers = body().get("answers")
    if not isinstance(answers, dict):
        raise ApiError(400, "validation_error", "Поле «answers» должно быть объектом")
    answers = {str(k): str(v) for k, v in answers.items()}
    return out("fn_pl_kor_submit", (enrollment_id, "int"), (answers, "jsonb"))


@api("PUT", "/student/parents/<int:parent_id>/access", "18+: разрешить или запретить родителю просмотр прогресса",
     roles=STUDENT, body={"allow": "boolean"})
def pl_parent_access(parent_id):
    return out("fn_pl_set_progress_access", (parent_id, "int"), (flag(body(), "allow", True), "boolean"))


# ===========================================================================
# Родитель
# ===========================================================================
@api("GET", "/parent/dashboard", "Дашборд родителя: дети, прогресс, счета, входящие заявки", roles=PARENT)
def pl_parent_dashboard():
    return out("fn_pl_parent_dashboard")


@api("GET", "/parent/children/<int:student_id>/plan", "Учебный план ребёнка: модули, цели, преподаватели",
     roles=PARENT)
def pl_child_plan(student_id):
    return out("fn_pl_child_plan", (student_id, "int"))


@api("GET", "/parent/children/<int:student_id>/grades", "Оценки ребёнка по модулям", roles=PARENT)
def pl_child_grades(student_id):
    return out("fn_pl_grades", (student_id, "int"))


@api("GET", "/parent/children/<int:student_id>/works", "Домашние задания ребёнка", roles=PARENT)
def pl_child_works(student_id):
    return jsonify(items=call("fn_pl_student_homework", (student_id, "int")))


@api("GET", "/parent/children/<int:student_id>/rewards", "Баллы и бейджи ребёнка", roles=PARENT)
def pl_child_rewards(student_id):
    return out("fn_pl_loyalty", (student_id, "int"))


@api("GET", "/parent/children/<int:student_id>/certificates", "Сертификаты ребёнка", roles=PARENT)
def pl_child_certificates(student_id):
    return jsonify(items=call("fn_pl_certificates", (student_id, "int")))


@api("POST", "/parent/children/<int:student_id>/report", "Отчёт за период — отправляется письмом",
     roles=PARENT, body={"from": "string", "to": "string"})
def pl_child_report(student_id):
    data = body()
    return out("fn_pl_period_report", (student_id, "int"), (day(data, "from", True), "date"),
               (day(data, "to", True), "date"))


@api("POST", "/parent/requests", "Записать ребёнка младше 18 лет: заявка и счёт", roles=PARENT, status=201,
     body={"student_id": "integer", "course_id": "integer", "group_name": "string?"})
def pl_parent_request():
    data = body()
    return out("fn_pl_parent_request", (field(data, "student_id", int), "int"), (field(data, "course_id", int), "int"),
               (field(data, "group_name", str, required=False, maxlen=100), "text")), 201


@api("POST", "/parent/requests/<int:request_id>/decision", "Подтвердить (→ счёт) или отклонить заявку ребёнка",
     roles=PARENT, body={"approve": "boolean", "comment": "string?"})
def pl_parent_decide(request_id):
    data = body()
    return out("fn_pl_request_decide", (request_id, "int"), (flag(data, "approve", True), "boolean"),
               (field(data, "comment", str, required=False), "text"))


# ===========================================================================
# Преподаватель
# ===========================================================================
@api("GET", "/teacher/dashboard", "Дашборд преподавателя: очередь ДЗ, уроки, сообщения, нагрузка", roles=TEACHER)
def pl_teacher_dashboard():
    return out("fn_pl_teacher_dashboard")


@api("GET", "/teacher/queue", "Очередь проверки с фильтрами и критериями КОР", roles=TEACHER,
     query={"course": "id курса", "module": "id модуля", "status": "waiting|all|submitted|late|reviewing|returned|graded"})
def pl_teacher_queue():
    return out("fn_pl_teacher_queue", (arg("course", int), "int"), (arg("module", int), "int"), (arg("status"), "text"))


@api("POST", "/teacher/works/<int:submission_id>/take", "Взять работу на проверку", roles=TEACHER)
def pl_hw_take(submission_id):
    return out("fn_pl_hw_take", (submission_id, "int"))


@api("POST", "/teacher/works/<int:submission_id>/return", "Вернуть работу на доработку с комментарием",
     roles=TEACHER, body={"comment": "string"})
def pl_hw_return(submission_id):
    return out("fn_pl_hw_return", (submission_id, "int"), (field(body(), "comment", str, maxlen=2000), "text"))


@api("POST", "/teacher/works/<int:submission_id>/grade", "Оценить работу (0–100) с комментарием",
     roles=TEACHER, body={"score": "number", "comment": "string?"})
def pl_hw_grade(submission_id):
    data = body()
    return out("fn_pl_hw_grade", (submission_id, "int"), (field(data, "score", float), "numeric"),
               (field(data, "comment", str, required=False, maxlen=2000), "text"))


@api("POST", "/teacher/lessons/<int:lesson_id>/review", "Опубликовать «Разбор задания» по уроку",
     roles=TEACHER, body={"text": "string"})
def pl_publish_review(lesson_id):
    return out("fn_pl_publish_review", (lesson_id, "int"), (field(body(), "text", str, maxlen=8000), "text"))


@api("GET", "/teacher/reports", "Отчёты: проверено, время проверки, распределение оценок по группам",
     roles=TEACHER)
def pl_teacher_reports():
    return out("fn_pl_teacher_reports")


@api("GET", "/teacher/groups", "Группы, ученики и материалы курсов", roles=TEACHER)
def pl_teacher_groups():
    return jsonify(items=call("fn_pl_teacher_groups"))


# ===========================================================================
# Методист
# ===========================================================================
@api("GET", "/methodist/dashboard", "Дашборд методиста: курсы, архив, сертификаты к выдаче, нагрузка",
     roles=METHODIST)
def pl_methodist_dashboard():
    return out("fn_pl_methodist_dashboard")


@api("GET", "/methodist/constructor", "Конструктор: планы → курсы → модули → уроки", roles=METHODIST)
def pl_constructor():
    return out("fn_pl_constructor")


@api("POST", "/methodist/plans", "Создать или изменить учебный план", roles=METHODIST,
     body={"id": "integer?", "title": "string", "discipline": "string", "min_score": "number?"})
def pl_plan_save():
    data = body()
    return out("fn_pl_plan_save", (field(data, "id", int, required=False), "int"), (field(data, "title", str), "text"),
               (field(data, "discipline", str, maxlen=100), "text"),
               (field(data, "min_score", float, required=False), "numeric"))


AGE_GROUPS = ("7-10", "11-14", "15-17", "18+")
COURSE_STATUSES = ("draft", "published", "archived")


@api("POST", "/methodist/course-cards", "Создать или изменить курс: цена, возрастная группа, статус",
     roles=METHODIST, body={"id": "integer?", "study_plan_id": "integer?", "title": "string?", "price": "number?",
                            "loyalty_points": "integer?", "age_group": "string?", "description": "string?",
                            "max_students": "integer?", "status": "string?"})
def pl_course_save():
    data = body()
    cid = field(data, "id", int, required=False)
    age = field(data, "age_group", str, required=False)
    status = field(data, "status", str, required=False)
    if age is not None and age not in AGE_GROUPS:
        raise ApiError(400, "validation_error", "Возрастная группа: 7-10, 11-14, 15-17 или 18+")
    if status is not None and status not in COURSE_STATUSES:
        raise ApiError(400, "validation_error", "Статус: draft, published или archived")
    return out("fn_pl_course_save", (cid, "int"), (field(data, "study_plan_id", int, required=cid is None), "int"),
               (field(data, "title", str, required=cid is None, maxlen=200), "text"),
               (field(data, "price", float, required=False), "numeric"),
               (field(data, "loyalty_points", int, required=False), "int"), (age, "text"),
               (field(data, "description", str, required=False, maxlen=2000), "text"),
               (field(data, "max_students", int, required=False), "int"), (status, "text"))


@api("POST", "/methodist/modules", "Создать или изменить модуль, назначить преподавателя", roles=METHODIST,
     body={"id": "integer?", "course_id": "integer?", "position": "integer?", "title": "string?",
           "goals": "string?", "teacher_id": "integer?"})
def pl_module_save():
    data = body()
    mid = field(data, "id", int, required=False)
    return out("fn_pl_module_save", (mid, "int"), (field(data, "course_id", int, required=mid is None), "int"),
               (field(data, "position", int, required=False), "int"),
               (field(data, "title", str, required=mid is None, maxlen=200), "text"),
               (field(data, "goals", str, required=False, maxlen=2000), "text"),
               (field(data, "teacher_id", int, required=False), "int"))


@api("DELETE", "/methodist/modules/<int:module_id>", "Удалить пустой модуль", roles=METHODIST)
def pl_module_delete(module_id):
    return out("fn_pl_module_delete", (module_id, "int"))


@api("POST", "/methodist/lessons", "Создать или изменить урок модуля (видео, ДЗ, дата)", roles=METHODIST,
     body={"id": "integer?", "module_id": "integer", "title": "string?", "scheduled_at": "date-time?",
           "teacher_id": "integer?", "video_url": "string?", "homework_task": "string?", "duration_min": "integer?"})
def pl_lesson_save():
    data = body()
    lid = field(data, "id", int, required=False)
    return out("fn_pl_lesson_save", (lid, "int"), (field(data, "module_id", int), "int"),
               (field(data, "title", str, required=lid is None, maxlen=200), "text"),
               (field(data, "scheduled_at", core.datetime, required=lid is None), "timestamptz"),
               (field(data, "teacher_id", int, required=False), "int"),
               (field(data, "video_url", str, required=False, maxlen=500), "text"),
               (field(data, "homework_task", str, required=False, maxlen=4000), "text"),
               (field(data, "duration_min", int, required=False), "int"))


@api("DELETE", "/methodist/lessons/<int:lesson_id>", "Удалить урок без работ учеников", roles=METHODIST)
def pl_lesson_delete(lesson_id):
    return out("fn_pl_lesson_delete", (lesson_id, "int"))


@api("GET", "/methodist/kor/<int:course_id>", "КОР курса: критерии, вопросы, допуск учеников", roles=METHODIST)
def pl_kor_overview(course_id):
    return out("fn_pl_kor_overview", (course_id, "int"))


@api("PUT", "/methodist/kor/<int:course_id>", "Настроить КОР: критерии, вопросы, пороги", roles=METHODIST,
     body={"title": "string?", "criteria": "array", "questions": "array", "min_avg": "number?",
           "pass_score": "number?", "max_attempts": "integer?"})
def pl_kor_save(course_id):
    data = body()
    criteria, questions = data.get("criteria") or [], data.get("questions")
    if not isinstance(criteria, list) or not isinstance(questions, list):
        raise ApiError(400, "validation_error", "Критерии и вопросы передаются массивами")
    return out("fn_pl_kor_save", (course_id, "int"), (field(data, "title", str, required=False, maxlen=200), "text"),
               (criteria, "jsonb"), (questions, "jsonb"), (field(data, "min_avg", float, required=False), "numeric"),
               (field(data, "pass_score", float, required=False), "numeric"),
               (field(data, "max_attempts", int, required=False), "int"))


@api("POST", "/methodist/kor/<int:course_id>/open", "Открыть КОР ученику или всем допущенным группы",
     roles=METHODIST, body={"enrollment_id": "integer?", "group_name": "string?"})
def pl_kor_open(course_id):
    data = body()
    return out("fn_pl_kor_open", (course_id, "int"), (field(data, "enrollment_id", int, required=False), "int"),
               (field(data, "group_name", str, required=False, maxlen=100), "text"))


@api("GET", "/methodist/certification", "Сертификация: допущенные, сдавшие КОР, выданные", roles=METHODIST)
def pl_certification():
    return out("fn_pl_certification")


@api("POST", "/methodist/certification/<int:enrollment_id>", "Зафиксировать сертификат и отправить в сервис проверки",
     roles=METHODIST, status=201)
def pl_fix_certificate(enrollment_id):
    return out("fn_pl_fix_certificate", (enrollment_id, "int")), 201


@api("GET", "/methodist/loyalty", "Правила лояльности, акции, уровни учеников", roles=METHODIST)
def pl_loyalty_admin():
    return out("fn_pl_loyalty_admin")


@api("PUT", "/methodist/loyalty/rules/<code>", "Изменить правило начисления баллов", roles=METHODIST,
     body={"points": "integer?", "active": "boolean?"})
def pl_loyalty_rule(code):
    data = body()
    return out("fn_pl_loyalty_rule_save", (code[:40], "text"), (field(data, "points", int, required=False), "int"),
               (flag(data, "active"), "boolean"))


@api("POST", "/methodist/loyalty/promos", "Создать или изменить акцию (множитель баллов)", roles=METHODIST,
     body={"id": "integer?", "title": "string?", "multiplier": "number?", "starts_on": "string?",
           "ends_on": "string?", "active": "boolean?"})
def pl_promo_save():
    data = body()
    pid = field(data, "id", int, required=False)
    return out("fn_pl_promo_save", (pid, "int"), (field(data, "title", str, required=pid is None, maxlen=200), "text"),
               (field(data, "multiplier", float, required=False), "numeric"),
               (day(data, "starts_on", pid is None), "date"), (day(data, "ends_on", pid is None), "date"),
               (flag(data, "active"), "boolean"))


@api("GET", "/methodist/load", "Тепловая карта загрузки преподавателей по неделям", roles=METHODIST)
def pl_teacher_load():
    return out("fn_pl_teacher_load")


@api("POST", "/methodist/load/lessons/<int:lesson_id>", "Перераспределить урок другому преподавателю",
     roles=METHODIST, body={"teacher_id": "integer"})
def pl_reassign(lesson_id):
    return out("fn_pl_reassign_lesson", (lesson_id, "int"), (field(body(), "teacher_id", int), "int"))


# ===========================================================================
# Администратор БД
# ===========================================================================
@api("GET", "/admin/overview", "Состояние PostgreSQL: размер, кэш, копия, медленные запросы, аудит", roles=ADMIN)
def pl_admin_overview():
    data = call("fn_pl_admin_overview")
    data["health"] = rows("SELECT * FROM fn_db_health()")
    try:
        data["slow"] = rows("SELECT * FROM fn_slow_queries(0, 5)")
    except core.psycopg.Error:
        data["slow"] = []
    data["security"] = rows("SELECT * FROM fn_security_events(24)")
    return jsonify(data)


@api("GET", "/admin/monitoring", "Мониторинг: медленные запросы, таблицы, сеансы", roles=ADMIN)
def pl_admin_monitoring():
    try:
        slow = rows("SELECT * FROM fn_slow_queries(0, 20)")
    except core.psycopg.Error:
        slow = []
    return jsonify(slow=slow, tables=rows("SELECT * FROM fn_table_stats()"),
                   sessions=rows("SELECT pid, usename, host(client_addr) AS client, state, wait_event, "
                                 "extract(epoch FROM duration)::int AS seconds, blocked_by, left(query, 200) AS query "
                                 "FROM fn_active_sessions()"),
                   explain_keys=["catalog", "homework_queue", "audit_feed", "payments_month", "student_progress"])


@api("GET", "/admin/explain/<key>", "EXPLAIN ANALYZE типового запроса из белого списка", roles=ADMIN)
def pl_admin_explain(key):
    return out("fn_pl_explain", (key[:40], "text"))


@api("GET", "/admin/rbac", "Матрица прав: 5 ролей × права с возрастными условиями", roles=ADMIN)
def pl_rbac():
    return out("fn_pl_rbac")


@api("PUT", "/admin/rbac", "Выдать или отозвать право роли", roles=ADMIN,
     body={"role": "string", "perm": "string", "allowed": "boolean"})
def pl_rbac_set():
    data = body()
    return out("fn_pl_rbac_set", (field(data, "role", str, maxlen=20), "text"), (field(data, "perm", str, maxlen=40), "text"),
               (flag(data, "allowed", True), "boolean"))


def _audit():
    return call("fn_pl_audit", (arg("q"), "text"), (arg("action"), "text"), (day(arg("from"), "from"), "date"),
                (day(arg("to"), "to"), "date"), (arg("limit", int), "int"))


AUDIT_QUERY = {"q": "поиск", "action": "префикс действия", "from": "YYYY-MM-DD", "to": "YYYY-MM-DD", "limit": "до 1000"}


@api("GET", "/admin/audit", "Лента аудита с фильтрами; для оплат — плательщик", roles=ADMIN, query=AUDIT_QUERY)
def pl_audit():
    return jsonify(_audit())


@api("GET", "/admin/audit.csv", "Экспорт ленты аудита в CSV", roles=ADMIN, query=AUDIT_QUERY)
def pl_audit_csv():
    buf = io.StringIO()
    writer = csv.writer(buf, delimiter=";")
    writer.writerow(["id", "время", "действие", "объект", "id объекта", "пользователь", "учётная запись СУБД",
                     "адрес", "плательщик", "ученик", "сумма"])
    for x in _audit()["items"]:
        d = x.get("details") or {}
        writer.writerow([x["id"], x["changed_at"], x["action"], x["entity_type"], x["entity_id"], x["actor"] or "",
                         x["db_user"] or "", x["client"] or "", d.get("payer", ""), d.get("student", ""),
                         d.get("amount", "")])
    return Response("﻿" + buf.getvalue(), mimetype="text/csv; charset=utf-8",
                    headers={"Content-Disposition": "attachment; filename=audit.csv"})


@api("GET", "/admin/archive", "Архив: таблицы архива и преподаватели", roles=ADMIN)
def pl_archive():
    return jsonify(summary=rows("SELECT * FROM fn_archive_summary()"),
                   teachers=rows("SELECT * FROM fn_admin_users(%s::int, NULL::text, 'teacher'::text, NULL::text)",
                                 (g.uid,)))


@api("POST", "/admin/archive/teachers/<int:teacher_id>", "Архивировать преподавателя с передачей уроков замене",
     roles=ADMIN, body={"reason": "string", "replacement_id": "integer?"})
def pl_archive_teacher(teacher_id):
    data = body()
    res = one("CALL sp_archive_teacher(%s::int, %s::int, %s::varchar, %s::int, NULL)",
              (teacher_id, g.uid, field(data, "reason", str, maxlen=300), field(data, "replacement_id", int, required=False)))
    return jsonify(transferred=res["p_transferred"])


@api("POST", "/admin/archive/teachers/<int:teacher_id>/restore", "Вернуть преподавателя из архива", roles=ADMIN)
def pl_restore_teacher(teacher_id):
    one("CALL sp_restore_teacher(%s::int, %s::int)", (teacher_id, g.uid))
    return jsonify(restored=True)


@api("POST", "/admin/archive/run", "Запустить политику хранения (перенос в архив)", roles=ADMIN)
def pl_archive_run():
    return jsonify(one("CALL sp_run_archive_policy(%s::int, 1000, NULL)", (g.uid,))["p_report"])


@api("POST", "/admin/backups/<name>/restore-check", "Проверочное восстановление копии в отдельную БД",
     roles=ADMIN, body={"confirm": "string"})
def pl_backup_restore_check(name):
    if not re.fullmatch(r"[\w.-]{1,120}", name):
        raise ApiError(400, "validation_error", "Некорректное имя файла копии")
    if body().get("confirm") != name:
        raise ApiError(400, "confirmation_required", "Для восстановления подтвердите имя файла копии")
    status, data = core._backup_call("POST", f"/api/v1/backups/{name}/restore-check", actor=g.uid, timeout=660)
    return jsonify(data), status


BACKUP_SCHEDULE = [
    {"kind": "Полная логическая копия (pg_dump, custom)", "when": "ежедневно в 02:00", "keep": "14 суток"},
    {"kind": "Внеплановая копия", "when": "перед изменением структуры БД, массовыми операциями, ротацией ключей",
     "keep": "14 суток"},
    {"kind": "Проверка восстановления", "when": "после каждой копии — развёртывание в проверочную БД",
     "keep": "отчёт в журнале копий"},
]


@api("GET", "/admin/backup-schedule", "Регламент резервного копирования", roles=ADMIN)
def pl_backup_schedule():
    return jsonify(items=BACKUP_SCHEDULE)


# ===========================================================================
# Направления, преподаватели и отзывы, профиль с фото, уроки с теорией и тестами, библиотека
# ===========================================================================
STAFF_EDITORS = ("teacher", "methodist")
DATA_URL = re.compile(r"data:(image/(?:png|jpeg|webp));base64,([A-Za-z0-9+/=]+)")


def answers_of(data, name="answers"):
    value = data.get(name)
    if not isinstance(value, dict) or len(value) > 100:
        raise ApiError(400, "validation_error", f"Поле «{name}» должно быть объектом {{номер вопроса: номер ответа}}")
    return {str(k): str(v) for k, v in value.items()}


@api("GET", "/directions", "Направления: курсы, возраст, цены, преподаватели с рейтингом (гость)")
def pl_directions():
    return jsonify(items=call("fn_pl_directions"))


@api("GET", "/directions/<slug>", "Карточка направления: ролик, навыки, профессии, курсы, тесты, сертификаты, отзывы")
def pl_direction(slug):
    if not re.fullmatch(r"[a-z][a-z0-9-]{1,39}", slug):
        raise ApiError(404, "not_found", "Направление не найдено")
    return out("fn_pl_direction", (slug, "text"))


@api("GET", "/people/<int:user_id>", "Публичный профиль преподавателя или методиста: рейтинг, отзывы, курсы")
def pl_person(user_id):
    return out("fn_pl_person", (user_id, "int"))


@api("GET", "/avatars/<int:user_id>", "Фотография профиля (публичная — у преподавателей и методистов)")
def pl_avatar(user_id):
    import base64
    data = call("fn_pl_avatar", (user_id, "int"))
    match = DATA_URL.fullmatch(data or "")
    if not match:
        raise ApiError(404, "not_found", "Фото не найдено")
    resp = Response(base64.b64decode(match.group(2)), mimetype=match.group(1))
    resp.headers["Cache-Control"] = "public, max-age=86400"
    return resp


@api("GET", "/courses/<int:course_id>/preview", "Пробный урок курса для гостя: краткая теория и лёгкий тест")
def pl_preview(course_id):
    return out("fn_pl_lesson_preview", (course_id, "int"))


@api("POST", "/courses/<int:course_id>/preview/check", "Проверить пробный тест (результат не сохраняется)",
     body={"answers": "object"})
def pl_preview_check(course_id):
    return out("fn_pl_preview_check", (course_id, "int"), (answers_of(body()), "jsonb"))


@api("GET", "/me/card", "Мой профиль: о себе, опыт, город, фото", roles=ROLES, tag="auth")
def pl_card():
    return out("fn_pl_profile_card")


@api("PUT", "/me/card", "Заполнить профиль: должность, о себе, стаж, образование, город, интересы", roles=ROLES,
     tag="auth", body={"headline": "string?", "about": "string?", "experience_years": "integer?",
                       "education": "string?", "city": "string?", "interests": "string?"})
def pl_card_save():
    data = body()
    card_data = {"headline": field(data, "headline", str, required=False, maxlen=120),
                 "about": field(data, "about", str, required=False, maxlen=3000),
                 "experience_years": field(data, "experience_years", int, required=False),
                 "education": field(data, "education", str, required=False, maxlen=300),
                 "city": field(data, "city", str, required=False, maxlen=80),
                 "interests": field(data, "interests", str, required=False, maxlen=300)}
    if card_data["experience_years"] is not None and not 0 <= card_data["experience_years"] <= 60:
        raise ApiError(400, "validation_error", "Стаж — от 0 до 60 лет")
    return out("fn_pl_profile_card_save", (card_data, "jsonb"))


@api("PUT", "/me/avatar", "Загрузить фото профиля (data:image/jpeg|png|webp;base64, до 48 КБ) или удалить (null)",
     roles=ROLES, tag="auth", body={"image": "string?"})
def pl_avatar_save():
    image = body().get("image")
    if image is not None and (not isinstance(image, str) or len(image) > 65000 or not DATA_URL.fullmatch(image)):
        raise ApiError(400, "validation_error", "Фото должно быть картинкой JPG, PNG или WebP до 48 КБ после сжатия")
    return out("fn_pl_avatar_save", (image, "text"))


@api("GET", "/reviews", "Отзывы: ученик — кого можно оценить; преподаватель — отзывы о себе; методист — модерация",
     roles=("student", "teacher", "methodist", "admin"), tag="auth")
def pl_reviews():
    return out("fn_pl_reviews_mine")


@api("POST", "/reviews", "Оценить преподавателя (только оплативший его курс ученик): 1–5 звёзд и текст",
     roles=STUDENT, status=201, body={"teacher_id": "integer", "course_id": "integer", "rating": "integer", "body": "string"})
def pl_review_save():
    data = body()
    return out("fn_pl_review_save", (field(data, "teacher_id", int), "int"), (field(data, "course_id", int), "int"),
               (field(data, "rating", int), "int"), (field(data, "body", str, maxlen=1500), "text")), 201


@api("DELETE", "/reviews/<int:review_id>", "Удалить свой отзыв", roles=STUDENT)
def pl_review_delete(review_id):
    return out("fn_pl_review_delete", (review_id, "int"))


@api("POST", "/reviews/<int:review_id>/reply", "Ответ преподавателя на отзыв (пустой текст — удалить ответ)",
     roles=TEACHER, body={"text": "string?"})
def pl_review_reply(review_id):
    return out("fn_pl_review_reply", (review_id, "int"), (field(body(), "text", str, required=False, maxlen=1500), "text"))


@api("POST", "/reviews/<int:review_id>/moderate", "Скрыть отзыв с причиной или вернуть", roles=("methodist", "admin"),
     body={"hide": "boolean", "reason": "string?"})
def pl_review_moderate(review_id):
    data = body()
    return out("fn_pl_review_moderate", (review_id, "int"), (flag(data, "hide", True), "boolean"),
               (field(data, "reason", str, required=False, maxlen=300), "text"))


@api("GET", "/lessons/<int:lesson_id>/study", "Урок: краткая теория, лёгкий тест, видео, полная лекция, задание",
     roles=ROLES, tag="auth")
def pl_lesson_study(lesson_id):
    return out("fn_pl_lesson_study", (lesson_id, "int"))


@api("POST", "/student/lessons/<int:lesson_id>/quiz", "Сдать тест после теории (от 60 % — пройден, пересдача без ограничений)",
     roles=STUDENT, body={"answers": "object"})
def pl_lesson_quiz(lesson_id):
    return out("fn_pl_lesson_quiz", (lesson_id, "int"), (answers_of(body()), "jsonb"))


def quiz_of(value, what):
    if not isinstance(value, list) or len(value) > 30:
        raise ApiError(400, "validation_error", f"{what}: ожидается список до 30 вопросов")
    result = []
    for q in value:
        if not isinstance(q, dict):
            raise ApiError(400, "validation_error", f"{what}: каждый вопрос — объект")
        result.append({"q": str(q.get("q", ""))[:500], "options": [str(o)[:300] for o in (q.get("options") or [])][:8],
                       "answer": q.get("answer"), "explain": str(q.get("explain") or "")[:600]})
    return result


@api("PUT", "/lessons/<int:lesson_id>/materials", "Материалы урока: краткая теория, время чтения, лекция, тест",
     roles=STAFF_EDITORS, tag="teacher", body={"theory_md": "string", "theory_min": "integer?", "lecture_md": "string?",
                                                 "quiz": "array"})
def pl_materials_save(lesson_id):
    data = body()
    materials = {"theory_md": field(data, "theory_md", str, maxlen=12000),
                 "theory_min": field(data, "theory_min", int, required=False, default=7),
                 "lecture_md": field(data, "lecture_md", str, required=False, maxlen=40000),
                 "quiz": quiz_of(data.get("quiz", []), "Тест после теории")}
    if not 3 <= materials["theory_min"] <= 15:
        raise ApiError(400, "validation_error", "Время чтения краткой теории — от 3 до 15 минут")
    return out("fn_pl_materials_save", (lesson_id, "int"), (materials, "jsonb"))


@api("GET", "/library", "Библиотека направления: статьи, видеоразборы, лекции моих курсов, другие курсы",
     roles=ROLES, tag="auth", query={"discipline": "string?"})
def pl_library():
    return out("fn_pl_library", (arg("discipline"), "text"))


@api("GET", "/library/<int:item_id>", "Материал библиотеки: статья или видеоразбор", roles=ROLES, tag="auth")
def pl_library_item(item_id):
    return out("fn_pl_library_item", (item_id, "int"))


@api("POST", "/library/<int:item_id>/done", "Отметить материал изученным", roles=ROLES, tag="auth",
     body={"done": "boolean"})
def pl_library_done(item_id):
    return out("fn_pl_library_done", (item_id, "int"), (flag(body(), "done", True), "boolean"))


@api("POST", "/library", "Добавить или изменить материал библиотеки (статья — текст, видео — главы)",
     roles=STAFF_EDITORS, tag="teacher", status=201,
     body={"id": "integer?", "discipline": "string", "kind": "string", "title": "string", "summary": "string?",
           "level": "string?", "minutes": "integer?", "body_md": "string?", "chapters": "array?", "published": "boolean?"})
def pl_library_save():
    data = body()
    kind = field(data, "kind", str, required=False, default="article")
    if kind not in ("article", "video"):
        raise ApiError(400, "validation_error", "Тип материала: article или video")
    chapters = data.get("chapters") or []
    if not isinstance(chapters, list) or len(chapters) > 20:
        raise ApiError(400, "validation_error", "Главы видео — список до 20 элементов")
    try:
        chapters = [{"title": str(c.get("title", ""))[:120], "text": str(c.get("text", ""))[:600],
                     "points": [str(x)[:120] for x in (c.get("points") or [])][:6],
                     "seconds": max(3, min(60, int(c.get("seconds") or 8))), "icon": str(c.get("icon") or "book")[:20]}
                    for c in chapters if isinstance(c, dict)]
    except (TypeError, ValueError):
        raise ApiError(400, "validation_error", "Некорректные главы видео") from None
    item = {"id": field(data, "id", int, required=False), "discipline": field(data, "discipline", str, maxlen=60),
            "kind": kind, "title": field(data, "title", str, maxlen=200),
            "summary": field(data, "summary", str, required=False, maxlen=600),
            "level": field(data, "level", str, required=False, default="Начальный", maxlen=20),
            "minutes": field(data, "minutes", int, required=False, default=10),
            "body_md": field(data, "body_md", str, required=False, maxlen=40000),
            "chapters": chapters, "published": flag(data, "published", True)}
    return out("fn_pl_library_save", (item, "jsonb")), 201


@api("DELETE", "/library/<int:item_id>", "Удалить материал библиотеки", roles=STAFF_EDITORS, tag="teacher")
def pl_library_delete(item_id):
    return out("fn_pl_library_delete", (item_id, "int"))


@api("GET", "/certificates/<number>/document", "Данные бланка сертификата для скачивания (ученик, родитель, методист)",
     roles=("student", "parent", "methodist", "admin"), tag="auth")
def pl_certificate_doc(number):
    if len(number) > 40 or not re.fullmatch(r"[A-Za-z0-9-]+", number):
        raise ApiError(400, "validation_error", "Некорректный номер сертификата")
    return out("fn_pl_certificate_doc", (number, "text"))


# ===========================================================================
# Страницы внешних сервисов (видеохостинг, платёжный шлюз, проверка сертификатов)
# ===========================================================================
EXT_DIR = core.BASE_DIR / "static" / "ext"


def _ext(name):
    return send_from_directory(core.STATIC_DIR / "ext", name, max_age=0)


@core.app.get("/ext/video/<int:lesson_id>")
def ext_video(lesson_id):
    return _ext("video.html")


@core.app.get("/ext/pay/<int:invoice_id>")
def ext_pay(invoice_id):
    return _ext("pay.html")


@core.app.get("/verify")
@core.app.get("/verify/<path:number>")
def ext_verify(number=None):
    return _ext("verify.html")
