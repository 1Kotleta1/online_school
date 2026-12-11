"""Генератор sql/04_learning_demo.sql — демонстрационные данные обучения и сообщества.

Содержимое (уроки, тесты, направления, профили, отзывы, библиотека) лежит в пакете
demo_content; генератор превращает его в один идемпотентный SQL-скрипт.

    python gen_learning_demo.py
"""
import base64
import io
import json
import pathlib
import random

from PIL import Image, ImageDraw

from demo_content.directions import DIRECTIONS, OUTCOMES
from demo_content.english import ENG
from demo_content.finals import FINALS
from demo_content.library import LIBRARY
from demo_content.math import MATH
from demo_content.people import NEW_TEACHERS, PROFILES, REVIEWS
from demo_content.python import PY
from demo_content.robotics import ROBO, ROBO_TOPICS
from demo_content.web import WEB

HERE = pathlib.Path(__file__).resolve().parent
OUT = HERE / "sql" / "04_learning_demo.sql"


def q(value):
    if value is None:
        return "NULL"
    return "'" + str(value).replace("'", "''") + "'"


def j(value):
    return q(json.dumps(value, ensure_ascii=False)) + "::jsonb"


# ---------------------------------------------------------------- материалы уроков
def theory_md(m):
    parts = [m["intro"], ""]
    for head, text in m["points"]:
        parts += [f"## {head}", text, ""]
    parts += ["## Пример", m["example"]]
    return "\n".join(parts).strip()


def lecture_md(m):
    parts = ["## Цели занятия", "После занятия вы сможете объяснить своими словами и применить на практике:",
             *[f"- {head}" for head, _ in m["points"]], "", "## Теория"]
    for head, text in m["points"]:
        parts += [f"### {head}", text, ""]
    parts += ["## Подробнее", *[p + "\n" for p in m["deep"]], "## Разбор примера", m["example"], "",
              "## Типичные ошибки", *[f"- {x}" for x in m["mistakes"]], "",
              "## Практика", m["practice"], "", "## Итоги"]
    parts += [f"- **{head}.** {text.split('. ')[0].rstrip('.')}." for head, text in m["points"]]
    parts += ["", "## Вопросы для самопроверки", *[f"{i}. {x[0]}" for i, x in enumerate(m["quiz"], 1)]]
    return "\n".join(parts).strip()


def quiz_json(m):
    return [dict(q=qq, options=opts, answer=ans, explain=exp) for qq, opts, ans, exp in m["quiz"]]


SCOPES = {"py": PY, "web": WEB, "math": MATH, "eng": ENG, "robo": ROBO}
COURSE_SCOPE = {
    "Python для начинающих (весна 2026)": "py",
    "Python для начинающих (осень 2026)": "py",
    "Веб-разработка: HTML, CSS, JavaScript": "web",
    "Математика: подготовка к ОГЭ (2026/27)": "math",
    "Математика: подготовка к ОГЭ — вечерняя группа (2026/27)": "math",
    "English A2 — интенсив": "eng",
    "English B1 — зимний поток": "eng",
    "Робототехника и Arduino: первый робот (2026/27)": "robo",
    "Робототехника и Arduino — группа выходного дня (2026/27)": "robo",
}

# новые курсы: (название, учебный план, цена, баллы, мест, возраст, группа, преподаватель, старт, темы, модули, описание)
MATH_TOPICS = list(MATH.keys())[:14]
NEW_COURSES = [
    dict(title="Математика: подготовка к ОГЭ — вечерняя группа (2026/27)", plan="Математика: подготовка к ОГЭ",
         price=17000, points=170, seats=30, age="15-17", group="MATH26-E", teacher="zaytsev@school.ru",
         start="2026-09-08 18:30:00+03", topics=MATH_TOPICS,
         modules=[("Алгебра: выражения и уравнения", 5), ("Функции и прогрессии", 4), ("Геометрия и вероятность", 5)],
         students=(16, "2008-06-01", "2011-12-31"),
         description="Вечерняя группа подготовки к ОГЭ для тех, кто учится во вторую смену: те же темы кодификатора, "
                     "занятия по вторникам в 18:30, контрольные в формате экзамена."),
    dict(title="Робототехника и Arduino: первый робот (2026/27)", plan="Робототехника и Arduino",
         price=22000, points=220, seats=14, age="11-14", group="ROBO26-A", teacher="gavrilov@school.ru",
         start="2026-09-26 11:00:00+03", topics=ROBO_TOPICS,
         modules=[("Электричество и Arduino", 3), ("Датчики и управление", 3), ("Приводы и робот", 4)],
         students=(12, "2011-01-01", "2016-12-31"),
         description="Собираем электронику и первого робота на Arduino: набор с датчиками и моторами приезжает домой, "
                     "каждое занятие заканчивается работающим устройством."),
    dict(title="Робототехника и Arduino — группа выходного дня (2026/27)", plan="Робототехника и Arduino",
         price=19000, points=190, seats=14, age="11-14", group="ROBO26-W", teacher="lebedev@school.ru",
         start="2026-09-27 12:00:00+03", topics=ROBO_TOPICS,
         modules=[("Электричество и Arduino", 3), ("Датчики и управление", 3), ("Приводы и робот", 4)],
         students=(11, "2011-01-01", "2016-12-31"),
         description="Робототехника по воскресеньям: та же программа, что и в основной группе, в спокойном темпе."),
]

FINAL_OF_COURSE = {
    "Python для начинающих (весна 2026)": "python", "Python для начинающих (осень 2026)": "python",
    "Веб-разработка: HTML, CSS, JavaScript": "web",
    "Математика: подготовка к ОГЭ (2026/27)": "math", "Математика: подготовка к ОГЭ — вечерняя группа (2026/27)": "math",
    "English A2 — интенсив": "english_a2", "English B1 — зимний поток": "english_b1",
    "Робототехника и Arduino: первый робот (2026/27)": "robotics",
    "Робототехника и Arduino — группа выходного дня (2026/27)": "robotics",
}
TIME_LIMIT = {"python": 40, "web": 40, "math": 45, "english_a2": 30, "english_b1": 35, "robotics": 40}


# ---------------------------------------------------------------- аватары
def avatar(spec, seed):
    rnd = random.Random(seed)
    size, k = 240, 3                       # рисуем крупно и уменьшаем — сглаженные края
    s = size * k
    img = Image.new("RGB", (s, s), spec["bg"])
    d = ImageDraw.Draw(img)
    cx = s // 2

    def e(x0, y0, x1, y1, fill):
        d.ellipse([x0 * k, y0 * k, x1 * k, y1 * k], fill=fill)

    def r(x0, y0, x1, y1, fill, rad=0):
        d.rounded_rectangle([x0 * k, y0 * k, x1 * k, y1 * k], radius=rad * k, fill=fill)

    hair, skin, style = spec["hair"], spec["skin"], spec["style"]
    if style in ("long",):
        r(62, 70, 178, 210, hair, 50)
    e(40, 168, 200, 330, spec["shirt"])                     # плечи
    r(104, 140, 136, 182, skin, 10)                         # шея
    e(72, 62, 168, 170, skin)                               # лицо
    e(64, 104, 80, 130, skin); e(160, 104, 176, 130, skin)  # уши
    if style == "short":
        d.pieslice([70 * k, 52 * k, 170 * k, 140 * k], 180, 360, fill=hair)
        r(70, 92, 84, 112, hair, 6); r(156, 92, 170, 112, hair, 6)
    elif style == "long":
        d.pieslice([66 * k, 50 * k, 174 * k, 150 * k], 180, 360, fill=hair)
    elif style == "bun":
        e(100, 26, 140, 66, hair)
        d.pieslice([68 * k, 52 * k, 172 * k, 144 * k], 180, 360, fill=hair)
    elif style == "curly":
        for a in range(9):
            x = 72 + a * 12 + rnd.randint(-2, 2)
            e(x - 14, 50 + abs(4 - a) * 3, x + 14, 80 + abs(4 - a) * 3, hair)
        e(64, 70, 92, 104, hair); e(148, 70, 176, 104, hair)
    if spec.get("beard"):
        d.chord([80 * k, 110 * k, 160 * k, 178 * k], 0, 180, fill=hair)
        e(96, 136, 144, 150, skin)
    eye = "#2b2b2b"
    e(96, 108, 106, 118, eye); e(134, 108, 144, 118, eye)  # глаза
    d.arc([104 * k, 128 * k, 136 * k, 150 * k], 20, 160, fill="#8a4b3c", width=3 * k)  # улыбка
    if spec.get("glasses"):
        for x in (88, 126):
            d.rounded_rectangle([x * k, 102 * k, (x + 26) * k, 124 * k], radius=6 * k, outline="#333", width=3 * k)
        d.line([114 * k, 112 * k, 126 * k, 112 * k], fill="#333", width=3 * k)
    img = img.resize((size, size), Image.LANCZOS)
    buf = io.BytesIO()
    img.save(buf, "JPEG", quality=86, optimize=True)
    return "data:image/jpeg;base64," + base64.b64encode(buf.getvalue()).decode()


# ---------------------------------------------------------------- сборка SQL
def build():
    out = []
    w = out.append
    w("""-- =====================================================================
-- Демонстрационные данные обучения и сообщества (после 03_platform_demo.sql).
-- СГЕНЕРИРОВАНО gen_learning_demo.py из пакета demo_content — правьте контент там.
--
-- * 4 направления с рекламным роликом, навыками и профессиями;
-- * результаты курсов: навыки, проект, сертификат, объём часов;
-- * 2 новых преподавателя и 3 новых курса (вечерняя группа ОГЭ, две группы робототехники);
-- * профили и фото преподавателей и методиста;
-- * отзывы: на каждое направление один преподаватель с хорошими и один с плохими отзывами;
-- * материалы уроков опубликованных курсов: краткая теория, лёгкий тест, полная лекция;
-- * итоговые тесты из 10 вопросов (проходной балл 70 %, пересдача без ограничений);
-- * библиотека статей и видеоразборов по каждому направлению;
-- Выполняется один раз: при повторном запуске ничего не меняет.
-- =====================================================================
SET client_min_messages = warning;

DO $$
DECLARE t TEXT;
BEGIN
    FOREACH t IN ARRAY ARRAY['users', 'user_roles', 'courses', 'lessons', 'enrollments', 'homework_submissions',
                             'certificates', 'payments', 'kor_tests']
    LOOP
        EXECUTE format('ALTER TABLE %I DISABLE TRIGGER trg_audit_row', t);
    END LOOP;
END $$;

DO $demo$
DECLARE
    v_hash TEXT;
    v_uid INTEGER;
    v_course INTEGER;
    v_mod INTEGER;
    v_lesson INTEGER;
    v_enr INTEGER;
    v_n INTEGER;
    v_i INTEGER;
    v_ts TIMESTAMPTZ;
    rc RECORD;
    rl RECORD;
BEGIN
    IF EXISTS (SELECT 1 FROM directions) THEN
        RAISE NOTICE 'Демонстрационные данные обучения уже загружены';
        RETURN;
    END IF;
    PERFORM setseed(0.42);
    v_hash := crypt('Demo#2026', gen_salt('bf', 10));
""")
    # 1. направления
    w("    -- 1. Направления")
    for d in DIRECTIONS:
        w(f"""    INSERT INTO directions (discipline, slug, title, tagline, about, audience, skills_json, careers_json, promo_json, position)
    VALUES ({q(d['discipline'])}, {q(d['slug'])}, {q(d['title'])}, {q(d['tagline'])}, {q(d['about'])}, {q(d['audience'])},
            {j(d['skills'])}, {j(d['careers'])}, {j(d['promo'])}, {d['position']});""")

    # 2. новые преподаватели
    w("\n    -- 2. Новые преподаватели (группы с плохими отзывами в математике и робототехнике)")
    for t in NEW_TEACHERS:
        w(f"""    INSERT INTO users (email, password_hash, full_name, phone, created_at, birth_date)
    VALUES ({q(t['email'])}, v_hash, {q(t['name'])}, {q(t['phone'])}, TIMESTAMPTZ '2026-08-01 10:00+03', DATE '1993-04-12')
    RETURNING id INTO v_uid;
    INSERT INTO user_roles (user_id, role_id, assigned_by, assigned_at)
    VALUES (v_uid, (SELECT id FROM roles WHERE code = 'teacher'), 1, TIMESTAMPTZ '2026-08-01 10:05+03');""")

    # 3. новые курсы
    w("\n    -- 3. Новые курсы: модули, уроки, зачисления, оплаты, домашние задания, просмотры")
    for c in NEW_COURSES:
        scope = SCOPES[COURSE_SCOPE[c["title"]]]
        n_students, born_from, born_to = c["students"]
        w(f"""    INSERT INTO courses (study_plan_id, title, price, loyalty_points, status, max_students, age_group, description)
    VALUES ((SELECT id FROM study_plans WHERE title = {q(c['plan'])}), {q(c['title'])}, {c['price']}, {c['points']},
            'published', {c['seats']}, {q(c['age'])}, {q(c['description'])})
    RETURNING id INTO v_course;
    v_uid := (SELECT id FROM users WHERE email = {q(c['teacher'])});
    v_i := 0;""")
        pos = 0
        for m_no, (m_title, m_count) in enumerate(c["modules"], 1):
            topics = c["topics"][pos:pos + m_count]
            w(f"""    INSERT INTO course_modules (course_id, position, title, goals, teacher_id)
    VALUES (v_course, {m_no}, {q(m_title)}, {q('Темы модуля: ' + '; '.join(topics) + '.')}, v_uid) RETURNING id INTO v_mod;""")
            for topic in topics:
                task = "Практика «" + topic + "»: " + scope[topic]["practice"]
                w(f"""    v_ts := TIMESTAMPTZ {q(c['start'])} + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, {q(topic)}, 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, {q(task)}, 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;""")
            pos += m_count
        bad = c["teacher"] in ("zaytsev@school.ru", "lebedev@school.ru")
        lo, hi = (42, 92) if bad else (68, 100)
        w(f"""    -- зачисления: ученики подходящего возраста, ещё не учащиеся по этой программе
    FOR rc IN SELECT u.id AS sid,
                     COALESCE((SELECT ps.parent_user_id FROM parent_student_links ps WHERE ps.student_user_id = u.id
                               ORDER BY ps.id LIMIT 1), u.id) AS payer
              FROM users u
              WHERE u.id >= 12 AND fn_has_role(u.id, 'student') AND u.is_active
                AND u.birth_date BETWEEN DATE {q(born_from)} AND DATE {q(born_to)}
                AND NOT EXISTS (SELECT 1 FROM enrollments e JOIN courses cc ON cc.id = e.course_id
                                WHERE e.student_user_id = u.id AND cc.study_plan_id = (SELECT study_plan_id FROM courses WHERE id = v_course)
                                  AND e.status IN ('active', 'suspended'))
              ORDER BY md5(u.id::TEXT || {q(c['group'])}) LIMIT {n_students}
    LOOP
        INSERT INTO enrollments (student_user_id, course_id, enrolled_at, status, group_name)
        VALUES (rc.sid, v_course, TIMESTAMPTZ {q(c['start'])} - INTERVAL '12 days' + (rc.sid % 7) * INTERVAL '1 day',
                'active', {q(c['group'])})
        RETURNING id INTO v_enr;
        INSERT INTO payments (enrollment_id, paid_by_user_id, amount, status, paid_at)
        VALUES (v_enr, rc.payer, {c['price']}, 'paid', TIMESTAMPTZ {q(c['start'])} - INTERVAL '11 days' + (rc.sid % 7) * INTERVAL '1 day');
        FOR rl IN SELECT id, scheduled_at FROM lessons WHERE course_id = v_course AND status = 'completed' ORDER BY scheduled_at LOOP
            IF random() < 0.9 THEN
                v_ts := rl.scheduled_at + INTERVAL '1 day' + random() * INTERVAL '3 days';
                IF v_ts > now() THEN v_ts := now() - INTERVAL '1 hour'; END IF;
                INSERT INTO homework_submissions (lesson_id, student_user_id, deadline_at, submitted_at, score, feedback, reviewed_at,
                                                  answer_text)
                VALUES (rl.id, rc.sid, rl.scheduled_at + INTERVAL '4 days', v_ts,
                        CASE WHEN v_ts < now() - INTERVAL '3 days' THEN round(({lo} + random() * {hi - lo})::NUMERIC) END,
                        CASE WHEN v_ts < now() - INTERVAL '3 days' THEN {q('Проверено.' if bad else 'Хорошая работа! Обратите внимание на оформление — комментарии в коде/решении.')} END,
                        CASE WHEN v_ts < now() - INTERVAL '3 days' THEN v_ts + INTERVAL '2 days' END,
                        'Решение задания приложено, проверял(а) по примерам из урока.');
            ELSE
                INSERT INTO homework_submissions (lesson_id, student_user_id, deadline_at)
                VALUES (rl.id, rc.sid, rl.scheduled_at + INTERVAL '4 days');
            END IF;
            IF random() < 0.88 THEN
                INSERT INTO lesson_views (student_user_id, lesson_id, progress_pct, completed, first_viewed_at, updated_at)
                VALUES (rc.sid, rl.id, 100, TRUE, rl.scheduled_at + INTERVAL '2 hours', rl.scheduled_at + INTERVAL '1 day')
                ON CONFLICT DO NOTHING;
            END IF;
        END LOOP;
    END LOOP;
""")

    # 4. дополнительные ученики весеннего Python и English A2 (чтобы было кому оставить отзывы)
    w("""    -- 4. Дополнительные ученики весенних курсов Python и English A2
    FOR rc IN SELECT c.id AS cid, c.price, g.grp, g.n
              FROM (VALUES ('Python для начинающих (весна 2026)', 'PY-2026-A', 7),
                           ('English A2 — интенсив', 'ENG-A2-1', 6)) AS g(title, grp, n)
              JOIN courses c ON c.title = g.title
    LOOP
        FOR rl IN SELECT u.id AS sid,
                         COALESCE((SELECT ps.parent_user_id FROM parent_student_links ps WHERE ps.student_user_id = u.id
                                   ORDER BY ps.id LIMIT 1), u.id) AS payer
                  FROM users u
                  WHERE u.id >= 12 AND fn_has_role(u.id, 'student') AND u.birth_date >= DATE '2010-01-01'
                    AND NOT EXISTS (SELECT 1 FROM enrollments e WHERE e.student_user_id = u.id AND e.course_id = rc.cid)
                  ORDER BY md5(u.id::TEXT || rc.grp) LIMIT rc.n
        LOOP
            INSERT INTO enrollments (student_user_id, course_id, enrolled_at, status, group_name)
            VALUES (rl.sid, rc.cid, TIMESTAMPTZ '2026-02-20 12:00+03' + (rl.sid % 5) * INTERVAL '1 day', 'active', rc.grp)
            RETURNING id INTO v_enr;
            INSERT INTO payments (enrollment_id, paid_by_user_id, amount, status, paid_at)
            VALUES (v_enr, rl.payer, rc.price, 'paid', TIMESTAMPTZ '2026-02-21 12:00+03' + (rl.sid % 5) * INTERVAL '1 day');
            INSERT INTO lesson_views (student_user_id, lesson_id, progress_pct, completed, first_viewed_at, updated_at)
            SELECT rl.sid, l.id, 100, TRUE, l.scheduled_at + INTERVAL '2 hours', l.scheduled_at + INTERVAL '1 day'
            FROM lessons l WHERE l.course_id = rc.cid AND l.scheduled_at < now()
            ON CONFLICT DO NOTHING;
        END LOOP;
    END LOOP;
""")

    # 5. результаты курсов
    w("    -- 5. Результаты курсов: навыки, проект, сертификат, объём")
    for title, o in OUTCOMES.items():
        w(f"""    UPDATE courses SET skills_json = {j(o['skills'])}, project_text = {q(o['project'])},
           certificate_title = {q(o['certificate'])}, hours = {o['hours']} WHERE title = {q(title)};""")

    # 6. итоговые тесты
    w("\n    -- 6. Итоговые тесты: 10 вопросов, проходной балл 70 %, пересдача без ограничений")
    for title, key in FINAL_OF_COURSE.items():
        f = FINALS[key]
        crit_tail = ["Итоговый тест — не менее 70 % верных ответов", "Пересдавать тест можно без ограничений",
                     "Сертификат выдаётся автоматически после успешной попытки"]
        w(f"""    SELECT c.id, COALESCE((sp.criteria_json ->> 'min_score')::NUMERIC, 60) AS min_score INTO rc
    FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id WHERE c.title = {q(title)};
    INSERT INTO kor_tests (course_id, title, criteria_json, questions_json, min_avg, pass_score, max_attempts, updated_by,
                           description, time_limit_min)
    VALUES (rc.id, {q(f['title'])},
            jsonb_build_array('Сданы и проверены все домашние задания курса', 'Средний балл за ДЗ не ниже ' || rc.min_score)
                || {j(crit_tail)},
            {j(f['questions'])}, rc.min_score, 70, 10, 2, {q(f['description'])}, {TIME_LIMIT[key]})
    ON CONFLICT (course_id) DO UPDATE SET title = EXCLUDED.title, criteria_json = EXCLUDED.criteria_json,
        questions_json = EXCLUDED.questions_json, pass_score = 70, max_attempts = 10, description = EXCLUDED.description,
        time_limit_min = EXCLUDED.time_limit_min, updated_at = now();""")

    # 7. материалы уроков
    w("\n    -- 7. Материалы уроков: краткая теория → лёгкий тест → полная лекция")
    w("    CREATE TEMP TABLE tmp_materials (scope TEXT, title TEXT, theory TEXT, mins INTEGER, lecture TEXT, quiz JSONB) ON COMMIT DROP;")
    rows = []
    for scope, data in SCOPES.items():
        for title, m in data.items():
            rows.append(f"({q(scope)}, {q(title)}, {q(theory_md(m))}, {m['mins']}, {q(lecture_md(m))}, {j(quiz_json(m))})")
    for i in range(0, len(rows), 20):
        w("    INSERT INTO tmp_materials VALUES\n        " + ",\n        ".join(rows[i:i + 20]) + ";")
    scope_rows = ", ".join(f"({q(t)}, {q(s)})" for t, s in COURSE_SCOPE.items())
    w(f"""    INSERT INTO lesson_materials (lesson_id, theory_md, theory_min, lecture_md, quiz_json, updated_by, updated_at)
    SELECT l.id, m.theory, m.mins, m.lecture, m.quiz, l.teacher_id, l.scheduled_at - INTERVAL '3 days'
    FROM lessons l JOIN courses c ON c.id = l.course_id
    JOIN (VALUES {scope_rows}) AS cs(title, scope) ON cs.title = c.title
    JOIN tmp_materials m ON m.scope = cs.scope AND m.title = l.title
    ON CONFLICT (lesson_id) DO NOTHING;
    SELECT count(*) INTO v_n FROM lessons l JOIN courses c ON c.id = l.course_id
    WHERE c.status = 'published' AND NOT EXISTS (SELECT 1 FROM lesson_materials lm WHERE lm.lesson_id = l.id);
    IF v_n > 0 THEN
        RAISE WARNING 'У % уроков опубликованных курсов нет материалов', v_n;
    END IF;
    -- несколько учеников уже прошли тесты после теории (без начисления баллов задним числом)
    INSERT INTO lesson_quiz_attempts (lesson_id, student_user_id, correct, total, score, passed, answers_json, created_at)
    SELECT lm.lesson_id, e.student_user_id, x.ok, 3, round(100.0 * x.ok / 3, 1), x.ok >= 2, '{{}}',
           l.scheduled_at - INTERVAL '5 hours'
    FROM lesson_materials lm JOIN lessons l ON l.id = lm.lesson_id
    JOIN enrollments e ON e.course_id = l.course_id AND e.status IN ('active', 'completed')
    CROSS JOIN LATERAL (SELECT CASE WHEN (e.student_user_id + l.id) % 7 = 0 THEN 1
                                    WHEN (e.student_user_id + l.id) % 3 = 0 THEN 2 ELSE 3 END AS ok) x
    WHERE l.status = 'completed' AND (e.student_user_id + l.id) % 4 <> 0 AND e.student_user_id NOT IN (5, 6);""")

    # 8. профили и аватары
    w("\n    -- 8. Профили и фотографии преподавателей и методиста")
    for i, (email, p) in enumerate(PROFILES.items()):
        w(f"""    INSERT INTO user_profiles (user_id, headline, about, experience_years, education, city, avatar, updated_at)
    SELECT id, {q(p['headline'])}, {q(p['about'])}, {p['experience_years']}, {q(p['education'])}, {q(p['city'])},
           {q(avatar(p['avatar'], i))}, TIMESTAMPTZ '2026-09-01 12:00+03' FROM users WHERE email = {q(email)}
    ON CONFLICT (user_id) DO NOTHING;""")
    w("""    INSERT INTO user_profiles (user_id, headline, about, city, interests, updated_at) VALUES
        (5, NULL, 'Учусь в 7 классе, люблю собирать роботов и программировать игры.', 'Москва', 'робототехника, Python, футбол',
         TIMESTAMPTZ '2026-10-01 18:00+03'),
        (6, NULL, 'Студентка, учу английский для работы и Python для анализа данных.', 'Москва', 'английский, данные, путешествия',
         TIMESTAMPTZ '2026-10-01 18:00+03')
    ON CONFLICT (user_id) DO NOTHING;""")

    # 10. отзывы
    w("    -- 10. Отзывы о преподавателях (ставят ученики, оплатившие курс; ученики 5 и 6 оставят свои сами)")
    for email, items in REVIEWS.items():
        vals = ",\n            ".join(f"({i}, {r}, {q(t)}, {q(rep)})" for i, (r, t, rep) in enumerate(items, 1))
        w(f"""    v_uid := (SELECT id FROM users WHERE email = {q(email)});
    FOR rc IN WITH pool AS (
                  SELECT x.course_id, x.teacher_id, e.student_user_id AS sid,
                         row_number() OVER (ORDER BY md5(e.student_user_id::TEXT || {q(email)})) AS n,
                         GREATEST((SELECT min(l.scheduled_at) FROM lessons l WHERE l.course_id = x.course_id AND l.teacher_id = v_uid)
                                  + INTERVAL '20 days', TIMESTAMPTZ '2026-01-15') AS from_ts
                  FROM (SELECT DISTINCT ON (e2.student_user_id) e2.student_user_id, e2.course_id
                        FROM enrollments e2
                        WHERE e2.student_user_id NOT IN (5, 6)
                          AND EXISTS (SELECT 1 FROM fn_pl_reviewable(e2.student_user_id) r
                                      WHERE r.teacher_id = v_uid AND r.course_id = e2.course_id)
                        ORDER BY e2.student_user_id, e2.enrolled_at DESC) e
                  CROSS JOIN LATERAL (SELECT e.course_id, v_uid AS teacher_id) x)
              SELECT p.*, r.rating, r.body, r.reply
              FROM pool p JOIN (VALUES
            {vals}) AS r(n, rating, body, reply) ON r.n = p.n
    LOOP
        v_ts := LEAST(rc.from_ts + (rc.n * 9 + rc.sid % 11) * INTERVAL '1 day',
                      date_trunc('hour', now()) - (rc.n * 3 + rc.sid % 3) * INTERVAL '1 day' - (rc.sid % 9) * INTERVAL '1 hour');
        INSERT INTO teacher_reviews (teacher_id, student_user_id, course_id, rating, body, created_at, updated_at, reply_text, reply_at)
        VALUES (rc.teacher_id, rc.sid, rc.course_id, rc.rating, rc.body, v_ts, v_ts, rc.reply,
                CASE WHEN rc.reply IS NOT NULL THEN v_ts + INTERVAL '1 day' END);
    END LOOP;
    IF (SELECT count(*) FROM teacher_reviews WHERE teacher_id = v_uid) < {len(items)} THEN
        RAISE WARNING 'Не хватило учеников для отзывов о %', {q(email)};
    END IF;""")

    # 11. библиотека
    w("\n    -- 11. Библиотека: статьи и видеоразборы по направлениям")
    for disc, (author, items) in LIBRARY.items():
        for k, it in enumerate(items):
            w(f"""    INSERT INTO library_items (discipline, kind, title, summary, level, minutes, body_md, chapters_json, author_id, created_at)
    VALUES ({q(disc)}, {q(it['kind'])}, {q(it['title'])}, {q(it['summary'])}, {q(it['level'])}, {it['minutes']},
            {q(it.get('body'))}, {j(it.get('chapters', []))}, (SELECT id FROM users WHERE email = {q(author)}),
            TIMESTAMPTZ '2026-09-01 10:00+03' + INTERVAL '{k * 9} days');""")
    w("""    INSERT INTO library_done (user_id, item_id, done_at)
    SELECT 5, id, TIMESTAMPTZ '2026-10-12 19:00+03' FROM library_items WHERE discipline IN ('Информатика', 'Инженерия') AND kind = 'article';
END
$demo$;

DO $$
DECLARE t TEXT;
BEGIN
    FOREACH t IN ARRAY ARRAY['users', 'user_roles', 'courses', 'lessons', 'enrollments', 'homework_submissions',
                             'certificates', 'payments', 'kor_tests']
    LOOP
        EXECUTE format('ALTER TABLE %I ENABLE TRIGGER trg_audit_row', t);
    END LOOP;
END $$;
""")
    OUT.write_text("\n".join(out), encoding="utf-8", newline="\n")
    print(f"{OUT.name}: {OUT.stat().st_size // 1024} КБ, материалов уроков: {len(rows)}")


if __name__ == "__main__":
    build()
