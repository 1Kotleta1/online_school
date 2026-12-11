-- =====================================================================
-- Платформа онлайн-школы — НЕДЕЛЯ 6. Файл 2 из 6
-- Ролевая модель доступа (RBAC) на уровне СУБД
--
--  * групповые роли school_* соответствуют ролям предметной области
--    (матрица доступа из раздела 1 ПЗ);
--  * демонстрационные учётные записи os_* (LOGIN) входят в группы;
--  * у PUBLIC отозваны все права — принцип минимальных привилегий;
--  * бизнес-операции выполняются через процедуры SECURITY DEFINER,
--    прямой доступ к таблицам выдан только там, где он необходим;
--  * построчная защита (RLS) для платежей, домашних заданий и уроков;
--  * представления v_my_* — «личный кабинет»: строки текущего
--    пользователя приложения (параметр сеанса app.user_id).
--
-- Роли кластера создаются один раз (CREATE ROLE идемпотентен за счёт
-- проверки pg_roles). Пароли демонстрационных ролей — см. README недели 6;
-- в рабочей среде их обязательно сменить: ALTER ROLE os_admin PASSWORD '…';
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Групповые роли (NOLOGIN) и иерархия
-- ---------------------------------------------------------------------
DO $$
DECLARE
    r TEXT;
BEGIN
    FOREACH r IN ARRAY ARRAY['school_guest', 'school_student', 'school_parent', 'school_teacher',
                             'school_methodist', 'school_admin', 'school_backup']
    LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
            EXECUTE format('CREATE ROLE %I NOLOGIN', r);
        END IF;
    END LOOP;
END $$;

COMMENT ON ROLE school_guest     IS 'Онлайн-школа: гость (каталог, проверка сертификата, вход)';
COMMENT ON ROLE school_student   IS 'Онлайн-школа: ученик';
COMMENT ON ROLE school_parent    IS 'Онлайн-школа: родитель';
COMMENT ON ROLE school_teacher   IS 'Онлайн-школа: преподаватель';
COMMENT ON ROLE school_methodist IS 'Онлайн-школа: методист';
COMMENT ON ROLE school_admin     IS 'Онлайн-школа: администратор';
COMMENT ON ROLE school_backup    IS 'Онлайн-школа: служебная роль резервного копирования';

-- каждая пользовательская роль наследует права гостя
GRANT school_guest TO school_student, school_parent, school_teacher, school_methodist, school_admin;
-- резервное копирование: чтение всех данных без права изменения
GRANT pg_read_all_data TO school_backup;
-- администратор видит статистику сервера (мониторинг)
GRANT pg_read_all_stats TO school_admin;

-- ---------------------------------------------------------------------
-- 2. Демонстрационные учётные записи (LOGIN)
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_logins CONSTANT TEXT[][] := ARRAY[
        ['os_student',   'school_student',   'Student#2026'],
        ['os_parent',    'school_parent',    'Parent#2026'],
        ['os_teacher',   'school_teacher',   'Teacher#2026'],
        ['os_methodist', 'school_methodist', 'Methodist#2026'],
        ['os_admin',     'school_admin',     'Admin#2026'],
        ['os_backup',    'school_backup',    'Backup#2026']];
    i INTEGER;
BEGIN
    FOR i IN 1 .. array_length(v_logins, 1) LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = v_logins[i][1]) THEN
            EXECUTE format('CREATE ROLE %I LOGIN PASSWORD %L CONNECTION LIMIT 20',
                           v_logins[i][1], v_logins[i][3]);
        END IF;
        EXECUTE format('GRANT %I TO %I', v_logins[i][2], v_logins[i][1]);
    END LOOP;
END $$;

-- pg_read_all_data не обходит RLS, а pg_dump требует полного чтения таблиц:
-- служебной учётной записи резервного копирования выдаётся BYPASSRLS
-- CREATEDB — для проверки восстановления копии в отдельную БД из панели
ALTER ROLE os_backup BYPASSRLS CREATEDB;

-- ---------------------------------------------------------------------
-- 3. Отзыв прав по умолчанию (PUBLIC)
-- ---------------------------------------------------------------------
DO $$
BEGIN
    EXECUTE format('REVOKE ALL ON DATABASE %I FROM PUBLIC', current_database());
    EXECUTE format('GRANT CONNECT, TEMPORARY ON DATABASE %I TO school_guest, school_backup', current_database());
END $$;

REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO school_guest, school_backup;

REVOKE ALL     ON ALL TABLES    IN SCHEMA public FROM PUBLIC;
REVOKE ALL     ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC;
REVOKE EXECUTE ON ALL PROCEDURES IN SCHEMA public FROM PUBLIC;

-- новые функции, созданные в следующих скриптах, тоже закрыты по умолчанию
ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE ALL ON TABLES FROM PUBLIC;

-- ---------------------------------------------------------------------
-- 4. Бизнес-процедуры и триггерные функции — SECURITY DEFINER
--    Вызывающему достаточно права EXECUTE; доступ к таблицам процедура
--    получает от владельца. Фиксированный search_path исключает подмену
--    объектов через временную схему (атака search_path hijacking).
--    sp_mark_overdue_homework остаётся SECURITY INVOKER: процедуры с
--    COMMIT внутри не могут быть SECURITY DEFINER — это служебное задание
--    планировщика, запускаемое владельцем БД.
-- ---------------------------------------------------------------------
DO $$
DECLARE
    r RECORD;
BEGIN
    FOR r IN
        SELECT p.oid::regprocedure AS sig, p.prokind
        FROM pg_proc p
        WHERE p.pronamespace = 'public'::regnamespace
          AND p.proname = ANY (ARRAY[
                'fn_has_role', 'sp_write_audit', 'sp_assign_role', 'sp_enroll_and_pay',
                'sp_assign_homework', 'sp_submit_homework', 'sp_grade_homework',
                'sp_issue_certificate', 'sp_archive_study_plan',
                'fn_certificate_eligibility', 'fn_loyalty_summary', 'fn_verify_certificate',
                'fn_calc_refund_amount', 'sp_refund_payment', 'sp_bulk_enroll',
                'trg_fn_users_normalize', 'trg_fn_homework_validate', 'trg_fn_enrollment_validate',
                'trg_fn_certificate_protect', 'trg_fn_payment_validate'])
    LOOP
        EXECUTE format('ALTER %s %s SECURITY DEFINER SET search_path = public, pg_temp',
                       CASE r.prokind WHEN 'p' THEN 'PROCEDURE' ELSE 'FUNCTION' END, r.sig);
    END LOOP;
END $$;

-- ---------------------------------------------------------------------
-- 5. Контекст пользователя приложения
--    Приложение после аутентификации выполняет:
--      SELECT set_config('app.user_id', '<id>', false);
--    Функции RLS и представления v_my_* опираются на это значение.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_app_user_id()
RETURNS INTEGER
LANGUAGE sql STABLE AS $$
    SELECT NULLIF(current_setting('app.user_id', true), '')::INTEGER;
$$;

-- вспомогательные функции политик RLS (SECURITY DEFINER: политике не нужны
-- права на связанные таблицы)
CREATE OR REPLACE FUNCTION fn_rls_enrollment_student(p_enrollment_id INTEGER)
RETURNS INTEGER
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT student_user_id FROM enrollments WHERE id = p_enrollment_id;
$$;

CREATE OR REPLACE FUNCTION fn_rls_lesson_teacher(p_lesson_id INTEGER)
RETURNS INTEGER
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT teacher_id FROM lessons WHERE id = p_lesson_id;
$$;

CREATE OR REPLACE FUNCTION fn_rls_is_parent_of(p_parent_id INTEGER, p_student_id INTEGER)
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM parent_student_links
                   WHERE parent_user_id = p_parent_id AND student_user_id = p_student_id
                     AND confirmed_at IS NOT NULL);
$$;

-- ---------------------------------------------------------------------
-- 6. Построчная защита (Row Level Security)
--    Владелец таблиц и функции SECURITY DEFINER политиками не ограничены.
-- ---------------------------------------------------------------------
ALTER TABLE payments             ENABLE ROW LEVEL SECURITY;
ALTER TABLE homework_submissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE lessons              ENABLE ROW LEVEL SECURITY;

-- payments
DROP POLICY IF EXISTS pay_staff ON payments;
CREATE POLICY pay_staff ON payments FOR ALL TO school_admin, school_methodist
    USING (TRUE) WITH CHECK (TRUE);
DROP POLICY IF EXISTS pay_owner ON payments;
CREATE POLICY pay_owner ON payments FOR SELECT TO school_student, school_parent
    USING (paid_by_user_id = fn_app_user_id()
           OR fn_rls_enrollment_student(enrollment_id) = fn_app_user_id()
           OR fn_rls_is_parent_of(fn_app_user_id(), fn_rls_enrollment_student(enrollment_id)));

-- homework_submissions
DROP POLICY IF EXISTS hw_staff ON homework_submissions;
CREATE POLICY hw_staff ON homework_submissions FOR ALL TO school_admin, school_methodist
    USING (TRUE) WITH CHECK (TRUE);
DROP POLICY IF EXISTS hw_teacher ON homework_submissions;
CREATE POLICY hw_teacher ON homework_submissions FOR SELECT TO school_teacher
    USING (fn_rls_lesson_teacher(lesson_id) = fn_app_user_id());
DROP POLICY IF EXISTS hw_student ON homework_submissions;
CREATE POLICY hw_student ON homework_submissions FOR SELECT TO school_student
    USING (student_user_id = fn_app_user_id());
DROP POLICY IF EXISTS hw_parent ON homework_submissions;
CREATE POLICY hw_parent ON homework_submissions FOR SELECT TO school_parent
    USING (fn_rls_is_parent_of(fn_app_user_id(), student_user_id));

-- lessons: расписание видят все, изменять — методист/администратор
-- и преподаватель (только свои уроки)
DROP POLICY IF EXISTS les_read ON lessons;
CREATE POLICY les_read ON lessons FOR SELECT TO PUBLIC USING (TRUE);
DROP POLICY IF EXISTS les_staff ON lessons;
CREATE POLICY les_staff ON lessons FOR ALL TO school_admin, school_methodist
    USING (TRUE) WITH CHECK (TRUE);
DROP POLICY IF EXISTS les_teacher_update ON lessons;
CREATE POLICY les_teacher_update ON lessons FOR UPDATE TO school_teacher
    USING (teacher_id = fn_app_user_id()) WITH CHECK (teacher_id = fn_app_user_id());

-- ---------------------------------------------------------------------
-- 7. Представления «личного кабинета» (security_barrier)
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_my_profile WITH (security_barrier) AS
SELECT u.id, u.email, u.full_name, u.phone AS phone_masked, u.preferences_json,
       u.last_login_at,
       ARRAY(SELECT r.code FROM user_roles ur JOIN roles r ON r.id = ur.role_id
             WHERE ur.user_id = u.id ORDER BY r.code) AS roles
FROM users u
WHERE u.id = fn_app_user_id();

CREATE OR REPLACE VIEW v_my_schedule WITH (security_barrier) AS
SELECT c.title AS course_title, l.id AS lesson_id, l.title AS lesson_title,
       l.scheduled_at, l.status, l.video_url, t.full_name AS teacher_name
FROM enrollments e
JOIN courses c ON c.id = e.course_id
JOIN lessons l ON l.course_id = c.id
JOIN users   t ON t.id = l.teacher_id
WHERE e.student_user_id = fn_app_user_id()
  AND e.status IN ('active', 'suspended');

CREATE OR REPLACE VIEW v_my_homework WITH (security_barrier) AS
SELECT hs.id, c.title AS course_title, l.title AS lesson_title, hs.deadline_at,
       hs.submitted_at, hs.score, hs.feedback, hs.status
FROM homework_submissions hs
JOIN lessons l ON l.id = hs.lesson_id
JOIN courses c ON c.id = l.course_id
WHERE hs.student_user_id = fn_app_user_id();

CREATE OR REPLACE VIEW v_my_certificates WITH (security_barrier) AS
SELECT ce.certificate_no, c.title AS course_title, ce.issued_at, ce.loyalty_balance, ce.status
FROM certificates ce
JOIN enrollments e ON e.id = ce.enrollment_id
JOIN courses c     ON c.id = e.course_id
WHERE e.student_user_id = fn_app_user_id();

CREATE OR REPLACE VIEW v_my_payments WITH (security_barrier) AS
SELECT p.id, c.title AS course_title, s.full_name AS student_name,
       p.amount, p.status, p.paid_at
FROM payments p
JOIN enrollments e ON e.id = p.enrollment_id
JOIN courses c     ON c.id = e.course_id
JOIN users s       ON s.id = e.student_user_id
WHERE p.paid_by_user_id = fn_app_user_id()
   OR e.student_user_id = fn_app_user_id();

CREATE OR REPLACE VIEW v_my_children WITH (security_barrier) AS
SELECT s.id AS student_id, s.full_name AS student_name, psl.relation_type,
       (SELECT COUNT(*) FROM enrollments e
        WHERE e.student_user_id = s.id AND e.status = 'active') AS active_courses,
       (SELECT ROUND(AVG(hs.score), 1) FROM homework_submissions hs
        WHERE hs.student_user_id = s.id AND hs.score IS NOT NULL) AS avg_score
FROM parent_student_links psl
JOIN users s ON s.id = psl.student_user_id
WHERE psl.parent_user_id = fn_app_user_id()
  AND psl.confirmed_at IS NOT NULL;

CREATE OR REPLACE VIEW v_my_lessons WITH (security_barrier) AS
SELECT l.id, c.title AS course_title, l.title, l.scheduled_at, l.status,
       COUNT(hs.id) FILTER (WHERE hs.status IN ('submitted', 'late') AND hs.score IS NULL) AS to_grade,
       COUNT(hs.id) AS homework_total
FROM lessons l
JOIN courses c ON c.id = l.course_id
LEFT JOIN homework_submissions hs ON hs.lesson_id = l.id
WHERE l.teacher_id = fn_app_user_id()
GROUP BY l.id, c.title;

-- ---------------------------------------------------------------------
-- 8. Выдача привилегий по матрице доступа
-- ---------------------------------------------------------------------
-- Гость
GRANT SELECT  ON v_course_catalog TO school_guest;
GRANT EXECUTE ON FUNCTION fn_verify_certificate(VARCHAR), fn_authenticate(TEXT, TEXT),
                          fn_app_user_id(), fn_has_role(INTEGER, VARCHAR), fn_mask_phone(TEXT),
                          fn_rls_enrollment_student(INTEGER), fn_rls_lesson_teacher(INTEGER),
                          fn_rls_is_parent_of(INTEGER, INTEGER)
      TO school_guest;
GRANT EXECUTE ON FUNCTION fn_change_password(INTEGER, TEXT, TEXT)
      TO school_student, school_parent, school_teacher, school_methodist, school_admin;

-- Ученик
GRANT SELECT ON v_my_profile, v_my_schedule, v_my_homework, v_my_certificates, v_my_payments
      TO school_student;
GRANT SELECT ON homework_submissions, payments TO school_student;          -- ограничено RLS
GRANT EXECUTE ON PROCEDURE sp_submit_homework(INTEGER, INTEGER) TO school_student;
GRANT EXECUTE ON FUNCTION fn_loyalty_summary(INTEGER), fn_certificate_eligibility(INTEGER)
      TO school_student;

-- Родитель
GRANT SELECT ON v_my_profile, v_my_children, v_my_payments TO school_parent;
GRANT SELECT ON homework_submissions, payments TO school_parent;           -- ограничено RLS
GRANT EXECUTE ON PROCEDURE sp_enroll_and_pay(INTEGER, INTEGER, INTEGER, VARCHAR, INTEGER),
                           sp_refund_payment(INTEGER, INTEGER, VARCHAR, NUMERIC)
      TO school_parent;
GRANT EXECUTE ON FUNCTION fn_calc_refund_amount(INTEGER), fn_loyalty_summary(INTEGER)
      TO school_parent;

-- Преподаватель
GRANT SELECT ON v_my_profile, v_my_lessons, v_teacher_workload, v_student_progress TO school_teacher;
GRANT SELECT ON lessons, homework_submissions TO school_teacher;           -- ограничено RLS
GRANT UPDATE (video_url, scheduled_at, status) ON lessons TO school_teacher;
GRANT EXECUTE ON PROCEDURE sp_assign_homework(INTEGER, INTEGER, TIMESTAMPTZ, INTEGER),
                           sp_grade_homework(INTEGER, INTEGER, NUMERIC, TEXT)
      TO school_teacher;

-- Методист
GRANT SELECT, INSERT, UPDATE ON study_plans, courses, lessons TO school_methodist;
GRANT SELECT ON enrollments, certificates, homework_submissions, payments,
                v_student_progress, v_certificates_registry, v_teacher_workload,
                v_users_roles, v_my_profile
      TO school_methodist;
GRANT USAGE ON SEQUENCE study_plans_id_seq, courses_id_seq, lessons_id_seq TO school_methodist;
GRANT EXECUTE ON PROCEDURE sp_issue_certificate(INTEGER, INTEGER, VARCHAR),
                           sp_archive_study_plan(INTEGER, INTEGER),
                           sp_bulk_enroll(INTEGER, INTEGER[], VARCHAR, INTEGER, BOOLEAN, JSONB)
      TO school_methodist;
GRANT EXECUTE ON FUNCTION fn_certificate_eligibility(INTEGER) TO school_methodist;

-- Администратор: чтение всех таблиц и представлений, кроме секретных
-- столбцов users (хеш пароля, шифртекст телефона и ФИО) — привилегии на уровне столбцов
GRANT SELECT ON ALL TABLES IN SCHEMA public TO school_admin;
REVOKE SELECT ON users FROM school_admin;
GRANT SELECT (id, email, full_name, phone, preferences_json, is_active, created_at,
              failed_logins, locked_until, last_login_at, password_changed_at)
      ON users TO school_admin;
GRANT EXECUTE ON PROCEDURE sp_assign_role(INTEGER, VARCHAR, INTEGER),
                           sp_refund_payment(INTEGER, INTEGER, VARCHAR, NUMERIC),
                           sp_rotate_encryption_key(INTEGER, INTEGER)
      TO school_admin;
GRANT EXECUTE ON FUNCTION fn_decrypt_phone(INTEGER, INTEGER), fn_decrypt_full_name(INTEGER, INTEGER),
                          fn_decrypt_pii(INTEGER[], INTEGER), fn_encryption_status(),
                          fn_calc_refund_amount(INTEGER), fn_loyalty_summary(INTEGER),
                          fn_certificate_eligibility(INTEGER)
      TO school_admin;

-- ---------------------------------------------------------------------
-- 9. Справочное представление: эффективная матрица прав групповых ролей
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_role_privileges AS
SELECT g.grantee AS db_role, 'table'::TEXT AS object_type, g.table_name::TEXT AS object_name,
       string_agg(DISTINCT g.privilege_type, ', ' ORDER BY g.privilege_type) AS privileges
FROM information_schema.role_table_grants g
WHERE g.table_schema = 'public' AND g.grantee LIKE 'school\_%'
GROUP BY g.grantee, g.table_name
UNION ALL
SELECT c.grantee, 'column', c.table_name || '(' || string_agg(DISTINCT c.column_name, ', ') || ')',
       string_agg(DISTINCT c.privilege_type, ', ')
FROM information_schema.column_privileges c
WHERE c.table_schema = 'public' AND c.grantee LIKE 'school\_%'
  AND NOT EXISTS (SELECT 1 FROM information_schema.role_table_grants t
                  WHERE t.grantee = c.grantee AND t.table_name = c.table_name
                    AND t.table_schema = 'public' AND t.privilege_type = c.privilege_type)
GROUP BY c.grantee, c.table_name
UNION ALL
SELECT r.grantee, CASE p.prokind WHEN 'p' THEN 'procedure' ELSE 'function' END,
       r.routine_name::TEXT, 'EXECUTE'
FROM information_schema.role_routine_grants r
JOIN pg_proc p ON p.proname = r.routine_name AND p.pronamespace = 'public'::regnamespace
WHERE r.routine_schema = 'public' AND r.grantee LIKE 'school\_%'
GROUP BY r.grantee, p.prokind, r.routine_name;

GRANT SELECT ON v_role_privileges TO school_admin;
