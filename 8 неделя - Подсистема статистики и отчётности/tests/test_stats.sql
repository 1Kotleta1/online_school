-- =====================================================================
-- НЕДЕЛЯ 8. Автотесты подсистемы статистики и аналитики
--  * сверка результатов fn_stat_* с прямыми запросами к таблицам;
--  * внутренняя согласованность (суммы по месяцам = итог за период,
--    доли = 100 %, воронка не растёт, prev_value = значению прошлого
--    периода);
--  * разграничение доступа: администратор, методист, преподаватель,
--    ученик, родитель, гость; пользователь с двумя ролями;
--  * проверка параметров, журнал выгрузки отчётов, быстродействие.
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

-- период проверки: последние 12 календарных месяцев по сегодняшний день
CREATE FUNCTION pg_temp.pf() RETURNS DATE LANGUAGE sql IMMUTABLE AS
$$ SELECT (date_trunc('month', CURRENT_DATE) - INTERVAL '11 months')::DATE $$;
CREATE FUNCTION pg_temp.pt() RETURNS DATE LANGUAGE sql IMMUTABLE AS $$ SELECT CURRENT_DATE $$;

SELECT set_config('app.user_id', '1', true);   -- администратор

-- =====================================================================
-- 1. Сверка с прямыми запросами (администратор)
-- =====================================================================
SELECT pg_temp.assert_true(
    (SELECT SUM(revenue) FROM fn_stat_revenue_monthly(pg_temp.pf(), pg_temp.pt()))
      = (SELECT COALESCE(SUM(amount), 0) FROM payments
         WHERE status IN ('paid', 'refunded')
           AND paid_at >= pg_temp.pf() AND paid_at < pg_temp.pt() + 1)
    AND (SELECT SUM(refunds) FROM fn_stat_revenue_monthly(pg_temp.pf(), pg_temp.pt()))
      = (SELECT COALESCE(SUM(amount), 0) FROM refunds
         WHERE processed_at >= pg_temp.pf() AND processed_at < pg_temp.pt() + 1),
    'ST1: выручка и возвраты по месяцам совпадают с суммами по таблицам payments и refunds');

SELECT pg_temp.assert_true(
    (SELECT COUNT(*) = 12 AND bool_and(net = revenue - refunds)
     FROM fn_stat_revenue_monthly(pg_temp.pf(), pg_temp.pt())),
    'ST1: 12 месяцев без пропусков (generate_series), чистая выручка = выручка − возвраты');

SELECT pg_temp.assert_true(
    (SELECT SUM(enrollments) FROM fn_stat_enrollments_monthly(pg_temp.pf(), pg_temp.pt()))
      = (SELECT COUNT(*) FROM enrollments
         WHERE enrolled_at >= pg_temp.pf() AND enrolled_at < pg_temp.pt() + 1)
    AND (SELECT SUM(certificates) FROM fn_stat_enrollments_monthly(pg_temp.pf(), pg_temp.pt()))
      = (SELECT COUNT(*) FROM certificates
         WHERE status = 'issued' AND issued_at >= pg_temp.pf() AND issued_at < pg_temp.pt() + 1),
    'ST2: зачисления и сертификаты по месяцам совпадают с таблицами');

SELECT pg_temp.assert_true(
    (SELECT bool_and(assigned = on_time + late + missed + waiting)
     FROM fn_stat_homework_monthly(pg_temp.pf(), pg_temp.pt()))
    AND (SELECT SUM(assigned) FROM fn_stat_homework_monthly(pg_temp.pf(), pg_temp.pt()))
      = (SELECT COUNT(*) FROM homework_submissions
         WHERE deadline_at >= pg_temp.pf() AND deadline_at < pg_temp.pt() + 1),
    'ST3: задания по месяцам — в срок + опоздание + пропуск + ожидание = выдано, итог совпадает с таблицей');

SELECT pg_temp.assert_true(
    (SELECT SUM(works) FROM fn_stat_score_distribution(pg_temp.pf(), pg_temp.pt()))
      = (SELECT COUNT(*) FROM homework_submissions
         WHERE score IS NOT NULL AND submitted_at >= pg_temp.pf() AND submitted_at < pg_temp.pt() + 1)
    AND (SELECT ABS(SUM(pct) - 100) <= 0.3 FROM fn_stat_score_distribution(pg_temp.pf(), pg_temp.pt())),
    'ST4: распределение оценок охватывает все проверенные работы, доли в сумме 100 %');

SELECT pg_temp.assert_true(
    (SELECT SUM(enrollments) FROM fn_stat_courses(pg_temp.pf(), pg_temp.pt()))
      = (SELECT COUNT(*) FROM enrollments
         WHERE enrolled_at >= pg_temp.pf() AND enrolled_at < pg_temp.pt() + 1)
    AND (SELECT bool_and(enrollments = active + completed + dropped)
         FROM fn_stat_courses(pg_temp.pf(), pg_temp.pt())),
    'ST5: показатели курсов — сумма когорт = числу зачислений, статусы покрывают всех');

SELECT pg_temp.assert_true(
    (SELECT SUM(lessons_completed) FROM fn_stat_teachers(pg_temp.pf(), pg_temp.pt()))
      = (SELECT COUNT(*) FROM lessons
         WHERE status = 'completed' AND scheduled_at >= pg_temp.pf() AND scheduled_at < pg_temp.pt() + 1),
    'ST6: проведённые уроки преподавателей совпадают с таблицей lessons');

WITH f AS (SELECT * FROM fn_stat_funnel(pg_temp.pf(), pg_temp.pt()))
SELECT pg_temp.assert_true(
    (SELECT enrollments FROM f WHERE step = 1)
      = (SELECT COUNT(*) FROM enrollments
         WHERE enrolled_at >= pg_temp.pf() AND enrolled_at < pg_temp.pt() + 1)
    AND (SELECT bool_and(a.enrollments >= b.enrollments) FROM f a JOIN f b ON b.step = a.step + 1 WHERE a.step < 4)
    AND (SELECT pct FROM f WHERE step = 1) = 100,
    'ST7: воронка начинается со всех зачислений периода и не возрастает');

SELECT pg_temp.assert_true(
    (SELECT SUM(students) FROM fn_stat_loyalty_levels())
      = (SELECT COUNT(DISTINCT student_user_id) FROM enrollments),
    'ST8: уровни лояльности охватывают всех учеников с зачислениями');

-- =====================================================================
-- 2. Сводка: согласованность и сравнение с прошлым периодом
-- =====================================================================
SELECT pg_temp.assert_true(
    (SELECT value FROM fn_stat_overview(pg_temp.pf(), pg_temp.pt()) WHERE metric = 'revenue')
      = (SELECT SUM(revenue) FROM fn_stat_revenue_monthly(pg_temp.pf(), pg_temp.pt()))
    AND (SELECT value FROM fn_stat_overview(pg_temp.pf(), pg_temp.pt()) WHERE metric = 'enrollments')
      = (SELECT SUM(enrollments) FROM fn_stat_enrollments_monthly(pg_temp.pf(), pg_temp.pt())),
    'ST9: показатели сводки совпадают с итогами помесячных функций');

SELECT pg_temp.assert_true(
    (SELECT bool_and(c.prev_value IS NOT DISTINCT FROM p.value)
     FROM fn_stat_overview('2026-04-01', '2026-06-30') c
     JOIN fn_stat_overview('2025-12-31', '2026-03-31') p USING (metric)   -- 91 день, как и апрель–июнь
     WHERE c.metric NOT IN ('new_students')),
    'ST10: prev_value равен значению за предыдущий период той же длины');

-- =====================================================================
-- 3. Проверка параметров
-- =====================================================================
DO $$
BEGIN
    BEGIN
        PERFORM * FROM fn_stat_overview('2026-06-01', '2026-01-01');
        RAISE EXCEPTION 'FAIL ST11: принят период с началом позже конца';
    EXCEPTION WHEN invalid_parameter_value THEN
        RAISE NOTICE 'OK   ST11: начало периода позже конца — отказ  ->  %', SQLERRM;
    END;
    BEGIN
        PERFORM * FROM fn_stat_revenue_monthly('2000-01-01', '2026-01-01');
        RAISE EXCEPTION 'FAIL ST11: принят период больше 10 лет';
    EXCEPTION WHEN invalid_parameter_value THEN
        RAISE NOTICE 'OK   ST11: период больше 10 лет — отказ  ->  %', SQLERRM;
    END;
    BEGIN
        PERFORM * FROM fn_stat_overview(NULL, '2026-01-01');
        RAISE EXCEPTION 'FAIL ST11: принят пустой период';
    EXCEPTION WHEN invalid_parameter_value THEN
        RAISE NOTICE 'OK   ST11: пустая граница периода — отказ';
    END;
END $$;

-- =====================================================================
-- 4. Права (RBAC): кому выдано EXECUTE
-- =====================================================================
SELECT pg_temp.assert_true(
    NOT has_function_privilege('public', 'fn_stat_overview(date, date)', 'EXECUTE')
    AND NOT has_function_privilege('school_guest', 'fn_stat_overview(date, date)', 'EXECUTE')
    AND NOT has_function_privilege('school_student', 'fn_stat_overview(date, date)', 'EXECUTE')
    AND has_function_privilege('school_teacher', 'fn_stat_overview(date, date)', 'EXECUTE')
    AND has_function_privilege('school_admin', 'fn_stat_revenue_monthly(date, date)', 'EXECUTE')
    AND NOT has_function_privilege('school_methodist', 'fn_stat_revenue_monthly(date, date)', 'EXECUTE')
    AND NOT has_function_privilege('school_teacher', 'fn_stat_funnel(date, date)', 'EXECUTE')
    AND NOT has_function_privilege('school_admin', 'fn_stat__metrics(date, date, integer)', 'EXECUTE')
    AND has_function_privilege('school_parent', 'fn_stat_student_progress(integer)', 'EXECUTE'),
    'ST12: EXECUTE выдан по матрице: финансы — администратору, сводка — сотрудникам, прогресс — ученику и родителю');

SELECT pg_temp.assert_true(
    (SELECT bool_and(p.prosecdef AND p.proconfig::TEXT LIKE '%search_path=public, pg_temp%')
     FROM pg_proc p WHERE p.proname LIKE 'fn\_stat\_%' AND p.proname <> 'fn_stat_check_period'
                      AND p.proname <> 'fn_stat__metrics'),
    'ST12: функции статистики — SECURITY DEFINER с фиксированным search_path');

-- =====================================================================
-- 5. Методист: учебная статистика без финансов
-- =====================================================================
SET LOCAL ROLE os_methodist;
SELECT set_config('app.user_id', '2', true);
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM fn_stat_overview('2026-01-01', '2026-11-23')
               WHERE metric IN ('revenue', 'refunds', 'avg_check')) THEN
        RAISE EXCEPTION 'FAIL ST13: методист видит финансовые показатели';
    END IF;
    IF (SELECT COUNT(*) FROM fn_stat_overview('2026-01-01', '2026-11-23')) <> 7 THEN
        RAISE EXCEPTION 'FAIL ST13: методисту не вернулись учебные показатели';
    END IF;
    IF EXISTS (SELECT 1 FROM fn_stat_courses('2025-01-01', '2026-11-23') WHERE revenue IS NOT NULL) THEN
        RAISE EXCEPTION 'FAIL ST13: методист видит выручку курсов';
    END IF;
    RAISE NOTICE 'OK   ST13: методист получает 7 учебных показателей, выручка скрыта';
    BEGIN
        PERFORM * FROM fn_stat_revenue_monthly('2026-01-01', '2026-11-23');
        RAISE EXCEPTION 'FAIL ST13: методисту доступна выручка по месяцам';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'OK   ST13: выручка по месяцам методисту запрещена  ->  %', SQLERRM;
    END;
END $$;
RESET ROLE;

-- =====================================================================
-- 6. Преподаватель: только свои уроки и курсы
-- =====================================================================
SELECT set_config('test.teacher_lessons',
    (SELECT COUNT(*) FROM lessons WHERE teacher_id = 3 AND status = 'completed'
       AND scheduled_at >= '2025-01-01' AND scheduled_at < '2026-11-24')::TEXT, true);
SELECT set_config('test.teacher_courses',
    (SELECT COUNT(DISTINCT e.course_id) FROM enrollments e
     WHERE e.enrolled_at >= '2025-01-01' AND e.enrolled_at < '2026-11-24'
       AND EXISTS (SELECT 1 FROM lessons l WHERE l.course_id = e.course_id AND l.teacher_id = 3))::TEXT, true);
SET LOCAL ROLE os_teacher;
SELECT set_config('app.user_id', '3', true);
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM fn_stat_teachers('2025-01-01', '2026-11-23') WHERE teacher_id <> 3) THEN
        RAISE EXCEPTION 'FAIL ST14: преподаватель видит других преподавателей';
    END IF;
    IF (SELECT value FROM fn_stat_overview('2025-01-01', '2026-11-23') WHERE metric = 'lessons_completed')
       <> current_setting('test.teacher_lessons')::NUMERIC THEN
        RAISE EXCEPTION 'FAIL ST14: в сводке преподавателя чужие уроки';
    END IF;
    IF (SELECT COUNT(*) FROM fn_stat_courses('2025-01-01', '2026-11-23'))
       <> current_setting('test.teacher_courses')::BIGINT THEN
        RAISE EXCEPTION 'FAIL ST14: в списке курсов преподавателя чужие курсы';
    END IF;
    RAISE NOTICE 'OK   ST14: преподаватель видит только свои уроки, курсы и себя в рейтинге';
    BEGIN
        PERFORM * FROM fn_stat_funnel('2026-01-01', '2026-11-23');
        RAISE EXCEPTION 'FAIL ST14: преподавателю доступна воронка школы';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'OK   ST14: воронка школы преподавателю запрещена';
    END;
    BEGIN
        PERFORM * FROM fn_stat_student_progress(5);
        RAISE EXCEPTION 'FAIL ST14: преподавателю доступен прогресс ученика';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'OK   ST14: прогресс отдельного ученика преподавателю запрещён';
    END;
END $$;
RESET ROLE;

-- пользователь с ролями «администратор» и «преподаватель», вошедший как
-- преподаватель, не получает финансовых данных. Ядро API открывает
-- соединение под учётной записью роли, поэтому здесь меняется именно
-- учётная запись сеанса (session_user), а не только текущая роль
CALL sp_admin_grant_role(1, 3, 'admin');
SET LOCAL SESSION AUTHORIZATION os_teacher;
SELECT set_config('app.user_id', '3', true);
DO $$
BEGIN
    IF fn_stat_caller_role() <> 'teacher'
       OR EXISTS (SELECT 1 FROM fn_stat_overview('2026-01-01', '2026-11-23') WHERE metric = 'revenue') THEN
        RAISE EXCEPTION 'FAIL ST15: роль определена по пользователю, а не по учётной записи сеанса';
    END IF;
    RAISE NOTICE 'OK   ST15: пользователь с ролью администратора, вошедший как преподаватель, видит данные преподавателя';
END $$;
RESET SESSION AUTHORIZATION;
CALL sp_admin_revoke_role(1, 3, 'admin');

-- =====================================================================
-- 7. Ученик и родитель: только свой прогресс / прогресс своих детей
-- =====================================================================
SET LOCAL ROLE os_student;
SELECT set_config('app.user_id', '5', true);
DO $$
BEGIN
    IF (SELECT COUNT(*) FROM fn_stat_student_progress(5))
       <> (SELECT COUNT(*) FROM v_my_enrollments) THEN
        RAISE EXCEPTION 'FAIL ST16: прогресс ученика не совпадает с его зачислениями';
    END IF;
    RAISE NOTICE 'OK   ST16: ученик видит прогресс по всем своим курсам';
    BEGIN
        PERFORM * FROM fn_stat_student_progress(6);
        RAISE EXCEPTION 'FAIL ST16: ученик видит чужой прогресс';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'OK   ST16: прогресс другого ученика — отказ  ->  %', SQLERRM;
    END;
    BEGIN
        PERFORM * FROM fn_stat_overview('2026-01-01', '2026-11-23');
        RAISE EXCEPTION 'FAIL ST16: ученику доступна сводка школы';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'OK   ST16: сводка школы ученику запрещена (RBAC)';
    END;
END $$;
RESET ROLE;

SET LOCAL ROLE os_parent;
SELECT set_config('app.user_id', '7', true);
DO $$
BEGIN
    PERFORM * FROM fn_stat_student_scores(5);
    BEGIN
        PERFORM * FROM fn_stat_student_progress(6);
        RAISE EXCEPTION 'FAIL ST17: родитель видит чужого ребёнка';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'OK   ST17: родитель видит прогресс своего ребёнка, чужого — нет';
    END;
END $$;
RESET ROLE;

SET LOCAL ROLE os_guest;
DO $$
BEGIN
    PERFORM * FROM fn_stat_student_progress(5);
    RAISE EXCEPTION 'FAIL ST18: гостю доступна статистика';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'OK   ST18: гостю статистика недоступна  ->  %', SQLERRM;
END $$;
RESET ROLE;

-- =====================================================================
-- 8. Журнал выгрузки отчётов и быстродействие
-- =====================================================================
SET LOCAL ROLE os_admin;
SELECT set_config('app.user_id', '1', true);
CALL sp_stat_log_report('revenue_monthly', '2026-01-01', '2026-11-23', 11);
DO $$
BEGIN
    CALL sp_stat_log_report('../etc/passwd', '2026-01-01', '2026-11-23', 1);
    RAISE EXCEPTION 'FAIL ST19: принято некорректное имя отчёта';
EXCEPTION WHEN invalid_parameter_value THEN
    RAISE NOTICE 'OK   ST19: некорректное имя отчёта отклонено';
END $$;
RESET ROLE;

SELECT pg_temp.assert_true(
    (SELECT user_id = 1 AND new_data ->> 'report' = 'revenue_monthly' AND (new_data ->> 'rows')::INT = 11
     FROM audit_log WHERE action = 'REPORT_EXPORT' ORDER BY id DESC LIMIT 1),
    'ST19: выгрузка отчёта записана в журнал аудита (REPORT_EXPORT)');

DO $$
DECLARE
    t0 TIMESTAMPTZ := clock_timestamp();
    ms NUMERIC;
BEGIN
    PERFORM * FROM fn_stat_overview(pg_temp.pf(), pg_temp.pt());
    PERFORM * FROM fn_stat_revenue_monthly(pg_temp.pf(), pg_temp.pt());
    PERFORM * FROM fn_stat_homework_monthly(pg_temp.pf(), pg_temp.pt());
    PERFORM * FROM fn_stat_courses(pg_temp.pf(), pg_temp.pt());
    PERFORM * FROM fn_stat_teachers(pg_temp.pf(), pg_temp.pt());
    PERFORM * FROM fn_stat_funnel(pg_temp.pf(), pg_temp.pt());
    ms := EXTRACT(EPOCH FROM clock_timestamp() - t0) * 1000;
    IF ms > 2000 THEN
        RAISE EXCEPTION 'FAIL ST20: страница статистики считается % мс (> 2000)', ROUND(ms);
    END IF;
    RAISE NOTICE 'OK   ST20: шесть запросов страницы статистики за год — % мс', ROUND(ms);
END $$;

ROLLBACK;
