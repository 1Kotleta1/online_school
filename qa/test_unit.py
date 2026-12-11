"""Focused checks for new result processing and load measurement."""
from pathlib import Path
from tempfile import TemporaryDirectory

from load_test import latencies, percentiles
from run_tests import CHECK


def reject_empty():
    try:
        percentiles([])
    except ValueError:
        return True
    return False


def main():
    with TemporaryDirectory() as directory:
        log = Path(directory) / "pgbench.2026"
        log.write_text("0 1 1000 0 1700000000 100\\n0 2 failed 0 1700000000 200\\n"
                       "1 1 19000 0 1700000000 300\\n".replace("\\n", "\n"), encoding="ascii")
        cases = {
            "PGbench: elapsed time extracted, failed rows ignored": list(latencies([log])) == [1000, 19000],
            "Nearest-rank p95 and units": percentiles(range(1000, 101000, 1000)) == (50, 95, 99),
            "Empty log rejected": reject_empty(),
            "SQL NOTICE parsed": CHECK.match("NOTICE:  OK B1 Проверка")[1] == "OK",
            "SQL and Python failures parsed": CHECK.match("  FAIL a")[1] == "FAIL",
        }
    for label, ok in cases.items():
        print(f"{'OK' if ok else 'FAIL'} {label}")
    return int(not all(cases.values()))


if __name__ == "__main__":
    raise SystemExit(main())
