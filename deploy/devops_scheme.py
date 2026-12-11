"""Схема DevOps-конвейера: Git -> GitHub -> GitHub Actions -> Render (deploy/devops_scheme.png)."""
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import FancyBboxPatch

OUT = Path(__file__).with_name("devops_scheme.png")
STYLE = {
    "dev":    ("#FFF6DB", "#8A6A12"),
    "git":    ("#D6E9F7", "#1F4E79"),
    "ci":     ("#D4F5E3", "#1B7A43"),
    "deploy": ("#F8D7DC", "#8E2430"),
    "run":    ("#E5E7EA", "#56606B"),
    "user":   ("#FCE9CC", "#B07414"),
}

fig, ax = plt.subplots(figsize=(22, 13.5), dpi=150)
ax.set_xlim(0, 220)
ax.set_ylim(0, 135)
ax.axis("off")
plt.rcParams["font.family"] = "DejaVu Sans"


def box(x, y, w, h, kind, title, body="", title_size=13, body_size=10.5):
    face, edge = STYLE[kind]
    ax.add_patch(FancyBboxPatch((x, y), w, h, boxstyle="round,pad=0,rounding_size=1.2",
                                fc=face, ec=edge, lw=2))
    if body:
        ax.text(x + w / 2, y + h - 3.2, title, ha="center", va="top", fontsize=title_size, weight="bold")
        ax.text(x + w / 2, y + h - 8.2, body, ha="center", va="top", fontsize=body_size, linespacing=1.45)
    else:
        ax.text(x + w / 2, y + h / 2, title, ha="center", va="center", fontsize=title_size, weight="bold")


def arrow(x1, y1, x2, y2, color="#56606B", text="", dx=0, dy=1.6, style="-|>", ls="-"):
    ax.annotate("", xy=(x2, y2), xytext=(x1, y1),
                arrowprops=dict(arrowstyle=style, color=color, lw=2.2, ls=ls, mutation_scale=18))
    if text:
        ax.text((x1 + x2) / 2 + dx, (y1 + y2) / 2 + dy, text, ha="center", va="bottom", fontsize=10.5,
                color=color, weight="bold")


ax.text(110, 131, "DevOps-схема: непрерывная интеграция и развёртывание платформы «Вектор»",
        ha="center", va="top", fontsize=19, weight="bold")
ax.text(110, 126.3, "Git  →  GitHub  →  GitHub Actions (тесты, сборка образов)  →  Render (облачный стенд)",
        ha="center", va="top", fontsize=12.5, color="#555555")

# --- разработка
box(4, 88, 38, 30, "dev", "Разработчик",
    "VS Code, Python 3.13,\nPostgreSQL 17 (локально)\n\nqa/run_tests.py —\nпроверка до коммита")
box(52, 88, 38, 30, "git", "Git (локальный)",
    "git commit\nветка main\n.gitignore: .env, *.exe,\nрезервные копии, отчёты")
box(100, 88, 38, 30, "git", "GitHub",
    "публичный репозиторий\npush / pull request\nсекрет RENDER_DEPLOY_HOOK_URL\nпеременная RENDER_SERVICE_URL")
arrow(42, 103, 52, 103, text="commit")
arrow(90, 103, 100, 103, text="git push")

# --- GitHub Actions
ax.add_patch(FancyBboxPatch((3, 26), 140, 55, boxstyle="round,pad=0,rounding_size=1.2",
                            fc="none", ec="#1B7A43", lw=2, ls=(0, (5, 3))))
ax.text(6, 78.5, "GitHub Actions — .github/workflows/test.yml (ubuntu-24.04)", fontsize=13, weight="bold",
        color="#1B7A43", va="top")
box(7, 33, 42, 40, "ci", "postgres-tests",
    "служба postgres:17 +\npg_stat_statements\n\ndocker build Dockerfile\n\nqa/run_tests.py:\nSQL недель 5–8, ядро,\nпанель, сервис копий,\nконкурентность, pgbench")
box(55, 33, 42, 40, "ci", "render-image",
    "docker build\ndeploy/Dockerfile.render\n\nrender.py build:\ninitdb, схема и\nдемонстрационные данные\n\nsmoke-тест контейнера:\n/api/v1/health, /panel/login")
box(103, 33, 36, 40, "deploy", "deploy",
    "needs: оба задания\nтолько ветка main\n\ncurl POST\nDeploy Hook\n\nожидание ответа\n/api/v1/health")
arrow(119, 88, 119, 81, color="#1B7A43")
ax.text(117, 84.5, "запуск по push (задания идут параллельно)", fontsize=10.5, color="#1B7A43", ha="right",
        weight="bold", va="center")
# успех обоих заданий -> deploy
for x in (28, 76):
    ax.plot([x, x], [33, 29], color="#1B7A43", lw=2.2)
ax.plot([28, 121], [29, 29], color="#1B7A43", lw=2.2)
arrow(121, 29, 121, 33, color="#1B7A43")
ax.text(98, 29.6, "успех обоих", fontsize=10.5, color="#1B7A43", weight="bold", ha="center", va="bottom")

box(7, 6, 62, 14, "run", "Артефакт school-test-report",
    "протокол проверок, графики нагрузки, журналы", title_size=12, body_size=10.5)
arrow(18, 26, 18, 20)
box(77, 6, 62, 14, "deploy", "Ошибка любой проверки",
    "статус ✗ в GitHub, развёртывание не выполняется", title_size=12, body_size=10.5)
arrow(100, 26, 104, 20, color="#8E2430", ls="--")

# --- Render
ax.add_patch(FancyBboxPatch((150, 26), 66, 92, boxstyle="round,pad=0,rounding_size=1.2",
                            fc="none", ec="#8E2430", lw=2, ls=(0, (5, 3))))
ax.text(153, 115.5, "Render — веб-сервис Docker (Free)", fontsize=13, weight="bold", color="#8E2430", va="top")
ax.text(153, 111, "render.yaml, регион frankfurt, HTTPS", fontsize=10.5, color="#8E2430", va="top")
box(155, 82, 56, 24, "deploy", "Сборка и запуск",
    "образ deploy/Dockerfile.render\nrender.py run: новые пароли ролей\nos_*, ключи сессий, токен сервиса копий")
arrow(139, 60, 155, 92, color="#8E2430")
ax.text(144.5, 74, "Deploy Hook", fontsize=10.5, color="#8E2430", weight="bold", rotation=63,
        ha="center", va="center")
box(155, 33, 56, 44, "run", "Контейнер (один порт $PORT)",
    "waitress + DispatcherMiddleware\n\n/        — личный кабинет, REST API\n/panel/  — панель администратора\n\nсервис копий 127.0.0.1:5002\nPostgreSQL 17  127.0.0.1:5432\n(роли os_*, аудит, pg_stat_statements)")
arrow(183, 82, 183, 77)

box(150, 6, 66, 14, "user", "Пользователи (браузер, HTTPS)",
    "гость, ученик, родитель,\nпреподаватель, методист, администратор", title_size=12, body_size=9.5)
arrow(183, 20, 183, 33, color="#B07414", style="<|-|>")

fig.savefig(OUT, bbox_inches="tight", facecolor="white")
print(OUT)
