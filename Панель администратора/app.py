"""
Панель администратора платформы онлайн-школы (Flask + PostgreSQL).

Принципы безопасности:
  * вход — через fn_authenticate (bcrypt, блокировка после 5 попыток),
    в панель допускаются только пользователи с ролью admin;
  * подключение к БД под ролью os_admin (группа school_admin) — без прав
    на прямое изменение таблиц: все операции идут через функции
    SECURITY DEFINER из 06_admin_api.sql, которые повторно проверяют роль
    и пишут журнал аудита;
  * перед каждым запросом в сеанс БД передаётся app.user_id — триггеры
    аудита фиксируют, какой администратор выполнил изменение;
  * CSRF-токен для всех POST-запросов, cookie HttpOnly + SameSite=Strict,
    тайм-аут сеанса, заголовки CSP / X-Frame-Options / no-store;
  * параметризованные запросы (psycopg) — защита от SQL-инъекций.

Запуск: run_panel.bat (или python app.py) -> http://127.0.0.1:5000
"""
from pathlib import Path

import csv
import io
import json
import re
import secrets
import time
from datetime import date, datetime, timezone
from decimal import Decimal
from functools import wraps

import psycopg
from flask import (Flask, Response, abort, flash, g, redirect, render_template, request, send_from_directory,
                   session, url_for)
from psycopg.rows import dict_row

import backup_client
import data_exchange
from config import Config

app = Flask(__name__)
app.config.from_object(Config)
cfg = Config()
SCHOOL_STATIC = Path(__file__).resolve().parent.parent / "Ядро API" / "static"


@app.get("/school-ui/<any(school.css,school.js):name>")
def school_asset(name):
    return send_from_directory(SCHOOL_STATIC, name)


@app.get("/school-ui/art/<any('panel-users.svg','panel-programs.svg','panel-backups.svg','panel-stats.svg'):name>")
def school_art(name):
    return send_from_directory(SCHOOL_STATIC / "art", name)


ROLE_NAMES = {"admin": "Администратор", "methodist": "Методист", "teacher": "Преподаватель",
              "student": "Ученик", "parent": "Родитель"}
PAGE_SIZE = 50


# ---------------------------------------------------------------------------
# Подключение к БД
# ---------------------------------------------------------------------------
def connect():
    params = {k: v for k, v in cfg.dsn().items() if v not in (None, "")}
    return psycopg.connect(autocommit=True, row_factory=dict_row, **params)


def db():
    """Соединение на время HTTP-запроса; app.user_id = текущий администратор."""
    if "db" not in g:
        g.db = connect()
        if session.get("uid"):
            g.db.execute("SELECT set_config('app.user_id', %s, false)", (str(session["uid"]),))
    return g.db


@app.teardown_appcontext
def close_db(_exc):
    conn = g.pop("db", None)
    if conn is not None:
        conn.close()


def q(sql, params=None):
    return db().execute(sql, params or ()).fetchall()


def q1(sql, params=None):
    """Одна строка результата; для CALL без INOUT-параметров — None."""
    cur = db().execute(sql, params or ())
    return cur.fetchone() if cur.description else None


def db_error_text(e):
    diag = getattr(e, "diag", None)
    msg = (diag.message_primary if diag and diag.message_primary else str(e)).strip()
    return msg.split("\n")[0]


def run_action(fn, success):
    """Выполняет действие; ошибки СУБД превращаются в сообщение пользователю."""
    try:
        result = fn()
        if success:
            flash(success if not callable(success) else success(result), "ok")
        return result
    except psycopg.Error as e:
        flash(db_error_text(e), "error")
    except backup_client.BackupError as e:
        flash(str(e), "error")
    return None


# ---------------------------------------------------------------------------
# Сеанс, CSRF, заголовки безопасности
# ---------------------------------------------------------------------------
def csrf_token():
    if "csrf" not in session:
        session["csrf"] = secrets.token_urlsafe(32)
    return session["csrf"]


app.jinja_env.globals["csrf_token"] = csrf_token
app.jinja_env.globals["ROLE_NAMES"] = ROLE_NAMES


@app.context_processor
def inject_now():
    return {"now": datetime.now(timezone.utc), "core_api_url": cfg.CORE_API_URL.rstrip("/")}


@app.before_request
def security_checks():
    if request.endpoint in {"static", "school_asset", "school_art"}:
        return None
    if request.method == "POST":
        token = request.form.get("csrf_token", "")
        if not token or not secrets.compare_digest(token, session.get("csrf", "")):
            abort(400, "Неверный CSRF-токен — обновите страницу")
    if session.get("uid"):
        now = time.time()
        if now - session.get("seen", now) > cfg.SESSION_IDLE_MINUTES * 60:
            session.clear()
            flash("Сеанс завершён по тайм-ауту бездействия", "error")
            return redirect(url_for("login"))
        session["seen"] = now
    return None


@app.after_request
def security_headers(resp):
    resp.headers["Content-Security-Policy"] = (
        "default-src 'self'; img-src 'self' data:; style-src 'self'; script-src 'self'; "
        "frame-ancestors 'none'; form-action 'self'")
    resp.headers["X-Frame-Options"] = "DENY"
    resp.headers["X-Content-Type-Options"] = "nosniff"
    resp.headers["Referrer-Policy"] = "no-referrer"
    if request.endpoint != "static":
        resp.headers["Cache-Control"] = "no-store"
    return resp


def login_required(view):
    @wraps(view)
    def wrapper(*args, **kwargs):
        if not session.get("uid"):
            return redirect(url_for("login", next=request.path))
        return view(*args, **kwargs)
    return wrapper


@app.template_filter("dt")
def fmt_dt(value):
    if value is None:
        return "—"
    if isinstance(value, datetime):
        return value.astimezone().strftime("%d.%m.%Y %H:%M:%S")
    if isinstance(value, date):
        return value.strftime("%d.%m.%Y")
    return str(value)


@app.template_filter("size")
def fmt_size(value):
    if value is None:
        return "—"
    value = float(value)
    for unit in ("Б", "КБ", "МБ", "ГБ"):
        if value < 1024:
            return f"{value:.0f} {unit}" if unit == "Б" else f"{value:.1f} {unit}"
        value /= 1024
    return f"{value:.1f} ТБ"


@app.template_filter("money")
def fmt_money(value):
    try:
        return f"{float(value):,.2f} ₽".replace(",", " ")
    except (TypeError, ValueError):
        return "—"


@app.template_filter("pretty")
def fmt_json(value):
    if value is None:
        return ""
    return json.dumps(value, ensure_ascii=False, indent=1, default=str)


# ---------------------------------------------------------------------------
# Вход / выход
# ---------------------------------------------------------------------------
@app.route("/login", methods=["GET", "POST"])
def login():
    if request.method == "POST":
        email = request.form.get("email", "").strip()
        password = request.form.get("password", "")
        try:
            row = q1("SELECT * FROM fn_authenticate(%s, %s)", (email, password))
        except psycopg.Error as e:
            flash("Ошибка подключения к БД: " + db_error_text(e), "error")
            return render_template("login.html", email=email)
        status = row["status"] if row else "invalid"
        if status == "ok" and "admin" in (row["roles"] or []):
            nxt = request.args.get("next", "")
            session.clear()                                 # защита от фиксации сеанса
            session.update(uid=row["user_id"], name=row["full_name"], seen=time.time())
            session.permanent = False
            csrf_token()
            # next — путь внутри панели; script_root учитывает префикс /panel на стенде Render
            return redirect(request.script_root + nxt if nxt.startswith("/") and not nxt.startswith("//")
                            else url_for("dashboard"))
        messages = {
            "ok": "Доступ к панели разрешён только администраторам",
            "locked": "Учётная запись временно заблокирована после неудачных попыток входа",
            "inactive": "Учётная запись отключена",
        }
        flash(messages.get(status, "Неверный email или пароль"), "error")
        return render_template("login.html", email=email)
    return render_template("login.html", email="")


@app.post("/logout")
def logout():
    session.clear()
    flash("Вы вышли из панели", "ok")
    return redirect(url_for("login"))


@app.route("/account", methods=["GET", "POST"])
@login_required
def account():
    if request.method == "POST":
        new = request.form.get("new_password", "")
        if new != request.form.get("new_password2", ""):
            flash("Новые пароли не совпадают", "error")
        else:
            run_action(lambda: q1("SELECT fn_change_password(%s, %s, %s)",
                                  (session["uid"], request.form.get("old_password", ""), new)),
                       "Пароль изменён")
        return redirect(url_for("account"))
    me = q1("SELECT * FROM fn_admin_users(%s) WHERE id = %s", (session["uid"], session["uid"]))
    return render_template("account.html", me=me)


# ---------------------------------------------------------------------------
# Главная
# ---------------------------------------------------------------------------
@app.route("/")
@login_required
def dashboard():
    uid = session["uid"]
    stats = q1("SELECT fn_admin_dashboard(%s) AS d", (uid,))["d"]
    events = q("SELECT * FROM fn_security_events(24)")
    health = q("SELECT * FROM fn_db_health()")
    recent = q("SELECT * FROM v_audit_log ORDER BY id DESC LIMIT 10")
    return render_template("dashboard.html", s=stats, events=events, health=health, recent=recent)


# ---------------------------------------------------------------------------
# Пользователи
# ---------------------------------------------------------------------------
def _users_list(source):
    """Список пользователей с фильтрами, по PAGE_SIZE записей на страницу
    (расшифровка ФИО — fn_decrypt_pii — тоже только для текущей страницы)."""
    f = {k: source.get(k, "") for k in ("q", "role", "status")}
    rows = q("SELECT * FROM fn_admin_users(%s, %s, %s, %s)",
             (session["uid"], f["q"] or None, f["role"] or None, f["status"] or None))
    pages = max(1, (len(rows) + PAGE_SIZE - 1) // PAGE_SIZE)
    try:
        page = min(pages, max(1, int(source.get("page", 1))))
    except (TypeError, ValueError):
        page = 1
    nav = {"total": len(rows), "page": page, "first": (page - 1) * PAGE_SIZE + 1, "pages": pages, "args": {k: v for k, v in f.items() if v}}
    return f, rows[(page - 1) * PAGE_SIZE:page * PAGE_SIZE], nav


@app.route("/users")
@login_required
def users():
    f, rows, nav = _users_list(request.args)
    return render_template("users.html", rows=rows, f=f, pg=nav, revealed={})


@app.post("/users/reveal")
@login_required
def users_reveal():
    """Расшифровка ФИО и телефонов пользователей текущей страницы списка.
    Значения выводятся только в этом ответе (не сохраняются в сессии/cookie),
    каждый просмотр фиксируется в журнале аудита (DECRYPT_PII)."""
    f, rows, nav = _users_list(request.form)
    revealed = {}
    if rows:
        data = run_action(lambda: q("SELECT * FROM fn_decrypt_pii(%s, %s)",
                                    ([r["id"] for r in rows], session["uid"])), None)
        if data:
            revealed = {d["user_id"]: d for d in data}
            flash(f"Расшифровано записей: {len(revealed)}. Каждый просмотр записан в журнал аудита", "ok")
    return render_template("users.html", rows=rows, f=f, pg=nav, revealed=revealed)


@app.route("/users/new", methods=["GET", "POST"])
@login_required
def user_new():
    form = request.form
    if request.method == "POST":
        roles = form.getlist("roles")
        new_id = run_action(
            lambda: q1("SELECT fn_admin_create_user(%s, %s, %s, %s, %s, %s) AS id",
                       (session["uid"], form.get("email", ""), form.get("full_name", ""),
                        form.get("password", ""), form.get("phone", ""), roles))["id"],
            lambda r: f"Пользователь создан (id {r})")
        if new_id:
            return redirect(url_for("user_detail", user_id=new_id))
    return render_template("user_new.html", form=form)


def _get_user(user_id):
    user = q1("SELECT * FROM fn_admin_users(%s) WHERE id = %s", (session["uid"], user_id))
    if not user:
        abort(404)
    return user


@app.route("/users/<int:user_id>")
@login_required
def user_detail(user_id):
    return _render_user_detail(user_id)


def _render_user_detail(user_id, revealed=None):
    """revealed: {'full_name': …, 'phone': …} — расшифрованные значения только для этого ответа."""
    user = _get_user(user_id)
    history = q("""SELECT * FROM v_audit_log
                   WHERE (entity_type IN ('users', 'user_roles') AND entity_id = %s
                          AND action NOT LIKE 'ROW_%%')
                      OR (entity_type = 'users' AND entity_id = %s)
                      OR user_id = %s
                   ORDER BY id DESC LIMIT 40""", (user_id, user_id, user_id))
    teachers = q("SELECT id, full_name FROM fn_admin_users(%s, NULL, 'teacher', 'active') WHERE id <> %s",
                 (session["uid"], user_id))
    archived = q1("SELECT * FROM archive.teachers WHERE user_id = %s AND restored_at IS NULL "
                  "ORDER BY id DESC LIMIT 1", (user_id,))
    return render_template("user_detail.html", u=user, history=history, teachers=teachers,
                           archived=archived, revealed=revealed or {}, all_roles=ROLE_NAMES)


@app.post("/users/<int:user_id>/<action>")
@login_required
def user_action(user_id, action):
    uid, form = session["uid"], request.form
    if action == "block":
        run_action(lambda: q1("CALL sp_admin_set_active(%s, %s, FALSE, %s)", (uid, user_id, form.get("reason"))),
                   "Учётная запись заблокирована")
    elif action == "unblock":
        run_action(lambda: q1("CALL sp_admin_set_active(%s, %s, TRUE, NULL)", (uid, user_id)),
                   "Учётная запись разблокирована")
    elif action == "unlock":
        run_action(lambda: q1("CALL sp_admin_unlock(%s, %s)", (uid, user_id)),
                   "Блокировка после неудачных попыток входа снята")
    elif action == "password":
        if form.get("password") != form.get("password2"):
            flash("Пароли не совпадают", "error")
        else:
            run_action(lambda: q1("CALL sp_admin_reset_password(%s, %s, %s)", (uid, user_id, form.get("password"))),
                       "Пароль сброшен, пользователь должен войти с новым паролем")
    elif action == "grant":
        run_action(lambda: q1("CALL sp_admin_grant_role(%s, %s, %s)", (uid, user_id, form.get("role"))),
                   "Роль назначена")
    elif action == "revoke":
        run_action(lambda: q1("CALL sp_admin_revoke_role(%s, %s, %s)", (uid, user_id, form.get("role"))),
                   "Роль снята")
    elif action in ("phone", "name"):
        # расшифрованное значение показывается только в этом ответе (без сохранения в cookie)
        fn, key, label = {"phone": ("fn_decrypt_phone", "phone", "Телефон расшифрован"),
                          "name": ("fn_decrypt_full_name", "full_name", "ФИО расшифровано")}[action]
        value = run_action(lambda: q1(f"SELECT {fn}(%s, %s) AS v", (user_id, uid))["v"], None)
        if value:
            flash(f"{label}. Факт просмотра записан в журнал аудита", "ok")
            return _render_user_detail(user_id, {key: value})
    elif action == "archive":
        repl = form.get("replacement") or None
        run_action(lambda: q1("CALL sp_archive_teacher(%s, %s, %s, %s, NULL)",
                              (user_id, uid, form.get("reason"), int(repl) if repl else None)),
                   lambda r: f"Преподаватель перенесён в архив, передано уроков: {r['p_transferred']}")
    elif action == "restore":
        run_action(lambda: q1("CALL sp_restore_teacher(%s, %s)", (user_id, uid)),
                   "Преподаватель восстановлен из архива")
    else:
        abort(404)
    return redirect(url_for("user_detail", user_id=user_id))


# ---------------------------------------------------------------------------
# Роли и права
# ---------------------------------------------------------------------------
@app.route("/roles")
@login_required
def roles():
    uid = session["uid"]
    app_roles = q("SELECT * FROM fn_admin_roles(%s)", (uid,))
    privs = q("SELECT * FROM fn_admin_privileges(%s)", (uid,))
    db_roles = sorted({p["db_role"] for p in privs},
                      key=lambda r: ["school_guest", "school_student", "school_parent", "school_teacher",
                                     "school_methodist", "school_admin", "school_backup"].index(r)
                      if r in ("school_guest", "school_student", "school_parent", "school_teacher",
                               "school_methodist", "school_admin", "school_backup") else 99)
    matrix = {}
    for p in privs:
        key = (p["object_type"], p["object_name"])
        matrix.setdefault(key, {})[p["db_role"]] = p["privileges"]
    abbreviations = {"SELECT": "S", "INSERT": "I", "UPDATE": "U", "DELETE": "D", "EXECUTE": "X",
                     "TRUNCATE": "T", "REFERENCES": "R", "TRIGGER": "Tg"}

    def short(text):
        return "".join(abbreviations.get(x.strip(), x.strip()) for x in text.split(","))

    rows = [{"type": k[0], "name": k[1], "cells": {r: short(v) for r, v in cells.items()}}
            for k, cells in sorted(matrix.items())]
    policies = q("SELECT * FROM fn_admin_rls_policies(%s)", (uid,))
    return render_template("roles.html", app_roles=app_roles, db_roles=db_roles, rows=rows, policies=policies)


# ---------------------------------------------------------------------------
# Журнал аудита
# ---------------------------------------------------------------------------
def _audit_filter():
    f = {k: request.args.get(k, "").strip() for k in ("date_from", "date_to", "user", "action", "entity")}
    where, params = [], []
    if f["date_from"]:
        where.append("changed_at >= %s::date")
        params.append(f["date_from"])
    if f["date_to"]:
        where.append("changed_at < %s::date + 1")
        params.append(f["date_to"])
    if f["user"]:
        where.append("(user_email ILIKE %s OR user_name ILIKE %s OR db_user ILIKE %s)")
        params += [f"%{f['user']}%"] * 3
    if f["action"]:
        where.append("action ILIKE %s")
        params.append(f"%{f['action']}%")
    if f["entity"]:
        where.append("entity_type = %s")
        params.append(f["entity"])
    # порядок: по умолчанию сначала новые; значение берётся только из белого списка
    f["order"] = "asc" if request.args.get("order") == "asc" else ""
    return f, (" WHERE " + " AND ".join(where)) if where else "", params


def _audit_order(f):
    return "ORDER BY id ASC" if f["order"] == "asc" else "ORDER BY id DESC"


@app.route("/audit")
@login_required
def audit():
    f, where, params = _audit_filter()
    page = max(1, request.args.get("page", 1, type=int))
    total = q1(f"SELECT COUNT(*) AS n FROM v_audit_log{where}", params)["n"]
    rows = q(f"SELECT * FROM v_audit_log{where} {_audit_order(f)} LIMIT %s OFFSET %s",
             params + [PAGE_SIZE, (page - 1) * PAGE_SIZE])
    entities = [r["entity_type"] for r in q("SELECT DISTINCT entity_type FROM audit_log ORDER BY 1")]
    pages = max(1, (total + PAGE_SIZE - 1) // PAGE_SIZE)
    args = {k: v for k, v in f.items() if v}
    # ссылка-переключатель порядка: те же фильтры, первая страница, противоположный порядок
    toggle = {k: v for k, v in args.items() if k != "order"}
    if f["order"] != "asc":
        toggle["order"] = "asc"
    return render_template("audit.html", rows=rows, f=f, total=total, page=page, pages=pages,
                           entities=entities, args=args, toggle_args=toggle)


@app.route("/audit/export.csv")
@login_required
def audit_export():
    f, where, params = _audit_filter()
    rows = q(f"SELECT * FROM v_audit_log{where} {_audit_order(f)} LIMIT 100000", params)
    buf = io.StringIO()
    w = csv.writer(buf, delimiter=";")
    cols = ["id", "changed_at", "user_id", "user_name", "user_email", "action", "entity_type",
            "entity_id", "old_data", "new_data", "db_user", "client_addr", "txid"]
    w.writerow(cols)
    for r in rows:
        w.writerow([json.dumps(r[c], ensure_ascii=False, default=str) if c in ("old_data", "new_data") and r[c]
                    else ("" if r[c] is None else r[c]) for c in cols])
    name =f"audit_{datetime.now():%Y%m%d_%H%M%S}.csv"
    return Response("﻿" + buf.getvalue(), mimetype="text/csv; charset=utf-8",
                    headers={"Content-Disposition": f"attachment; filename={name}"})


# ---------------------------------------------------------------------------
# Статистика и отчёты (неделя 8)
# Данные считает СУБД: функции fn_stat_* (SECURITY DEFINER, роль вызывающего —
# администратор, поэтому видны и финансовые показатели). Графики строит
# static/charts.js по данным из блока <script type="application/json">.
# ---------------------------------------------------------------------------
STAT_PRESETS = (3, 6, 12, 24)
STAT_MAX_DAYS = 3660
STAT_STATUS = {"draft": "черновик", "published": "опубликован", "archived": "в архиве"}
STAT_STATUS_BADGE = {"draft": "grey", "published": "ok", "archived": "warn"}
STAT_REPORTS = {
    # имя: (заголовок, функция, [(поле, заголовок столбца)]) — имя функции только из этого списка
    "overview": ("Ключевые показатели", "fn_stat_overview",
                 [("title", "Показатель"), ("value", "Значение"), ("prev_value", "Предыдущий период"),
                  ("unit", "Ед.")]),
    "revenue_monthly": ("Выручка по месяцам", "fn_stat_revenue_monthly",
                        [("month", "Месяц"), ("payments", "Оплат"), ("revenue", "Выручка, ₽"),
                         ("refunds", "Возвраты, ₽"), ("net", "Чистая выручка, ₽"), ("avg_check", "Средний чек, ₽")]),
    "enrollments_monthly": ("Зачисления по месяцам", "fn_stat_enrollments_monthly",
                            [("month", "Месяц"), ("enrollments", "Зачислений"),
                             ("certificates", "Сертификатов"), ("refunds", "Возвратов")]),
    "homework_monthly": ("Домашние задания по месяцам", "fn_stat_homework_monthly",
                         [("month", "Месяц"), ("assigned", "Выдано"), ("on_time", "В срок"),
                          ("late", "С опозданием"), ("missed", "Не сдано"), ("waiting", "Срок не наступил"),
                          ("avg_score", "Средний балл")]),
    "scores": ("Распределение оценок", "fn_stat_score_distribution",
               [("grade", "Оценка"), ("title", "Уровень"), ("score_range", "Баллы"), ("works", "Работ"),
                ("pct", "Доля, %")]),
    "courses": ("Показатели курсов", "fn_stat_courses",
                [("title", "Курс"), ("discipline", "Дисциплина"), ("status", "Статус"),
                 ("teachers", "Преподаватели"), ("enrollments", "Зачислений"), ("active", "Учатся"),
                 ("completed", "Завершили"), ("dropped", "Выбыли"), ("revenue", "Выручка, ₽"),
                 ("avg_score", "Средний балл"), ("on_time_pct", "В срок, %"),
                 ("completion_pct", "Доля завершивших, %"), ("certificates", "Сертификатов")]),
    "teachers": ("Показатели преподавателей", "fn_stat_teachers",
                 [("teacher_name", "Преподаватель"), ("courses", "Курсов"), ("lessons_planned", "Запланировано"),
                  ("lessons_completed", "Проведено"), ("lessons_cancelled", "Отменено"),
                  ("works_graded", "Проверено работ"), ("works_waiting", "Ждут проверки"),
                  ("avg_score", "Средний балл"), ("on_time_pct", "В срок, %")]),
    "funnel": ("Воронка обучения", "fn_stat_funnel",
               [("step", "Шаг"), ("title", "Этап"), ("enrollments", "Зачислений"), ("pct", "От записавшихся, %")]),
}


def _months_back(today, months):
    """Первое число месяца, отстоящего на (months - 1) месяцев назад: период из months месяцев."""
    m = today.month - (months - 1)
    return date(today.year + (m - 1) // 12, (m - 1) % 12 + 1, 1)


def _stat_period():
    """Период из параметров from/to (ГГГГ-ММ-ДД); по умолчанию — 12 последних месяцев."""
    today = date.today()
    default = (_months_back(today, 12), today)
    values = []
    for name, dflt in (("from", default[0]), ("to", default[1])):
        raw = request.args.get(name, "").strip()
        try:
            values.append(date.fromisoformat(raw) if raw else dflt)
        except ValueError:
            flash(f"Неверная дата «{raw}» — показан период по умолчанию", "error")
            return default
    if values[0] > values[1]:
        flash("Начало периода позже его окончания — показан период по умолчанию", "error")
        return default
    if (values[1] - values[0]).days > STAT_MAX_DAYS:
        flash("Период не может быть длиннее 10 лет — показан период по умолчанию", "error")
        return default
    return values[0], values[1]


def fmt_num(value, digits=1):
    """Число в русской записи: пробел между разрядами, десятичная запятая."""
    if value is None:
        return "—"
    text = f"{round(float(value), digits):,.{digits}f}".replace(",", " ").replace(".", ",")
    if "," in text:
        text = text.rstrip("0").rstrip(",")
    return text


app.add_template_filter(fmt_num, "num")


@app.template_filter("pct")
def fmt_pct(value):
    return "—" if value is None else fmt_num(value) + " %"


@app.template_filter("dmy")
def fmt_dmy(value):
    return value.strftime("%d.%m.%Y") if value else "—"


def _stat_tile(m):
    """Плитка показателя: значение и изменение к предыдущему периоду той же длины."""
    unit, cur, prev = m["unit"], m["value"], m["prev_value"]

    def fv(v):
        if v is None:
            return "—"
        if unit == "₽":
            return fmt_num(v / 1000000, 2) + " млн ₽" if abs(v) >= 1000000 else fmt_num(v, 0) + " ₽"
        return fmt_num(v) + (" %" if unit == "%" else "")

    tile = {"title": m["title"], "value": fv(cur), "delta": "", "cls": "", "tail": "нет данных за прошлый период"}
    if cur is None or prev is None:
        return tile
    diff = float(cur) - float(prev)
    if diff:
        good = (diff > 0) != (m["metric"] == "refunds")      # рост возвратов — плохо
        tile["cls"] = "good" if good else "bad"
    arrow = "▲" if diff > 0 else "▼" if diff < 0 else "•"
    tile["tail"] = "к прошлому периоду"
    if unit == "%" or m["metric"] == "avg_score":
        tile["delta"] = f"{arrow} {'+' if diff > 0 else ''}{fmt_num(diff)}{' п. п.' if unit == '%' else ''}"
    elif not prev or abs(diff / float(prev)) > 3:
        tile["delta"], tile["tail"] = f"{arrow} было {fv(prev)}", "в прошлом периоде"   # база мала для процентов
    else:
        rel = diff / abs(float(prev)) * 100
        tile["delta"] = f"{arrow} {'+' if rel > 0 else ''}{fmt_num(rel, 0)} %"
    return tile


def _jsonable(rows):
    """Строки для JSON-блока страницы: даты — ГГГГ-ММ-ДД, Decimal — число."""
    out = []
    for r in rows:
        out.append({k: (v.isoformat() if isinstance(v, date) else float(v) if isinstance(v, Decimal) else v)
                    for k, v in r.items()})
    return out


def _stat_rows(name, p):
    func = STAT_REPORTS[name][1]
    return q(f"SELECT * FROM {func}(%s, %s)", p)


@app.route("/stats")
@login_required
def stats():
    p = _stat_period()
    today = date.today()
    presets = [(m, _months_back(today, m).isoformat(), today.isoformat(),
                p == (_months_back(today, m), today)) for m in STAT_PRESETS]
    overview = _stat_rows("overview", p)
    charts = {
        "revenue": _jsonable(_stat_rows("revenue_monthly", p)),
        "enrollments": _jsonable(_stat_rows("enrollments_monthly", p)),
        "homework": _jsonable(_stat_rows("homework_monthly", p)),
        "scores": _jsonable(_stat_rows("scores", p)),
        "funnel": _jsonable(_stat_rows("funnel", p)),
        "loyalty": _jsonable(q("SELECT * FROM fn_stat_loyalty_levels()")),
    }
    return render_template("stats.html", p_from=p[0], p_to=p[1], presets=presets,
                           tiles=[_stat_tile(m) for m in overview], charts=charts,
                           courses=_stat_rows("courses", p), teachers=_stat_rows("teachers", p),
                           reports=[(n, r[0]) for n, r in STAT_REPORTS.items()],
                           status_names=STAT_STATUS, status_badges=STAT_STATUS_BADGE)


def _csv_value(v):
    """Ячейка CSV для русской локали Excel: десятичная запятая, месяц ММ.ГГГГ, дата ДД.ММ.ГГГГ."""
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


@app.route("/stats/export/<name>.csv")
@login_required
def stats_export(name):
    if name not in STAT_REPORTS:
        abort(404)
    title, _func, columns = STAT_REPORTS[name]
    p = _stat_period()
    rows = _stat_rows(name, p)
    q1("CALL sp_stat_log_report(%s, %s, %s, %s)", (name, p[0], p[1], len(rows)))   # запись REPORT_EXPORT в аудит
    buf = io.StringIO()
    out = csv.writer(buf, delimiter=";", lineterminator="\r\n")
    out.writerow([f"{title} за период {p[0]:%d.%m.%Y} – {p[1]:%d.%m.%Y}"])
    out.writerow([c[1] for c in columns])
    for r in rows:
        out.writerow([_csv_value(STAT_STATUS.get(r[c], r[c]) if c == "status" else r[c]) for c, _ in columns])
    filename = f"report_{name}_{p[0]:%Y%m%d}_{p[1]:%Y%m%d}.csv"
    return Response("﻿" + buf.getvalue(), mimetype="text/csv; charset=utf-8",
                    headers={"Content-Disposition": f'attachment; filename="{filename}"'})


# ---------------------------------------------------------------------------
# Резервное копирование
# ---------------------------------------------------------------------------
@app.route("/backups")
@login_required
def backups():
    history = q("SELECT h.*, u.full_name AS author FROM backup_history h "
                "LEFT JOIN users u ON u.id = h.created_by ORDER BY h.id DESC LIMIT 100")
    svc = backup_client.health(cfg)
    try:
        files = backup_client.list_dumps(cfg)
    except backup_client.BackupError as e:
        files = []
        flash(str(e), "error")
    check = session.pop("restore_check", None)
    return render_template("backups.html", history=history, files=files, check=check, cfg=cfg, svc=svc)


@app.post("/backups/create")
@login_required
def backup_create():
    run_action(lambda: backup_client.create_backup(cfg, session["uid"]),
               lambda r: f"Резервная копия {r['name']} создана ({fmt_size(r['size'])})")
    return redirect(url_for("backups"))


@app.post("/backups/check")
@login_required
def backup_check():
    name = request.form.get("name", "")
    res = run_action(lambda: backup_client.restore_check(cfg, name, session["uid"]), None)
    if res is not None:
        session["restore_check"] = {"name": name, "ok": res["ok"], "rows": res["rows"], "error": res["error"]}
        flash("Проверка восстановления пройдена" if res["ok"] else "Проверка восстановления не пройдена",
              "ok" if res["ok"] else "error")
    return redirect(url_for("backups"))


@app.route("/backups/download/<name>")
@login_required
def backup_download(name):
    if not re.fullmatch(r"[a-z0-9_]+_\d{8}_\d{6}\.dump", name):
        abort(404)
    try:
        upstream = backup_client.open_download(cfg, name)
    except backup_client.BackupError:
        abort(404)

    def stream():
        with upstream:
            while chunk := upstream.read(1 << 16):
                yield chunk

    return Response(stream(), mimetype="application/octet-stream",
                    headers={"Content-Disposition": f"attachment; filename={name}",
                             "Content-Length": upstream.headers.get("Content-Length", "")})


# ---------------------------------------------------------------------------
# Обмен данными: экспорт и импорт CSV и SQL
# Таблицы, права, типы и ограничения проверяет СУБД (05_data_exchange.sql):
# fn_data_export выгружает строки, sp_data_import загружает весь файл одной
# инструкцией — при ошибке в любой строке ничего не сохраняется.
# ---------------------------------------------------------------------------
DATA_MODES = {"insert": "только добавить новые строки", "upsert": "добавить новые и обновить существующие"}


def _data_tables():
    return q("SELECT * FROM fn_data_tables(%s)", (session["uid"],))


@app.route("/data")
@login_required
def data_page():
    tables = _data_tables()
    return render_template("data.html", tables=tables, importable=[t for t in tables if t["can_import"]],
                           modes=DATA_MODES, result=session.pop("data_result", None),
                           max_rows=data_exchange.MAX_ROWS, max_mb=data_exchange.MAX_BYTES // (1024 * 1024))


@app.route("/data/export/<table>.<any(csv,sql):fmt>")
@login_required
def data_export(table, fmt):
    meta = next((t for t in _data_tables() if t["table_name"] == table), None)
    if meta is None:
        abort(404)
    rows = [r["fn_data_export"] for r in q("SELECT fn_data_export(%s, %s, %s)", (session["uid"], table, fmt))]
    stamp = f"{datetime.now():%Y%m%d_%H%M%S}"
    if fmt == "csv":
        body, mime = data_exchange.to_csv(meta["columns"], rows), "text/csv; charset=utf-8"
    else:
        body = data_exchange.to_sql(table, meta["columns"], rows, author=session.get("name", ""))
        mime = "application/sql; charset=utf-8"
    return Response(body, mimetype=mime,
                    headers={"Content-Disposition": f'attachment; filename="{table}_{stamp}.{fmt}"'})


@app.post("/data/import")
@login_required
def data_import():
    upload = request.files.get("file")
    table = request.form.get("table", "").strip()
    mode = request.form.get("mode", "insert")
    dry_run = request.form.get("dry_run") == "1"
    if mode not in DATA_MODES:
        abort(400, "Неизвестный режим импорта")
    if not upload or not upload.filename:
        flash("Выберите файл CSV или SQL", "error")
        return redirect(url_for("data_page"))
    name = upload.filename
    try:
        raw = upload.read(data_exchange.MAX_BYTES + 1)
        if name.lower().endswith(".sql"):
            file_table, columns, rows = data_exchange.parse_sql(raw)
            if table and table != file_table:
                raise data_exchange.FormatError(f"Файл содержит строки таблицы {file_table}, а выбрана {table}")
            table, fmt = file_table, "SQL"
        elif name.lower().endswith((".csv", ".txt")):
            if not table:
                raise data_exchange.FormatError("Для CSV-файла выберите таблицу")
            columns, rows = data_exchange.parse_csv(raw)
            fmt = "CSV"
        else:
            raise data_exchange.FormatError("Поддерживаются файлы .csv и .sql")
    except data_exchange.FormatError as e:
        flash(f"Файл {name} не загружен: {e}", "error")
        return redirect(url_for("data_page"))

    conn = db()
    try:
        # проверка без сохранения: та же процедура, затем откат транзакции
        with conn.transaction(force_rollback=dry_run):
            res = q1("CALL sp_data_import(%s, %s, %s::jsonb, %s, NULL, NULL)",
                     (session["uid"], table, json.dumps(rows, ensure_ascii=False), mode))
    except psycopg.Error as e:
        flash(f"Файл {name} не загружен, изменения отменены: {db_error_text(e)}", "error")
        return redirect(url_for("data_page"))
    skipped = len(rows) - res["p_inserted"] - res["p_updated"]
    session["data_result"] = {"file": name, "format": fmt, "table": table, "rows": len(rows), "dry_run": dry_run,
                              "inserted": res["p_inserted"], "updated": res["p_updated"], "skipped": skipped,
                              "columns": ", ".join(columns), "mode": DATA_MODES[mode]}
    flash((f"Проверка пройдена: файл можно загрузить ({fmt}, {len(rows)} строк) — изменения отменены"
           if dry_run else f"Файл {name} загружен в таблицу {table}: добавлено {res['p_inserted']}, "
                           f"обновлено {res['p_updated']}"), "ok")
    return redirect(url_for("data_page"))


# ---------------------------------------------------------------------------
# Архив
# ---------------------------------------------------------------------------
@app.route("/archive")
@login_required
def archive():
    uid = session["uid"]
    policies = q("SELECT * FROM archive.policies ORDER BY entity")
    summary = q("SELECT * FROM fn_archive_summary()")
    teachers = q("SELECT a.*, r.full_name AS replacement_name FROM archive.teachers a "
                 "LEFT JOIN fn_admin_users(%s) r ON r.id = a.replacement_id ORDER BY a.id DESC", (uid,))
    snapshots = q("SELECT id, study_plan_id, title, archived_at, "
                  "jsonb_array_length(snapshot -> 'courses') AS courses FROM archive.study_plan_snapshots "
                  "ORDER BY id DESC")
    old_audit = q("SELECT * FROM archive.audit_log ORDER BY id DESC LIMIT 100")
    active_teachers = q("SELECT id, full_name FROM fn_admin_users(%s, NULL, 'teacher', 'active')", (uid,))
    report = session.pop("archive_report", None)
    return render_template("archive.html", policies=policies, summary=summary, teachers=teachers,
                           snapshots=snapshots, old_audit=old_audit, active_teachers=active_teachers,
                           report=report)


@app.route("/archive/snapshot/<int:snap_id>")
@login_required
def archive_snapshot(snap_id):
    snap = q1("SELECT * FROM archive.study_plan_snapshots WHERE id = %s", (snap_id,))
    if not snap:
        abort(404)
    return render_template("snapshot.html", snap=snap)


@app.post("/archive/policy")
@login_required
def archive_policy():
    entity = request.form.get("entity")
    days = request.form.get("retain_days", type=int)
    enabled = request.form.get("is_enabled") == "on"
    run_action(lambda: q1("UPDATE archive.policies SET retain_days = %s, is_enabled = %s "
                          "WHERE entity = %s RETURNING entity", (days, enabled, entity)),
               "Политика хранения обновлена")
    return redirect(url_for("archive"))


@app.post("/archive/run")
@login_required
def archive_run():
    res = run_action(lambda: q1("CALL sp_run_archive_policy(%s, 1000, NULL)", (session["uid"],)),
                     "Политики архивирования применены")
    if res:
        session["archive_report"] = res["p_report"]
    return redirect(url_for("archive"))


@app.post("/archive/teacher")
@login_required
def archive_teacher():
    tid = request.form.get("teacher_id", type=int)
    repl = request.form.get("replacement", type=int)
    run_action(lambda: q1("CALL sp_archive_teacher(%s, %s, %s, %s, NULL)",
                          (tid, session["uid"], request.form.get("reason"), repl)),
               lambda r: f"Преподаватель перенесён в архив, передано уроков: {r['p_transferred']}")
    return redirect(url_for("archive"))


@app.post("/archive/restore/<int:user_id>")
@login_required
def archive_restore(user_id):
    run_action(lambda: q1("CALL sp_restore_teacher(%s, %s)", (user_id, session["uid"])),
               "Преподаватель восстановлен из архива")
    return redirect(url_for("archive"))


# ---------------------------------------------------------------------------
# Шифрование и безопасность
# ---------------------------------------------------------------------------
@app.route("/security")
@login_required
def security():
    keys = q("SELECT * FROM fn_encryption_status()")
    logins = q("SELECT * FROM v_audit_log WHERE action LIKE 'LOGIN%%' ORDER BY id DESC LIMIT 30")
    locked = q("SELECT * FROM fn_admin_users(%s, NULL, NULL, 'locked')", (session["uid"],))
    decrypts = q("SELECT * FROM v_audit_log WHERE action LIKE 'DECRYPT\\_%%' ORDER BY id DESC LIMIT 20")
    return render_template("security.html", keys=keys, logins=logins, locked=locked, decrypts=decrypts)


@app.post("/security/rotate")
@login_required
def security_rotate():
    run_action(lambda: q1("CALL sp_rotate_encryption_key(%s, NULL)", (session["uid"],)),
               lambda r: f"Ключ шифрования заменён, перешифровано записей: {r['p_reencrypted']}")
    return redirect(url_for("security"))


# ---------------------------------------------------------------------------
# Мониторинг
# ---------------------------------------------------------------------------
@app.route("/monitoring")
@login_required
def monitoring():
    min_ms = request.args.get("min_ms", 0, type=float)
    health = q("SELECT * FROM fn_db_health()")
    slow = q("SELECT * FROM fn_slow_queries(%s::numeric, 25)", (min_ms,))
    tables = q("SELECT * FROM fn_table_stats()")
    sessions = q("SELECT * FROM fn_active_sessions()")
    return render_template("monitoring.html", health=health, slow=slow, tables=tables,
                           sessions=sessions, min_ms=min_ms)


@app.post("/monitoring/reset")
@login_required
def monitoring_reset():
    run_action(lambda: q1("CALL sp_reset_query_stats(%s)", (session["uid"],)),
               "Статистика запросов сброшена — начат новый период наблюдения")
    return redirect(url_for("monitoring"))


# ---------------------------------------------------------------------------
@app.errorhandler(psycopg.OperationalError)
def db_unavailable(e):
    return render_template("error.html", title="База данных недоступна", message=db_error_text(e)), 503


@app.errorhandler(psycopg.Error)
def db_error(e):
    """Любая непредусмотренная ошибка СУБД — понятная страница вместо 500."""
    app.logger.exception("Ошибка СУБД")
    return render_template("error.html", title="Ошибка базы данных", message=db_error_text(e)), 500


@app.errorhandler(413)
def too_large(_e):
    flash(f"Файл слишком большой: можно загрузить до {data_exchange.MAX_BYTES // (1024 * 1024)} МБ", "error")
    return redirect(url_for("data_page") if session.get("uid") else url_for("login"))


@app.errorhandler(400)
@app.errorhandler(404)
def http_error(e):
    return render_template("error.html", title=f"Ошибка {e.code}", message=e.description), e.code


if __name__ == "__main__":
    print(f"Панель администратора: http://{cfg.HOST}:{cfg.PORT}  (БД {cfg.DB_NAME} на {cfg.DB_HOST}:{cfg.DB_PORT})")
    app.run(host=cfg.HOST, port=cfg.PORT, debug=False)
