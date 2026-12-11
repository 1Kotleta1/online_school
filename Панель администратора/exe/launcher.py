"""
Запускатель платформы (собирается в «Панель_администратора.exe» через build_exe.py).

На компьютере не нужно ничего устанавливать: в .exe находятся Python, Flask, psycopg и
waitress, а всё остальное программа берёт из папки курсового проекта, в которой лежит:
  * код панели администратора, ядра REST API с веб-кабинетом и микросервиса копий
    (папки «Панель администратора», «Ядро API», «Сервис резервного копирования»);
  * SQL-скрипты БД и недель 5–8 вместе с тестами (папка «БД» и папки недель);
  * портативный сервер PostgreSQL 17: «Панель администратора/exe/runtime/pgsql.zip».
Поэтому exe работает на любом компьютере, если лежит внутри папки проекта (в корне или
в любой подпапке), и всегда использует текущую версию кода и скриптов.
SQL и PostgreSQL не встраиваются внутрь exe: такой «самораспаковывающийся» файл
антивирусы удаляют как подозрительный (проверено на общей папке VirtualBox).

При первом запуске:
  1. сервер PostgreSQL распаковывается в %LOCALAPPDATA%\\OnlineSchoolPanel
     (если в пути есть не латинские буквы, то в C:\\ProgramData\\OnlineSchoolPanel);
  2. создаётся кластер (initdb, вход по паролю scram-sha-256, только 127.0.0.1)
     со случайным паролем суперпользователя, который сохраняется в settings.ini;
  3. БД online_school собирается из скриптов (схема, данные, недели 5–8);
  4. запускаются три сервиса: ядро REST API + кабинет (5001), микросервис
     резервного копирования (5002), панель администратора (5000); браузер
     открывается автоматически. Служебный токен между сервисами — в settings.ini.
При следующих запусках выполняется только шаг 4 (и запуск сервера БД).

Параметры командной строки:
  --rebuild   пересоздать БД из скриптов
  --tests     прогнать SQL-тесты недель 5–8 и выйти
  --no-browser  не открывать браузер
"""
import configparser
import ctypes
import hashlib
import http.client
import importlib.machinery
import json
import os
import secrets
import shutil
import socket
import subprocess
import sys
import threading
import time
import traceback
import webbrowser
import zipfile
from pathlib import Path
from urllib.parse import urlsplit

APP_NAME = "OnlineSchoolPanel"
DB_NAME = "online_school"
PANEL_DB_USER, PANEL_DB_PASSWORD = "os_admin", "Admin#2026"      # роли из 02_rbac.sql
BACKUP_DB_PASSWORD = "Backup#2026"                                # os_backup — микросервис копий
# учётные записи ролей для ядра REST API (02_rbac.sql недели 6, os_guest — неделя 7)
ROLE_DB_PASSWORDS = {"guest": "Guest#2026", "student": "Student#2026", "parent": "Parent#2026",
                     "teacher": "Teacher#2026", "methodist": "Methodist#2026", "admin": "Admin#2026"}
APP_LOGIN, APP_PASSWORD = "admin@school.ru", "Admin#2026"        # пользователь приложения
HOST = "127.0.0.1"
CREATE_NO_WINDOW = 0x08000000

# --------------------------------------------------------------------------- пути
FROZEN = getattr(sys, "frozen", False)
PANEL_DIR, CORE_DIR, BACKUP_DIR = "Панель администратора", "Ядро API", "Сервис резервного копирования"
SQL_WEEKS = (5, 6, 7, 8)
if FROZEN:
    sys.dont_write_bytecode = True                  # не засоряем папки проекта __pycache__


def find_project():
    """Корень курсового проекта: папка с exe или ближайшая родительская, в которой есть
    панель, ядро и сервис копий. Можно задать явно переменной окружения OSP_PROJECT."""
    start = Path(os.environ.get("OSP_PROJECT") or (sys.executable if FROZEN else __file__)).resolve()
    for d in (start, *start.parents):
        if ((d / PANEL_DIR / "app.py").is_file() and (d / CORE_DIR / "core_api.py").is_file()
                and (d / BACKUP_DIR / "backup_api.py").is_file()):
            return d
    return None


PROJECT = find_project()
_P = PROJECT or Path(".")
PANEL_SRC, CORE_SRC, BACKUP_SRC = _P / PANEL_DIR, _P / CORE_DIR, _P / BACKUP_DIR
CORE_STATIC = CORE_SRC / "static"
RUNTIME = PANEL_SRC / "exe" / "runtime"              # pgsql.zip + pgsql.json (собирает build_exe.py)


def pick_home() -> Path:
    """Рабочая папка: путь только из латинских символов (psql/initdb не любят кириллицу)."""
    if os.environ.get("OSP_HOME"):
        return Path(os.environ["OSP_HOME"])
    candidates = [
        Path(os.environ.get("LOCALAPPDATA", "")) / APP_NAME if os.environ.get("LOCALAPPDATA") else None,
        Path(os.environ.get("ProgramData", r"C:\ProgramData")) / APP_NAME,
        Path(os.environ.get("SystemDrive", "C:") + "\\") / APP_NAME,
    ]
    for c in candidates:
        if c is None or not str(c).isascii():
            continue
        try:
            c.mkdir(parents=True, exist_ok=True)
            probe = c / ".write_test"
            probe.write_text("ok", encoding="ascii")
            probe.unlink()
            return c
        except OSError:
            continue
    raise RuntimeError("Не найдена папка для данных с латинским путём и правами на запись. "
                       "Задайте её переменной окружения OSP_HOME, например C:\\OnlineSchoolPanel")


HOME = pick_home()
PGSQL = HOME / "pgsql"
PGBIN = PGSQL / "bin"
PGDATA = HOME / "data"
BUILD = HOME / "build"
LOG = HOME / "launcher.log"
SETTINGS = HOME / "settings.ini"


# --------------------------------------------------------------------------- вывод
def _enable_console_colors():
    try:
        k = ctypes.windll.kernel32
        h = k.GetStdHandle(-11)
        mode = ctypes.c_uint32()
        if k.GetConsoleMode(h, ctypes.byref(mode)):
            k.SetConsoleMode(h, mode.value | 0x0004)
    except Exception:
        pass


COLORS = {"ok": "\033[92m", "err": "\033[91m", "warn": "\033[93m", "info": "\033[96m", "": ""}


def say(text="", kind=""):
    color = COLORS.get(kind, "")
    print(f"{color}{text}\033[0m" if color else text, flush=True)
    try:
        with open(LOG, "a", encoding="utf-8") as f:
            f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + text + "\n")
    except OSError:
        pass


def run(args, *, env=None, check=True, capture=True, timeout=None):
    p = subprocess.run([str(a) for a in args], env=env, capture_output=capture, timeout=timeout,
                       creationflags=CREATE_NO_WINDOW)
    out = (p.stdout or b"").decode("utf-8", "replace") if capture else ""
    err = (p.stderr or b"").decode("utf-8", "replace") if capture else ""
    if check and p.returncode != 0:
        raise RuntimeError(f"Команда завершилась с ошибкой ({p.returncode}): {Path(str(args[0])).name}\n"
                           f"{out[-1500:]}\n{err[-1500:]}")
    return p.returncode, out, err


# --------------------------------------------------------------------------- настройки
def load_settings():
    cfg = configparser.ConfigParser()
    if SETTINGS.exists():
        cfg.read(SETTINGS, encoding="utf-8")
    for section in ("server", "panel", "services", "build"):
        if not cfg.has_section(section):
            cfg.add_section(section)
    return cfg


def save_settings(cfg):
    with open(SETTINGS, "w", encoding="utf-8") as f:
        f.write("; Настройки запускателя панели администратора. Пароль суперпользователя\n"
                "; встроенного PostgreSQL сгенерирован случайно при первом запуске.\n")
        cfg.write(f)


def port_free(port):
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        try:
            s.bind((HOST, port))
            return True
        except OSError:
            return False


def find_port(preferred, span=50):
    for p in range(preferred, preferred + span):
        if port_free(p):
            return p
    raise RuntimeError(f"Нет свободного порта в диапазоне {preferred}–{preferred + span}")


# --------------------------------------------------------------------------- PostgreSQL
def damaged_pg_files(manifest):
    """Файлы сервера, которых нет на диске или у которых не тот размер
    (удалил антивирус, пользователь, оборвалась распаковка)."""
    bad = []
    for rel, size in manifest.get("pg_files", {}).items():
        try:
            if (HOME / rel).stat().st_size != size:
                bad.append(rel)
        except OSError:
            bad.append(rel)
    return bad


def collect_sql():
    """Скрипты сборки БД и тесты из папок проекта, в порядке выполнения.
    file — латинское имя копии в рабочей папке (psql не работает с кириллическими путями)."""
    db_dir = next((d for d in PROJECT.iterdir() if d.is_dir() and (d / "schema.sql").is_file()), None)
    if db_dir is None:
        raise RuntimeError(f"В {PROJECT} нет папки со скриптами БД (schema.sql)")
    weeks = {}
    for w in SQL_WEEKS:
        d = next((d for d in PROJECT.iterdir() if d.is_dir() and d.name.startswith(f"{w} ")), None)
        if d is None:
            raise RuntimeError(f"В {PROJECT} нет папки «{w} неделя …» со скриптами")
        weeks[w] = d
    build, tests = [], []

    def add(src: Path, tag: str, bucket: list):
        n = len(build) + len(tests) + 1
        bucket.append({"path": src, "file": f"{n:02d}_{tag}_{src.stem}.sql",
                       "title": src.relative_to(PROJECT).as_posix()})

    for name in ("schema", "seed", "crud", "views", "procedures"):
        add(db_dir / f"{name}.sql", "db", build)
    for w, d in weeks.items():
        for f in sorted((d / "sql").glob("*.sql")):
            add(f, f"w{w}", build)
    for w, d in weeks.items():
        for f in sorted((d / "tests").glob("test_*.sql")):
            add(f, f"t{w}", tests)
    return build, tests


def load_manifest():
    """Список файлов сервера (pgsql.json рядом с pgsql.zip) и скриптов проекта."""
    for f in ("pgsql.zip", "pgsql.json"):
        if not (RUNTIME / f).is_file():
            raise RuntimeError(f"Нет файла {RUNTIME / f} (портативный PostgreSQL). Скопируйте папку "
                               "проекта целиком или выполните python build_exe.py")
    manifest = json.loads((RUNTIME / "pgsql.json").read_text(encoding="utf-8"))
    manifest["build"], manifest["tests"] = collect_sql()
    return manifest


def install_binaries(manifest):
    """Распаковывает портативный PostgreSQL из папки проекта; при каждом запуске докладывает
    недостающие файлы. Интернет для этого не нужен."""
    version = manifest["pg_bundle"]
    marker = PGSQL / "BUNDLE_VERSION"
    if marker.exists() and marker.read_text(encoding="ascii").strip() == version:
        bad = damaged_pg_files(manifest)
        if not bad:
            return manifest
        say(f"Не хватает файлов сервера PostgreSQL: {len(bad)} — восстанавливаю из pgsql.zip …", "warn")
        try:
            with zipfile.ZipFile(RUNTIME / "pgsql.zip") as z:
                for rel in bad:
                    z.extract(rel, HOME)
        except OSError:                             # файл занят — распаковываем всё заново
            stop_server()
            marker.unlink(missing_ok=True)
            return install_binaries(manifest)
        say("  файлы восстановлены", "ok")
        return manifest
    say(f"Распаковка сервера PostgreSQL {version} в {PGSQL} …", "info")
    if PGSQL.exists():
        stop_server()
        shutil.rmtree(PGSQL)
    with zipfile.ZipFile(RUNTIME / "pgsql.zip") as z:
        z.extractall(HOME)
    marker.write_text(version, encoding="ascii")
    say("  готово", "ok")
    return manifest


def superuser_env(cfg):
    env = os.environ.copy()
    env.update({"PGPASSWORD": cfg["server"]["superuser_password"], "PGCLIENTENCODING": "UTF8",
                "PGHOST": HOST, "PGPORT": cfg["server"]["port"], "PGUSER": "postgres"})
    for k in ("PGDATABASE", "PGSERVICE", "PGPASSFILE"):
        env.pop(k, None)
    return env


def init_cluster(cfg):
    if (PGDATA / "PG_VERSION").exists() and cfg["server"].get("superuser_password"):
        return False
    if PGDATA.exists():
        old = HOME / time.strftime("data_old_%Y%m%d_%H%M%S")
        say(f"Найден кластер без настроек — переношу его в {old.name}", "warn")
        PGDATA.rename(old)
    say("Создание кластера PostgreSQL (initdb) …", "info")
    password = secrets.token_urlsafe(24)
    pwfile = HOME / ".pw"
    pwfile.write_text(password, encoding="ascii")
    base = [PGBIN / "initdb.exe", "-D", PGDATA, "-U", "postgres", f"--pwfile={pwfile}",
            "-A", "scram-sha-256", "-E", "UTF8", "--lc-messages=C"]
    try:
        # ICU ru-RU: правильная сортировка и регистронезависимый поиск по кириллице
        code, out, err = run(base + ["--locale-provider=icu", "--icu-locale=ru-RU", "--locale=C"],
                             check=False, timeout=90)
        if code != 0:
            say("  ICU недоступна, используется локаль C", "warn")
            shutil.rmtree(PGDATA, ignore_errors=True)
            run(base + ["--locale=C"], timeout=90)
    finally:
        pwfile.unlink(missing_ok=True)
    with open(PGDATA / "postgresql.conf", "a", encoding="ascii") as f:
        f.write("\n# --- OnlineSchoolPanel ---\n"
                f"listen_addresses = '{HOST}'\n"
                "shared_preload_libraries = 'pg_stat_statements'\n"
                "lc_messages = 'C'\n"
                "max_connections = 50\n")
    cfg["server"]["superuser_password"] = password
    cfg["server"].setdefault("port", "55432")
    cfg["build"]["sql_hash"] = ""
    save_settings(cfg)
    say("  кластер создан", "ok")
    return True


def server_running():
    code, _, _ = run([PGBIN / "pg_ctl.exe", "-D", PGDATA, "status"], check=False)
    return code == 0


def running_port():
    try:
        return int((PGDATA / "postmaster.pid").read_text(encoding="ascii").splitlines()[3])
    except (OSError, IndexError, ValueError):
        return None


def start_server(cfg):
    if server_running():
        port = running_port()
        if port:
            cfg["server"]["port"] = str(port)
        say(f"Сервер PostgreSQL уже запущен (порт {cfg['server']['port']})", "ok")
        return
    port = int(cfg["server"].get("port", "55432"))
    if not port_free(port):
        port = find_port(55432)
    cfg["server"]["port"] = str(port)
    save_settings(cfg)
    say(f"Запуск сервера PostgreSQL на {HOST}:{port} …", "info")
    # вывод не перехватываем: postgres.exe унаследовал бы pipe, и ожидание никогда не закончилось бы
    p = subprocess.run([str(PGBIN / "pg_ctl.exe"), "-D", str(PGDATA), "-l", str(HOME / "postgres.log"),
                        "-w", "-t", "90", "-o", f"-p {port}", "start"],
                       stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                       creationflags=CREATE_NO_WINDOW, timeout=120)
    if p.returncode != 0 or not server_running():
        raise RuntimeError(f"Сервер PostgreSQL не запустился, см. {HOME / 'postgres.log'}")
    say("  сервер запущен", "ok")


def stop_server():
    if (PGBIN / "pg_ctl.exe").exists() and PGDATA.exists() and server_running():
        say("Остановка сервера PostgreSQL …", "info")
        run([PGBIN / "pg_ctl.exe", "-D", PGDATA, "-m", "fast", "-w", "stop"], check=False, timeout=60)


# --------------------------------------------------------------------------- сборка БД
def sql_hash(manifest):
    h = hashlib.sha256()
    for item in manifest["build"]:
        h.update(item["path"].read_bytes())
    return h.hexdigest()[:16]


def psql_file(cfg, item, database=DB_NAME):
    """Скрипт копируется в рабочую папку с латинским путём и выполняется psql -f."""
    BUILD.mkdir(exist_ok=True)
    target = BUILD / item["file"]
    shutil.copyfile(item["path"], target)
    return run([PGBIN / "psql.exe", "-X", "-q", "-d", database, "-v", "ON_ERROR_STOP=1",
                "-P", "pager=off", "-f", target], env=superuser_env(cfg), check=False, timeout=600)


def db_exists(cfg):
    _, out, _ = run([PGBIN / "psql.exe", "-X", "-At", "-d", "postgres", "-c",
                     f"SELECT 1 FROM pg_database WHERE datname = '{DB_NAME}'"],
                    env=superuser_env(cfg), timeout=15)
    return out.strip() == "1"


def apply_registration_migration(cfg, manifest):
    migration = next((item for item in manifest["build"]
                      if item["path"].name == "02_registration.sql"), None)
    if migration is None:
        return
    _, result, _ = run(
        [PGBIN / "psql.exe", "-X", "-At", "-d", DB_NAME, "-c",
         "SELECT to_regprocedure('public.fn_api_register(text,text,text,text)') IS NOT NULL"],
        env=superuser_env(cfg), timeout=15,
    )
    if result.strip() == "t":
        return
    say("Подключаю регистрацию пользователей к существующей БД …", "info")
    code, out, err = psql_file(cfg, migration)
    if code:
        raise RuntimeError("Не удалось обновить регистрацию:\n" + (err or out)[-1600:])
    say("Регистрация доступна", "ok")


def apply_platform_migration(cfg, manifest):
    """Онлайн-школа «Вектор» (заявки, счета, КОР, сертификаты): докатывает скрипты платформы
    на БД, собранную до их появления, не пересоздавая её."""
    scripts = [item for item in manifest["build"]
               if item["path"].name in ("03_platform.sql", "03_platform_demo.sql")]
    if not scripts:
        return
    _, result, _ = run(
        [PGBIN / "psql.exe", "-X", "-At", "-d", DB_NAME, "-c",
         "SELECT to_regclass('public.enrollment_requests') IS NOT NULL"],
        env=superuser_env(cfg), timeout=15,
    )
    if result.strip() == "t":
        return
    say("Подключаю модуль онлайн-школы к существующей БД …", "info")
    for item in scripts:
        code, out, err = psql_file(cfg, item)
        if code:
            raise RuntimeError(f"Не удалось применить {item['title']}:\n" + (err or out)[-1600:])
        say(f"[ OK ] {item['title']}", "ok")
    say("Модуль онлайн-школы доступен", "ok")


def build_database(cfg, manifest):
    say("")
    say(f"Сборка базы данных {DB_NAME} из скриптов курсового проекта …", "info")
    env = superuser_env(cfg)
    run([PGBIN / "psql.exe", "-X", "-q", "-d", "postgres", "-c",
         f"DROP DATABASE IF EXISTS {DB_NAME} WITH (FORCE)"], env=env)
    run([PGBIN / "psql.exe", "-X", "-q", "-d", "postgres", "-c",
         f"CREATE DATABASE {DB_NAME} ENCODING 'UTF8' TEMPLATE template0"], env=env)
    started = time.time()
    for item in manifest["build"]:
        code, out, err = psql_file(cfg, item)
        if code != 0:
            say(f"[FAIL] {item['title']}", "err")
            for line in (out.splitlines()[-10:] + err.splitlines()[-15:]):
                say("       " + line, "err")
            raise RuntimeError(f"Ошибка в скрипте {item['title']}")
        say(f"[ OK ] {item['title']}", "ok")
    cfg["build"]["sql_hash"] = sql_hash(manifest)
    cfg["build"]["built_at"] = time.strftime("%Y-%m-%d %H:%M:%S")
    save_settings(cfg)
    say(f"База данных готова за {time.time() - started:.0f} с", "ok")


def run_tests(cfg, manifest):
    say("")
    say("SQL-тесты недель 5–8 (выполняются в BEGIN … ROLLBACK, данные не меняются)", "info")
    total_ok, failed = 0, 0
    for item in manifest["tests"]:
        code, out, err = psql_file(cfg, item)
        lines = [l for l in (out + "\n" + err).splitlines() if "OK " in l or "FAIL" in l]
        ok = sum(1 for l in lines if "OK " in l and "FAIL" not in l)
        total_ok += ok
        if code != 0:
            failed += 1
            say(f"[FAIL] {item['title']}", "err")
            for line in err.splitlines()[-8:]:
                say("       " + line, "err")
        else:
            say(f"[ OK ] {item['title']}: проверок пройдено — {ok}", "ok")
    say(f"Итого: пройдено проверок {total_ok}, наборов с ошибками {failed}",
        "ok" if failed == 0 else "err")
    return failed == 0


# --------------------------------------------------------------------------- сервисы
class _ProjectSources:
    """Модули панели, ядра и сервиса копий загружаются из папок проекта, а не из копии,
    вшитой в exe (она нужна только для того, чтобы PyInstaller собрал их зависимости).
    Шаблоны и статические файлы Flask находит рядом с модулем, то есть тоже в проекте."""
    NAMES = {"app", "config", "backup_client", "core_api", "backup_api", "backup_core"}

    @classmethod
    def find_spec(cls, name, path=None, target=None):
        if name not in cls.NAMES:
            return None
        return importlib.machinery.PathFinder.find_spec(name, [str(PANEL_SRC), str(CORE_SRC), str(BACKUP_SRC)])


def _pick_port(cfg, section, key, default, taken):
    port = int(cfg[section].get(key, str(default)))
    if port in taken or not port_free(port):
        port = find_port(default)
        while port in taken:
            port = find_port(port + 1)
    cfg[section][key] = str(port)
    taken.add(port)
    return port


def start_services(cfg):
    """Ядро REST API + веб-кабинет, микросервис резервного копирования и панель администратора.

    Три WSGI-приложения со своими портами и учётными записями СУБД; панель и ядро
    обращаются к сервису копий по HTTP со служебным токеном из settings.ini."""
    taken = set()
    core_port = _pick_port(cfg, "services", "core_port", 5001, taken)
    backup_port = _pick_port(cfg, "services", "backup_port", 5002, taken)
    panel_port = _pick_port(cfg, "panel", "port", 5000, taken)
    cfg["panel"].setdefault("secret_key", secrets.token_hex(32))
    cfg["services"].setdefault("core_secret_key", secrets.token_hex(32))
    cfg["services"].setdefault("service_token", secrets.token_urlsafe(32))
    save_settings(cfg)
    (HOME / "backups").mkdir(exist_ok=True)

    db_port = cfg["server"]["port"]
    token = cfg["services"]["service_token"]
    urls = {"core": f"http://{HOST}:{core_port}", "backup": f"http://{HOST}:{backup_port}",
            "panel": f"http://{HOST}:{panel_port}"}
    env = {
        # микросервис резервного копирования (роль os_backup)
        "BACKUP_SVC_DB_HOST": HOST, "BACKUP_SVC_DB_PORT": db_port, "BACKUP_SVC_DB_NAME": DB_NAME,
        "BACKUP_SVC_DB_USER": "os_backup", "BACKUP_SVC_DB_PASSWORD": BACKUP_DB_PASSWORD,
        "BACKUP_SVC_PG_BIN": str(PGBIN), "BACKUP_SVC_DIR": str(HOME / "backups"),
        "BACKUP_SVC_TOKEN": token, "BACKUP_SVC_HOST": HOST, "BACKUP_SVC_PORT": str(backup_port),
        # ядро REST API (учётные записи ролей)
        "CORE_API_DB_HOST": HOST, "CORE_API_DB_PORT": db_port, "CORE_API_DB_NAME": DB_NAME,
        "CORE_API_SECRET_KEY": cfg["services"]["core_secret_key"],
        "CORE_API_BACKUP_URL": urls["backup"], "CORE_API_BACKUP_TOKEN": token,
        "CORE_API_PANEL_URL": urls["panel"], "CORE_API_HOST": HOST, "CORE_API_PORT": str(core_port),
        # панель администратора (роль os_admin)
        "PANEL_DB_HOST": HOST, "PANEL_DB_PORT": db_port, "PANEL_DB_NAME": DB_NAME,
        "PANEL_DB_USER": PANEL_DB_USER, "PANEL_DB_PASSWORD": PANEL_DB_PASSWORD,
        "PANEL_BACKUP_SERVICE_URL": urls["backup"], "PANEL_BACKUP_SERVICE_TOKEN": token,
        "PANEL_CORE_API_URL": urls["core"],
        "PANEL_SECRET_KEY": cfg["panel"]["secret_key"], "PANEL_HOST": HOST, "PANEL_PORT": str(panel_port),
    }
    env.update({f"CORE_API_DB_{r.upper()}_PASSWORD": pw for r, pw in ROLE_DB_PASSWORDS.items()})
    os.environ.update(env)
    for k in ("PGPASSWORD", "PGHOST", "PGPORT", "PGUSER"):
        os.environ.pop(k, None)
    if _ProjectSources not in sys.meta_path:
        sys.meta_path.insert(0, _ProjectSources)
    # импорт после настройки окружения: конфигурация читается при импорте
    import backup_api                               # noqa: E402
    import core_api                                 # noqa: E402
    import app as panel_app                         # noqa: E402
    core_api.STATIC_DIR = CORE_STATIC
    from waitress.server import create_server

    servers = []
    try:
        for name, wsgi, port, threads in (("backup", backup_api.app, backup_port, 4),
                                          ("core", core_api.app, core_port, 8),
                                          ("panel", panel_app.app, panel_port, 8)):
            srv = create_server(wsgi, host=HOST, port=port, threads=threads)
            servers.append(srv)
            threading.Thread(target=srv.run, daemon=True, name=name).start()
    except Exception:
        for srv in reversed(servers):
            srv.close()
        raise
    return servers, urls


def check_http(url, content_type):
    endpoint = urlsplit(url)
    connection = http.client.HTTPConnection(endpoint.hostname, endpoint.port, timeout=2)
    try:
        connection.request("GET", endpoint.path or "/")
        response = connection.getresponse()
        if response.status != 200:
            return f"HTTP {response.status}"
        actual_type = response.getheader("Content-Type", "").split(";", 1)[0]
        return "" if actual_type == content_type else f"получен {actual_type or 'ответ без Content-Type'}"
    except (OSError, http.client.HTTPException) as exc:
        return str(exc) or type(exc).__name__
    finally:
        connection.close()


def wait_for_services(urls, timeout=25):
    pending = {
        urls["backup"] + "/health": "application/json",
        urls["core"] + "/api/v1/health": "application/json",
        urls["core"] + "/": "text/html",
        urls["core"] + "/static/school.css": "text/css",
        urls["panel"] + "/login": "text/html",
        urls["panel"] + "/school-ui/school.css": "text/css",
    }
    say("Проверяю готовность сервисов и оформление страниц …", "info")
    deadline = time.monotonic() + timeout
    while True:
        details = []
        for url, content_type in list(pending.items()):
            reason = check_http(url, content_type)
            if reason:
                details.append(f"{url}: {reason}")
            else:
                del pending[url]
        if not pending:
            return
        if time.monotonic() >= deadline:
            raise RuntimeError("Сервисы не готовы:\n" + "\n".join(details))
        time.sleep(0.25)


def open_browser(url):
    try:
        if webbrowser.open(url, new=2):
            return
    except (OSError, webbrowser.Error):
        pass
    try:
        os.startfile(url)
    except OSError as exc:
        say(f"Браузер не открылся автоматически: {exc}. Адрес страницы: {url}", "warn")


def banner(urls):
    say("")
    say("=" * 70, "info")
    say(f"  Панель администратора:    {urls['panel']}", "ok")
    say(f"  Личный кабинет (ядро):    {urls['core']}", "ok")
    say(f"  REST API, документация:   {urls['core']}/api/docs", "ok")
    say(f"  Сервис резервных копий:   {urls['backup']}/health")
    say(f"  Вход администратора (учебный стенд):  {APP_LOGIN}  /  {APP_PASSWORD}")
    say(f"  Данные и резервные копии:  {HOME}")
    say("-" * 70, "info")
    say("  [O] панель  [K] кабинет  [A] API  [T] SQL-тесты  [R] пересоздать БД  [Q] выход")
    say("  Закрытие этого окна тоже останавливает сервисы и сервер БД.")
    say("=" * 70, "info")


def menu_loop(cfg, manifest, urls):
    import msvcrt
    if not (sys.stdin and sys.stdin.isatty()):      # без консоли (служба, автотест): просто работаем
        threading.Event().wait()
    while True:
        ch = msvcrt.getwch().lower()
        if ch in ("o", "щ"):
            open_browser(urls["panel"])
        elif ch in ("k", "л"):
            open_browser(urls["core"])
        elif ch in ("a", "ф"):
            open_browser(urls["core"] + "/api/docs")
        elif ch in ("t", "е"):
            run_tests(cfg, manifest)
            banner(urls)
        elif ch in ("r", "к"):
            say("Пересоздать БД? Все изменения, сделанные в панели, будут потеряны. [Y/N]", "warn")
            if msvcrt.getwch().lower() in ("y", "н"):
                build_database(cfg, manifest)
            banner(urls)
        elif ch in ("q", "й", "\x1b"):
            return


# --------------------------------------------------------------------------- main
def _console_close_handler():
    """При закрытии окна консоли останавливаем сервер БД корректно."""
    HANDLER = ctypes.WINFUNCTYPE(ctypes.c_bool, ctypes.c_uint32)

    def handler(event):
        if event in (2, 5, 6):                      # CLOSE, LOGOFF, SHUTDOWN
            try:
                stop_server()
            except Exception:
                pass
        return False

    _console_close_handler.ref = HANDLER(handler)   # держим ссылку, иначе её соберёт GC
    ctypes.windll.kernel32.SetConsoleCtrlHandler(_console_close_handler.ref, True)


def main():
    _enable_console_colors()
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:
        pass
    ctypes.windll.kernel32.SetConsoleTitleW("Панель администратора — онлайн-школа")
    args = set(a.lower() for a in sys.argv[1:])
    say("Платформа для онлайн-школы — панель администратора", "info")
    if PROJECT is None:
        raise RuntimeError("Программа должна лежать в папке курсового проекта (рядом с папками "
                           f"«{PANEL_DIR}», «{CORE_DIR}», «{BACKUP_DIR}»). Скопируйте папку проекта "
                           "целиком или укажите её переменной окружения OSP_PROJECT.")
    say(f"Папка проекта: {PROJECT}")
    say(f"Рабочая папка: {HOME}")

    cfg = load_settings()
    manifest = install_binaries(load_manifest())
    fresh = init_cluster(cfg)
    start_server(cfg)
    _console_close_handler()

    current = sql_hash(manifest)
    if fresh or "--rebuild" in args or not db_exists(cfg):
        build_database(cfg, manifest)
    elif cfg["build"].get("sql_hash") != current:
        say("SQL-скрипты отличаются от установленных. Использую существующую БД. "
            "Для пересоздания на учебном стенде нажмите R после запуска.", "warn")

    apply_registration_migration(cfg, manifest)
    apply_platform_migration(cfg, manifest)

    if "--tests" in args:
        ok = run_tests(cfg, manifest)
        stop_server()
        return 0 if ok else 1

    servers, urls = start_services(cfg)
    try:
        wait_for_services(urls)
        banner(urls)
        if "--no-browser" not in args:
            open_browser(urls["panel"])
        try:
            menu_loop(cfg, manifest, urls)
        except KeyboardInterrupt:
            pass
        say("Завершение работы …", "info")
    finally:
        for srv in reversed(servers):
            srv.close()
        stop_server()
    return 0


if __name__ == "__main__":
    try:
        code = main()
    except Exception as exc:                        # показываем ошибку и не закрываем окно сразу
        say("")
        say(f"ОШИБКА: {exc}", "err")
        try:
            with open(LOG, "a", encoding="utf-8") as f:
                f.write(traceback.format_exc())
        except OSError:
            pass
        say(f"Подробности: {LOG}", "warn")
        say(f"Журнал сервера БД: {HOME / 'postgres.log'}", "warn")
        try:
            stop_server()
        except Exception:
            pass
        if sys.stdin and sys.stdin.isatty():
            try:
                input("Нажмите Enter, чтобы закрыть окно …")
            except (EOFError, OSError):
                pass
        code = 1
    sys.exit(code)
