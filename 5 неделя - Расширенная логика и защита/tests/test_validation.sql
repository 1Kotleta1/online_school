-- =====================================================================
-- НЕДЕЛЯ 5. Автотесты серверной валидации (sql/01_validation.sql)
-- Все изменения откатываются (ROLLBACK). «OK …» — проверка пройдена,
-- «FAIL …» — выполнение прерывается.
-- =====================================================================

BEGIN;

CREATE FUNCTION pg_temp.assert_true(p_cond BOOLEAN, p_title TEXT)
RETURNS TEXT LANGUAGE plpgsql AS $$
BEGIN
    IF p_cond IS TRUE THEN RETURN 'OK   ' || p_title; END IF;
    RAISE EXCEPTION 'FAIL %', p_title;
END $$;

CREATE FUNCTION pg_temp.expect_error(p_sql TEXT, p_pattern TEXT, p_title TEXT)
RETURNS TEXT LANGUAGE plpgsql AS $$
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM ILIKE '%' || p_pattern || '%' THEN
            RETURN 'OK   ' || p_title || '  ->  ' || SQLERRM;
        END IF;
        RAISE EXCEPTION 'FAIL % — неожиданная ошибка: %', p_title, SQLERRM;
    END;
    RAISE EXCEPTION 'FAIL % — ожидалась ошибка, но команда выполнена', p_title;
END $$;

-- ---------------------------------------------------------------------
-- Триггер нормализации пользователя
-- ---------------------------------------------------------------------
INSERT INTO users (email, password_hash, full_name, phone)
VALUES ('  New.Student@School.RU ', 'Tmp#pass2026', '  Белова   Ирина  Олеговна ', '8 (900) 123-45-67');

SELECT pg_temp.assert_true(
    (SELECT email = 'new.student@school.ru'
            -- после недели 6 полное ФИО шифруется, в открытом поле фамилия с инициалами
            AND full_name IN ('Белова Ирина Олеговна', 'Белова И. О.')
            AND (phone = '+79001234567' OR phone LIKE '+7900%*%')   -- после недели 6 телефон маскируется
     FROM users WHERE email = 'new.student@school.ru'),
    'V1: email, ФИО и телефон нормализованы триггером');

SELECT pg_temp.expect_error(
    $q$INSERT INTO users (email, password_hash, full_name) VALUES ('bad-email', 'x', 'Иванов Иван')$q$,
    'Некорректный email', 'V2: email без @');
SELECT pg_temp.expect_error(
    $q$INSERT INTO users (email, password_hash, full_name) VALUES ('a1@school.ru', 'x', 'Иванов')$q$,
    'минимум из двух слов', 'V3: ФИО из одного слова');
SELECT pg_temp.expect_error(
    $q$INSERT INTO users (email, password_hash, full_name) VALUES ('a2@school.ru', 'x', 'Иван0в Иван')$q$,
    'только буквы', 'V4: цифра в ФИО');
SELECT pg_temp.expect_error(
    $q$INSERT INTO users (email, password_hash, full_name, phone) VALUES ('a3@school.ru', 'x', 'Иванов Иван', '12-34')$q$,
    'Некорректный номер телефона', 'V5: короткий телефон');
SELECT pg_temp.expect_error(
    $q$INSERT INTO users (email, password_hash, full_name, preferences_json) VALUES ('a4@school.ru', 'x', 'Иванов Иван', '[1,2]')$q$,
    'chk_users_prefs_object', 'V6: настройки — не JSON-объект');

-- ---------------------------------------------------------------------
-- Ограничения CHECK
-- ---------------------------------------------------------------------
SELECT pg_temp.expect_error(
    $q$UPDATE study_plans SET criteria_json = '{"min_score": 150}' WHERE id = 1$q$,
    'chk_plans_criteria', 'V7: min_score вне диапазона 0–100');
SELECT pg_temp.expect_error(
    $q$UPDATE study_plans SET criteria_json = '{"min_score": "много"}' WHERE id = 1$q$,
    'chk_plans_criteria', 'V8: min_score — не число');
SELECT pg_temp.expect_error(
    $q$UPDATE courses SET title = '   ' WHERE id = 1$q$,
    'chk_courses_title', 'V9: пустое название курса');
SELECT pg_temp.expect_error(
    $q$UPDATE lessons SET video_url = 'http://insecure.example/v' WHERE id = 1$q$,
    'chk_lessons_video_url', 'V10: ссылка на видео без HTTPS');
SELECT pg_temp.expect_error(
    $q$UPDATE parent_student_links SET relation_type = 'friend' WHERE id = 1$q$,
    'chk_psl_relation', 'V11: недопустимый тип связи');
SELECT pg_temp.expect_error(
    $q$UPDATE enrollments SET group_name = 'py 2026 a' WHERE id = 1$q$,
    'chk_enroll_group', 'V12: код группы в нижнем регистре и с пробелами');
SELECT pg_temp.expect_error(
    $q$UPDATE courses SET max_students = 0 WHERE id = 1$q$,
    'chk_courses_max_students', 'V13: вместимость курса 0');
SELECT pg_temp.expect_error(
    $q$UPDATE homework_submissions SET feedback = repeat('a', 2001) WHERE id = 1$q$,
    'chk_hw_feedback_len', 'V14: отзыв длиннее 2000 символов');

-- ---------------------------------------------------------------------
-- Вместимость курса (проверка в триггере зачислений)
-- ---------------------------------------------------------------------
UPDATE courses SET max_students = 2 WHERE id = 1;   -- на курсе уже 2 активных ученика
SELECT pg_temp.expect_error(
    $q$INSERT INTO enrollments (student_user_id, course_id) VALUES ((SELECT id FROM users WHERE email = 'new.student@school.ru'), 1)$q$,
    'нет свободных мест', 'V15: запись на заполненный курс');

ROLLBACK;
