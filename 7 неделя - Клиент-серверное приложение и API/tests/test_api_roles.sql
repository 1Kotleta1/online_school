-- =====================================================================
-- НЕДЕЛЯ 7. Автотесты поддержки REST API на стороне СУБД
-- Учётная запись os_guest, проверка сессии API, представления кабинетов,
-- работа ядра под учётными записями ролей (RBAC + RLS).
-- Запуск от владельца БД (postgres) после всех скриптов.
-- Все изменения откатываются (ROLLBACK).
-- =====================================================================

BEGIN;

CREATE FUNCTION pg_temp.assert_true(p_cond BOOLEAN, p_title TEXT)
RETURNS TEXT LANGUAGE plpgsql AS $$
BEGIN
    IF p_cond IS TRUE THEN RETURN 'OK   ' || p_title; END IF;
    RAISE EXCEPTION 'FAIL %', p_title;
END $$;

-- =====================================================================
-- 1. Учётная запись гостя API
-- =====================================================================
SELECT pg_temp.assert_true(
    (SELECT rolcanlogin AND NOT rolsuper AND NOT rolcreaterole AND NOT rolbypassrls
     FROM pg_roles WHERE rolname = 'os_guest'),
    'A1: os_guest — учётная запись LOGIN без административных атрибутов');
SELECT pg_temp.assert_true(
    pg_has_role('os_guest', 'school_guest', 'MEMBER')
    AND NOT pg_has_role('os_guest', 'school_student', 'MEMBER')
    AND NOT pg_has_role('os_guest', 'school_admin', 'MEMBER'),
    'A1: os_guest входит только в группу school_guest');

-- =====================================================================
-- 2. Проверка сессии API (fn_api_session_valid)
-- =====================================================================
SELECT pg_temp.assert_true(
    fn_api_session_valid(5, 'student') AND fn_api_session_valid(1, 'admin')
    AND NOT fn_api_session_valid(5, 'admin') AND NOT fn_api_session_valid(999, 'student'),
    'A2: токен действителен только для существующей роли пользователя');

CALL sp_admin_set_active(1, 6, false, 'тест недели 7');
SELECT pg_temp.assert_true(NOT fn_api_session_valid(6, 'student'),
    'A3: отключённый администратором пользователь — сессия API недействительна');
CALL sp_admin_set_active(1, 6, true, NULL);

UPDATE users SET locked_until = now() + INTERVAL '15 minutes' WHERE id = 6;
SELECT pg_temp.assert_true(NOT fn_api_session_valid(6, 'student'),
    'A3: заблокированный после подбора пароля — сессия API недействительна');
UPDATE users SET locked_until = NULL WHERE id = 6;

CALL sp_admin_grant_role(1, 3, 'methodist');
CALL sp_admin_revoke_role(1, 3, 'teacher');
SELECT pg_temp.assert_true(NOT fn_api_session_valid(3, 'teacher') AND fn_api_session_valid(3, 'methodist'),
    'A3: роль отозвана — токен этой роли сразу перестаёт работать, другая роль действует');
CALL sp_admin_grant_role(1, 3, 'teacher');
CALL sp_admin_revoke_role(1, 3, 'methodist');
SELECT pg_temp.assert_true(fn_api_session_valid(3, 'teacher'), 'A3: роль возвращена');

SELECT pg_temp.assert_true(
    NOT has_function_privilege('public', 'fn_api_session_valid(integer, character varying)', 'EXECUTE'),
    'A4: fn_api_session_valid не доступна PUBLIC (только ролям платформы)');

-- =====================================================================
-- 3. Гость API: вход, каталог, проверка сертификата
-- =====================================================================
SET LOCAL ROLE os_guest;
DO $$
DECLARE r RECORD;
BEGIN
    SELECT * INTO r FROM fn_authenticate('student1@school.ru', 'Student1#2026');
    IF r.status <> 'ok' OR r.user_id <> 5 OR NOT ('student' = ANY (r.roles)) THEN
        RAISE EXCEPTION 'FAIL A5: вход через os_guest';
    END IF;
    IF (SELECT COUNT(*) FROM v_course_catalog) = 0 THEN RAISE EXCEPTION 'FAIL A5: каталог'; END IF;
    IF NOT (SELECT is_valid FROM fn_verify_certificate('CERT-ENG-A2-000123')) THEN
        RAISE EXCEPTION 'FAIL A5: проверка сертификата';
    END IF;
    RAISE NOTICE 'OK   A5: гость API выполняет вход, читает каталог и проверяет сертификат';
    BEGIN
        PERFORM * FROM users;
        RAISE EXCEPTION 'FAIL A6: гость прочитал таблицу users';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'OK   A6: гостю запрещена таблица users  ->  %', SQLERRM;
    END;
    BEGIN
        PERFORM * FROM v_my_lesson_homework;
        RAISE EXCEPTION 'FAIL A6: гость прочитал кабинет преподавателя';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'OK   A6: гостю запрещены представления кабинетов  ->  %', SQLERRM;
    END;
END $$;
RESET ROLE;

-- =====================================================================
-- 4. Представления кабинетов под учётными записями ролей
-- =====================================================================
SET LOCAL ROLE os_student;
SELECT set_config('app.user_id', '5', true);
DO $$
BEGIN
    IF (SELECT COUNT(*) FROM v_my_enrollments) <> 1 THEN RAISE EXCEPTION 'FAIL A7: v_my_enrollments'; END IF;
    IF EXISTS (SELECT 1 FROM v_my_homework WHERE lesson_id IS NULL) THEN RAISE EXCEPTION 'FAIL A7: lesson_id'; END IF;
    RAISE NOTICE 'OK   A7: ученик видит свои зачисления, у заданий есть id урока для сдачи через API';
    BEGIN
        PERFORM * FROM v_my_children_homework;
        RAISE EXCEPTION 'FAIL A7: ученик открыл кабинет родителя';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'OK   A7: ученику запрещён кабинет родителя  ->  %', SQLERRM;
    END;
    BEGIN
        INSERT INTO courses (study_plan_id, title, price) VALUES (1, 'Взлом', 0);
        RAISE EXCEPTION 'FAIL A7: ученик создал курс';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'OK   A7: ученику запрещено создавать курсы  ->  %', SQLERRM;
    END;
END $$;
RESET ROLE;

SET LOCAL ROLE os_teacher;
SELECT set_config('app.user_id', '3', true);
DO $$
DECLARE n INTEGER;
BEGIN
    IF (SELECT COUNT(*) FROM v_my_lesson_homework) <> 3 THEN RAISE EXCEPTION 'FAIL A8: работы преподавателя 3'; END IF;
    UPDATE lessons SET video_url = 'https://video.school.ru/a8' WHERE id = 3;
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n <> 1 THEN RAISE EXCEPTION 'FAIL A8: свой урок не изменён'; END IF;
    UPDATE lessons SET video_url = 'https://video.school.ru/x' WHERE id = 4;
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n <> 0 THEN RAISE EXCEPTION 'FAIL A8: изменён чужой урок'; END IF;
    RAISE NOTICE 'OK   A8: преподаватель 3 видит работы по своим урокам и меняет только свои уроки (RLS)';
    BEGIN
        UPDATE lessons SET title = 'Другое название' WHERE id = 3;
        RAISE EXCEPTION 'FAIL A8: преподаватель изменил название урока';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'OK   A8: название урока преподавателю менять нельзя (права на столбцы)  ->  %', SQLERRM;
    END;
END $$;
SELECT set_config('app.user_id', '4', true);
SELECT pg_temp.assert_true((SELECT COUNT(*) = 0 FROM v_my_lesson_homework),
    'A8: преподаватель 4 не видит работы по урокам преподавателя 3');
RESET ROLE;

SET LOCAL ROLE os_parent;
SELECT set_config('app.user_id', '7', true);
SELECT pg_temp.assert_true(
    (SELECT COUNT(*) = 2 AND bool_and(student_id = 5) FROM v_my_children_homework),
    'A9: родитель видит задания только своего ребёнка (подтверждённая связь)');
RESET ROLE;

SET LOCAL ROLE os_methodist;
SELECT set_config('app.user_id', '2', true);
INSERT INTO courses (study_plan_id, title, price, loyalty_points) VALUES (1, 'Курс из API', 1000, 10);
SELECT pg_temp.assert_true(
    (SELECT status = 'draft' FROM courses WHERE title = 'Курс из API'),
    'A10: методист создаёт курс через API (по умолчанию черновик)');
RESET ROLE;

-- =====================================================================
-- 5. Матрица прав на новые объекты
-- =====================================================================
SELECT pg_temp.assert_true(
    has_table_privilege('school_teacher', 'v_my_lesson_homework', 'SELECT')
    AND has_table_privilege('school_parent', 'v_my_children_homework', 'SELECT')
    AND has_table_privilege('school_student', 'v_my_enrollments', 'SELECT')
    AND NOT has_table_privilege('school_guest', 'v_my_enrollments', 'SELECT')
    AND NOT has_table_privilege('school_student', 'v_my_lesson_homework', 'SELECT')
    AND NOT has_table_privilege('school_teacher', 'v_my_lesson_homework', 'INSERT'),
    'A11: представления кабинетов доступны только своим ролям и только на чтение');

ROLLBACK;
