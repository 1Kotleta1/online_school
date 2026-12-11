"""
Ядро платформы онлайн-школы — RESTful API (JSON) и веб-кабинет пользователя.

Статистика и отчёты (неделя 8): методы /stats/* и выгрузка /reports/*.csv.

Архитектура (неделя 7):
  * ядро (этот сервис, порт 5001) — вход, токены, бизнес-операции всех ролей;
  * микросервис резервного копирования (порт 5002) — отдельный процесс со своей
    учётной записью СУБД, ядро обращается к нему по HTTP со служебным токеном;
  * панель администратора (порт 5000) — веб-интерфейс администратора.

Безопасность:
  * вход — fn_authenticate под учётной записью os_guest (блокировка после 5 ошибок, аудит);
  * токен — подписанный itsdangerous (HMAC-SHA256), срок жизни CORE_API_TOKEN_TTL,
    отзыв при выходе / смене роли;
  * каждый запрос с токеном выполняется под учётной записью СУБД своей роли
    (os_student, os_parent, os_teacher, os_methodist, os_admin) с параметром
    app.user_id — действуют RBAC и RLS недели 6, ядро не получает лишних прав;
  * fn_api_session_valid проверяет при каждом запросе, что пользователь активен,
    не заблокирован и всё ещё имеет роль (блокировка в панели действует сразу).

Документация API: GET /api/v1/openapi.json (OpenAPI 3.0), страница /api/docs.
Запуск: run_core_api.bat (или python core_api.py).
"""
import csv
import io
import json
import os
import re
import secrets
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import date, datetime
from decimal import Decimal
from functools import wraps
from pathlib import Path

import psycopg
from flask import Flask, Response, g, jsonify, request, send_from_directory
from flask.json.provider import DefaultJSONProvider
from itsdangerous import BadSignature, SignatureExpired, URLSafeTimedSerializer
from psycopg.rows import dict_row

BASE_DIR = Path(__file__).resolve().parent
STATIC_DIR = BASE_DIR / "static"
SERVICE = "core-api"
VERSION = "1.1"

ROLES = ("student", "parent", "teacher", "methodist", "admin")
ROLE_TITLES = {"guest": "Гость", "student": "Ученик", "parent": "Родитель", "teacher": "Преподаватель",
               "methodist": "Методист", "admin": "Администратор"}
# учётные записи СУБД (LOGIN) для каждой роли — неделя 6, 02_rbac.sql; os_guest — неделя 7
DB_LOGINS = {"guest": "os_guest", "student": "os_student", "parent": "os_parent", "teacher": "os_teacher",
             "methodist": "os_methodist", "admin": "os_admin"}
# роль по умолчанию при входе, если у пользователя их несколько
ROLE_PRIORITY = ("admin", "methodist", "teacher", "parent", "student")


def _env(name, default=None):
    value = os.environ.get(name)
    return value if value not in (None, "") else default


class Config:
    DB_HOST = _env("CORE_API_DB_HOST", "localhost")
    DB_PORT = int(_env("CORE_API_DB_PORT", "5432"))
    DB_NAME = _env("CORE_API_DB_NAME", "online_school")
    # пароли учётных записей ролей: CORE_API_DB_GUEST_PASSWORD, CORE_API_DB_STUDENT_PASSWORD, ...
    DB_PASSWORDS = {role: _env(f"CORE_API_DB_{role.upper()}_PASSWORD", "") for role in DB_LOGINS}

    SECRET_KEY = _env("CORE_API_SECRET_KEY") or secrets.token_hex(32)
    TOKEN_TTL = int(_env("CORE_API_TOKEN_TTL", "3600"))

    BACKUP_SERVICE_URL = _env("CORE_API_BACKUP_URL", "http://127.0.0.1:5002")
    BACKUP_SERVICE_TOKEN = _env("CORE_API_BACKUP_TOKEN", "")
    PANEL_URL = _env("CORE_API_PANEL_URL", "http://127.0.0.1:5000")

    HOST = _env("CORE_API_HOST", "127.0.0.1")
    PORT = int(_env("CORE_API_PORT", "5001"))

    def dsn(self, role):
        params = {"host": self.DB_HOST, "port": self.DB_PORT, "dbname": self.DB_NAME,
                  "user": DB_LOGINS[role], "password": self.DB_PASSWORDS.get(role) or None,
                  "application_name": f"{SERVICE}:{role}", "connect_timeout": 5}
        return {k: v for k, v in params.items() if v is not None}


class JSONProvider(DefaultJSONProvider):
    """Даты — ISO 8601, суммы — числа."""
    ensure_ascii = False
    sort_keys = False

    @staticmethod
    def default(o):
        if isinstance(o, (datetime, date)):
            return o.isoformat()
        if isinstance(o, Decimal):
            return float(o)
        return DefaultJSONProvider.default(o)


cfg = Config()
app = Flask(__name__, static_folder=None)
app.json_provider_class = JSONProvider
app.json = JSONProvider(app)
app.config["MAX_CONTENT_LENGTH"] = 128 * 1024  # фото профиля до 48 КБ в base64


# ---------------------------------------------------------------------------
# Ошибки: единый формат {"error": {"code": ..., "message": ...}}
# ---------------------------------------------------------------------------
class ApiError(Exception):
    def __init__(self, status, code, message):
        super().__init__(message)
        self.status, self.code, self.message = status, code, message


def _error(status, code, message):
    return jsonify(error={"code": code, "message": message}), status


@app.errorhandler(ApiError)
def _api_error(e):
    return _error(e.status, e.code, e.message)


@app.errorhandler(400)
def _bad_request(_e):
    return _error(400, "bad_request", "Некорректный запрос")


@app.errorhandler(404)
def _not_found(_e):
    return _error(404, "not_found", "Ресурс не найден")


@app.errorhandler(405)
def _not_allowed(_e):
    return _error(405, "method_not_allowed", "Метод не поддерживается для этого ресурса")


@app.errorhandler(413)
def _too_large(_e):
    return _error(413, "payload_too_large", "Слишком большой запрос")


@app.errorhandler(psycopg.Error)
def _db_error(e):
    """Ошибки СУБД → HTTP: отказ в доступе, бизнес-правило, конфликт данных."""
    state = getattr(e, "sqlstate", "") or ""
    diag = getattr(e, "diag", None)
    msg = (diag.message_primary if diag and diag.message_primary else str(e)).split("\n")[0]
    if state == "42501":
        return _error(403, "forbidden", msg)
    if state in ("P0001", "23514"):
        return _error(422, "rule_violation", msg)
    if state == "P0002":
        return _error(404, "not_found", msg)
    if state.startswith("23"):
        return _error(409, "conflict", msg)
    if state.startswith("22"):
        return _error(400, "invalid_value", msg)
    if state.startswith("08") or state in ("28P01", "28000", "57P03") or isinstance(e, psycopg.OperationalError):
        app.logger.error("БД недоступна: %s", msg)
        return _error(503, "database_unavailable", "База данных недоступна")
    app.logger.exception("ошибка СУБД")
    return _error(500, "internal_error", "Внутренняя ошибка сервера")


@app.after_request
def _headers(resp):
    resp.headers["X-Content-Type-Options"] = "nosniff"
    embeddable = request.path.startswith("/ext/video/")   # плеер видеохостинга встраивается в кабинет
    resp.headers["X-Frame-Options"] = "SAMEORIGIN" if embeddable else "DENY"
    resp.headers["Referrer-Policy"] = "no-referrer"
    resp.headers["X-Service"] = f"{SERVICE}/{VERSION}"
    resp.headers["Content-Security-Policy"] = (
        "default-src 'self'; img-src 'self' data:; style-src 'self'; script-src 'self'; "
        "connect-src 'self'; frame-ancestors " + ("'self'" if embeddable else "'none'") +
        "; base-uri 'none'; form-action 'self'")
    if request.path.startswith("/api/"):
        resp.headers["Cache-Control"] = "no-store"
    return resp


# ---------------------------------------------------------------------------
# Токены доступа
# ---------------------------------------------------------------------------
_signer = URLSafeTimedSerializer(cfg.SECRET_KEY, salt="online-school-core-api")
_revoked = {}                     # jti -> время истечения
_revoked_lock = threading.Lock()


def issue_token(uid, role):
    jti = secrets.token_urlsafe(12)
    return _signer.dumps({"uid": uid, "role": role, "jti": jti})


def revoke(jti):
    now = time.time()
    with _revoked_lock:
        for k in [k for k, exp in _revoked.items() if exp < now]:
            del _revoked[k]
        _revoked[jti] = now + cfg.TOKEN_TTL


def read_token():
    auth = request.headers.get("Authorization", "")
    if not auth.startswith("Bearer "):
        raise ApiError(401, "unauthorized", "Требуется вход: заголовок Authorization: Bearer <token>")
    try:
        data = _signer.loads(auth[7:].strip(), max_age=cfg.TOKEN_TTL)
    except SignatureExpired:
        raise ApiError(401, "token_expired", "Срок действия токена истёк, войдите снова") from None
    except BadSignature:
        raise ApiError(401, "unauthorized", "Недействительный токен") from None
    with _revoked_lock:
        if data.get("jti") in _revoked:
            raise ApiError(401, "token_revoked", "Сеанс завершён, войдите снова")
    if data.get("role") not in ROLES:
        raise ApiError(401, "unauthorized", "Недействительный токен")
    return data


# ---------------------------------------------------------------------------
# Подключение к СУБД под учётной записью роли
# ---------------------------------------------------------------------------
def db():
    if "db" not in g:
        role = g.get("role") or "guest"
        conn = psycopg.connect(autocommit=True, row_factory=dict_row, **cfg.dsn(role))
        if g.get("uid"):
            conn.execute("SELECT set_config('app.user_id', %s, false)", (str(g.uid),))
        g.db = conn
    return g.db


@app.teardown_appcontext
def _close_db(_exc):
    conn = g.pop("db", None)
    if conn is not None:
        conn.close()


def rows(sql, params=()):
    return db().execute(sql, params).fetchall()


def one(sql, params=()):
    return db().execute(sql, params).fetchone()


def items(data):
    return jsonify(items=data, count=len(data))


# ---------------------------------------------------------------------------
# Реестр маршрутов: Flask-маршрут + описание для OpenAPI
# ---------------------------------------------------------------------------
API = []


def api(method, path, summary, roles=None, body=None, query=None, status=200, tag=None):
    """roles=None — публичный метод; иначе список ролей, которым он доступен."""

    def deco(fn):
        @wraps(fn)
        def wrapper(*args, **kwargs):
            if roles is not None:
                tok = read_token()
                if tok["role"] not in roles:
                    raise ApiError(403, "forbidden",
                                   f"Метод доступен ролям: {', '.join(ROLE_TITLES[r] for r in roles)}")
                g.uid, g.role, g.jti = tok["uid"], tok["role"], tok["jti"]
                if not one("SELECT fn_api_session_valid(%s, %s) AS ok", (g.uid, g.role))["ok"]:
                    revoke(g.jti)
                    raise ApiError(401, "session_revoked",
                                   "Учётная запись заблокирована, отключена или роль отозвана")
            return fn(*args, **kwargs)

        app.add_url_rule("/api/v1" + path, endpoint=fn.__name__, view_func=wrapper, methods=[method])
        API.append({"method": method.lower(), "path": path, "summary": summary, "roles": roles,
                    "body": body or {}, "query": query or {}, "status": status,
                    "tag": tag or ("auth" if roles is None and path.startswith("/auth") else
                                   "public" if roles is None else roles[0])})
        return wrapper

    return deco


# --- разбор тела запроса ---------------------------------------------------
def body():
    data = request.get_json(silent=True)
    if data is None:
        data = {}
    if not isinstance(data, dict):
        raise ApiError(400, "bad_request", "Тело запроса должно быть JSON-объектом")
    return data


def field(data, name, kind, required=True, default=None, maxlen=500):
    value = data.get(name)
    if value in (None, ""):
        if required:
            raise ApiError(400, "validation_error", f"Не заполнено поле «{name}»")
        return default
    try:
        if kind is int:
            if isinstance(value, bool):
                raise ValueError
            return int(value)
        if kind is float:
            return float(value)
        if kind is datetime:
            return datetime.fromisoformat(str(value).replace("Z", "+00:00"))
        value = str(value).strip()
        if len(value) > maxlen:
            raise ValueError
        return value
    except (TypeError, ValueError):
        raise ApiError(400, "validation_error", f"Некорректное значение поля «{name}»") from None


def arg(name, kind=str):
    value = request.args.get(name)
    if value in (None, ""):
        return None
    try:
        return kind(value)
    except ValueError:
        raise ApiError(400, "validation_error", f"Некорректный параметр «{name}»") from None


def found(row, what="Запись"):
    if row is None:
        raise ApiError(404, "not_found", f"{what} не найдена или нет доступа")
    return row


# ===========================================================================
# Служебные и публичные методы
# ===========================================================================
@api("GET", "/health", "Состояние ядра, СУБД и микросервиса резервного копирования")
def health():
    try:
        one("SELECT 1")
        db_ok = True
    except psycopg.Error:
        db_ok = False
    backup = backup_health()
    return jsonify(status="ok" if db_ok else "degraded", service=SERVICE, version=VERSION,
                   database="ok" if db_ok else "unavailable",
                   services={"backup": backup.get("status", "unavailable")},
                   time=datetime.now().astimezone().isoformat()), 200 if db_ok else 503


@api("GET", "/catalog", "Каталог курсов (гость)", query={"q": "поиск по названию"})
def catalog():
    q = arg("q")
    if q:
        data = rows("SELECT * FROM v_course_catalog WHERE course_title ILIKE %s OR discipline ILIKE %s "
                    "ORDER BY course_title", (f"%{q}%", f"%{q}%"))
    else:
        data = rows("SELECT * FROM v_course_catalog ORDER BY course_title")
    return items(data)


@api("GET", "/catalog/<int:course_id>", "Карточка курса")
def catalog_item(course_id):
    return jsonify(found(one("SELECT * FROM v_course_catalog WHERE course_id = %s", (course_id,)), "Курс"))


@api("GET", "/certificates/<path:number>/verify", "Проверка подлинности сертификата по номеру")
def certificate_verify(number):
    if not re.fullmatch(r"[A-Za-z0-9\-]{1,64}", number):
        raise ApiError(400, "validation_error", "Некорректный номер сертификата")
    return jsonify(one("SELECT * FROM fn_verify_certificate(%s)", (number,)))


# ===========================================================================
# Регистрация, вход, выход, смена роли, профиль
# ===========================================================================
def session_json(user_id, full_name, roles, role):
    return jsonify(token=issue_token(user_id, role), token_type="Bearer",
                   expires_in=cfg.TOKEN_TTL, role=role,
                   user={"id": user_id, "full_name": full_name, "roles": roles})


@api("POST", "/auth/register", "Регистрация ученика или родителя (дата рождения — возрастное правило)", status=201,
     body={"full_name": "string", "email": "string", "password": "string", "role": "string",
           "birth_date": "string?", "topics": "array?", "invite_code": "string?"})
def register():
    data = body()
    if any(not isinstance(data.get(key), str) for key in ("full_name", "email", "password", "role")):
        raise ApiError(400, "validation_error", "Заполните имя, email, пароль и тип аккаунта")
    name = " ".join(field(data, "full_name", str).split())
    email = field(data, "email", str).lower()
    role = field(data, "role", str)
    password = data.get("password")
    if role not in ("student", "parent"):
        raise ApiError(400, "invalid_registration_role", "Выберите роль ученика или родителя")
    if not 5 <= len(name) <= 200:
        raise ApiError(400, "validation_error", "Укажите имя и фамилию")
    if len(email) > 255 or not re.fullmatch(r"[^@\s]+@[^@\s]+\.[^@\s]+", email):
        raise ApiError(400, "validation_error", "Укажите корректный email")
    if not isinstance(password, str) or not password:
        raise ApiError(400, "validation_error", "Введите пароль")
    try:
        if any("\x00" in value for value in (name, email, password)) or len(password.encode("utf-8")) > 72:
            raise ApiError(400, "validation_error", "Проверьте введённые данные и длину пароля")
        name.encode("utf-8")
        email.encode("utf-8")
    except UnicodeEncodeError:
        raise ApiError(400, "validation_error", "Введён неподдерживаемый символ") from None
    birth, topics = data.get("birth_date"), data.get("topics") or []
    invite = data.get("invite_code") or None
    if invite is not None and (not isinstance(invite, str) or len(invite) > 20):
        raise ApiError(400, "validation_error", "Некорректный код приглашения")
    if birth is not None:
        try:
            birth = date.fromisoformat(str(birth)[:10])
        except ValueError:
            raise ApiError(400, "validation_error", "Укажите дату рождения в формате ГГГГ-ММ-ДД") from None
    if not isinstance(topics, list) or len(topics) > 10 or any(not isinstance(t, str) or len(t) > 60 for t in topics):
        raise ApiError(400, "validation_error", "Некорректный список направлений")
    linked = None
    try:
        if invite:
            reg = one("SELECT public.fn_api_register_v3(%s, %s, %s, %s, %s::date, %s::jsonb, %s) AS d",
                      (name, email, password, role, birth, json.dumps(topics, ensure_ascii=False), invite))["d"]
            result, linked = {"user_id": reg["user_id"]}, reg.get("linked")
        elif birth is not None or topics:
            result = one("SELECT public.fn_api_register_v2(%s, %s, %s, %s, %s::date, %s::jsonb) AS user_id",
                         (name, email, password, role, birth, json.dumps(topics, ensure_ascii=False)))
        else:
            result = one("SELECT public.fn_api_register(%s, %s, %s, %s) AS user_id", (name, email, password, role))
    except psycopg.errors.UniqueViolation:
        raise ApiError(409, "email_taken", "Этот email уже зарегистрирован. Войдите в кабинет") from None
    except psycopg.errors.UndefinedFunction:
        raise ApiError(503, "registration_unavailable", "Обновите базу данных перед регистрацией") from None
    resp = session_json(result["user_id"], name, [role], role)
    if linked:                                      # родитель зарегистрировался по коду ребёнка
        resp.set_data(json.dumps(dict(resp.json, linked=linked), ensure_ascii=False))
    return resp, 201


@api("POST", "/auth/login", "Вход: выдаёт токен доступа",
     body={"email": "string", "password": "string", "role": "string?"})
def login():
    data = body()
    email = field(data, "email", str)
    password = data.get("password")
    if not isinstance(password, str) or not password:
        raise ApiError(400, "validation_error", "Не заполнено поле «password»")
    wanted = data.get("role")
    res = one("SELECT * FROM fn_authenticate(%s, %s)", (email, password[:200]))
    if res["status"] == "locked":
        raise ApiError(423, "account_locked", "Учётная запись временно заблокирована после неудачных попыток входа")
    if res["status"] == "inactive":
        raise ApiError(403, "account_inactive", "Учётная запись отключена администратором")
    if res["status"] != "ok":
        raise ApiError(401, "invalid_credentials", "Неверный email или пароль")
    roles = [r for r in res["roles"] if r in ROLES]
    if not roles:
        raise ApiError(403, "no_roles", "У учётной записи нет ролей")
    if wanted:
        if wanted not in roles:
            raise ApiError(403, "role_not_assigned", "Эта роль пользователю не назначена")
        role = wanted
    else:
        role = next(r for r in ROLE_PRIORITY if r in roles)
    return session_json(res["user_id"], res["full_name"], roles, role)


@api("POST", "/auth/logout", "Выход: отзыв токена", roles=ROLES, status=204, tag="auth")
def logout():
    revoke(g.jti)
    return Response(status=204)


@api("POST", "/auth/switch-role", "Смена активной роли (новый токен, старый отзывается)",
     roles=ROLES, body={"role": "string"}, tag="auth")
def switch_role():
    role = field(body(), "role", str)
    if role not in ROLES or not one("SELECT fn_api_session_valid(%s, %s) AS ok", (g.uid, role))["ok"]:
        raise ApiError(403, "role_not_assigned", "Эта роль пользователю не назначена")
    revoke(g.jti)
    return jsonify(token=issue_token(g.uid, role), token_type="Bearer",
                   expires_in=cfg.TOKEN_TTL, role=role)


@api("GET", "/me", "Профиль текущего пользователя", roles=ROLES, tag="auth")
def me():
    prof = found(one("SELECT * FROM v_my_profile"), "Профиль")
    prof["role"] = g.role
    prof["role_title"] = ROLE_TITLES[g.role]
    return jsonify(prof)


@api("PUT", "/me/password", "Смена своего пароля (политика паролей СУБД)", roles=ROLES,
     body={"old_password": "string", "new_password": "string"}, status=204, tag="auth")
def change_password():
    data = body()
    old = field(data, "old_password", str)
    new = field(data, "new_password", str)
    one("SELECT fn_change_password(%s::int, %s::text, %s::text)", (g.uid, old, new))
    return Response(status=204)


# ===========================================================================
# Ученик
# ===========================================================================
STUDENT = ("student",)


@api("GET", "/student/schedule", "Расписание занятий", roles=STUDENT)
def student_schedule():
    return items(rows("SELECT * FROM v_my_schedule ORDER BY scheduled_at"))


@api("GET", "/student/homework", "Домашние задания и оценки", roles=STUDENT,
     query={"status": "pending|submitted|graded|overdue"})
def student_homework():
    st = arg("status")
    if st:
        return items(rows("SELECT * FROM v_my_homework WHERE status = %s ORDER BY deadline_at", (st,)))
    return items(rows("SELECT * FROM v_my_homework ORDER BY deadline_at"))


@api("POST", "/student/lessons/<int:lesson_id>/submission", "Сдать домашнее задание по уроку",
     roles=STUDENT, status=201)
def student_submit(lesson_id):
    db().execute("CALL sp_submit_homework(%s::int, %s::int)", (lesson_id, g.uid))
    return jsonify(found(one("SELECT * FROM v_my_homework WHERE lesson_id = %s", (lesson_id,)))), 201


@api("GET", "/student/enrollments", "Мои курсы (зачисления)", roles=STUDENT)
def student_enrollments():
    return items(rows("SELECT * FROM v_my_enrollments ORDER BY enrolled_at DESC"))


@api("GET", "/student/enrollments/<int:enrollment_id>/eligibility",
     "Право на сертификат по курсу", roles=STUDENT)
def student_eligibility(enrollment_id):
    found(one("SELECT id FROM v_my_enrollments WHERE id = %s", (enrollment_id,)), "Зачисление")
    return jsonify(one("SELECT * FROM fn_certificate_eligibility(%s)", (enrollment_id,)))


@api("GET", "/student/certificates", "Мои сертификаты", roles=STUDENT)
def student_certificates():
    return items(rows("SELECT * FROM v_my_certificates ORDER BY issued_at DESC"))


@api("GET", "/student/loyalty", "Баллы лояльности и уровень", roles=STUDENT)
def student_loyalty():
    return jsonify(one("SELECT * FROM fn_loyalty_summary(%s)", (g.uid,)))


@api("GET", "/student/payments", "Оплаты моих курсов", roles=STUDENT)
def student_payments():
    return items(rows("SELECT * FROM v_my_payments ORDER BY paid_at DESC NULLS LAST"))


# ===========================================================================
# Родитель
# ===========================================================================
PARENT = ("parent",)


def _my_child(student_id):
    return found(one("SELECT * FROM v_my_children WHERE student_id = %s", (student_id,)), "Ребёнок")


@api("GET", "/parent/children", "Мои дети и их успеваемость", roles=PARENT)
def parent_children():
    return items(rows("SELECT * FROM v_my_children ORDER BY student_name"))


@api("GET", "/parent/children/<int:student_id>/loyalty", "Баллы лояльности ребёнка", roles=PARENT)
def parent_child_loyalty(student_id):
    _my_child(student_id)
    return jsonify(one("SELECT * FROM fn_loyalty_summary(%s)", (student_id,)))


@api("GET", "/parent/homework", "Домашние задания детей", roles=PARENT, query={"student_id": "integer"})
def parent_homework():
    sid = arg("student_id", int)
    if sid:
        return items(rows("SELECT * FROM v_my_children_homework WHERE student_id = %s ORDER BY deadline_at",
                          (sid,)))
    return items(rows("SELECT * FROM v_my_children_homework ORDER BY deadline_at"))


@api("GET", "/parent/payments", "Мои оплаты", roles=PARENT)
def parent_payments():
    return items(rows("SELECT * FROM v_my_payments ORDER BY paid_at DESC NULLS LAST"))


@api("POST", "/parent/enrollments", "Записать ребёнка на курс и оплатить (одна транзакция)",
     roles=PARENT, body={"student_id": "integer", "course_id": "integer", "group_name": "string"}, status=201)
def parent_enroll():
    data = body()
    sid = field(data, "student_id", int)
    cid = field(data, "course_id", int)
    group = field(data, "group_name", str)
    res = one("CALL sp_enroll_and_pay(%s::int, %s::int, %s::int, %s::varchar, NULL)", (sid, cid, g.uid, group))
    return jsonify(enrollment_id=res["p_enrollment_id"], student_id=sid, course_id=cid,
                   group_name=group), 201


def _my_payment(payment_id):
    return found(one("SELECT * FROM v_my_payments WHERE id = %s", (payment_id,)), "Оплата")


@api("GET", "/parent/payments/<int:payment_id>/refund-quote", "Расчёт суммы возврата", roles=PARENT)
def parent_refund_quote(payment_id):
    pay = _my_payment(payment_id)
    amount = one("SELECT fn_calc_refund_amount(%s) AS amount", (payment_id,))["amount"]
    return jsonify(payment_id=payment_id, paid=pay["amount"], refund_amount=amount)


@api("POST", "/parent/payments/<int:payment_id>/refund", "Возврат оплаты", roles=PARENT,
     body={"reason": "string"})
def parent_refund(payment_id):
    _my_payment(payment_id)
    reason = field(body(), "reason", str)
    res = one("CALL sp_refund_payment(%s::int, %s::int, %s::varchar, NULL)", (payment_id, g.uid, reason))
    return jsonify(payment_id=payment_id, refund_amount=res["p_refund_amount"], status="refunded")


# ===========================================================================
# Преподаватель
# ===========================================================================
TEACHER = ("teacher",)
LESSON_STATUSES = ("planned", "live", "completed", "cancelled")


@api("GET", "/teacher/lessons", "Мои уроки", roles=TEACHER)
def teacher_lessons():
    return items(rows("SELECT * FROM v_my_lessons ORDER BY scheduled_at"))


@api("PATCH", "/teacher/lessons/<int:lesson_id>", "Изменить урок: ссылка на видео, время, статус",
     roles=TEACHER, body={"video_url": "string?", "scheduled_at": "date-time?", "status": "string?"})
def teacher_lesson_update(lesson_id):
    data = body()
    sets, params = [], []
    if "video_url" in data:
        url = field(data, "video_url", str, required=False)
        if url and not re.fullmatch(r"https://\S+", url):
            raise ApiError(400, "validation_error", "Ссылка на видео должна начинаться с https://")
        sets.append("video_url = %s")
        params.append(url)
    if "scheduled_at" in data:
        sets.append("scheduled_at = %s")
        params.append(field(data, "scheduled_at", datetime))
    if "status" in data:
        st = field(data, "status", str)
        if st not in LESSON_STATUSES:
            raise ApiError(400, "validation_error", "Статус урока: " + ", ".join(LESSON_STATUSES))
        sets.append("status = %s")
        params.append(st)
    if not sets:
        raise ApiError(400, "validation_error", "Нет изменяемых полей (video_url, scheduled_at, status)")
    row = one(f"UPDATE lessons SET {', '.join(sets)} WHERE id = %s AND teacher_id = %s "
              "RETURNING id, course_id, title, video_url, scheduled_at, status",
              (*params, lesson_id, g.uid))
    return jsonify(found(row, "Урок"))


@api("POST", "/teacher/lessons/<int:lesson_id>/homework", "Выдать домашнее задание по уроку всем ученикам",
     roles=TEACHER, body={"deadline_at": "date-time"}, status=201)
def teacher_assign(lesson_id):
    deadline = field(body(), "deadline_at", datetime)
    res = one("CALL sp_assign_homework(%s::int, %s::int, %s::timestamptz, NULL)", (lesson_id, g.uid, deadline))
    return jsonify(lesson_id=lesson_id, assigned_count=res["p_assigned_count"]), 201


@api("GET", "/teacher/homework", "Работы учеников по моим урокам", roles=TEACHER,
     query={"lesson_id": "integer", "status": "string"})
def teacher_homework():
    cond, params = [], []
    if (lid := arg("lesson_id", int)) is not None:
        cond.append("lesson_id = %s")
        params.append(lid)
    if (st := arg("status")) is not None:
        cond.append("status = %s")
        params.append(st)
    where = (" WHERE " + " AND ".join(cond)) if cond else ""
    return items(rows(f"SELECT * FROM v_my_lesson_homework{where} ORDER BY deadline_at, student_name", params))


@api("PUT", "/teacher/homework/<int:submission_id>/grade", "Оценить работу", roles=TEACHER,
     body={"score": "number", "feedback": "string?"})
def teacher_grade(submission_id):
    data = body()
    score = field(data, "score", float)
    feedback = field(data, "feedback", str, required=False, maxlen=2000)
    db().execute("CALL sp_grade_homework(%s::int, %s::int, %s::numeric, %s::text)", (submission_id, g.uid, score, feedback))
    return jsonify(found(one("SELECT * FROM v_my_lesson_homework WHERE id = %s", (submission_id,))))


@api("GET", "/teacher/workload", "Моя нагрузка", roles=TEACHER)
def teacher_workload():
    return jsonify(one("SELECT * FROM v_teacher_workload WHERE teacher_id = %s", (g.uid,)) or {})


# ===========================================================================
# Методист
# ===========================================================================
METHODIST = ("methodist",)
COURSE_STATUSES = ("draft", "published", "archived")
COURSE_SQL = ("SELECT c.id, c.title, c.price, c.loyalty_points, c.status, c.max_students, c.study_plan_id, "
              "sp.title AS study_plan, sp.discipline, "
              "(SELECT count(*) FROM lessons l WHERE l.course_id = c.id) AS lessons_count "
              "FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id")


@api("GET", "/methodist/study-plans", "Учебные планы", roles=METHODIST)
def methodist_plans():
    return items(rows("SELECT id, title, discipline, methodist_id, archived_at FROM study_plans ORDER BY id"))


@api("GET", "/methodist/courses", "Курсы", roles=METHODIST)
def methodist_courses():
    return items(rows(COURSE_SQL + " ORDER BY c.id"))


def _course_fields(data, partial):
    out = {}
    if not partial or "title" in data:
        out["title"] = field(data, "title", str)
    if not partial or "price" in data:
        out["price"] = field(data, "price", float, required=not partial, default=0)
    if not partial or "loyalty_points" in data:
        out["loyalty_points"] = field(data, "loyalty_points", int, required=False, default=0)
    if partial and "status" in data:
        st = field(data, "status", str)
        if st not in COURSE_STATUSES:
            raise ApiError(400, "validation_error", "Статус курса: " + ", ".join(COURSE_STATUSES))
        out["status"] = st
    return out


@api("POST", "/methodist/courses", "Создать курс (черновик)", roles=METHODIST, status=201,
     body={"study_plan_id": "integer", "title": "string", "price": "number", "loyalty_points": "integer?"})
def methodist_course_create():
    data = body()
    plan = field(data, "study_plan_id", int)
    f = _course_fields(data, partial=False)
    new_id = one("INSERT INTO courses (study_plan_id, title, price, loyalty_points) VALUES (%s, %s, %s, %s) "
                 "RETURNING id", (plan, f["title"], f["price"], f["loyalty_points"]))["id"]
    return jsonify(one(COURSE_SQL + " WHERE c.id = %s", (new_id,))), 201


@api("PATCH", "/methodist/courses/<int:course_id>", "Изменить курс", roles=METHODIST,
     body={"title": "string?", "price": "number?", "loyalty_points": "integer?", "status": "string?"})
def methodist_course_update(course_id):
    f = _course_fields(body(), partial=True)
    if not f:
        raise ApiError(400, "validation_error", "Нет изменяемых полей")
    sets = ", ".join(f"{k} = %s" for k in f)
    found(one(f"UPDATE courses SET {sets} WHERE id = %s RETURNING id", (*f.values(), course_id)), "Курс")
    return jsonify(one(COURSE_SQL + " WHERE c.id = %s", (course_id,)))


@api("GET", "/methodist/progress", "Успеваемость учеников по курсам", roles=METHODIST)
def methodist_progress():
    return items(rows("SELECT * FROM v_student_progress ORDER BY course_title, student"))


@api("GET", "/methodist/enrollments/<int:enrollment_id>/eligibility", "Право ученика на сертификат",
     roles=METHODIST)
def methodist_eligibility(enrollment_id):
    found(one("SELECT id FROM enrollments WHERE id = %s", (enrollment_id,)), "Зачисление")
    return jsonify(one("SELECT * FROM fn_certificate_eligibility(%s)", (enrollment_id,)))


@api("POST", "/methodist/certificates", "Выдать сертификат", roles=METHODIST,
     body={"enrollment_id": "integer"}, status=201)
def methodist_issue():
    eid = field(body(), "enrollment_id", int)
    res = one("CALL sp_issue_certificate(%s::int, %s::int, NULL)", (eid, g.uid))
    return jsonify(enrollment_id=eid, certificate_no=res["p_certificate_no"]), 201


@api("GET", "/methodist/certificates", "Реестр сертификатов", roles=METHODIST)
def methodist_certificates():
    return items(rows("SELECT * FROM v_certificates_registry ORDER BY issued_at DESC"))


# ===========================================================================
# Администратор (+ обращение к микросервису резервного копирования)
# ===========================================================================
ADMIN = ("admin",)


@api("GET", "/admin/dashboard", "Сводка по платформе", roles=ADMIN)
def admin_dashboard():
    return jsonify(one("SELECT fn_admin_dashboard(%s) AS d", (g.uid,))["d"])


@api("GET", "/admin/users", "Пользователи (ПДн замаскированы)", roles=ADMIN,
     query={"q": "поиск", "role": "код роли", "status": "active|blocked|locked"})
def admin_users():
    return items(rows("SELECT * FROM fn_admin_users(%s::int, %s::text, %s::text, %s::text)",
                      (g.uid, arg("q"), arg("role"), arg("status"))))


def _backup_call(method, path, actor=None, timeout=30):
    url = cfg.BACKUP_SERVICE_URL.rstrip("/") + path
    req = urllib.request.Request(url, method=method, data=b"" if method == "POST" else None,
                                 headers={"Accept": "application/json",
                                          "Authorization": f"Bearer {cfg.BACKUP_SERVICE_TOKEN}"})
    if actor is not None:
        req.add_header("X-Actor-Id", str(actor))
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        try:
            return e.code, json.loads(e.read().decode("utf-8"))
        except ValueError:
            return e.code, {"error": {"code": "backup_service_error", "message": f"HTTP {e.code}"}}
    except (urllib.error.URLError, TimeoutError, ConnectionError, ValueError) as e:
        raise ApiError(502, "backup_service_unavailable",
                       f"Сервис резервного копирования недоступен: {getattr(e, 'reason', e)}") from None


def backup_health():
    try:
        return _backup_call("GET", "/health", timeout=3)[1]
    except ApiError:
        return {"status": "unavailable"}


@api("GET", "/admin/services", "Состояние микросервисов", roles=ADMIN)
def admin_services():
    return jsonify(core={"status": "ok", "service": SERVICE, "version": VERSION,
                         "url": request.host_url.rstrip("/")},
                   backup=dict(backup_health(), url=cfg.BACKUP_SERVICE_URL),
                   panel={"url": cfg.PANEL_URL})


@api("GET", "/admin/backups", "Список резервных копий (через микросервис)", roles=ADMIN)
def admin_backups():
    status, data = _backup_call("GET", "/api/v1/backups")
    return jsonify(data), status


@api("POST", "/admin/backups", "Создать резервную копию (через микросервис)", roles=ADMIN, status=201)
def admin_backup_create():
    status, data = _backup_call("POST", "/api/v1/backups", actor=g.uid, timeout=660)
    return jsonify(data), status


# ===========================================================================
# Статистика и отчёты (неделя 8)
#   Расчёты выполняют функции СУБД fn_stat_* (SECURITY DEFINER). Ядро только
#   разбирает период и передаёт его в СУБД; объём данных роли определяет СУБД:
#   преподаватель — свои уроки и курсы, методист — без финансов,
#   администратор — всё. Ученик и родитель — только прогресс (свой / детей).
# ===========================================================================
STAFF = ("teacher", "methodist", "admin")
MANAGERS = ("methodist", "admin")
PROGRESS_ROLES = ("student", "parent", "methodist", "admin")
PERIOD_QUERY = {"from": "дата начала ГГГГ-ММ-ДД (по умолчанию — 12 месяцев назад)",
                "to": "дата конца ГГГГ-ММ-ДД (по умолчанию — сегодня)"}


def default_period(today=None):
    """12 последних календарных месяцев, включая текущий."""
    today = today or date.today()
    if today.month == 12:
        return date(today.year, 1, 1), today
    return date(today.year - 1, today.month + 1, 1), today


def period():
    """Период из параметров from/to (ГГГГ-ММ-ДД)."""
    d_from, d_to = default_period()

    def parse(name, default):
        value = request.args.get(name)
        if value in (None, ""):
            return default
        try:
            return date.fromisoformat(value)
        except ValueError:
            raise ApiError(400, "validation_error",
                           f"Параметр «{name}» должен быть датой в формате ГГГГ-ММ-ДД") from None

    p_from, p_to = parse("from", d_from), parse("to", d_to)
    if p_from > p_to:
        raise ApiError(400, "validation_error", "Начало периода должно быть не позже конца")
    return p_from, p_to


def stat(func, *params):
    marks = ", ".join(["%s"] * len(params))
    return rows(f"SELECT * FROM {func}({marks})", params)


def scores_dist(p, course_id=None):
    return rows("SELECT * FROM fn_stat_score_distribution(%s, %s, %s::int)", (p[0], p[1], course_id))


def with_period(p, data):
    return jsonify(period={"from": p[0], "to": p[1]}, items=data, count=len(data))


@api("GET", "/stats/overview", "Ключевые показатели за период и изменение к предыдущему периоду",
     roles=STAFF, query=PERIOD_QUERY, tag="stats")
def stats_overview():
    p = period()
    return with_period(p, stat("fn_stat_overview", *p))


@api("GET", "/stats/revenue", "Выручка, возвраты и средний чек по месяцам", roles=("admin",),
     query=PERIOD_QUERY, tag="stats")
def stats_revenue():
    p = period()
    return with_period(p, stat("fn_stat_revenue_monthly", *p))


@api("GET", "/stats/enrollments", "Зачисления, сертификаты и возвраты по месяцам", roles=STAFF,
     query=PERIOD_QUERY, tag="stats")
def stats_enrollments():
    p = period()
    return with_period(p, stat("fn_stat_enrollments_monthly", *p))


@api("GET", "/stats/homework", "Сдача домашних заданий по месяцам: в срок, с опозданием, пропуски",
     roles=STAFF, query=PERIOD_QUERY, tag="stats")
def stats_homework():
    p = period()
    return with_period(p, stat("fn_stat_homework_monthly", *p))


@api("GET", "/stats/scores", "Распределение оценок по пятибалльной шкале", roles=STAFF,
     query=dict(PERIOD_QUERY, course_id="integer"), tag="stats")
def stats_scores():
    p = period()
    return with_period(p, scores_dist(p, arg("course_id", int)))


@api("GET", "/stats/courses", "Показатели курсов для записавшихся в периоде", roles=STAFF,
     query=PERIOD_QUERY, tag="stats")
def stats_courses():
    p = period()
    return with_period(p, stat("fn_stat_courses", *p))


@api("GET", "/stats/teachers", "Уроки и проверка работ по преподавателям", roles=STAFF,
     query=PERIOD_QUERY, tag="stats")
def stats_teachers():
    p = period()
    return with_period(p, stat("fn_stat_teachers", *p))


@api("GET", "/stats/funnel", "Воронка обучения: запись → оплата → задания → сертификат", roles=MANAGERS,
     query=PERIOD_QUERY, tag="stats")
def stats_funnel():
    p = period()
    return with_period(p, stat("fn_stat_funnel", *p))


@api("GET", "/stats/loyalty", "Распределение учеников по уровням лояльности", roles=MANAGERS, tag="stats")
def stats_loyalty():
    return items(rows("SELECT * FROM fn_stat_loyalty_levels()"))


@api("GET", "/stats/dashboard", "Все разделы страницы статистики, доступные роли, одним запросом",
     roles=STAFF, query=PERIOD_QUERY, tag="stats")
def stats_dashboard():
    p = period()
    data = {"period": {"from": p[0], "to": p[1]}, "role": g.role,
            "overview": stat("fn_stat_overview", *p),
            "enrollments": stat("fn_stat_enrollments_monthly", *p),
            "homework": stat("fn_stat_homework_monthly", *p),
            "scores": scores_dist(p),
            "courses": stat("fn_stat_courses", *p),
            "teachers": stat("fn_stat_teachers", *p)}
    if g.role == "admin":
        data["revenue"] = stat("fn_stat_revenue_monthly", *p)
    if g.role in MANAGERS:
        data["funnel"] = stat("fn_stat_funnel", *p)
        data["loyalty"] = rows("SELECT * FROM fn_stat_loyalty_levels()")
    return jsonify(data)


@api("GET", "/stats/students/<int:student_id>/progress",
     "Прогресс ученика: курсы, сдача заданий, средний балл и динамика оценок "
     "(ученик — свой, родитель — своих детей)", roles=PROGRESS_ROLES, tag="stats")
def stats_student_progress(student_id):
    return jsonify(student_id=student_id,
                   courses=stat("fn_stat_student_progress", student_id),
                   scores=stat("fn_stat_student_scores", student_id))


# --- отчёты CSV ---------------------------------------------------------------
REPORTS = {
    # имя: (заголовок, роли, функция, [(поле, заголовок столбца)])
    "overview": ("Ключевые показатели", STAFF, "fn_stat_overview",
                 [("title", "Показатель"), ("value", "Значение"), ("prev_value", "Предыдущий период"),
                  ("unit", "Ед.")]),
    "revenue_monthly": ("Выручка по месяцам", ("admin",), "fn_stat_revenue_monthly",
                        [("month", "Месяц"), ("payments", "Оплат"), ("revenue", "Выручка, ₽"),
                         ("refunds", "Возвраты, ₽"), ("net", "Чистая выручка, ₽"), ("avg_check", "Средний чек, ₽")]),
    "enrollments_monthly": ("Зачисления по месяцам", STAFF, "fn_stat_enrollments_monthly",
                            [("month", "Месяц"), ("enrollments", "Зачислений"),
                             ("certificates", "Сертификатов"), ("refunds", "Возвратов")]),
    "homework_monthly": ("Домашние задания по месяцам", STAFF, "fn_stat_homework_monthly",
                         [("month", "Месяц"), ("assigned", "Выдано"), ("on_time", "В срок"),
                          ("late", "С опозданием"), ("missed", "Не сдано"), ("waiting", "Срок не наступил"),
                          ("avg_score", "Средний балл")]),
    "scores": ("Распределение оценок", STAFF, None,
               [("grade", "Оценка"), ("title", "Уровень"), ("score_range", "Баллы"), ("works", "Работ"),
                ("pct", "Доля, %")]),
    "courses": ("Показатели курсов", STAFF, "fn_stat_courses",
                [("title", "Курс"), ("discipline", "Дисциплина"), ("status", "Статус"),
                 ("teachers", "Преподаватели"), ("enrollments", "Зачислений"), ("active", "Учатся"),
                 ("completed", "Завершили"), ("dropped", "Выбыли"), ("revenue", "Выручка, ₽"),
                 ("avg_score", "Средний балл"), ("on_time_pct", "В срок, %"),
                 ("completion_pct", "Доля завершивших, %"), ("certificates", "Сертификатов")]),
    "teachers": ("Показатели преподавателей", STAFF, "fn_stat_teachers",
                 [("teacher_name", "Преподаватель"), ("courses", "Курсов"), ("lessons_planned", "Запланировано"),
                  ("lessons_completed", "Проведено"), ("lessons_cancelled", "Отменено"),
                  ("works_graded", "Проверено работ"), ("works_waiting", "Ждут проверки"),
                  ("avg_score", "Средний балл"), ("on_time_pct", "В срок, %")]),
    "funnel": ("Воронка обучения", MANAGERS, "fn_stat_funnel",
               [("step", "Шаг"), ("title", "Этап"), ("enrollments", "Зачислений"), ("pct", "От записавшихся, %")]),
}


@api("GET", "/reports", "Отчёты, доступные роли (выгрузка в CSV)", roles=STAFF, tag="stats")
def reports_list():
    return items([{"name": n, "title": t, "url": f"/api/v1/reports/{n}.csv"}
                  for n, (t, roles, _f, _c) in REPORTS.items() if g.role in roles])


CSV_STATUS = {"draft": "черновик", "published": "опубликован", "archived": "в архиве"}


def csv_value(v):
    """Значение ячейки для русской локали Excel: десятичная запятая, даты ДД.ММ.ГГГГ."""
    if v is None:
        return ""
    if isinstance(v, (Decimal, float)):
        text = f"{v:f}"
        if "." in text:
            text = text.rstrip("0").rstrip(".")
        return text.replace(".", ",")
    if isinstance(v, datetime):
        return v.strftime("%d.%m.%Y %H:%M")
    if isinstance(v, date):
        return v.strftime("%m.%Y") if v.day == 1 else v.strftime("%d.%m.%Y")
    return str(v)


@api("GET", "/reports/<name>.csv", "Выгрузка отчёта в CSV (UTF-8 с BOM, разделитель «;», для Excel)",
     roles=STAFF, query=PERIOD_QUERY, tag="stats")
def report_csv(name):
    rep = REPORTS.get(name)
    if rep is None:
        raise ApiError(404, "not_found", "Отчёт не найден")
    title, roles, func, columns = rep
    if g.role not in roles:
        raise ApiError(403, "forbidden", "Отчёт недоступен вашей роли")
    p = period()
    data = stat(func, *p) if func else scores_dist(p)
    db().execute("CALL sp_stat_log_report(%s, %s, %s, %s)", (name, p[0], p[1], len(data)))
    buf = io.StringIO()
    out = csv.writer(buf, delimiter=";", lineterminator="\r\n")
    out.writerow([f"{title} за период {p[0]:%d.%m.%Y} – {p[1]:%d.%m.%Y}"])
    out.writerow([c[1] for c in columns])
    for r in data:
        out.writerow([csv_value(CSV_STATUS.get(r.get(c[0]), r.get(c[0])) if c[0] == "status" else r.get(c[0]))
                      for c in columns])
    filename = f"report_{name}_{p[0]:%Y%m%d}_{p[1]:%Y%m%d}.csv"
    return Response("﻿" + buf.getvalue(), mimetype="text/csv; charset=utf-8",
                    headers={"Content-Disposition": f'attachment; filename="{filename}"'})


# ===========================================================================
# OpenAPI, документация, веб-кабинет
# ===========================================================================
TAGS = [("public", "Публичные методы (без входа)"), ("auth", "Вход и профиль"),
        ("student", "Ученик"), ("parent", "Родитель"), ("teacher", "Преподаватель"),
        ("methodist", "Методист"), ("admin", "Администратор"),
        ("stats", "Статистика и отчёты")]
_TYPES = {"string": {"type": "string"}, "integer": {"type": "integer"}, "number": {"type": "number"},
          "date-time": {"type": "string", "format": "date-time"}, "boolean": {"type": "boolean"},
          "array": {"type": "array", "items": {}}, "object": {"type": "object"}}


def openapi_spec():
    paths = {}
    for r in API:
        path = re.sub(r"<(?:\w+:)?(\w+)>", r"{\1}", r["path"])
        op = {"tags": [r["tag"]], "summary": r["summary"], "operationId": f"{r['method']}_{path}",
              "responses": {str(r["status"]): {"description": "Успешно"},
                            "default": {"description": "Ошибка",
                                        "content": {"application/json": {
                                            "schema": {"$ref": "#/components/schemas/Error"}}}}}}
        params = [{"name": p, "in": "path", "required": True,
                   "schema": {"type": "integer" if f"int:{p}" in r["path"] else "string"}}
                  for p in re.findall(r"\{(\w+)\}", path)]
        params += [{"name": k, "in": "query", "required": False, "description": v,
                    "schema": {"type": "integer" if v == "integer" else "string"}} for k, v in r["query"].items()]
        if params:
            op["parameters"] = params
        if r["body"]:
            props = {k: _TYPES[v.rstrip("?")] for k, v in r["body"].items()}
            req = [k for k, v in r["body"].items() if not v.endswith("?")]
            op["requestBody"] = {"required": True, "content": {"application/json": {
                "schema": {"type": "object", "properties": props, "required": req}}}}
        if r["roles"] is not None:
            op["security"] = [{"bearer": []}]
            op["x-roles"] = list(r["roles"])
            op["responses"]["401"] = {"description": "Нет или недействительный токен"}
            op["responses"]["403"] = {"description": "Роль не имеет доступа (RBAC/RLS)"}
        paths.setdefault("/api/v1" + path, {})[r["method"]] = op
    return {
        "openapi": "3.0.3",
        "info": {"title": "Онлайн-школа — REST API ядра", "version": VERSION,
                 "description": "Ядро платформы онлайн-школы. Токен: POST /api/v1/auth/login, "
                                "далее заголовок Authorization: Bearer <token>."},
        "servers": [{"url": "/"}],
        "tags": [{"name": n, "description": d} for n, d in TAGS],
        "paths": paths,
        "components": {
            "securitySchemes": {"bearer": {"type": "http", "scheme": "bearer"}},
            "schemas": {"Error": {"type": "object", "properties": {"error": {
                "type": "object", "properties": {"code": {"type": "string"}, "message": {"type": "string"}}}}}}},
    }


@app.get("/api/v1/openapi.json")
def openapi_json():
    return jsonify(openapi_spec())


@app.get("/api/docs")
def docs_page():
    return send_from_directory(STATIC_DIR, "docs.html")


@app.get("/")
def cabinet():
    return send_from_directory(STATIC_DIR, "index.html")


@app.get("/static/<path:name>")
def static_files(name):
    return send_from_directory(STATIC_DIR, name, max_age=0)


@app.get("/config.json")
def client_config():
    """Адреса соседних сервисов для веб-кабинета."""
    return jsonify(panel_url=cfg.PANEL_URL, version=VERSION)


def _load_platform():
    """Методы платформы (platform_api.py) регистрируются тем же декоратором @api.

    Модуль загружается по пути из папки ядра: так он работает и при запуске
    из exe, где модули ядра подгружаются из папки проекта."""
    import importlib.util
    import sys
    spec = importlib.util.spec_from_file_location("core_platform_api", BASE_DIR / "platform_api.py")
    module = importlib.util.module_from_spec(spec)
    module.core = sys.modules[__name__]
    spec.loader.exec_module(module)
    return module


platform = _load_platform()


if __name__ == "__main__":
    missing = [r for r, p in cfg.DB_PASSWORDS.items() if not p]
    if missing:
        print("Внимание: не заданы пароли учётных записей СУБД для ролей:", ", ".join(missing))
    print(f"Ядро REST API и веб-кабинет: http://{cfg.HOST}:{cfg.PORT}  (документация: /api/docs)")
    from waitress import serve
    serve(app, host=cfg.HOST, port=cfg.PORT, threads=8)
