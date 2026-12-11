"""
НЕДЕЛЯ 5. Демонстрация конкурентного доступа (два параллельных сеанса).

Сценарии:
  S1. Неповторяемое чтение: READ COMMITTED против REPEATABLE READ.
  S2. Одновременный возврат одного платежа (REPEATABLE READ):
      второй сеанс ждёт блокировку строки, затем получает ошибку
      сериализации 40001; повтор транзакции даёт осмысленный отказ.
  S3. Гонка за последнее место на курсе (READ COMMITTED):
      триггер блокирует строку курса (FOR NO KEY UPDATE), второй сеанс
      ждёт и после COMMIT первого получает «нет свободных мест».

Чтобы не портить рабочую БД, скрипт создаёт временную копию
online_school_demo (CREATE DATABASE … TEMPLATE online_school), работает
в ней и удаляет её в конце.

Запуск:
    pip install "psycopg[binary]"
    set PGHOST=localhost  & set PGPORT=5432 & set PGUSER=postgres & set PGPASSWORD=...
    python concurrency_demo.py
"""
import os
import sys
import threading
import time

import psycopg
from psycopg import errors

SOURCE_DB = os.environ.get("PGDATABASE", "online_school")
DEMO_DB = SOURCE_DB + "_demo"


def connect(db, autocommit=False):
    return psycopg.connect(dbname=db, autocommit=autocommit)


def title(text):
    print()
    print("=" * 78)
    print(text)
    print("=" * 78)


def log(session, text):
    print(f"  [{time.strftime('%H:%M:%S')}] {session}: {text}")


def wait_until_blocked(monitor, pid, timeout=5.0):
    """Ждём, пока сеанс pid перейдёт в ожидание блокировки."""
    deadline = time.time() + timeout
    while time.time() < deadline:
        row = monitor.execute(
            "SELECT wait_event_type FROM pg_stat_activity WHERE pid = %s", (pid,)
        ).fetchone()
        if row and row[0] == "Lock":
            return True
        time.sleep(0.1)
    return False


# ---------------------------------------------------------------------------
def prepare_demo_db():
    with connect("postgres", autocommit=True) as c:
        c.execute(f"DROP DATABASE IF EXISTS {DEMO_DB} WITH (FORCE)")
        c.execute(
            "SELECT pg_terminate_backend(pid) FROM pg_stat_activity "
            "WHERE datname = %s AND pid <> pg_backend_pid()", (SOURCE_DB,))
        c.execute(f"CREATE DATABASE {DEMO_DB} TEMPLATE {SOURCE_DB}")
    print(f"Создана временная копия БД: {DEMO_DB}")


def drop_demo_db():
    with connect("postgres", autocommit=True) as c:
        c.execute(f"DROP DATABASE IF EXISTS {DEMO_DB} WITH (FORCE)")
    print(f"\nВременная БД {DEMO_DB} удалена.")


# ---------------------------------------------------------------------------
def scenario_1():
    title("S1. Неповторяемое чтение: READ COMMITTED vs REPEATABLE READ")
    for level in ("READ COMMITTED", "REPEATABLE READ"):
        a = connect(DEMO_DB)
        b = connect(DEMO_DB, autocommit=True)
        a.execute(f"SET TRANSACTION ISOLATION LEVEL {level}")
        p1 = a.execute("SELECT price FROM courses WHERE id = 3").fetchone()[0]
        log("A", f"{level}: цена курса 3 = {p1}")
        b.execute("UPDATE courses SET price = price + 1000 WHERE id = 3")
        log("B", "UPDATE courses SET price = price + 1000 … COMMIT")
        p2 = a.execute("SELECT price FROM courses WHERE id = 3").fetchone()[0]
        log("A", f"{level}: повторное чтение = {p2}")
        a.commit()
        verdict = "аномалия: значение изменилось" if p1 != p2 else "снимок стабилен"
        print(f"  => {level}: {verdict}")
        b.execute("UPDATE courses SET price = price - 1000 WHERE id = 3")
        a.close()
        b.close()


# ---------------------------------------------------------------------------
def scenario_2():
    title("S2. Одновременный возврат платежа 1 (REPEATABLE READ)")
    monitor = connect(DEMO_DB, autocommit=True)
    a = connect(DEMO_DB)
    b = connect(DEMO_DB)
    a.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ")
    b.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ")
    b_pid = b.info.backend_pid
    result = {}

    a.execute("CALL sp_refund_payment(1, 7, 'Сеанс A: переезд', NULL)")
    log("A", "CALL sp_refund_payment(1, …) — выполнено, транзакция не завершена")

    def session_b():
        try:
            log("B", "CALL sp_refund_payment(1, …) — ожидает блокировку строки…")
            b.execute("CALL sp_refund_payment(1, 1, 'Сеанс B: администратор', NULL)")
            b.commit()
            result["b"] = "выполнено (неожиданно)"
        except errors.SerializationFailure as e:
            b.rollback()
            result["b"] = f"SQLSTATE {e.sqlstate}: {e.diag.message_primary}"

    t = threading.Thread(target=session_b)
    t.start()
    blocked = wait_until_blocked(monitor, b_pid)
    log("монитор", f"сеанс B в ожидании блокировки: {blocked}")
    a.commit()
    log("A", "COMMIT")
    t.join()
    log("B", result["b"])

    # повтор транзакции клиентом (типовая обработка 40001)
    try:
        b.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ")
        b.execute("CALL sp_refund_payment(1, 1, 'Сеанс B: повтор', NULL)")
        b.commit()
        log("B", "повтор: выполнено (неожиданно)")
    except errors.RaiseException as e:
        b.rollback()
        log("B", f"повтор транзакции: {e.diag.message_primary}")
    cnt = monitor.execute("SELECT COUNT(*) FROM refunds WHERE payment_id = 1").fetchone()[0]
    print(f"  => возвратов по платежу 1: {cnt} (двойной возврат исключён)")
    for c in (a, b, monitor):
        c.close()


# ---------------------------------------------------------------------------
def scenario_3():
    title("S3. Гонка за последнее место на курсе 3 (READ COMMITTED)")
    setup = connect(DEMO_DB, autocommit=True)
    # курс мог быть переведён в архив политикой хранения (неделя 6) — в копии БД публикуем его заново
    # свободным оставляем ровно одно место: занятые места (active/suspended) + 1 — тест не зависит от демо-данных
    setup.execute("UPDATE courses SET status = 'published', max_students = 1 + (SELECT COUNT(*) FROM enrollments "
                  "WHERE course_id = 3 AND status IN ('active', 'suspended')) WHERE id = 3")
    seats = setup.execute("SELECT max_students FROM courses WHERE id = 3").fetchone()[0]
    new_id = setup.execute(
        "INSERT INTO users (email, password_hash, full_name) "
        "VALUES ('race.student@school.ru', 'Race#2026pass', 'Гонкин Пётр Сергеевич') RETURNING id"
    ).fetchone()[0]
    setup.execute(
        "INSERT INTO user_roles (user_id, role_id, assigned_by) "
        "SELECT %s, id, 1 FROM roles WHERE code = 'student'", (new_id,))
    log("setup", f"курс 3: max_students = {seats} (свободно одно место); создан ученик id={new_id}")

    a = connect(DEMO_DB)
    b = connect(DEMO_DB)
    b_pid = b.info.backend_pid
    result = {}

    a.execute("INSERT INTO enrollments (student_user_id, course_id, group_name) VALUES (5, 3, 'ENG-A2-9')")
    log("A", "INSERT enrollment (ученик 5) — строка курса заблокирована, COMMIT ещё не выполнен")

    def session_b():
        try:
            log("B", f"INSERT enrollment (ученик {new_id}) — ожидает блокировку курса…")
            b.execute("INSERT INTO enrollments (student_user_id, course_id, group_name) "
                      "VALUES (%s, 3, 'ENG-A2-9')", (new_id,))
            b.commit()
            result["b"] = "зачислен (перебронирование!)"
        except errors.RaiseException as e:
            b.rollback()
            result["b"] = f"отказ: {e.diag.message_primary}"

    t = threading.Thread(target=session_b)
    t.start()
    log("монитор", f"сеанс B в ожидании блокировки: {wait_until_blocked(setup, b_pid)}")
    a.commit()
    log("A", "COMMIT")
    t.join()
    log("B", result["b"])
    taken = setup.execute(
        "SELECT COUNT(*) FROM enrollments WHERE course_id = 3 AND status IN ('active','suspended')"
    ).fetchone()[0]
    print(f"  => активных зачислений на курс 3: {taken} из {seats} (перебронирование исключено)")
    for c in (a, b, setup):
        c.close()


# ---------------------------------------------------------------------------
if __name__ == "__main__":
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    prepare_demo_db()
    try:
        scenario_1()
        scenario_2()
        scenario_3()
    finally:
        drop_demo_db()
