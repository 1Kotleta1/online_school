"""
Схема для пояснительной записки недели 8 (PNG, 200 dpi) — images/scheme_stats.png:
устройство подсистемы статистики и отчётности (от таблиц БД до графиков и CSV).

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


def box(ax, x, y, w, h, title, lines=(), kind="core", title_size=10.5, line_size=8.4):
    ax.add_patch(FancyBboxPatch((x, y), w, h, boxstyle="round,pad=0.02,rounding_size=0.12",
                                linewidth=1.4, edgecolor=EDGE[kind], facecolor=FILL[kind]))
    ax.text(x + w / 2, y + h - 0.2, title, ha="center", va="top", fontsize=title_size, weight="bold", color=INK)
    for i, line in enumerate(lines):
        ax.text(x + 0.15, y + h - 0.58 - i * 0.29, line, ha="left", va="top", fontsize=line_size, color=INK)


def arrow(ax, p1, p2, text="", color=INK, offset=(0, 0.06), size=8, ls="-", ha="center"):
    ax.add_patch(FancyArrowPatch(p1, p2, arrowstyle="-|>", mutation_scale=13, linewidth=1.2, color=color,
                                 linestyle=ls))
    if text:
        mx, my = (p1[0] + p2[0]) / 2 + offset[0], (p1[1] + p2[1]) / 2 + offset[1]
        ax.text(mx, my, text, ha=ha, va="bottom", fontsize=size, color=MUTED,
                bbox=dict(boxstyle="round,pad=0.15", fc="white", ec="none", alpha=0.9))


def stats_scheme():
    w, h = 13.0, 9.6
    fig, ax = plt.subplots(figsize=(w, h))
    ax.set_xlim(0, w)
    ax.set_ylim(0, h)
    ax.axis("off")

    # клиенты
    box(ax, 0.2, 7.75, 4.6, 1.65, "Веб-кабинет (SPA, charts.js)", [
        "«Статистика», «Отчёты» — администратор,", "методист, преподаватель",
        "«Мой прогресс» — ученик, «Прогресс детей» — родитель", "выгрузка CSV и печать"], "client")
    box(ax, 5.1, 7.75, 3.6, 1.65, "Браузер администратора", [
        "панель: страница «Статистика»", "те же графики (charts.js),", "печать, выгрузка CSV"], "client")
    box(ax, 9.0, 7.75, 3.8, 1.65, "Microsoft Excel", [
        "файлы CSV из кабинета и панели:", "UTF-8 с BOM, разделитель «;»,", "десятичная запятая, месяц ММ.ГГГГ"], "client")

    # сервисы
    box(ax, 0.2, 5.0, 6.1, 2.15, "Ядро: REST API  :5001", [
        "GET /api/v1/stats/overview | revenue | enrollments | homework",
        "     | scores | courses | teachers | funnel | loyalty | dashboard",
        "GET /api/v1/stats/students/{id}/progress",
        "GET /api/v1/reports,  /api/v1/reports/{name}.csv",
        "токен → учётная запись роли (os_admin … os_parent)"], "core", line_size=8.2)
    box(ax, 6.7, 5.0, 6.1, 2.15, "Панель администратора  :5000", [
        "GET /stats?from=…&to=…  (плитки — на сервере,",
        "     данные графиков — блок application/json)",
        "GET /stats/export/{name}.csv",
        "учётная запись os_admin, app.user_id = администратор",
        "CSP: script-src 'self' — только внешние скрипты"], "panel", line_size=8.2)

    # СУБД
    ax.add_patch(FancyBboxPatch((0.2, 0.2), 12.6, 4.15, boxstyle="round,pad=0.02,rounding_size=0.12",
                                linewidth=1.4, edgecolor=EDGE["db"], facecolor="#faf6fe"))
    ax.text(6.5, 4.18, "PostgreSQL 17 — БД online_school", ha="center", va="top", fontsize=11, weight="bold", color=INK)
    box(ax, 0.45, 1.75, 3.9, 2.0, "Контроль доступа", [
        "fn_stat_caller_role() — роль вызывающего:", "  группа school_* + роль пользователя",
        "fn_stat_require(роли) → 42501", "fn_stat_check_period → 22023",
        "fn_stat_student_access(id)"], "svc", line_size=8.1)
    box(ax, 4.55, 1.75, 4.6, 2.0, "Функции fn_stat_*  (SECURITY DEFINER)", [
        "overview, revenue_monthly, enrollments_monthly,", "homework_monthly, score_distribution, courses,",
        "teachers, funnel, loyalty_levels,", "student_progress, student_scores",
        "SET search_path = public, pg_temp"], "db", line_size=8.1)
    box(ax, 9.35, 1.75, 3.2, 2.0, "Журнал выгрузок", [
        "sp_stat_log_report(отчёт,", "  период, строк)", "→ audit_log:", "  действие REPORT_EXPORT"], "svc", line_size=8.1)
    box(ax, 0.45, 0.4, 12.1, 1.1, "Таблицы и индексы", [
        "payments, refunds, enrollments, homework_submissions, lessons, courses, study_plans, certificates, users; fn_loyalty_summary",
        "индексы недели 8: idx_payments_paid_at, idx_enrollments_enrolled_at, idx_hw_deadline, idx_hw_submitted, idx_lessons_teacher …"],
        "db", title_size=10, line_size=8.1)

    # стрелки
    arrow(ax, (2.5, 7.75), (2.5, 7.15), "JSON и CSV (Bearer-токен)", offset=(0.1, -0.08), ha="left")
    arrow(ax, (7.7, 7.75), (7.7, 7.15), "HTML + JSON-блок, CSV", offset=(0.1, -0.08), ha="left")
    arrow(ax, (8.7, 8.57), (9.0, 8.57), "", ls="--", color=MUTED)
    arrow(ax, (3.0, 5.0), (3.0, 4.35), "SELECT * FROM fn_stat_…(с, по)", offset=(0.1, -0.02), ha="left")
    arrow(ax, (9.0, 5.0), (9.0, 4.35), "SELECT … / CALL sp_stat_log_report", offset=(0.1, -0.02), ha="left")
    arrow(ax, (4.55, 2.75), (4.35, 2.75))
    arrow(ax, (9.15, 2.75), (9.35, 2.75))
    arrow(ax, (6.85, 1.75), (6.85, 1.5))
    fig.savefig(OUT / "scheme_stats.png", dpi=200, bbox_inches="tight", facecolor="white")
    plt.close(fig)
    print("  + scheme_stats.png")


if __name__ == "__main__":
    stats_scheme()
