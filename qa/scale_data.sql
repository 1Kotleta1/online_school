-- Генерация большого объёма данных для испытаний (только для временной базы school_test_*).
-- Все триггеры включены: ФИО шифруются, зачисления и работы проверяются, изменения пишутся в журнал аудита.
-- Переменные psql: students — число учеников, courses — новых курсов (по 10 уроков),
-- per_student — курсов на ученика, hw — работ на одно зачисление (не больше 10).
\set ON_ERROR_STOP on
\timing on

DO $$ BEGIN
    IF current_database() NOT LIKE 'school_test_%' THEN
        RAISE EXCEPTION 'Генерация данных разрешена только во временной базе school_test_*';
    END IF;
END $$;

-- 1. Ученики: один заранее посчитанный хеш bcrypt на всех (иначе bcrypt занял бы часы),
--    совершеннолетние, роль student
CREATE TEMP TABLE scale_hash AS SELECT crypt('Load#2026', gen_salt('bf', 4)) AS h;
INSERT INTO users (email, password_hash, full_name, birth_date, is_active)
SELECT 'load' || g || '@scale.test', (SELECT h FROM scale_hash), 'Нагрузочный Ученик',
       DATE '1975-01-01' + (g % 10950), TRUE
FROM generate_series(1, :students) g;
INSERT INTO user_roles (user_id, role_id)
SELECT u.id, (SELECT id FROM roles WHERE code = 'student')
FROM users u WHERE u.email LIKE 'load%@scale.test';

-- 2. Курсы (опубликованы, без ограничения мест) и уроки преподавателей
CREATE TEMP TABLE scale_teachers AS
SELECT row_number() OVER (ORDER BY ur.user_id) - 1 AS k, ur.user_id
FROM user_roles ur JOIN roles r ON r.id = ur.role_id WHERE r.code = 'teacher';
INSERT INTO courses (study_plan_id, title, price, loyalty_points, status, max_students, age_group, description)
SELECT (SELECT min(id) FROM study_plans WHERE archived_at IS NULL) + 0, 'Нагрузочный курс ' || g,
       5000 + (g % 20) * 1000, 50, 'published', NULL, '18+', 'Курс для испытаний на большом объёме данных'
FROM generate_series(1, :courses) g;
CREATE TEMP TABLE scale_courses AS
SELECT row_number() OVER (ORDER BY id) - 1 AS k, id, price FROM courses WHERE title LIKE 'Нагрузочный курс %';
INSERT INTO lessons (course_id, teacher_id, title, scheduled_at, status, homework_task, duration_min)
SELECT c.id, t.user_id, 'Урок ' || n, now() - INTERVAL '300 days' + n * INTERVAL '20 days', 'completed',
       'Выполнить задание урока ' || n, 45
FROM scale_courses c
CROSS JOIN generate_series(1, 10) n
JOIN scale_teachers t ON t.k = (c.k + n) % (SELECT count(*) FROM scale_teachers);

-- 3. Зачисления и платежи: каждый ученик — на per_student разных курсов, даты за последний год
CREATE TEMP TABLE scale_students AS
SELECT row_number() OVER (ORDER BY id) - 1 AS k, id FROM users WHERE email LIKE 'load%@scale.test';
INSERT INTO enrollments (student_user_id, course_id, status, group_name, enrolled_at)
SELECT s.id, c.id, 'active', 'LOAD-1', now() - ((s.k * 7 + j * 13) % 360) * INTERVAL '1 day'
FROM scale_students s
CROSS JOIN generate_series(0, :per_student - 1) j
JOIN scale_courses c ON c.k = (s.k * 7 + j * 61) % (SELECT count(*) FROM scale_courses);
INSERT INTO payments (enrollment_id, paid_by_user_id, amount, status, paid_at)
SELECT e.id, e.student_user_id, c.price, 'paid', e.enrolled_at
FROM enrollments e JOIN scale_courses c ON c.id = e.course_id
WHERE e.group_name = 'LOAD-1';

-- 4. Домашние задания: hw работ на зачисление, 70 % оценены, 20 % сданы, 10 % не сданы
INSERT INTO homework_submissions (lesson_id, student_user_id, deadline_at, submitted_at, score, status)
SELECT l.id, e.student_user_id, l.scheduled_at + INTERVAL '7 days',
       CASE WHEN (e.id + n) % 10 = 0 THEN NULL ELSE l.scheduled_at + INTERVAL '3 days' END,
       CASE WHEN (e.id + n) % 10 BETWEEN 3 AND 9 THEN 40 + (e.id * 7 + n * 11) % 61 END,
       CASE WHEN (e.id + n) % 10 = 0 THEN 'pending' WHEN (e.id + n) % 10 IN (1, 2) THEN 'submitted' ELSE 'graded' END
FROM enrollments e
CROSS JOIN generate_series(1, :hw) n
JOIN LATERAL (SELECT id, scheduled_at FROM lessons WHERE course_id = e.course_id ORDER BY id OFFSET n - 1 LIMIT 1) l ON TRUE
WHERE e.group_name = 'LOAD-1';

ANALYZE;
