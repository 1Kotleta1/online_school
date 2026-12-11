"""Provision the existing schema in a disposable QA database or an empty deployment."""
import argparse
import os
from pathlib import Path

import psycopg
from psycopg import sql

ROOT = Path(__file__).resolve().parents[1]
ROLES = ("guest", "student", "parent", "teacher", "methodist", "admin", "backup")
ROLE_NAMES = {
    "admin": "Администратор", "methodist": "Методист", "teacher": "Преподаватель",
    "student": "Ученик", "parent": "Родитель",
}
DEMO_PASSWORDS = {role: f"{role.title()}#2026" for role in ROLES}
CLOUD_MARKER = "online-school/cloud/1"


def require(name, min_length=1):
    value = os.environ.get(name, "")
    if len(value) < min_length or value.startswith("CHANGE_ME"):
        raise ValueError(f"Задайте {name} длиной от {min_length} символов")
    return value


def role_passwords(cloud=False):
    if cloud:
        return {role: require("SCHOOL_" + role.upper() + "_DB_PASSWORD", 20) for role in ROLES}
    return {role: os.environ.get("SCHOOL_" + role.upper() + "_DB_PASSWORD", DEMO_PASSWORDS[role])
            for role in ROLES}


def week_dirs():
    for number in range(5, 9):
        matches = sorted(ROOT.glob(f"{number} неделя - *"))
        if len(matches) != 1:
            raise RuntimeError(f"Ожидается один каталог недели {number}")
        yield number, matches[0]


def sql_sources(demo):
    names = ["schema", "crud", "views", "procedures"]
    if demo:
        names.insert(1, "seed")
    for name in names:
        yield ROOT / "БД" / (name + ".sql")
    for _, folder in week_dirs():
        for path in sorted((folder / "sql").glob("*.sql")):
            if demo or path.name not in ("02_demo_data.sql", "03_platform_demo.sql"):
                yield path


def initial_admin(conn, email, name, password):
    conn.execute("SELECT fn_validate_password(%s, %s)", (password, email))
    user_id = conn.execute(
        "INSERT INTO users (email, full_name, password_hash, password_changed_at) "
        "VALUES (%s, %s, crypt(%s, gen_salt('bf', 10)), now()) RETURNING id",
        (email, name, password),
    ).fetchone()[0]
    conn.execute(
        "INSERT INTO user_roles (user_id, role_id) SELECT %s, id FROM roles WHERE code = 'admin'",
        (user_id,),
    )


def provision(name, mode):
    cloud = mode == "cloud"
    passwords = role_passwords(cloud)
    if cloud:
        admin = (require("SCHOOL_ADMIN_EMAIL"), require("SCHOOL_ADMIN_NAME"),
                 require("SCHOOL_ADMIN_PASSWORD", 16))
        if len(admin[2].encode("utf-8")) > 72:
            raise ValueError("SCHOOL_ADMIN_PASSWORD должен занимать до 72 байт UTF-8")
    elif mode == "test" and not name.startswith("school_test_"):
        raise ValueError("Для фикстуры требуется имя базы school_test_*")
    # Advisory locks are scoped to the database. Lock a common database for
    # cluster-wide role creation while applying the DDL on a second connection.
    with psycopg.connect(dbname="postgres", connect_timeout=10) as guard:
        guard.execute("SELECT pg_advisory_xact_lock(%s)", (719026,))
        with psycopg.connect(dbname=name, connect_timeout=10) as conn:
            apply_schema(conn, name, cloud, passwords, admin if cloud else None)


def apply_schema(conn, name, cloud, passwords, admin):
    state = conn.execute(
        "SELECT to_regclass('public.users') IS NOT NULL, "
        "shobj_description(oid, 'pg_database') FROM pg_database WHERE datname = current_database()"
    ).fetchone()
    if state[0]:
        if cloud and state[1] == CLOUD_MARKER:
            if not conn.execute(
                "SELECT to_regprocedure('public.fn_api_register(text,text,text,text)') IS NOT NULL"
            ).fetchone()[0]:
                migration = next(path for path in sql_sources(demo=False) if path.name == "02_registration.sql")
                conn.execute(migration.read_text(encoding="utf-8-sig"))
                print("SQL", migration.relative_to(ROOT), flush=True)
            if not conn.execute("SELECT to_regclass('public.enrollment_requests') IS NOT NULL").fetchone()[0]:
                migration = next(path for path in sql_sources(demo=False) if path.name == "03_platform.sql")
                conn.execute(migration.read_text(encoding="utf-8-sig"))
                print("SQL", migration.relative_to(ROOT), flush=True)
            print(f"База {name} готова")
            return
        raise RuntimeError(f"База {name} уже содержит таблицу users")
    if conn.execute("SELECT 1 FROM pg_tables WHERE schemaname = 'public' LIMIT 1").fetchone():
        raise RuntimeError(f"База {name} уже содержит пользовательские таблицы")
    existing = {row[0] for row in conn.execute(
        "SELECT rolname FROM pg_roles WHERE rolname = ANY(%s)", ([f"os_{r}" for r in ROLES],)
    )}
    if cloud and existing:
        raise RuntimeError("Для первого облачного запуска нужен отдельный кластер без ролей os_*")
    for path in sql_sources(demo=not cloud):
        statement = path.read_text(encoding="utf-8-sig")
        if path.name == "02_demo_data.sql":
            statement = "\n".join(line for line in statement.splitlines()
                                  if line not in ("BEGIN;", "COMMIT;"))
        conn.execute(statement)
        if cloud and path.name == "schema.sql":
            with conn.cursor() as cursor:
                cursor.executemany("INSERT INTO roles (code, name) VALUES (%s, %s)", ROLE_NAMES.items())
        print("SQL", path.relative_to(ROOT), flush=True)
    for role, password in passwords.items():
        identifier = f"os_{role}"
        if identifier not in existing:
            conn.execute(sql.SQL("ALTER ROLE {} PASSWORD {}").format(
                sql.Identifier(identifier), sql.Literal(password)))
    if cloud:
        initial_admin(conn, *admin)
        conn.execute(sql.SQL("COMMENT ON DATABASE {} IS {}").format(
            sql.Identifier(name), sql.Literal(CLOUD_MARKER)))
    print(f"База {name} готова")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    # demo — схема и демонстрационные данные в любой пустой базе (образ Render)
    parser.add_argument("--mode", choices=("cloud", "test", "demo"), required=True)
    parser.add_argument("--database", default=os.getenv("PGDATABASE", "online_school"))
    args = parser.parse_args()
    provision(args.database, args.mode)


if __name__ == "__main__":
    main()
