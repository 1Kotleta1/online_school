"""Start the existing WSGI applications in containers."""
import argparse
import importlib
import os
import sys

from waitress import serve

from db import ROOT, require


def db_password(role):
    return require(f"SCHOOL_{role.upper()}_DB_PASSWORD", 20)


def app_settings(target):
    backup_url = os.getenv("SCHOOL_BACKUP_URL", "http://backup:5002")
    token = require("SCHOOL_BACKUP_TOKEN", 32)
    if target == "core":
        roles = ("guest", "student", "parent", "teacher", "methodist", "admin")
        settings = {f"CORE_API_DB_{role.upper()}_PASSWORD": db_password(role) for role in roles}
        settings.update(CORE_API_SECRET_KEY=require("SCHOOL_CORE_SECRET", 32),
                        CORE_API_BACKUP_URL=backup_url, CORE_API_BACKUP_TOKEN=token,
                        CORE_API_PANEL_URL=os.getenv("SCHOOL_PANEL_URL", "http://127.0.0.1:5000"))
        return "Ядро API", "core_api", 5001, 8, "CORE_API_DB_", settings
    if target == "panel":
        settings = dict(PANEL_SECRET_KEY=require("SCHOOL_PANEL_SECRET", 32),
                        PANEL_BACKUP_SERVICE_URL=backup_url, PANEL_BACKUP_SERVICE_TOKEN=token,
                        PANEL_CORE_API_URL=os.getenv("SCHOOL_CORE_URL", "http://127.0.0.1:5001"),
                        PANEL_DB_PASSWORD=db_password("admin"))
        return "Панель администратора", "app", 5000, 8, "PANEL_DB_", settings
    settings = dict(BACKUP_SVC_TOKEN=token, BACKUP_SVC_DB_PASSWORD=db_password("backup"),
                    BACKUP_SVC_DIR=os.getenv("SCHOOL_BACKUP_DIR", "/backups"))
    return "Сервис резервного копирования", "backup_api", 5002, 4, "BACKUP_SVC_DB_", settings


def load_app(target):
    """Задать переменные окружения сервиса и импортировать его WSGI-приложение."""
    folder, module, port, threads, db_prefix, settings = app_settings(target)
    common = {"HOST": os.getenv("PGHOST", "db"), "PORT": os.getenv("PGPORT", "5432"),
              "NAME": os.getenv("PGDATABASE", "online_school")}
    os.environ.update({db_prefix + k: v for k, v in common.items()})
    os.environ.update(settings)
    sys.path.insert(0, str(ROOT / folder))
    return importlib.import_module(module).app, port, threads


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("service", choices=("core", "panel", "backup"))
    parser.add_argument("--host", default="0.0.0.0")
    args = parser.parse_args()
    application, port, threads = load_app(args.service)
    serve(application, host=args.host, port=port, threads=threads)


if __name__ == "__main__":
    main()
