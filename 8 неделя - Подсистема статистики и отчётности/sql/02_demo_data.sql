-- =====================================================================
-- Платформа онлайн-школы — НЕДЕЛЯ 8. Файл 2 из 2
-- Демонстрационная история работы школы за 12 месяцев
--
-- Нужна, чтобы подсистема статистики показывала реальную динамику:
-- 4 преподавателя, 140 учеников, 50 родителей, 8 курсов (завершённые,
-- текущие, летний интенсив), уроки, зачисления, оплаты, возвраты,
-- домашние задания с оценками и сертификаты.
--
--  * даты отсчитываются от текущего месяца — история всегда «свежая»;
--  * генератор случайных чисел инициализируется (setseed) — при каждой
--    сборке получаются одни и те же данные;
--  * данные проходят через обычные таблицы, поэтому их проверяют все
--    триггеры недели 5 (статусы, сроки, оплаты) и шифрование недели 6;
--  * демонстрационные пользователи не пересекаются с тестовыми
--    (id 1–7), у всех пароль Demo#2026 (хеш bcrypt вычисляется один раз);
--  * построчный аудит на время загрузки отключается (иначе журнал
--    заполнился бы тысячами служебных записей), сама загрузка
--    фиксируется одной записью DEMO_DATA_LOADED.
-- Запуск от владельца БД (postgres) после 01_stats.sql.
-- =====================================================================

BEGIN;

DO $$
DECLARE t TEXT;
BEGIN
    FOREACH t IN ARRAY ARRAY['users', 'user_roles', 'parent_student_links', 'study_plans', 'courses',
                             'lessons', 'enrollments', 'homework_submissions', 'certificates',
                             'payments', 'refunds']
    LOOP
        EXECUTE format('ALTER TABLE %I DISABLE TRIGGER trg_audit_row', t);
    END LOOP;
END $$;

DO $demo$
DECLARE
    -- справочники для генерации ФИО
    m_first  TEXT[] := ARRAY['Александр','Максим','Артём','Михаил','Даниил','Иван','Кирилл','Егор',
                             'Матвей','Тимофей','Роман','Владимир','Илья','Алексей','Андрей','Николай',
                             'Григорий','Фёдор','Степан','Лев'];
    f_first  TEXT[] := ARRAY['Анастасия','Мария','Дарья','София','Полина','Виктория','Екатерина','Алиса',
                             'Варвара','Ксения','Елизавета','Александра','Вероника','Ульяна','Алёна',
                             'Милана','Ева','Арина','Кира','Таисия'];
    surname  TEXT[] := ARRAY['Смирнов','Иванов','Кузнецов','Соколов','Лебедев','Козлов','Новиков',
                             'Морозов','Петров','Соловьёв','Васильев','Зайцев','Павлов','Семёнов',
                             'Голубев','Виноградов','Богданов','Воробьёв','Фёдоров','Михайлов','Беляев',
                             'Тарасов','Белов','Комаров','Орлов','Киселёв','Макаров','Андреев','Ковалёв',
                             'Ильин','Гусев','Титов','Кузьмин','Кудрявцев','Баранов','Куликов',
                             'Алексеев','Степанов','Никитин','Захаров'];
    patr_m   TEXT[] := ARRAY['Александрович','Сергеевич','Андреевич','Дмитриевич','Алексеевич',
                             'Михайлович','Игоревич','Владимирович','Евгеньевич','Павлович'];
    patr_f   TEXT[] := ARRAY['Александровна','Сергеевна','Андреевна','Дмитриевна','Алексеевна',
                             'Михайловна','Игоревна','Владимировна','Евгеньевна','Павловна'];
    mom      TEXT[] := ARRAY['Елена','Ольга','Наталья','Татьяна','Ирина','Светлана','Юлия','Анна',
                             'Марина','Екатерина'];
    dad      TEXT[] := ARRAY['Сергей','Андрей','Дмитрий','Алексей','Игорь','Евгений','Павел','Олег',
                             'Виктор','Константин'];

    v_hash   TEXT;
    m0       TIMESTAMPTZ := date_trunc('month', now());       -- начало текущего месяца
    r_admin  INTEGER := 1;
    r_meth   INTEGER := 2;
    role_t   INTEGER; role_s INTEGER; role_p INTEGER;
    t_math INTEGER; t_web INTEGER; t_eng INTEGER; t_robo INTEGER;
    p_math INTEGER; p_eng INTEGER; p_robo INTEGER; p_web INTEGER;
    c        RECORD;
    s        RECORD;
    e        RECORD;
    l        RECORD;
    v_id     INTEGER;
    v_course INTEGER;
    v_male   BOOLEAN;
    v_sur    TEXT;
    v_first_lesson TIMESTAMPTZ;
    v_enrolled TIMESTAMPTZ;
    v_paid   TIMESTAMPTZ;
    v_payer  INTEGER;
    v_pay_id INTEGER;
    v_sub    TIMESTAMPTZ;
    v_score  NUMERIC;
    v_miss   NUMERIC;
    v_n      INTEGER;
    v_k      INTEGER;
BEGIN
    IF EXISTS (SELECT 1 FROM users WHERE email = 'belova@school.ru') THEN
        RAISE NOTICE 'Демонстрационные данные уже загружены — пропуск';
        RETURN;
    END IF;
    PERFORM setseed(0.2026);
    v_hash := crypt('Demo#2026', gen_salt('bf', 10));
    SELECT id INTO role_t FROM roles WHERE code = 'teacher';
    SELECT id INTO role_s FROM roles WHERE code = 'student';
    SELECT id INTO role_p FROM roles WHERE code = 'parent';

    -- ---------------------------------------------------------------- преподаватели
    INSERT INTO users (email, password_hash, full_name, phone, created_at)
    VALUES ('belova@school.ru', v_hash, 'Белова Ирина Викторовна', '+79101230001', m0 - INTERVAL '13 months')
    RETURNING id INTO t_math;
    INSERT INTO users (email, password_hash, full_name, phone, created_at)
    VALUES ('orlov@school.ru', v_hash, 'Орлов Константин Андреевич', '+79101230002', m0 - INTERVAL '13 months')
    RETURNING id INTO t_web;
    INSERT INTO users (email, password_hash, full_name, phone, created_at)
    VALUES ('miller@school.ru', v_hash, 'Миллер Джулия Робертовна', '+79101230003', m0 - INTERVAL '12 months')
    RETURNING id INTO t_eng;
    INSERT INTO users (email, password_hash, full_name, phone, created_at)
    VALUES ('gavrilov@school.ru', v_hash, 'Гаврилов Пётр Семёнович', '+79101230004', m0 - INTERVAL '10 months')
    RETURNING id INTO t_robo;
    INSERT INTO user_roles (user_id, role_id, assigned_by, assigned_at)
    SELECT u, role_t, r_admin, m0 - INTERVAL '12 months' FROM unnest(ARRAY[t_math, t_web, t_eng, t_robo]) u;

    -- ---------------------------------------------------------------- учебные планы и курсы
    INSERT INTO study_plans (title, discipline, methodist_id, criteria_json)
    VALUES ('Математика: подготовка к ОГЭ', 'Математика', r_meth, '{"min_score":65,"lessons":14}')
    RETURNING id INTO p_math;
    INSERT INTO study_plans (title, discipline, methodist_id, criteria_json)
    VALUES ('Английский язык: уровень B1', 'Языки', r_meth, '{"min_score":70,"lessons":12}')
    RETURNING id INTO p_eng;
    INSERT INTO study_plans (title, discipline, methodist_id, criteria_json)
    VALUES ('Робототехника и Arduino', 'Инженерия', r_meth, '{"min_score":60,"lessons":12}')
    RETURNING id INTO p_robo;
    INSERT INTO study_plans (title, discipline, methodist_id, criteria_json)
    VALUES ('Веб-разработка: HTML, CSS, JavaScript', 'Информатика', r_meth, '{"min_score":60,"lessons":16}')
    RETURNING id INTO p_web;

    CREATE TEMP TABLE demo_courses (
        code TEXT, course_id INTEGER, teacher_id INTEGER, start_at TIMESTAMPTZ, lessons INTEGER,
        step INTERVAL, difficulty NUMERIC, popularity NUMERIC, cert_prefix TEXT
    ) ON COMMIT DROP;

    FOR c IN
        SELECT * FROM (VALUES
            ('MATH25', p_math, 'Математика: подготовка к ОГЭ (2025/26)', 18000, 180, t_math,
             m0 - INTERVAL '10 months' + INTERVAL '6 days 18 hours', 14, INTERVAL '7 days', 4, 1.00),
            ('ENGB1',  p_eng,  'English B1 — разговорный курс',        16000, 160, t_eng,
             m0 - INTERVAL '9 months' + INTERVAL '2 days 19 hours', 12, INTERVAL '7 days', 1, 0.85),
            ('ROBO',   p_robo, 'Робототехника и Arduino',              20000, 200, t_robo,
             m0 - INTERVAL '7 months' + INTERVAL '4 days 17 hours', 12, INTERVAL '7 days', 6, 0.70),
            ('ENGSUM', p_eng,  'English B1 — летний интенсив',         11000, 110, t_eng,
             m0 - INTERVAL '5 months' + INTERVAL '1 day 11 hours', 8, INTERVAL '3 days', 0, 0.55),
            ('WEB',    p_web,  'Веб-разработка: HTML, CSS, JavaScript', 24000, 240, t_web,
             m0 - INTERVAL '3 months' + INTERVAL '9 days 18 hours', 16, INTERVAL '7 days', 3, 1.05),
            ('MATH26', p_math, 'Математика: подготовка к ОГЭ (2026/27)', 19000, 190, t_math,
             m0 - INTERVAL '2 months' + INTERVAL '3 days 18 hours', 16, INTERVAL '7 days', 4, 1.10),
            ('PYAUT',  1,      'Python для начинающих (осень 2026)',    15000, 150, t_web,
             m0 - INTERVAL '6 weeks' + INTERVAL '19 hours', 12, INTERVAL '7 days', 2, 0.80),
            ('ENGWIN', p_eng,  'English B1 — зимний поток',             16500, 165, t_eng,
             m0 + INTERVAL '1 month 5 days 19 hours', 12, INTERVAL '7 days', 1, 0.90)
        ) AS v(code, plan_id, title, price, points, teacher, start_at, lessons, step, difficulty, popularity)
    LOOP
        INSERT INTO courses (study_plan_id, title, price, loyalty_points, status, max_students)
        VALUES (c.plan_id, c.title, c.price, c.points, 'published', 60)
        RETURNING id INTO v_course;
        INSERT INTO demo_courses VALUES (c.code, v_course, c.teacher, c.start_at, c.lessons, c.step,
                                         c.difficulty, c.popularity,
                                         CASE c.code WHEN 'MATH25' THEN 'MATH-OGE-25'
                                                     WHEN 'MATH26' THEN 'MATH-OGE-26'
                                                     WHEN 'ENGSUM' THEN 'ENG-B1-SUM'
                                                     WHEN 'ENGWIN' THEN 'ENG-B1-WIN'
                                                     WHEN 'ENGB1'  THEN 'ENG-B1'
                                                     WHEN 'PYAUT'  THEN 'PY-AUT-26'
                                                     ELSE c.code END);
        -- уроки по расписанию: прошедшие проведены (изредка отменены), будущие запланированы
        FOR v_n IN 1..c.lessons LOOP
            INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status)
            VALUES (v_course, c.teacher, 'Занятие ' || v_n,
                    NULL, c.start_at + c.step * (v_n - 1), 'planned');
        END LOOP;
    END LOOP;
    UPDATE lessons ls
    SET status    = CASE WHEN random() < 0.04 THEN 'cancelled' ELSE 'completed' END
    FROM demo_courses d
    WHERE ls.course_id = d.course_id AND ls.scheduled_at < now() - INTERVAL '2 hours';
    UPDATE lessons ls
    SET video_url = 'https://video.school.ru/' || lower(d.code) || '/' || ls.id
    FROM demo_courses d
    WHERE ls.course_id = d.course_id AND ls.status = 'completed';

    -- ---------------------------------------------------------------- ученики и родители
    CREATE TEMP TABLE demo_students (user_id INTEGER, ability NUMERIC, male BOOLEAN, sur TEXT, parent_id INTEGER)
        ON COMMIT DROP;
    FOR v_n IN 1..140 LOOP
        v_male := random() < 0.5;
        v_sur  := surname[1 + floor(random() * array_length(surname, 1))::INT];
        INSERT INTO users (email, password_hash, full_name, phone, created_at)
        VALUES ('st' || lpad((v_n + 2)::TEXT, 3, '0') || '@school.ru', v_hash,
                CASE WHEN v_male
                     THEN v_sur || ' ' || m_first[1 + floor(random() * 20)::INT] || ' ' || patr_m[1 + floor(random() * 10)::INT]
                     ELSE v_sur || 'а ' || f_first[1 + floor(random() * 20)::INT] || ' ' || patr_f[1 + floor(random() * 10)::INT]
                END,
                '+79' || lpad((floor(random() * 1000000000))::BIGINT::TEXT, 9, '0'),
                m0 - INTERVAL '12 months')
        RETURNING id INTO v_id;
        INSERT INTO user_roles (user_id, role_id, assigned_by, assigned_at)
        VALUES (v_id, role_s, r_admin, m0 - INTERVAL '12 months');
        -- «способность» ученика: нормальное распределение (Бокс — Мюллер), среднее 76
        INSERT INTO demo_students VALUES (
            v_id,
            LEAST(98, GREATEST(45, 76 + 11 * sqrt(-2 * ln(1 - random())) * cos(2 * pi() * random()))),
            v_male, v_sur, NULL);
    END LOOP;

    -- у 50 учеников есть родитель в системе (он и оплачивает обучение)
    v_n := 0;
    FOR s IN SELECT * FROM demo_students ORDER BY user_id LIMIT 50 LOOP
        v_n := v_n + 1;
        v_male := random() < 0.3;
        INSERT INTO users (email, password_hash, full_name, phone, created_at)
        VALUES ('pt' || lpad((v_n + 1)::TEXT, 3, '0') || '@school.ru', v_hash,
                CASE WHEN v_male
                     THEN s.sur || ' ' || dad[1 + floor(random() * 10)::INT] || ' ' || patr_m[1 + floor(random() * 10)::INT]
                     ELSE s.sur || 'а ' || mom[1 + floor(random() * 10)::INT] || ' ' || patr_f[1 + floor(random() * 10)::INT]
                END,
                '+79' || lpad((floor(random() * 1000000000))::BIGINT::TEXT, 9, '0'),
                m0 - INTERVAL '12 months')
        RETURNING id INTO v_id;
        INSERT INTO user_roles (user_id, role_id, assigned_by, assigned_at)
        VALUES (v_id, role_p, r_admin, m0 - INTERVAL '12 months');
        INSERT INTO parent_student_links (parent_user_id, student_user_id, relation_type, confirmed_at)
        VALUES (v_id, s.user_id, 'parent', m0 - INTERVAL '12 months');
        UPDATE demo_students SET parent_id = v_id WHERE user_id = s.user_id;
    END LOOP;

    -- ---------------------------------------------------------------- зачисления и оплаты
    -- каждый ученик записывается на 1–3 курса; запись открыта за 6 недель до старта
    -- и в первые две недели занятий (только на уже объявленные курсы)
    FOR s IN SELECT * FROM demo_students ORDER BY user_id LOOP
        v_k := 0;
        FOR c IN SELECT d.*, co.price FROM demo_courses d JOIN courses co ON co.id = d.course_id
                 ORDER BY random() LOOP
            EXIT WHEN v_k >= 3;
            CONTINUE WHEN random() > 0.30 * c.popularity;
            v_enrolled := c.start_at - INTERVAL '42 days' + random() * INTERVAL '56 days';
            CONTINUE WHEN v_enrolled > now() - INTERVAL '1 hour';
            CONTINUE WHEN (SELECT COUNT(*) FROM enrollments WHERE course_id = c.course_id) >= 58;
            v_k := v_k + 1;
            INSERT INTO enrollments (student_user_id, course_id, enrolled_at, status, group_name)
            VALUES (s.user_id, c.course_id, v_enrolled, 'active', upper(replace(c.code, '_', '-')) || '-1')
            RETURNING id INTO v_id;
            v_payer := COALESCE(s.parent_id, s.user_id);
            IF random() < 0.03 THEN
                INSERT INTO payments (enrollment_id, paid_by_user_id, amount, status)
                VALUES (v_id, v_payer, c.price, 'failed');
            ELSE
                v_paid := LEAST(v_enrolled + random() * INTERVAL '36 hours', now() - INTERVAL '30 minutes');
                INSERT INTO payments (enrollment_id, paid_by_user_id, amount, status, paid_at)
                VALUES (v_id, v_payer, c.price, 'paid', v_paid);
            END IF;
        END LOOP;
    END LOOP;

    -- ---------------------------------------------------------------- будущие возвраты
    -- около 6 % оплат возвращаются в первые три недели курса; дата возврата выбирается
    -- заранее, чтобы после неё ученик уже не получал домашних заданий
    CREATE TEMP TABLE demo_refunds (payment_id INTEGER, enrollment_id INTEGER, student_id INTEGER,
                                    course_id INTEGER, amount NUMERIC, payer INTEGER, at TIMESTAMPTZ,
                                    lessons INTEGER) ON COMMIT DROP;
    FOR e IN
        SELECT p.id AS payment_id, p.amount, p.paid_by_user_id, p.paid_at, en.id AS enrollment_id,
               en.student_user_id, en.course_id, d.start_at, d.lessons
        FROM payments p
        JOIN enrollments en ON en.id = p.enrollment_id
        JOIN demo_courses d ON d.course_id = en.course_id
        WHERE p.status = 'paid'
        ORDER BY p.id
    LOOP
        CONTINUE WHEN random() > 0.06;
        v_sub := GREATEST(e.paid_at + INTERVAL '1 day', e.start_at) + random() * INTERVAL '20 days';
        CONTINUE WHEN v_sub > now() - INTERVAL '1 hour';
        INSERT INTO demo_refunds VALUES (e.payment_id, e.enrollment_id, e.student_user_id, e.course_id,
                                         e.amount, e.paid_by_user_id, v_sub, e.lessons);
    END LOOP;

    -- ---------------------------------------------------------------- домашние задания
    -- работа выдаётся по каждому проведённому уроку всем, кто зачислен к этому времени;
    -- срок — 3 суток; вероятность пропуска и опоздания зависит от «способности»
    FOR l IN
        SELECT ls.id, ls.scheduled_at, ls.course_id, d.difficulty
        FROM lessons ls JOIN demo_courses d ON d.course_id = ls.course_id
        WHERE ls.status = 'completed'
        ORDER BY ls.scheduled_at
    LOOP
        FOR e IN
            SELECT en.student_user_id, ds.ability
            FROM enrollments en JOIN demo_students ds ON ds.user_id = en.student_user_id
            WHERE en.course_id = l.course_id AND en.status = 'active' AND en.enrolled_at < l.scheduled_at
              AND NOT EXISTS (SELECT 1 FROM demo_refunds r
                              WHERE r.enrollment_id = en.id AND r.at <= l.scheduled_at)
        LOOP
            v_miss := LEAST(0.20, GREATEST(0.005, 0.10 - (e.ability - 70) * 0.005));
            IF random() < v_miss THEN
                v_sub := NULL;                                           -- не сдал
            ELSIF random() < LEAST(0.30, GREATEST(0.03, 0.12 - (e.ability - 75) * 0.006)) THEN
                v_sub := l.scheduled_at + INTERVAL '3 days' + random() * INTERVAL '4 days';   -- с опозданием
            ELSE
                v_sub := l.scheduled_at + INTERVAL '4 hours' + random() * INTERVAL '66 hours';
            END IF;
            IF v_sub IS NOT NULL AND v_sub > now() - INTERVAL '10 minutes' THEN
                v_sub := NULL;                                           -- срок ещё идёт
            END IF;
            v_score := NULL;
            IF v_sub IS NOT NULL AND v_sub < now() - INTERVAL '2 days' THEN
                v_score := ROUND(LEAST(100, GREATEST(20,
                    e.ability - l.difficulty + 9 * sqrt(-2 * ln(1 - random())) * cos(2 * pi() * random())
                    - CASE WHEN v_sub > l.scheduled_at + INTERVAL '3 days' THEN 6 ELSE 0 END)));
            END IF;
            INSERT INTO homework_submissions (lesson_id, student_user_id, deadline_at, submitted_at, score, feedback)
            VALUES (l.id, e.student_user_id, l.scheduled_at + INTERVAL '3 days', v_sub, v_score,
                    CASE WHEN v_score >= 90 THEN 'Отлично'
                         WHEN v_score >= 75 THEN 'Хорошо'
                         WHEN v_score >= 60 THEN 'Есть ошибки, разберите комментарии'
                         WHEN v_score IS NOT NULL THEN 'Нужно переделать по замечаниям' END);
        END LOOP;
    END LOOP;

    -- ---------------------------------------------------------------- возвраты
    -- сумма пропорциональна непроведённым урокам (как в fn_calc_refund_amount),
    -- платёж -> refunded, зачисление -> dropped
    FOR e IN SELECT * FROM demo_refunds ORDER BY payment_id LOOP
        SELECT COUNT(*) INTO v_n FROM lessons ls
        WHERE ls.course_id = e.course_id AND ls.status = 'completed' AND ls.scheduled_at < e.at;
        INSERT INTO refunds (payment_id, amount, reason, processed_by, processed_at)
        VALUES (e.payment_id, ROUND(e.amount * GREATEST(e.lessons - v_n, 0) / e.lessons, 2),
                (ARRAY['Переезд','Не подошло расписание','Курс оказался сложным','Семейные обстоятельства',
                       'Выбрали другой курс'])[1 + floor(random() * 5)::INT],
                e.payer, e.at);
        UPDATE payments SET status = 'refunded' WHERE id = e.payment_id;
        UPDATE enrollments SET status = 'dropped' WHERE id = e.enrollment_id;
    END LOOP;

    -- ---------------------------------------------------------------- итоги завершённых курсов
    -- сертификат — без долгов и со средним баллом не ниже порога плана;
    -- остальные: часть отчислена, часть продолжает закрывать долги
    FOR c IN
        SELECT d.*, (sp.criteria_json ->> 'min_score')::NUMERIC AS min_score, co.loyalty_points,
               (SELECT MAX(scheduled_at) FROM lessons WHERE course_id = d.course_id) AS last_lesson
        FROM demo_courses d
        JOIN courses co ON co.id = d.course_id
        JOIN study_plans sp ON sp.id = co.study_plan_id
    LOOP
        CONTINUE WHEN c.last_lesson > now() - INTERVAL '10 days';
        v_n := 0;
        FOR e IN
            SELECT en.id,
                   AVG(h.score) AS avg_score,
                   COUNT(*) FILTER (WHERE h.score IS NULL) AS debts
            FROM enrollments en
            LEFT JOIN homework_submissions h ON h.student_user_id = en.student_user_id
                 AND h.lesson_id IN (SELECT id FROM lessons WHERE course_id = c.course_id)
            WHERE en.course_id = c.course_id AND en.status = 'active'
            GROUP BY en.id
            ORDER BY en.id
        LOOP
            IF e.debts = 0 AND e.avg_score >= c.min_score THEN
                v_n := v_n + 1;
                INSERT INTO certificates (enrollment_id, certificate_no, issued_by, issued_at, loyalty_balance)
                VALUES (e.id, 'CERT-' || c.cert_prefix || '-' || lpad(v_n::TEXT, 6, '0'), r_meth,
                        LEAST(c.last_lesson + INTERVAL '3 days' + random() * INTERVAL '7 days', now() - INTERVAL '1 hour'),
                        c.loyalty_points);
                UPDATE enrollments SET status = 'completed' WHERE id = e.id;
            ELSIF random() < 0.6 THEN
                UPDATE enrollments SET status = 'dropped' WHERE id = e.id;
            END IF;
        END LOOP;
        UPDATE courses SET status = 'archived' WHERE id = c.course_id;
    END LOOP;

    -- даты регистрации — незадолго до первого зачисления
    UPDATE users u
    SET created_at = x.first_enroll - INTERVAL '2 days' - random() * INTERVAL '10 days'
    FROM (SELECT ds.user_id, MIN(en.enrolled_at) AS first_enroll
          FROM demo_students ds JOIN enrollments en ON en.student_user_id = ds.user_id
          GROUP BY ds.user_id) x
    WHERE u.id = x.user_id;
    UPDATE users u
    SET created_at = (SELECT created_at FROM users WHERE id = ds.user_id) - INTERVAL '1 day'
    FROM demo_students ds
    WHERE ds.parent_id = u.id;
END
$demo$;

DO $$
DECLARE t TEXT;
BEGIN
    FOREACH t IN ARRAY ARRAY['users', 'user_roles', 'parent_student_links', 'study_plans', 'courses',
                             'lessons', 'enrollments', 'homework_submissions', 'certificates',
                             'payments', 'refunds']
    LOOP
        EXECUTE format('ALTER TABLE %I ENABLE TRIGGER trg_audit_row', t);
    END LOOP;
END $$;

INSERT INTO audit_log (user_id, action, entity_type, entity_id, new_data)
SELECT NULL, 'DEMO_DATA_LOADED', 'database', NULL,
       jsonb_build_object('users', (SELECT COUNT(*) FROM users),
                          'enrollments', (SELECT COUNT(*) FROM enrollments),
                          'homework', (SELECT COUNT(*) FROM homework_submissions),
                          'payments', (SELECT COUNT(*) FROM payments));

COMMIT;

ANALYZE;
