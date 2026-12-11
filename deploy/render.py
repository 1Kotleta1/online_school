"""Демонстрационный стенд «всё в одном контейнере» для бесплатного тарифа Render.

    python deploy/render.py build   — при сборке образа: кластер PostgreSQL 17,
                                      схема и демонстрационные данные (deploy/db.py --mode demo)
    python deploy/render.py run     — при запуске: СУБД, сервис резервного копирования,
                                      ядро REST API и панель администратора на одном порту $PORT

Публичный адрес:  /            — личный кабинет и REST API (/api/v1, /api/docs)
                  /panel/      — панель администратора
Сервис резервного копирования слушает только 127.0.0.1:5002.

Тяжёлая загрузка базы выполняется при сборке, поэтому запуск на 0,1 CPU занимает секунды.
При каждом запуске пароли ролей СУБД, ключи сессий и служебный токен создаются заново
(secrets.token_urlsafe) и нигде не сохраняются. Диск Render бесплатного тарифа не
сохраняется между запусками: после «засыпания» стенд возвращается к демонстрационным данным.
"""
import argparse
import atexit
import os
import secrets
import signal
import subprocess
import sys
import time
from pathlib import Path

import psycopg
from psycopg import sql

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from db import ROLES, ROOT, provision  # noqa: E402

DATA = Path(os.getenv("SCHOOL_PGDATA", "/var/lib/school/pgdata"))
SOCKET_DIR = "/tmp"
DATABASE = "online_school"
SETTINGS = """
# --- демонстрационный стенд Render (512 МБ памяти)
listen_addresses = '127.0.0.1'
port = 5432
unix_socket_directories = '/tmp'
shared_preload_libraries = 'pg_stat_statements'
max_connections = 60
shared_buffers = 48MB
work_mem = 2MB
maintenance_work_mem = 32MB
synchronous_commit = off
log_min_messages = warning
"""


def pg(*args, check=True):
    return subprocess.run(["pg_ctl", "-D", str(DATA), *args], check=check)


def start_postgres():
    pg("-l", "/tmp/postgres.log", "-w", "-t", "120", "start")
    atexit.register(lambda: pg("-m", "fast", "-w", "stop", check=False))


def superuser_env():
    os.environ.update(PGHOST=SOCKET_DIR, PGPORT="5432", PGUSER="postgres", PGDATABASE=DATABASE)
    os.environ.pop("PGPASSWORD", None)


def build():
    if DATA.exists():
        raise SystemExit(f"{DATA} уже существует")
    DATA.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["initdb", "-D", str(DATA), "-U", "postgres", "-E", "UTF8", "--locale=C.UTF-8",
                    "--auth-local=trust", "--auth-host=scram-sha-256"], check=True)
    with open(DATA / "postgresql.conf", "a", encoding="utf-8") as conf:
        conf.write(SETTINGS)
    start_postgres()
    superuser_env()
    with psycopg.connect(dbname="postgres", autocommit=True) as conn:
        conn.execute(sql.SQL("CREATE DATABASE {}").format(sql.Identifier(DATABASE)))
    provision(DATABASE, "demo")
    with psycopg.connect(autocommit=True) as conn:
        conn.execute("VACUUM ANALYZE")
    print("Демонстрационная база собрана в образе")


def rotate_secrets():
    """Новые пароли ролей os_* и ключи приложений на каждый запуск."""
    env = {f"SCHOOL_{role.upper()}_DB_PASSWORD": secrets.token_urlsafe(24) for role in ROLES}
    with psycopg.connect(autocommit=True) as conn:
        for role in ROLES:
            conn.execute(sql.SQL("ALTER ROLE {} PASSWORD {}").format(
                sql.Identifier(f"os_{role}"), sql.Literal(env[f"SCHOOL_{role.upper()}_DB_PASSWORD"])))
    env.update(SCHOOL_BACKUP_TOKEN=secrets.token_urlsafe(32), SCHOOL_CORE_SECRET=secrets.token_urlsafe(32),
               SCHOOL_PANEL_SECRET=secrets.token_urlsafe(32))
    return env


def run():
    start_postgres()
    superuser_env()
    app_env = rotate_secrets()
    backup_dir = Path("/tmp/school-backups")
    backup_dir.mkdir(exist_ok=True)
    port = int(os.getenv("PORT", "10000"))
    # RENDER_EXTERNAL_URL Render задаёт сам (https://<сервис>.onrender.com)
    public = os.getenv("RENDER_EXTERNAL_URL", f"http://127.0.0.1:{port}").rstrip("/")
    os.environ.update(app_env)
    os.environ.update(PGHOST="127.0.0.1", PGPORT="5432", PGDATABASE=DATABASE,
                      SCHOOL_BACKUP_URL="http://127.0.0.1:5002", SCHOOL_BACKUP_DIR=str(backup_dir),
                      SCHOOL_PANEL_URL=public + "/panel/", SCHOOL_CORE_URL=public,
                      PANEL_HTTPS="1" if public.startswith("https://") else "0")
    for name in ("PGUSER", "PGPASSWORD"):
        os.environ.pop(name, None)

    backup = subprocess.Popen([sys.executable, str(HERE / "serve.py"), "backup", "--host", "127.0.0.1"])
    atexit.register(backup.terminate)

    from serve import load_app
    from werkzeug.middleware.dispatcher import DispatcherMiddleware
    from waitress import serve

    core = load_app("core")[0]
    panel = load_app("panel")[0]
    application = DispatcherMiddleware(core, {"/panel": panel})
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    print(f"Стенд запущен: http://0.0.0.0:{port}/ (кабинет), /panel/ (панель администратора)", flush=True)
    # Render завершает HTTPS на своём прокси и передаёт X-Forwarded-*
    serve(application, host="0.0.0.0", port=port, threads=8,
          trusted_proxy="*", trusted_proxy_headers={"x-forwarded-for", "x-forwarded-proto", "x-forwarded-host"},
          clear_untrusted_proxy_headers=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", choices=("build", "run"))
    args = parser.parse_args()
    started = time.monotonic()
    build() if args.command == "build" else run()
    if args.command == "build":
        print(f"Готово за {time.monotonic() - started:.0f} с")


if __name__ == "__main__":
    main()
