"""
Настройки панели администратора.
Все значения задаются переменными окружения (см. run_panel.bat / README.md),
в коде хранятся только безопасные значения по умолчанию для локального стенда.
"""
import os
import secrets
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent


def _env(name, default=None):
    value = os.environ.get(name)
    return value if value not in (None, "") else default


class Config:
    # --- подключение к БД: роль os_admin (группа school_admin, см. 02_rbac.sql)
    DB_HOST = _env("PANEL_DB_HOST", "localhost")
    DB_PORT = int(_env("PANEL_DB_PORT", "5432"))
    DB_NAME = _env("PANEL_DB_NAME", "online_school")
    DB_USER = _env("PANEL_DB_USER", "os_admin")
    DB_PASSWORD = _env("PANEL_DB_PASSWORD", "")

    # --- резервное копирование выполняет отдельный микросервис (роль os_backup),
    #     панель обращается к нему по HTTP со служебным токеном
    BACKUP_SERVICE_URL = _env("PANEL_BACKUP_SERVICE_URL", "http://127.0.0.1:5002")
    BACKUP_SERVICE_TOKEN = _env("PANEL_BACKUP_SERVICE_TOKEN", "")
    # ссылка на личный кабинет (ядро REST API) в меню панели
    CORE_API_URL = _env("PANEL_CORE_API_URL", "http://127.0.0.1:5001")

    # --- веб-сессия
    SECRET_KEY = _env("PANEL_SECRET_KEY", secrets.token_hex(32))
    SESSION_COOKIE_HTTPONLY = True
    SESSION_COOKIE_SAMESITE = "Strict"
    SESSION_COOKIE_SECURE = _env("PANEL_HTTPS", "0") == "1"
    SESSION_IDLE_MINUTES = int(_env("PANEL_SESSION_MINUTES", "30"))
    MAX_CONTENT_LENGTH = 6 * 1024 * 1024        # загрузка файлов CSV/SQL — до 5 МБ данных

    HOST = _env("PANEL_HOST", "127.0.0.1")
    PORT = int(_env("PANEL_PORT", "5000"))

    def dsn(self, user=None, password=None, dbname=None):
        return {
            "host": self.DB_HOST,
            "port": self.DB_PORT,
            "dbname": dbname or self.DB_NAME,
            "user": user or self.DB_USER,
            "password": password if password is not None else self.DB_PASSWORD,
            "application_name": "school_admin_panel",
            "connect_timeout": 5,
        }
