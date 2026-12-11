"""Run pgbench read-only catalog queries and produce measured TPS and latency percentiles."""
import argparse
import csv
import math
import os
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

QUERY = """SELECT course_id, course_title, price
FROM v_course_catalog
WHERE course_id >= 1
ORDER BY course_id LIMIT 24;
"""
TPS = re.compile(r"^tps\s*=\s*([0-9.]+).*without initial connection", re.M)
FAILED = re.compile(r"^number of failed transactions:\s*(\d+)", re.M)


def percentiles(values):
    ordered = sorted(values)
    if not ordered:
        raise ValueError("Журнал pgbench не содержит завершённых транзакций")
    return tuple(ordered[math.ceil(len(ordered) * p) - 1] / 1000 for p in (.50, .95, .99))


def latencies(files):
    for path in files:
        with path.open(encoding="ascii") as lines:
            for line in lines:
                columns = line.split()
                if len(columns) >= 6 and columns[2].isdigit():
                    yield int(columns[2])


def measure(executable, clients, seconds, folder):
    script = folder / "catalog.sql"
    script.write_text(QUERY, encoding="ascii")
    prefix = f"transactions-{clients}"
    command = [executable, "-n", "-c", str(clients), "-j", str(min(4, clients)),
               "-T", str(seconds), "-M", "prepared", "-l", f"--log-prefix={prefix}", "-f", script.name]
    result = subprocess.run(command, cwd=folder, env=dict(os.environ, LC_ALL="C"),
                            capture_output=True, text=True, encoding="utf-8", errors="replace",
                            timeout=seconds + 90)
    raw = result.stdout + result.stderr
    if result.returncode:
        raise RuntimeError(f"pgbench завершился с кодом {result.returncode}\n{raw}")
    throughput = TPS.search(raw)
    failed = FAILED.search(raw)
    if not throughput or not failed:
        raise RuntimeError(f"Не найдены показатели pgbench\n{raw}")
    samples = list(latencies(folder.glob(prefix + ".*")))
    median, p95, p99 = percentiles(samples)
    return dict(clients=clients, seconds=seconds, transactions=len(samples), failed=int(failed[1]),
                tps=float(throughput[1]), p50_ms=round(median, 4), p95_ms=round(p95, 4),
                p99_ms=round(p99, 4)), raw


def plot(rows, target):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    x = [r["clients"] for r in rows]
    fig, axes = plt.subplots(1, 2, figsize=(10, 4), layout="constrained")
    for axis, field, label, color in zip(axes, ("tps", "p95_ms"),
                                         ("Транзакций/с", "p95, мс"), ("#20689a", "#913cb0")):
        axis.plot(x, [r[field] for r in rows], "o-", color=color, linewidth=2)
        axis.set(xlabel="Клиенты pgbench", ylabel=label, xticks=x)
        axis.grid(alpha=.25)
    fig.suptitle("PostgreSQL — чтение каталога онлайн-школы")
    fig.savefig(target, dpi=170)
    plt.close(fig)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pgbench", default="pgbench")
    parser.add_argument("--clients", nargs="+", type=int, default=[1, 8, 24])
    parser.add_argument("--seconds", type=int, default=20)
    parser.add_argument("--out", type=Path, default=Path("results/load"))
    parser.add_argument("--allow-external-database", action="store_true",
                        help="Разрешить нагрузку на явно указанный отдельный стенд")
    args = parser.parse_args()
    if args.seconds < 1 or not all(1 <= n <= 200 for n in args.clients):
        parser.error("Укажите положительную длительность и от 1 до 200 клиентов")
    if len(set(args.clients)) != len(args.clients):
        parser.error("Число клиентов для каждого профиля должно быть уникальным")
    if not os.getenv("PGDATABASE", "").startswith("school_test_") and not args.allow_external_database:
        parser.error("Задайте PGDATABASE с префиксом school_test_ для выделенного стенда")
    args.out.mkdir(parents=True, exist_ok=True)
    rows = []
    with TemporaryDirectory(prefix="school-pgbench-") as tmp:
        for clients in sorted(args.clients):
            row, raw = measure(args.pgbench, clients, args.seconds, Path(tmp))
            rows.append(row)
            (args.out / f"pgbench-{clients}.log").write_text(raw, encoding="utf-8")
            print(f"{'OK' if not row['failed'] else 'FAIL'} {clients} клиентов: "
                  f"{row['tps']:.1f} транзакций/с, p95={row['p95_ms']} мс, ошибок={row['failed']}")
    with (args.out / "load.csv").open("w", newline="", encoding="utf-8-sig") as out:
        writer = csv.DictWriter(out, fieldnames=list(rows[0]), delimiter=";")
        writer.writeheader()
        writer.writerows(rows)
    plot(rows, args.out / "load.png")
    return int(any(r["failed"] for r in rows))


if __name__ == "__main__":
    raise SystemExit(main())
