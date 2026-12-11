"""Run unit, SQL, integration, security, concurrency and load tests on a fresh QA database."""
import argparse
import csv
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
import time
from uuid import uuid4

import psycopg
from psycopg import sql

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "deploy"))
from db import role_passwords, week_dirs

CHECK = re.compile(r"^\s*(?:NOTICE:\s+)?(OK|FAIL)\s+(.+?)\s*$")


def get_tool(name, pg_bin=None):
    exe = name + (".exe" if os.name == "nt" else "")
    candidate = Path(pg_bin) / exe if pg_bin else None
    result = str(candidate) if candidate and candidate.is_file() else shutil.which(exe)
    if not result:
        raise RuntimeError(f"Не найдена утилита {exe}. Проверьте --pg-bin или PATH.")
    return result


def fixture_env(db, pg_bin, backup_dir):
    env = dict(os.environ, PGDATABASE=db, PYTHONIOENCODING="utf-8",
               PGCLIENTENCODING="UTF8", PYTHONDONTWRITEBYTECODE="1",
               BACKUP_SVC_RESTORE_DB=db + "_restore", BACKUP_SVC_DIR=str(backup_dir),
               BACKUP_SVC_TOKEN=uuid4().hex, CORE_API_SECRET_KEY=uuid4().hex,
               PANEL_SECRET_KEY=uuid4().hex, PANEL_HTTPS="0")
    env.pop("PANEL_SKIP_BACKUP", None)
    env.pop("PANEL_TEST_ADMIN_PASSWORD", None)
    env.update(CORE_API_BACKUP_URL="http://127.0.0.1:9", PANEL_BACKUP_SERVICE_URL="http://127.0.0.1:9")
    role_pw = role_passwords()
    for prefix in ("CORE_API_", "PANEL_", "BACKUP_SVC_"):
        env.update({prefix + "DB_HOST": env.get("PGHOST", "127.0.0.1"),
                    prefix + "DB_PORT": env.get("PGPORT", "5432"), prefix + "DB_NAME": db})
    env.update({f"CORE_API_DB_{role.upper()}_PASSWORD": value for role, value in role_pw.items()})
    env.update(PANEL_DB_USER="os_admin", PANEL_DB_PASSWORD=role_pw["admin"],
               BACKUP_SVC_DB_USER="os_backup", BACKUP_SVC_DB_PASSWORD=role_pw["backup"])
    if pg_bin:
        env["BACKUP_SVC_PG_BIN"] = str(pg_bin)
    return env


def test_sql_command(psql, database):
    return [psql, "-X", "-v", "ON_ERROR_STOP=1", "-P", "pager=off", "-d", database, "-f", "-"]


class Report:
    def __init__(self, path):
        self.path = path
        self.path.mkdir(parents=True, exist_ok=False)
        self.suites = []
        self.checks = []

    def run(self, label, group, cmd, env, source=None, input_bytes=None, timeout=600):
        start = time.monotonic()
        try:
            result = subprocess.run(cmd, input=input_bytes, stdout=subprocess.PIPE,
                                    stderr=subprocess.STDOUT, env=env, cwd=ROOT, timeout=timeout)
            output = result.stdout.decode("utf-8", errors="replace")
            exit_code = result.returncode
        except subprocess.TimeoutExpired as error:
            output = (error.stdout or b"").decode("utf-8", errors="replace") + "\nTIMEOUT\n"
            exit_code = 124
        elapsed = round(time.monotonic() - start, 3)
        rel_source = source.relative_to(ROOT).as_posix() if source else ""
        log = f"{label}.log"
        (self.path / log).write_text(output, encoding="utf-8")
        count = 0
        for line in output.splitlines():
            match = CHECK.match(line)
            if not match and "NOTICE:" in line:
                match = CHECK.match(line.split("NOTICE:", 1)[1])
            if not match:
                continue
            count += 1
            self.checks.append(dict(id=f"{label}-{count:03d}", suite=label, group=group,
                                    source=rel_source, check=match[2],
                                    status="PASS" if match[1] == "OK" else "FAIL", evidence=log))
        self.suites.append(dict(suite=label, group=group, source=rel_source, exit_code=exit_code,
                                duration_s=elapsed, checks=count, evidence=log))
        print(f"{'OK' if exit_code == 0 else 'FAIL'} {label}: {count} checks, {elapsed}s → {log}", flush=True)
        return exit_code == 0

    def save(self):
        with (self.path / "checks.csv").open("w", encoding="utf-8-sig", newline="") as out:
            writer = csv.DictWriter(out, ("id", "suite", "group", "source", "check", "status", "evidence"),
                                    delimiter=";")
            writer.writeheader()
            writer.writerows(self.checks)
        (self.path / "summary.json").write_text(json.dumps({
            "utc": datetime.now(timezone.utc).isoformat(),
            "checks": len(self.checks),
            "failed_checks": sum(c["status"] == "FAIL" for c in self.checks),
            "suites": self.suites,
        }, ensure_ascii=False, indent=2), encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pg-bin", type=Path)
    parser.add_argument("--report-dir", type=Path,
                        default=ROOT / "results" / datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S_%fZ"))
    parser.add_argument("--skip-load", action="store_true")
    parser.add_argument("--clients", nargs="+", type=int, default=[1, 8, 24])
    parser.add_argument("--seconds", type=int, default=12)
    args = parser.parse_args()
    args.pg_bin = args.pg_bin.resolve() if args.pg_bin else None
    report = Report(args.report_dir.resolve())
    if not 1 <= args.seconds <= 600 or not all(1 <= n <= 200 for n in args.clients):
        parser.error('Укажите от 1 до 600 секунд и от 1 до 200 клиентов')
    ok = True
    database = "school_test_" + uuid4().hex[:12]
    try:
        report.run("UNIT", "unit", [sys.executable, "qa/test_unit.py"], os.environ,
                   ROOT / "qa/test_unit.py", timeout=60)
        psql = get_tool("psql", args.pg_bin)
        with TemporaryDirectory(prefix="school-backup-qa-") as backup_dir:
            env = fixture_env(database, args.pg_bin, backup_dir)
            with psycopg.connect(dbname="postgres", autocommit=True, connect_timeout=8) as control:
                control.execute(sql.SQL("CREATE DATABASE {} TEMPLATE template0 ENCODING 'UTF8'").format(
                    sql.Identifier(database)))
                try:
                    ready = report.run("SETUP", "setup",
                                       [sys.executable, "deploy/db.py", "--mode", "test"], env,
                                       ROOT / "deploy/db.py")
                    if not ready:
                        return 1
                    for week, directory in week_dirs():
                        for i, path in enumerate(sorted((directory / "tests").glob("test_*.sql")), 1):
                            report.run(f"SQL{week}-{i:02d}", "sql", test_sql_command(psql, database), env,
                                       path, path.read_text("utf-8-sig").encode("utf-8"))
                    scripts = [
                        ("CONC", "concurrency", next(ROOT.glob("5 неделя*/tests/concurrency_demo.py"))),
                        ("CORE", "integration", ROOT / "Ядро API/tests/test_core_api.py"),
                        ("BACKUP", "integration", ROOT / "Сервис резервного копирования/tests/test_backup_api.py"),
                        ("PANEL", "integration", ROOT / "Панель администратора/tests/test_panel.py"),
                        ("HTTP", "integration", ROOT / "qa/test_http.py"),
                        ("SEC", "security", ROOT / "qa/test_http.py"),
                    ]
                    for label, group, path in scripts:
                        command = [sys.executable, str(path)]
                        if label == "CONC":
                            report.run(label, group, command, env, path)
                            continue
                        if path.name == "test_http.py":
                            command += ["--suite", group]
                        suite_db = database + "_" + label.lower()
                        control.execute(sql.SQL("CREATE DATABASE {} TEMPLATE {}").format(
                            sql.Identifier(suite_db), sql.Identifier(database)))
                        try:
                            suite_env = fixture_env(suite_db, args.pg_bin, backup_dir)
                            report.run(label, group, command, suite_env, path)
                        finally:
                            for name in (suite_db + "_restore", suite_db):
                                control.execute(sql.SQL("DROP DATABASE IF EXISTS {} WITH (FORCE)").format(
                                    sql.Identifier(name)))
                    if not args.skip_load:
                        benchmark = get_tool("pgbench", args.pg_bin)
                        load = ROOT / "qa/load_test.py"
                        command = [sys.executable, str(load), "--pgbench", benchmark, "--out",
                                   str(report.path / "load"), "--seconds", str(args.seconds), "--clients",
                                   *map(str, args.clients)]
                        report.run("LOAD", "load", command, env, load,
                                   timeout=args.seconds * len(args.clients) + 240)
                finally:
                    for name in (database + "_restore", database + "_demo", database):
                        control.execute(sql.SQL("DROP DATABASE IF EXISTS {} WITH (FORCE)").format(
                            sql.Identifier(name)))
    except (OSError, RuntimeError, psycopg.Error) as error:
        (report.path / "runner-error.log").write_text(str(error) + "\n", encoding="utf-8")
        print(f"Ошибка подготовки или выполнения: {error}", file=sys.stderr)
        ok = False
    finally:
        report.save()
    return 0 if ok and all(row["exit_code"] == 0 for row in report.suites) else 1


if __name__ == "__main__":
    sys.exit(main())
