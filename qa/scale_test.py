"""Испытания на большом объёме данных и с большим количеством одновременных пользователей.

Создаёт временную базу school_test_scale_*, разворачивает в ней платформу (deploy/db.py --mode test),
замеряет типовые запросы, наполняет базу (qa/scale_data.sql) и повторяет замеры, затем запускает
pgbench — штатную утилиту нагрузочного тестирования PostgreSQL — со смешанной нагрузкой
(каталог, кабинет ученика, запись на курс с оплатой) для 10–200 одновременных пользователей
и проверяет целостность данных после нагрузки. Базу в конце удаляет.

python qa/scale_test.py --pg-bin "C:\\Program Files\\PostgreSQL\\17\\bin" [--students 100000] [--clients 10 50 100 200]
Подключение к серверу — переменные PGHOST, PGPORT, PGUSER (нужна роль с правом CREATE DATABASE).
"""
import argparse
import csv
from datetime import datetime
import json
import math
import os
from pathlib import Path
import re
import statistics
import subprocess
import sys
import time
from uuid import uuid4

import psycopg
from psycopg import sql

ROOT = Path(__file__).resolve().parents[1]
TABLES = ['users', 'courses', 'lessons', 'enrollments', 'payments', 'homework_submissions', 'audit_log']
TABLE_NAMES = {'users': 'Пользователи', 'courses': 'Курсы', 'lessons': 'Уроки', 'enrollments': 'Зачисления',
               'payments': 'Платежи', 'homework_submissions': 'Домашние задания', 'audit_log': 'Журнал аудита'}
QUERIES = [
    ('Q1', 'Каталог курсов (первая страница)',
     'SELECT * FROM v_course_catalog ORDER BY course_id LIMIT 24', ()),
    ('Q2', 'Поиск пользователя по email',
     'SELECT id, full_name FROM users WHERE email = %(email)s', ('email',)),
    ('Q3', 'Курсы и оплаты ученика',
     'SELECT c.title, e.status, p.amount, p.paid_at FROM enrollments e JOIN courses c ON c.id = e.course_id '
     'LEFT JOIN payments p ON p.enrollment_id = e.id WHERE e.student_user_id = %(student)s', ('student',)),
    ('Q4', 'Домашние задания ученика',
     'SELECT l.title, h.status, h.score, h.deadline_at FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id '
     'WHERE h.student_user_id = %(student)s ORDER BY h.deadline_at DESC', ('student',)),
    ('Q5', 'Работы на проверку у преподавателя',
     "SELECT h.id, h.submitted_at FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id "
     "WHERE l.teacher_id = %(teacher)s AND h.status = 'submitted' ORDER BY h.submitted_at LIMIT 50", ('teacher',)),
    ('Q6', 'Журнал аудита пользователя за сутки',
     "SELECT id, action, changed_at FROM audit_log WHERE user_id = %(admin)s "
     "AND changed_at >= now() - INTERVAL '1 day' ORDER BY changed_at DESC LIMIT 100", ('admin',)),
    ('Q7', 'Статистика: выручка по месяцам',
     'SELECT * FROM fn_stat_revenue_monthly(current_date - 365, current_date)', ()),
    ('Q8', 'Статистика: сводные показатели',
     'SELECT * FROM fn_stat_overview(current_date - 365, current_date)', ()),
    ('Q9', 'Запись на курс с оплатой (sp_enroll_and_pay)',
     "CALL sp_enroll_and_pay(%(fresh)s, %(course)s, %(fresh)s, 'LOAD-1', NULL)", ('fresh', 'course')),
]

# смешанная нагрузка pgbench: каталог, кабинет ученика, запись на курс с оплатой (вес 5 : 4 : 1)
CATALOG = "SELECT course_id, course_title, price, students_count FROM v_course_catalog ORDER BY course_id LIMIT 24;\n"
CABINET = """\\set sid random(:smin, :smax)
SELECT c.title, e.status, p.amount FROM enrollments e JOIN courses c ON c.id = e.course_id
LEFT JOIN payments p ON p.enrollment_id = e.id WHERE e.student_user_id = :sid;
SELECT l.title, h.status, h.score FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id
WHERE h.student_user_id = :sid ORDER BY h.deadline_at DESC LIMIT 20;
"""
ENROLL = "SELECT scale_enroll_next();\n"
SCRIPTS = [('catalog.sql', CATALOG, 5), ('cabinet.sql', CABINET, 4), ('enroll.sql', ENROLL, 1)]
HELPER = """
CREATE SEQUENCE IF NOT EXISTS scale_pool_seq START 0 MINVALUE 0;
CREATE OR REPLACE FUNCTION scale_enroll_next() RETURNS INTEGER LANGUAGE plpgsql AS $$
DECLARE
    n BIGINT := nextval('scale_pool_seq');
    v_courses INTEGER := (SELECT count(*) FROM scale_pool_courses);
    v_student INTEGER;
    v_course INTEGER;
    v_enr INTEGER;
BEGIN
    -- каждая транзакция получает свою пару «ученик — курс», поэтому повторной записи не бывает
    SELECT id INTO v_student FROM scale_pool_students WHERE k = n / v_courses;
    SELECT id INTO v_course FROM scale_pool_courses WHERE k = n % v_courses;
    CALL sp_enroll_and_pay(v_student, v_course, v_student, 'LOAD-2', v_enr);
    RETURN v_enr;
END $$;
"""


def tool(pg_bin, name):
    exe = Path(pg_bin) / (name + ('.exe' if os.name == 'nt' else '')) if pg_bin else None
    return str(exe) if exe and exe.is_file() else name


def pick(conn, after):
    """Параметры запросов: до наполнения — демонстрационный ученик, после — сгенерированный."""
    q = lambda s, *a: conn.execute(s, a).fetchone()[0]
    student = (q("SELECT min(id) FROM users WHERE email LIKE 'load%%@scale.test'") if after else
               q("SELECT student_user_id FROM enrollments GROUP BY 1 ORDER BY count(*) DESC, 1 LIMIT 1"))
    return {
        'email': q('SELECT email FROM users WHERE id = %s', student),
        'student': student,
        'teacher': q("SELECT teacher_id FROM lessons GROUP BY 1 ORDER BY count(*) DESC, 1 LIMIT 1"),
        'admin': q("SELECT ur.user_id FROM user_roles ur JOIN roles r ON r.id = ur.role_id WHERE r.code = 'admin' LIMIT 1"),
        'fresh': q("SELECT id FROM scale_pool_students ORDER BY k DESC LIMIT 1"),
        'course': q("SELECT id FROM scale_pool_courses ORDER BY k LIMIT 1"),
    }


def measure(conn, params, runs=7):
    rows = []
    conn.execute("SELECT set_config('app.user_id', %s, false)", (str(params['admin']),))
    for key, title, text, need in QUERIES:
        args = {k: params[k] for k in need}
        plan = ''
        if not text.startswith('CALL'):
            plan = '\n'.join(r[0] for r in conn.execute('EXPLAIN ' + text, args))
        times = []
        for _ in range(runs):
            with conn.transaction(force_rollback=True):
                t = time.perf_counter()
                conn.execute(text, args).fetchall() if not text.startswith('CALL') else conn.execute(text, args)
                times.append((time.perf_counter() - t) * 1000)
        big = [t for t in TABLES if t in plan]
        access = ('индекс' if 'Index' in plan else '') if plan else 'процедура'
        if plan and re.search(r'Seq Scan on (enrollments|payments|homework_submissions|audit_log|users)\b', plan):
            access = 'полный просмотр'
        rows.append(dict(key=key, title=title, ms=round(statistics.median(times), 2), access=access or 'индекс',
                         plan=plan, tables=big))
    return rows


def volume(conn):
    out = {t: conn.execute(sql.SQL('SELECT count(*) FROM {}').format(sql.Identifier(t))).fetchone()[0] for t in TABLES}
    out['size_mb'] = round(conn.execute('SELECT pg_database_size(current_database())').fetchone()[0] / 2 ** 20, 1)
    return out


def pool(conn, students, courses):
    """Свободные ученики для записи под нагрузкой: students × courses уникальных пар."""
    conn.execute(f"""
        INSERT INTO users (email, password_hash, full_name, birth_date)
        SELECT 'pool' || g || '@scale.test', (SELECT password_hash FROM users WHERE email = 'load1@scale.test'),
               'Нагрузочный Слушатель', DATE '1990-01-01' + g
        FROM generate_series(1, {students}) g;
        INSERT INTO user_roles (user_id, role_id)
        SELECT id, (SELECT id FROM roles WHERE code = 'student') FROM users WHERE email LIKE 'pool%@scale.test';
        CREATE TABLE scale_pool_students AS
            SELECT row_number() OVER (ORDER BY id) - 1 AS k, id FROM users WHERE email LIKE 'pool%@scale.test';
        CREATE TABLE scale_pool_courses AS
            SELECT row_number() OVER (ORDER BY id) - 1 AS k, id FROM courses
            WHERE title LIKE 'Нагрузочный курс %' ORDER BY id LIMIT {courses};
        CREATE UNIQUE INDEX ON scale_pool_students (k);
        CREATE UNIQUE INDEX ON scale_pool_courses (k);
    """)
    conn.execute(HELPER)


def pgbench(exe, db, clients, seconds, folder, smin, smax):
    for name, text, _ in SCRIPTS:
        (folder / name).write_text(text, encoding='ascii')
    prefix = f'tx-{clients}'
    for old in folder.glob(prefix + '.*'):
        old.unlink()
    cmd = [exe, '-n', '-c', str(clients), '-j', str(min(8, clients)), '-T', str(seconds), '-M', 'prepared',
           '-D', f'smin={smin}', '-D', f'smax={smax}', '-l', f'--log-prefix={prefix}', '--max-tries=5',
           '--failures-detailed', '-d', db]
    for name, _, weight in SCRIPTS:
        cmd += ['-f', f'{name}@{weight}']
    res = subprocess.run(cmd, cwd=folder, env=dict(os.environ, LC_ALL='C'), capture_output=True, text=True,
                         encoding='utf-8', errors='replace', timeout=seconds + 300)
    raw = res.stdout + res.stderr
    (folder / f'pgbench-{clients}.log').write_text(raw, encoding='utf-8')
    if res.returncode:
        raise RuntimeError(f'pgbench завершился с кодом {res.returncode}\n{raw[-2000:]}')
    lat, writes = [], 0
    for path in folder.glob(prefix + '.*'):
        for line in path.read_text(encoding='ascii').splitlines():
            c = line.split()
            if len(c) >= 6 and c[2].isdigit():           # завершённая транзакция (failed пишется как «failed»)
                lat.append(int(c[2]) / 1000)
                writes += c[3] == '2'
    lat.sort()
    pct = lambda p: round(lat[max(0, math.ceil(len(lat) * p) - 1)], 2)
    tps = float(re.search(r'^tps\s*=\s*([0-9.]+)', raw, re.M)[1])
    failed = int(re.search(r'^number of failed transactions:\s*(\d+)', raw, re.M)[1])
    return dict(clients=clients, seconds=seconds, transactions=len(lat), writes=writes, failed=failed,
                tps=round(tps, 1), avg_ms=round(sum(lat) / len(lat), 2), p50_ms=pct(.5), p95_ms=pct(.95),
                p99_ms=pct(.99))


def integrity(conn, writes):
    q = lambda s: conn.execute(s).fetchone()[0]
    checks = [
        ('Каждое сгенерированное зачисление имеет проведённый платёж',
         q("SELECT count(*) FROM enrollments e WHERE e.group_name IN ('LOAD-1', 'LOAD-2') AND NOT EXISTS "
           "(SELECT 1 FROM payments p WHERE p.enrollment_id = e.id AND p.status = 'paid')"), 0),
        ('Нет повторных записей ученика на один курс',
         q('SELECT count(*) FROM (SELECT 1 FROM enrollments GROUP BY student_user_id, course_id HAVING count(*) > 1) d'), 0),
        ('Число записей под нагрузкой совпадает с числом успешных транзакций pgbench',
         q("SELECT count(*) FROM enrollments WHERE group_name = 'LOAD-2'"), writes),
        ('Каждая запись под нагрузкой отражена в журнале аудита (ENROLL_STUDENT)',
         q("SELECT count(*) FROM audit_log a JOIN enrollments e ON e.id = a.entity_id "
           "WHERE a.action = 'ENROLL_STUDENT' AND a.entity_type = 'enrollments' AND e.group_name = 'LOAD-2'"), writes),
        ('Сумма платежей под нагрузкой равна сумме цен курсов',
         q("SELECT count(*) FROM payments p JOIN enrollments e ON e.id = p.enrollment_id "
           "JOIN courses c ON c.id = e.course_id WHERE e.group_name = 'LOAD-2' AND p.amount <> c.price"), 0),
    ]
    return [dict(check=c, value=v, expected=e, ok=v == e) for c, v, e in checks]


def plot(out, queries, runs):
    import matplotlib
    matplotlib.use('Agg')
    import matplotlib.pyplot as plt
    plt.rcParams['font.family'] = 'Times New Roman'
    fig, ax = plt.subplots(figsize=(9, 4.2), layout='constrained')
    keys = [q['key'] for q in queries['before']]
    x = range(len(keys))
    ax.bar([i - .2 for i in x], [q['ms'] for q in queries['before']], .4, label='демонстрационные данные',
           color='#9db7cf', edgecolor='black', linewidth=.5)
    ax.bar([i + .2 for i in x], [q['ms'] for q in queries['after']], .4, label='большой объём данных',
           color='#20689a', edgecolor='black', linewidth=.5)
    ax.set(xticks=list(x), xticklabels=keys, ylabel='Время выполнения, мс (медиана, логарифмическая шкала)')
    ax.set_yscale('log')
    for i, (b, c) in enumerate(zip(queries['before'], queries['after'])):
        for dx, v in ((-.2, b['ms']), (.2, c['ms'])):
            ax.text(i + dx, v * 1.12, f'{v:g}'.replace('.', ','), ha='center', va='bottom', fontsize=8)
    ax.set_ylim(top=max(q['ms'] for q in queries['after']) * 4)
    ax.grid(axis='y', alpha=.3, which='major')
    ax.legend()
    fig.savefig(out / 'scale_queries.png', dpi=170, facecolor='white')
    plt.close(fig)

    fig, axes = plt.subplots(1, 2, figsize=(10, 4), layout='constrained')
    c = [r['clients'] for r in runs]
    axes[0].plot(c, [r['tps'] for r in runs], 'o-', color='#20689a', linewidth=2)
    axes[0].set(xlabel='Одновременных пользователей', ylabel='Операций в секунду', xticks=c)
    axes[1].plot(c, [r['p95_ms'] for r in runs], 'o-', color='#913cb0', linewidth=2, label='95-й процентиль')
    axes[1].plot(c, [r['avg_ms'] for r in runs], 's--', color='#555555', linewidth=1.5, label='среднее')
    axes[1].set(xlabel='Одновременных пользователей', ylabel='Время отклика, мс', xticks=c)
    axes[1].legend()
    for a in axes:
        a.grid(alpha=.3)
    fig.savefig(out / 'scale_users.png', dpi=170, facecolor='white')
    plt.close(fig)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--pg-bin', type=Path)
    ap.add_argument('--students', type=int, default=100_000)
    ap.add_argument('--courses', type=int, default=200)
    ap.add_argument('--per-student', type=int, default=3)
    ap.add_argument('--hw', type=int, default=5)
    ap.add_argument('--clients', nargs='+', type=int, default=[10, 50, 100, 200])
    ap.add_argument('--seconds', type=int, default=30)
    ap.add_argument('--out', type=Path, default=ROOT / 'results' / ('scale_' + datetime.now().strftime('%Y%m%dT%H%M%S')))
    ap.add_argument('--keep', action='store_true', help='не удалять базу после испытаний')
    a = ap.parse_args()
    if not all(1 <= n <= 250 for n in a.clients) or not 1 <= a.hw <= 10:
        ap.error('клиентов — от 1 до 250, работ на зачисление — от 1 до 10')
    a.out.mkdir(parents=True, exist_ok=True)
    db = 'school_test_scale_' + uuid4().hex[:8]
    env = dict(os.environ, PGDATABASE=db, PYTHONIOENCODING='utf-8', PGCLIENTENCODING='UTF8')
    report = dict(database=db, started=datetime.now().isoformat(timespec='seconds'),
                  params=dict(students=a.students, courses=a.courses, per_student=a.per_student, hw=a.hw,
                              clients=a.clients, seconds=a.seconds))
    log = lambda *m: print(*m, flush=True)
    with psycopg.connect(dbname='postgres', autocommit=True) as control:
        control.execute(sql.SQL("CREATE DATABASE {} TEMPLATE template0 ENCODING 'UTF8'").format(sql.Identifier(db)))
        try:
            subprocess.run([sys.executable, str(ROOT / 'deploy/db.py'), '--mode', 'test'], env=env, check=True,
                           capture_output=True)
            with psycopg.connect(dbname=db, autocommit=True) as conn:
                conn.execute("CREATE TABLE scale_pool_students (k BIGINT, id INTEGER)")   # заглушки для pick() до наполнения
                conn.execute("CREATE TABLE scale_pool_courses (k BIGINT, id INTEGER)")
                conn.execute("""
                    INSERT INTO users (email, password_hash, full_name, birth_date)
                    VALUES ('fresh0@scale.test', crypt('Load#2026', gen_salt('bf', 4)), 'Новый Слушатель', DATE '1990-01-01');
                    INSERT INTO user_roles (user_id, role_id) SELECT u.id, r.id FROM users u, roles r
                    WHERE u.email = 'fresh0@scale.test' AND r.code = 'student';
                    INSERT INTO scale_pool_students SELECT 0, id FROM users WHERE email = 'fresh0@scale.test';
                    INSERT INTO scale_pool_courses SELECT 0, min(c.id) FROM courses c WHERE c.status = 'published'
                    AND (c.max_students IS NULL OR c.max_students > (SELECT count(*) FROM enrollments e WHERE e.course_id = c.id));
                """)
                report['volume_before'] = volume(conn)
                report['queries_before'] = measure(conn, pick(conn, False))
                log('до наполнения:', report['volume_before'])
                conn.execute('DROP TABLE scale_pool_students, scale_pool_courses')

            t = time.perf_counter()
            res = subprocess.run([tool(a.pg_bin, 'psql'), '-X', '-q', '-d', db, '-v', f'students={a.students}',
                                  '-v', f'courses={a.courses}', '-v', f'per_student={a.per_student}', '-v', f'hw={a.hw}',
                                  '-f', str(ROOT / 'qa/scale_data.sql')], env=env, capture_output=True, text=True,
                                 encoding='utf-8', errors='replace')
            (a.out / 'scale_data.log').write_text(res.stdout + res.stderr, encoding='utf-8')
            if res.returncode:
                raise RuntimeError('генерация данных: ' + res.stderr[-1500:])
            report['generate_s'] = round(time.perf_counter() - t, 1)
            log('наполнение заняло', report['generate_s'], 'с')

            with psycopg.connect(dbname=db, autocommit=True) as conn:
                pool(conn, 2000, a.courses)
                conn.execute('ANALYZE')
                report['volume_after'] = volume(conn)
                report['queries_after'] = measure(conn, pick(conn, True))
                log('после наполнения:', report['volume_after'])
                smin, smax = conn.execute("SELECT min(id), max(id) FROM users WHERE email LIKE 'load%%@scale.test'").fetchone()

            runs = []
            for n in a.clients:
                r = pgbench(tool(a.pg_bin, 'pgbench'), db, n, a.seconds, a.out, smin, smax)
                runs.append(r)
                log(f"{n} пользователей: {r['tps']} транз./с, среднее {r['avg_ms']} мс, p95 {r['p95_ms']} мс, "
                    f"записей на курс {r['writes']}, ошибок {r['failed']}")
            report['users'] = runs
            with psycopg.connect(dbname=db, autocommit=True) as conn:
                report['integrity'] = integrity(conn, sum(r['writes'] for r in runs))
                report['volume_final'] = volume(conn)
        finally:
            if not a.keep:
                control.execute(sql.SQL('DROP DATABASE IF EXISTS {} WITH (FORCE)').format(sql.Identifier(db)))

    (a.out / 'scale.json').write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding='utf-8')
    with (a.out / 'users.csv').open('w', newline='', encoding='utf-8-sig') as f:
        w = csv.DictWriter(f, fieldnames=list(report['users'][0]), delimiter=';')
        w.writeheader()
        w.writerows(report['users'])
    with (a.out / 'queries.csv').open('w', newline='', encoding='utf-8-sig') as f:
        w = csv.writer(f, delimiter=';')
        w.writerow(['Запрос', 'Описание', 'До, мс', 'После, мс', 'Доступ после'])
        for b, c in zip(report['queries_before'], report['queries_after']):
            w.writerow([b['key'], b['title'], b['ms'], c['ms'], c['access']])
    plot(a.out, {'before': report['queries_before'], 'after': report['queries_after']}, report['users'])
    for c in report['integrity']:
        log('OK  ' if c['ok'] else 'FAIL', c['check'], c['value'])
    ok = all(c['ok'] for c in report['integrity']) and not any(r['failed'] for r in report['users'])
    log('результаты:', a.out)
    return 0 if ok else 1


if __name__ == '__main__':
    raise SystemExit(main())
