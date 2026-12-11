-- =====================================================================
-- Платформа онлайн-школы — НЕДЕЛЯ 7. Файл 1 из 1
-- Поддержка клиент-серверного приложения и REST API на стороне СУБД
--
--  * учётная запись os_guest (LOGIN, группа school_guest) — под ней
--    ядро REST API выполняет вход пользователя (fn_authenticate) и
--    отдаёт публичные данные (каталог курсов, проверка сертификата);
--  * после входа каждый запрос API выполняется под учётной записью
--    роли пользователя (os_student, os_parent, os_teacher, os_methodist,
--    os_admin) с параметром сеанса app.user_id — действуют права RBAC
--    и политики RLS недели 6, приложение не получает лишних прав;
--  * fn_api_session_valid — проверка при каждом запросе, что учётная
--    запись не отключена, не заблокирована и всё ещё имеет роль
--    (токен, выданный до блокировки, сразу перестаёт работать);
--  * представления «личного кабинета» для преподавателя и родителя.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Учётная запись гостя для REST API
-- ---------------------------------------------------------------------
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'os_guest') THEN
        CREATE ROLE os_guest LOGIN PASSWORD 'Guest#2026' CONNECTION LIMIT 20;
    END IF;
END $$;
GRANT school_guest TO os_guest;
COMMENT ON ROLE os_guest IS 'Онлайн-школа: подключение REST API до входа пользователя';

-- ---------------------------------------------------------------------
-- 2. Проверка сессии API
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_api_session_valid(p_user_id INTEGER, p_role_code VARCHAR)
RETURNS BOOLEAN
LANGUAGE sql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM users u
        JOIN user_roles ur ON ur.user_id = u.id
        JOIN roles r       ON r.id = ur.role_id
        WHERE u.id = p_user_id
          AND r.code = p_role_code
          AND u.is_active
          AND (u.locked_until IS NULL OR u.locked_until <= now()));
$$;
COMMENT ON FUNCTION fn_api_session_valid(INTEGER, VARCHAR) IS
    'REST API: учётная запись активна, не заблокирована и имеет указанную роль';

REVOKE EXECUTE ON FUNCTION fn_api_session_valid(INTEGER, VARCHAR) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION fn_api_session_valid(INTEGER, VARCHAR) TO school_guest;

-- ---------------------------------------------------------------------
-- 3. Представления личного кабинета
-- ---------------------------------------------------------------------
-- преподаватель: работы учеников по своим урокам
CREATE OR REPLACE VIEW v_my_lesson_homework WITH (security_barrier) AS
SELECT hs.id, hs.lesson_id, l.title AS lesson_title, c.title AS course_title,
       hs.student_user_id AS student_id, s.full_name AS student_name,
       hs.deadline_at, hs.submitted_at, hs.score, hs.feedback, hs.status
FROM homework_submissions hs
JOIN lessons l ON l.id = hs.lesson_id
JOIN courses c ON c.id = l.course_id
JOIN users   s ON s.id = hs.student_user_id
WHERE l.teacher_id = fn_app_user_id();

-- родитель: домашние задания своих детей (только подтверждённая связь)
CREATE OR REPLACE VIEW v_my_children_homework WITH (security_barrier) AS
SELECT hs.id, s.id AS student_id, s.full_name AS student_name, c.title AS course_title,
       l.title AS lesson_title, hs.deadline_at, hs.submitted_at, hs.score, hs.status
FROM homework_submissions hs
JOIN users   s ON s.id = hs.student_user_id
JOIN lessons l ON l.id = hs.lesson_id
JOIN courses c ON c.id = l.course_id
WHERE EXISTS (SELECT 1 FROM parent_student_links psl
              WHERE psl.parent_user_id = fn_app_user_id()
                AND psl.student_user_id = hs.student_user_id
                AND psl.confirmed_at IS NOT NULL);

COMMENT ON VIEW v_my_lesson_homework   IS 'Кабинет преподавателя: работы по его урокам';
COMMENT ON VIEW v_my_children_homework IS 'Кабинет родителя: домашние задания детей';

REVOKE ALL ON v_my_lesson_homework, v_my_children_homework FROM PUBLIC;
GRANT SELECT ON v_my_lesson_homework   TO school_teacher;
GRANT SELECT ON v_my_children_homework TO school_parent;
-- администратор видит все таблицы и представления (матрица недели 6)
GRANT SELECT ON v_my_lesson_homework, v_my_children_homework TO school_admin;

-- ученик: свои зачисления (нужны id для проверки права на сертификат)
CREATE OR REPLACE VIEW v_my_enrollments WITH (security_barrier) AS
SELECT e.id, e.course_id, c.title AS course_title, e.group_name, e.status, e.enrolled_at,
       (SELECT count(*) FROM lessons l WHERE l.course_id = c.id) AS lessons_count,
       (SELECT cert.certificate_no FROM certificates cert WHERE cert.enrollment_id = e.id
        ORDER BY cert.id DESC LIMIT 1) AS certificate_no
FROM enrollments e
JOIN courses c ON c.id = e.course_id
WHERE e.student_user_id = fn_app_user_id();

COMMENT ON VIEW v_my_enrollments IS 'Кабинет ученика: зачисления на курсы';
REVOKE ALL ON v_my_enrollments FROM PUBLIC;
GRANT SELECT ON v_my_enrollments TO school_student, school_admin;

-- ученик: к «моим домашним заданиям» (неделя 6) добавлен id урока —
-- по нему клиент отправляет работу (sp_submit_homework); прежние столбцы не меняются
CREATE OR REPLACE VIEW v_my_homework WITH (security_barrier) AS
SELECT hs.id, c.title AS course_title, l.title AS lesson_title, hs.deadline_at,
       hs.submitted_at, hs.score, hs.feedback, hs.status, hs.lesson_id
FROM homework_submissions hs
JOIN lessons l ON l.id = hs.lesson_id
JOIN courses c ON c.id = l.course_id
WHERE hs.student_user_id = fn_app_user_id();
