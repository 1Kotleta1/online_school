"""
Схемы для пояснительной записки недели 7 (PNG, 200 dpi) — images/*.png.

  scheme_architecture.png  — микросервисная архитектура платформы;
  scheme_sequence.png      — обработка запроса: вход, токен, RBAC/RLS, вызов микросервиса;
  scheme_navigation.png    — схема интерфейса личного кабинета по ролям.

Запуск: pip install matplotlib
        python gen_schemes.py
"""
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
from matplotlib.patches import FancyArrowPatch, FancyBboxPatch  # noqa: E402

OUT = Path(__file__).resolve().parent / "images"
OUT.mkdir(exist_ok=True)
plt.rcParams["font.family"] = "Arial"

INK = "#1d2433"
MUTED = "#5b6475"
FILL = {"client": "#e8eefe", "core": "#dcefe3", "svc": "#fff1d6", "db": "#f1e6fb", "panel": "#e5f3f8"}
EDGE = {"client": "#2f5bea", "core": "#1a7f4b", "svc": "#9a6200", "db": "#7a3fb0", "panel": "#1f7a99"}


def box(ax, x, y, w, h, title, lines=(), kind="core", title_size=11, line_size=8.6):
    ax.add_patch(FancyBboxPatch((x, y), w, h, boxstyle="round,pad=0.02,rounding_size=0.12",
                                linewidth=1.4, edgecolor=EDGE[kind], facecolor=FILL[kind]))
    ax.text(x + w / 2, y + h - 0.22, title, ha="center", va="top", fontsize=title_size, weight="bold", color=INK)
    for i, line in enumerate(lines):
        ax.text(x + 0.15, y + h - 0.62 - i * 0.30, line, ha="left", va="top", fontsize=line_size, color=INK)


def arrow(ax, p1, p2, text="", style="-|>", color=INK, offset=(0, 0.12), size=8.2, ls="-", rad=0.0, ha="center"):
    ax.add_patch(FancyArrowPatch(p1, p2, arrowstyle=style, mutation_scale=13, linewidth=1.2, color=color,
                                 linestyle=ls, connectionstyle=f"arc3,rad={rad}"))
    if text:
        mx, my = (p1[0] + p2[0]) / 2 + offset[0], (p1[1] + p2[1]) / 2 + offset[1]
        ax.text(mx, my, text, ha=ha, va="bottom", fontsize=size, color=MUTED,
                bbox=dict(boxstyle="round,pad=0.15", fc="white", ec="none", alpha=0.9))


def canvas(w, h):
    fig, ax = plt.subplots(figsize=(w, h))
    ax.set_xlim(0, w * 1.0)
    ax.set_ylim(0, h * 1.0)
    ax.axis("off")
    return fig, ax


def save(fig, name):
    fig.savefig(OUT / name, dpi=200, bbox_inches="tight", facecolor="white")
    plt.close(fig)
    print("  +", name)


# ---------------------------------------------------------------------------
def architecture():
    fig, ax = canvas(13, 8.6)
    # клиенты
    box(ax, 0.3, 6.7, 3.6, 1.6, "Веб-кабинет (SPA)", ["HTML + CSS + JavaScript", "ученик, родитель, преподаватель,", "методист, администратор, гость"], "client")
    box(ax, 4.7, 6.7, 3.6, 1.6, "Внешний клиент API", ["мобильное приложение, интеграции,", "curl / Postman", "(OpenAPI 3.0)"], "client")
    box(ax, 9.1, 6.7, 3.6, 1.6, "Браузер администратора", ["серверный HTML (Jinja2)", "сессия + CSRF-токен"], "client")

    # сервисы
    box(ax, 0.3, 3.4, 5.6, 2.6, "Ядро: REST API  :5001", [
        "core_api.py (Flask + waitress)",
        "• вход, токены (HMAC-SHA256), смена роли",
        "• 43 метода: каталог, ученик, родитель,",
        "   преподаватель, методист, администратор",
        "• отдаёт веб-кабинет и /api/docs",
        "• БД: учётная запись роли + app.user_id"], "core")
    box(ax, 9.1, 3.4, 3.6, 2.6, "Панель  :5000", [
        "app.py (Flask)",
        "• пользователи, роли, аудит",
        "• шифрование, архив,",
        "   мониторинг",
        "• БД: os_admin"], "panel")
    box(ax, 6.35, 3.4, 2.35, 2.6, "Сервис копий", [
        ":5002",
        "backup_api.py",
        "• pg_dump",
        "• проверка",
        "   восстановления",
        "• БД: os_backup"], "svc", line_size=8.3)

    # СУБД
    box(ax, 0.3, 0.3, 12.4, 2.4, "PostgreSQL 17 — БД online_school", [], "db")
    roles = [("os_guest", "вход, каталог"), ("os_student", "v_my_*"), ("os_parent", "дети"),
             ("os_teacher", "свои уроки"), ("os_methodist", "курсы"), ("os_admin", "API панели"),
             ("os_backup", "чтение для дампа")]
    for i, (r, d) in enumerate(roles):
        x = 0.55 + i * 1.75
        ax.add_patch(FancyBboxPatch((x, 0.95), 1.55, 0.95, boxstyle="round,pad=0.02,rounding_size=0.08",
                                    linewidth=1, edgecolor=EDGE["db"], facecolor="white"))
        ax.text(x + 0.775, 1.62, r, ha="center", va="center", fontsize=8.6, weight="bold", color=INK)
        ax.text(x + 0.775, 1.25, d, ha="center", va="center", fontsize=7.8, color=MUTED)
    ax.text(6.5, 0.55, "RBAC (группы school_*)  •  RLS по app.user_id  •  SECURITY DEFINER-процедуры  •  pgcrypto  •  аудит",
            ha="center", fontsize=8.6, color=INK)

    # связи
    arrow(ax, (2.1, 6.7), (2.1, 6.0), "HTTPS / JSON\nBearer-токен", offset=(0.15, -0.25), ha="left")
    arrow(ax, (6.5, 6.7), (4.6, 6.0), "REST / JSON", offset=(0.1, -0.15))
    arrow(ax, (10.9, 6.7), (10.9, 6.0), "HTML-формы", offset=(0.15, -0.2), ha="left")
    arrow(ax, (5.9, 4.4), (6.35, 4.4), "", color=EDGE["svc"])
    ax.text(6.12, 4.55, "REST", ha="center", fontsize=7.6, color=EDGE["svc"])
    arrow(ax, (9.1, 4.4), (8.7, 4.4), "", color=EDGE["svc"])
    ax.text(8.9, 4.55, "REST", ha="center", fontsize=7.6, color=EDGE["svc"])
    ax.text(7.40, 3.12, "служебный токен + X-Actor-Id", ha="right", fontsize=7.8, color=EDGE["svc"])
    arrow(ax, (3.1, 3.4), (3.1, 2.7), "SQL (psycopg 3)", offset=(0.15, -0.2), ha="left")
    arrow(ax, (7.52, 3.4), (7.52, 2.7), "pg_dump / SQL", offset=(0.12, -0.2), ha="left")
    arrow(ax, (10.9, 3.4), (10.9, 2.7), "SQL", offset=(0.15, -0.2), ha="left")
    save(fig, "scheme_architecture.png")


# ---------------------------------------------------------------------------
def sequence():
    fig, ax = canvas(13, 9.8)
    cols = [("Веб-кабинет", 1.2, "client"), ("Ядро REST API", 4.6, "core"), ("PostgreSQL", 8.2, "db"),
            ("Сервис копий", 11.5, "svc")]
    top = 9.3
    for name, x, kind in cols:
        ax.add_patch(FancyBboxPatch((x - 1.0, top - 0.45), 2.0, 0.55, boxstyle="round,pad=0.02,rounding_size=0.1",
                                    linewidth=1.3, edgecolor=EDGE[kind], facecolor=FILL[kind]))
        ax.text(x, top - 0.17, name, ha="center", va="center", fontsize=10, weight="bold", color=INK)
        ax.plot([x, x], [0.75, top - 0.45], color="#b8bfcc", linewidth=1, linestyle=(0, (4, 3)))

    X = {c[0]: c[1] for c in cols}
    steps = [
        ("Веб-кабинет", "Ядро REST API", "1. POST /auth/login {email, password}", None),
        ("Ядро REST API", "PostgreSQL", "2. os_guest: fn_authenticate(email, password)", None),
        ("PostgreSQL", "Ядро REST API", "3. status=ok, user_id, roles  (+ аудит LOGIN_OK)", "back"),
        ("Ядро REST API", "Веб-кабинет", "4. 200 {token, role}  — подпись HMAC, срок 1 ч", "back"),
        ("Веб-кабинет", "Ядро REST API", "5. GET /teacher/homework  + Bearer-токен", None),
        ("Ядро REST API", "PostgreSQL", "6. os_teacher; set_config('app.user_id', 3)", None),
        ("Ядро REST API", "PostgreSQL", "7. fn_api_session_valid(3, 'teacher')", None),
        ("Ядро REST API", "PostgreSQL", "8. SELECT … FROM v_my_lesson_homework", None),
        ("PostgreSQL", "Ядро REST API", "9. только работы по урокам преподавателя 3 (RLS)", "back"),
        ("Ядро REST API", "Веб-кабинет", "10. 200 {items, count}", "back"),
        ("Веб-кабинет", "Ядро REST API", "11. POST /admin/backups  (роль «администратор»)", None),
        ("Ядро REST API", "Сервис копий", "12. POST /api/v1/backups   служебный токен, X-Actor-Id: 1", None),
        ("Сервис копий", "PostgreSQL", "13. os_backup: fn_admin_assert, pg_dump", None),
        ("Сервис копий", "Веб-кабинет", "14. 201 {name, size, checksum}  (через ядро)", "back"),
    ]
    y = top - 1.0
    for a, b, text, kind in steps:
        xa, xb = X[a], X[b]
        color = INK if kind is None else MUTED
        ls = "-" if kind is None else (0, (5, 3))
        arrow(ax, (xa, y), (xb, y), "", color=color, ls=ls)
        ax.text(min(xa, xb) + 0.12, y + 0.06, text, ha="left", va="bottom", fontsize=8.3, color=INK)
        y -= 0.53
        if text.startswith("4.") or text.startswith("10."):
            ax.plot([0.1, 12.9], [y + 0.22, y + 0.22], color="#e3e7ee", linewidth=1)
            y -= 0.12
    ax.text(0.1, 0.05, "Сплошная стрелка — запрос, пунктир — ответ. Ошибки: 401 (токен), 403 (RBAC), 404 (скрыто RLS), "
            "422 (бизнес-правило), 502 (сервис копий недоступен).", fontsize=8.2, color=MUTED)
    save(fig, "scheme_sequence.png")


# ---------------------------------------------------------------------------
def navigation():
    fig, ax = canvas(13, 7.6)
    box(ax, 4.9, 6.35, 3.2, 1.0, "Вход  (#/login)", ["email + пароль → токен, выбор роли"], "client", line_size=8.4)
    box(ax, 0.2, 6.35, 4.2, 1.0, "Гость (без входа)", ["каталог курсов • проверка сертификата"], "client", line_size=8.4)
    box(ax, 8.6, 6.35, 4.2, 1.0, "Общее для всех ролей", ["профиль, смена пароля • каталог • сертификат"], "client", line_size=8.2)
    arrow(ax, (4.4, 6.85), (4.9, 6.85))
    arrow(ax, (8.1, 6.85), (8.6, 6.85))

    roles = [
        ("Ученик", ["Расписание", "Домашние задания → «Сдать»", "Мои курсы → право", "   на сертификат", "Сертификаты", "Оплаты"], "core"),
        ("Родитель", ["Мои дети (успеваемость,", "   баллы лояльности)", "Задания детей", "Записать на курс", "   (запись + оплата)", "Оплаты → возврат"], "core"),
        ("Преподаватель", ["Мои уроки + нагрузка", "  → ссылка на видео", "  → «Проведён»", "  → «Выдать ДЗ»", "Проверка работ", "  → оценка, комментарий"], "core"),
        ("Методист", ["Курсы → создать,", "   цена, публикация,", "   архив", "Успеваемость", "   → выдать сертификат", "Реестр сертификатов"], "core"),
        ("Администратор", ["Сводка (дашборд)", "Пользователи (маски ПДн)", "Микросервисы и копии", "  → создать копию", "  → ссылка на панель", ""], "panel"),
    ]
    w, gap = 2.40, 0.15
    for i, (name, items, kind) in enumerate(roles):
        x = 0.2 + i * (w + gap)
        box(ax, x, 2.35, w, 3.1, name, items, kind, title_size=10.5, line_size=8.2)
        arrow(ax, (6.5, 6.35), (x + w / 2, 5.45), "", color="#8a93a6", rad=0.0)
    box(ax, 0.2, 0.3, 12.6, 1.55, "Как страница получает данные", [
        "каждая страница = 1–2 вызова REST API ядра (GET — показать, POST/PUT/PATCH — действие) → обновление страницы;",
        "меню строится по активной роли из токена; недоступный адрес перенаправляет на первую страницу роли;",
        "ошибки API показываются сообщением; 401 — выход на страницу входа."], "db", line_size=8.6)
    save(fig, "scheme_navigation.png")


def mask_screenshot():
    """На снимке панели скрываем путь к временной папке стенда."""
    from PIL import Image, ImageDraw, ImageFont
    p = OUT / "scr_panel_backups.jpg"
    if not p.exists():
        return
    img = Image.open(p).convert("RGB")
    d = ImageDraw.Draw(img)
    d.rectangle((176, 206, 468, 246), fill="white")
    font = ImageFont.truetype("consola.ttf", 10) if Path(r"C:\Windows\Fonts\consola.ttf").exists() else None
    d.text((178, 208), "Папка копий:", fill="#667085", font=ImageFont.truetype("arial.ttf", 11))
    d.text((178, 225), r"C:\Users\…\AppData\Local\OnlineSchoolPanel\backups", fill="#1d2433", font=font)
    img.save(p, quality=92)
    print("  ~ scr_panel_backups.jpg (скрыт путь стенда)")


if __name__ == "__main__":
    architecture()
    sequence()
    navigation()
    mask_screenshot()          # идемпотентно: перерисовывает ту же маску
