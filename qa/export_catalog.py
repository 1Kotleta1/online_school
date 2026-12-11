"""Export the documented 373-row baseline template or import an actual QA run."""
import argparse
import csv
from pathlib import Path

FIELDS = ("id", "suite", "group", "source", "check", "status", "evidence")
BASELINE = (
    ("W05", 60, "Неделя 5", "tests/test_validation.sql, test_functions_triggers.sql, test_transactions.sql"),
    ("W06", 70, "Неделя 6", "tests/test_security.sql"),
    ("W07", 20, "Неделя 7", "tests/test_api_roles.sql"),
    ("W08", 30, "Неделя 8", "tests/test_stats.sql"),
    ("CORE", 100, "Ядро API", "Ядро API/tests/test_core_api.py"),
    ("BACKUP", 18, "Сервис копий", "Сервис резервного копирования/tests/test_backup_api.py"),
    ("PANEL", 75, "Панель", "Панель администратора/tests/test_panel.py"),
)


def template():
    for suite, amount, group, source in BASELINE:
        for ordinal in range(1, amount + 1):
            yield dict(id=f"{suite}-{ordinal:03d}", suite=suite, group=group, source=source,
                       check="", status="NOT_RUN", evidence="")


def import_run(path):
    with path.open(encoding="utf-8-sig", newline="") as stream:
        reader = csv.DictReader(stream, delimiter=";")
        if tuple(reader.fieldnames or ()) != FIELDS:
            raise ValueError("Ожидается checks.csv, созданный qa/run_tests.py")
        yield from (row for row in reader if row["group"] == "sql"
                    or row["suite"] in {"CORE", "BACKUP", "PANEL"})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--from-report", type=Path, help="Файл checks.csv фактического прогона")
    args = parser.parse_args()
    rows = list(import_run(args.from_report) if args.from_report else template())
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("w", encoding="utf-8-sig", newline="") as stream:
        writer = csv.DictWriter(stream, FIELDS, delimiter=";")
        writer.writeheader()
        writer.writerows(rows)
    print(f"{len(rows)} строк → {args.output}")


if __name__ == "__main__":
    main()
