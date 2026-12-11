-- =====================================================================
-- Платформа онлайн-школы — НЕДЕЛЯ 8. Файл 1 из 2
-- Подсистема статистики и аналитики на стороне СУБД
--
--  * аналитические функции fn_stat_* (SECURITY DEFINER): показатели за
--    период со сравнением с предыдущим периодом, помесячная динамика,
--    рейтинги курсов и преподавателей, распределение оценок, воронка
--    обучения, уровни лояльности, прогресс конкретного ученика;
--  * разграничение доступа к статистике в два уровня:
--      1) RBAC — право EXECUTE выдано только нужным групповым ролям;
--      2) внутри функции проверяется роль пользователя приложения
--         (app.user_id) и учётная запись сеанса; преподаватель получает
--         данные только по своим урокам и курсам, финансовые показатели
--         видит только администратор, ученик — только себя, родитель —
--         только своих детей;
--  * индексы по датам для быстрых выборок за период;
--  * журнал выгрузки отчётов (REPORT_EXPORT в audit_log).
-- Запуск от владельца БД (postgres) после скриптов недели 7.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Индексы для выборок за период
-- ---------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_payments_paid_at       ON payments (paid_at) WHERE status IN ('paid', 'refunded');
CREATE INDEX IF NOT EXISTS idx_enrollments_enrolled_at ON enrollments (enrolled_at);
CREATE INDEX IF NOT EXISTS idx_enrollments_course      ON enrollments (course_id);
CREATE INDEX IF NOT EXISTS idx_hw_deadline             ON homework_submissions (deadline_at);
CREATE INDEX IF NOT EXISTS idx_hw_submitted            ON homework_submissions (submitted_at);
CREATE INDEX IF NOT EXISTS idx_lessons_course_sched    ON lessons (course_id, scheduled_at);
CREATE INDEX IF NOT EXISTS idx_lessons_teacher         ON lessons (teacher_id);
CREATE INDEX IF NOT EXISTS idx_certificates_issued_at  ON certificates (issued_at);
CREATE INDEX IF NOT EXISTS idx_refunds_processed_at    ON refunds (processed_at);

-- ---------------------------------------------------------------------
-- 2. Кто вызывает статистику
--    Роль определяется по пользователю приложения (app.user_id) и по
--    учётной записи сеанса: пользователь с ролями «администратор» и
--    «преподаватель», вошедший как преподаватель (os_teacher), получает
--    данные преподавателя. Для суперпользователя (тесты, обслуживание)
--    учитываются только роли пользователя приложения.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_stat_caller_role()
RETURNS VARCHAR
LANGUAGE sql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    WITH s AS (SELECT COALESCE((SELECT rolsuper FROM pg_roles WHERE rolname = session_user), FALSE) AS su),
         r(code, grp, prio) AS (VALUES ('admin', 'school_admin', 1), ('methodist', 'school_methodist', 2),
                                       ('teacher', 'school_teacher', 3), ('parent', 'school_parent', 4),
                                       ('student', 'school_student', 5))
    SELECT r.code::VARCHAR
    FROM r, s
    WHERE fn_app_user_id() IS NOT NULL
      AND fn_has_role(fn_app_user_id(), r.code)
      AND (s.su OR pg_has_role(session_user, r.grp, 'MEMBER'))
    ORDER BY r.prio
    LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION fn_stat_require(p_roles VARCHAR[])
RETURNS VARCHAR
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_role VARCHAR := fn_stat_caller_role();
BEGIN
    IF v_role IS NULL OR NOT (v_role = ANY (p_roles)) THEN
        RAISE EXCEPTION 'Статистика недоступна для вашей роли'
            USING ERRCODE = 'insufficient_privilege';
    END IF;
    RETURN v_role;
END;
$$;

CREATE OR REPLACE FUNCTION fn_stat_check_period(p_from DATE, p_to DATE)
RETURNS VOID
LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF p_from IS NULL OR p_to IS NULL OR p_from > p_to THEN
        RAISE EXCEPTION 'Некорректный период: начало должно быть не позже конца'
            USING ERRCODE = 'invalid_parameter_value';
    END IF;
    IF p_to - p_from > 3660 THEN
        RAISE EXCEPTION 'Период не может превышать 10 лет'
            USING ERRCODE = 'invalid_parameter_value';
    END IF;
END;
$$;

-- доступ к данным конкретного ученика: сам ученик, его родитель
-- (подтверждённая связь), методист или администратор
CREATE OR REPLACE FUNCTION fn_stat_student_access(p_student_id INTEGER)
RETURNS VOID
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_role VARCHAR := fn_stat_require(ARRAY['admin', 'methodist', 'parent', 'student']::VARCHAR[]);
BEGIN
    IF v_role = 'student' AND p_student_id IS DISTINCT FROM fn_app_user_id()
       OR v_role = 'parent' AND NOT EXISTS (
            SELECT 1 FROM parent_student_links
            WHERE parent_user_id = fn_app_user_id() AND student_user_id = p_student_id
              AND confirmed_at IS NOT NULL) THEN
        RAISE EXCEPTION 'Нет доступа к статистике этого ученика'
            USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF NOT fn_has_role(p_student_id, 'student') THEN
        RAISE EXCEPTION 'Ученик % не найден', p_student_id USING ERRCODE = 'no_data_found';
    END IF;
END;
$$;

-- ---------------------------------------------------------------------
-- 3. Ключевые показатели за период (внутренняя функция, не выдаётся ролям)
--    p_teacher — ограничение по преподавателю (NULL — вся школа)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_stat__metrics(p_from DATE, p_to DATE, p_teacher INTEGER)
RETURNS TABLE (revenue NUMERIC, refunds NUMERIC, payments_count NUMERIC, avg_check NUMERIC,
               enrollments NUMERIC, active_students NUMERIC, avg_score NUMERIC, on_time_pct NUMERIC,
               certificates NUMERIC, lessons_completed NUMERIC, new_students NUMERIC)
LANGUAGE sql STABLE
SET search_path = public, pg_temp
AS $$
    WITH b AS (SELECT p_from::TIMESTAMPTZ AS t0, (p_to + 1)::TIMESTAMPTZ AS t1),
    vc AS (SELECT c.id FROM courses c
           WHERE p_teacher IS NULL
              OR EXISTS (SELECT 1 FROM lessons l WHERE l.course_id = c.id AND l.teacher_id = p_teacher)),
    pay AS (SELECT p.amount FROM payments p JOIN enrollments e ON e.id = p.enrollment_id, b
            WHERE p.status IN ('paid', 'refunded') AND p.paid_at >= b.t0 AND p.paid_at < b.t1
              AND e.course_id IN (SELECT id FROM vc)),
    hw AS (SELECT h.* FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id
           WHERE p_teacher IS NULL OR l.teacher_id = p_teacher)
    SELECT
        (SELECT COALESCE(SUM(amount), 0) FROM pay),
        (SELECT COALESCE(SUM(r.amount), 0) FROM refunds r JOIN payments p ON p.id = r.payment_id
                JOIN enrollments e ON e.id = p.enrollment_id, b
         WHERE r.processed_at >= b.t0 AND r.processed_at < b.t1 AND e.course_id IN (SELECT id FROM vc)),
        (SELECT COUNT(*) FROM pay)::NUMERIC,
        (SELECT ROUND(AVG(amount), 0) FROM pay),
        (SELECT COUNT(*) FROM enrollments e, b
         WHERE e.enrolled_at >= b.t0 AND e.enrolled_at < b.t1 AND e.course_id IN (SELECT id FROM vc))::NUMERIC,
        (SELECT COUNT(DISTINCT student_user_id) FROM hw, b
         WHERE hw.submitted_at >= b.t0 AND hw.submitted_at < b.t1)::NUMERIC,
        (SELECT ROUND(AVG(score), 1) FROM hw, b
         WHERE hw.submitted_at >= b.t0 AND hw.submitted_at < b.t1),
        (SELECT ROUND(100.0 * COUNT(*) FILTER (WHERE hw.submitted_at <= hw.deadline_at) / NULLIF(COUNT(*), 0), 1)
         FROM hw, b WHERE hw.deadline_at >= b.t0 AND hw.deadline_at < LEAST(b.t1, now())),
        (SELECT COUNT(*) FROM certificates ct JOIN enrollments e ON e.id = ct.enrollment_id, b
         WHERE ct.status = 'issued' AND ct.issued_at >= b.t0 AND ct.issued_at < b.t1
           AND e.course_id IN (SELECT id FROM vc))::NUMERIC,
        (SELECT COUNT(*) FROM lessons l, b
         WHERE l.status = 'completed' AND l.scheduled_at >= b.t0 AND l.scheduled_at < b.t1
           AND (p_teacher IS NULL OR l.teacher_id = p_teacher))::NUMERIC,
        (SELECT COUNT(DISTINCT e.student_user_id) FROM enrollments e, b
         WHERE e.course_id IN (SELECT id FROM vc)
           AND e.enrolled_at >= b.t0 AND e.enrolled_at < b.t1
           AND NOT EXISTS (SELECT 1 FROM enrollments e2
                           WHERE e2.student_user_id = e.student_user_id AND e2.enrolled_at < b.t0))::NUMERIC;
$$;
REVOKE EXECUTE ON FUNCTION fn_stat__metrics(DATE, DATE, INTEGER) FROM PUBLIC;

-- ---------------------------------------------------------------------
-- 4. Сводка: показатели за период и за такой же предыдущий период
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_stat_overview(p_from DATE, p_to DATE)
RETURNS TABLE (metric VARCHAR, title VARCHAR, unit VARCHAR, value NUMERIC, prev_value NUMERIC)
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
DECLARE
    v_role    VARCHAR := fn_stat_require(ARRAY['admin', 'methodist', 'teacher']::VARCHAR[]);
    v_teacher INTEGER := CASE WHEN v_role = 'teacher' THEN fn_app_user_id() END;
    v_len     INTEGER;
BEGIN
    PERFORM fn_stat_check_period(p_from, p_to);
    v_len := p_to - p_from + 1;
    RETURN QUERY
    SELECT v.metric::VARCHAR, v.title::VARCHAR, v.unit::VARCHAR, v.value, v.prev
    FROM fn_stat__metrics(p_from, p_to, v_teacher) c,
         fn_stat__metrics(p_from - v_len, p_from - 1, v_teacher) p,
         LATERAL (VALUES
            (1,  'revenue',           'Выручка',                 '₽', c.revenue,           p.revenue,           TRUE),
            (2,  'refunds',           'Возвраты',                '₽', c.refunds,           p.refunds,           TRUE),
            (3,  'avg_check',         'Средний чек',             '₽', c.avg_check,         p.avg_check,         TRUE),
            (4,  'enrollments',       'Новые зачисления',        '',  c.enrollments,       p.enrollments,       FALSE),
            (5,  'new_students',      'Новые ученики',           '',  c.new_students,      p.new_students,      FALSE),
            (6,  'active_students',   'Активные ученики',        '',  c.active_students,   p.active_students,   FALSE),
            (7,  'avg_score',         'Средний балл',            '',  c.avg_score,         p.avg_score,         FALSE),
            (8,  'on_time_pct',       'Сдано в срок',            '%', c.on_time_pct,       p.on_time_pct,       FALSE),
            (9,  'lessons_completed', 'Проведено уроков',        '',  c.lessons_completed, p.lessons_completed, FALSE),
            (10, 'certificates',      'Выдано сертификатов',     '',  c.certificates,      p.certificates,      FALSE)
         ) AS v(ord, metric, title, unit, value, prev, finance)
    WHERE NOT v.finance OR v_role = 'admin'
    ORDER BY v.ord;
END;
$$;

-- ---------------------------------------------------------------------
-- 5. Выручка по месяцам (только администратор)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_stat_revenue_monthly(p_from DATE, p_to DATE)
RETURNS TABLE (month DATE, payments INTEGER, revenue NUMERIC, refunds NUMERIC, net NUMERIC, avg_check NUMERIC)
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
BEGIN
    PERFORM fn_stat_require(ARRAY['admin']::VARCHAR[]);
    PERFORM fn_stat_check_period(p_from, p_to);
    RETURN QUERY
    WITH m AS (SELECT gs::DATE AS m0,
                      GREATEST(gs, p_from::TIMESTAMP)::TIMESTAMPTZ AS t0,
                      LEAST(gs + INTERVAL '1 month', (p_to + 1)::TIMESTAMP)::TIMESTAMPTZ AS t1
               FROM generate_series(date_trunc('month', p_from::TIMESTAMP),
                                    date_trunc('month', p_to::TIMESTAMP), INTERVAL '1 month') gs),
    agg AS (
        SELECT m.m0,
               (SELECT COUNT(*) FROM payments p WHERE p.status IN ('paid', 'refunded')
                  AND p.paid_at >= m.t0 AND p.paid_at < m.t1) AS cnt,
               (SELECT COALESCE(SUM(p.amount), 0) FROM payments p WHERE p.status IN ('paid', 'refunded')
                  AND p.paid_at >= m.t0 AND p.paid_at < m.t1) AS rev,
               (SELECT COALESCE(SUM(r.amount), 0) FROM refunds r
                  WHERE r.processed_at >= m.t0 AND r.processed_at < m.t1) AS ref
        FROM m)
    SELECT agg.m0, agg.cnt::INTEGER, agg.rev, agg.ref, agg.rev - agg.ref,
           CASE WHEN agg.cnt > 0 THEN ROUND(agg.rev / agg.cnt, 0) END
    FROM agg ORDER BY agg.m0;
END;
$$;

-- ---------------------------------------------------------------------
-- 6. Зачисления, сертификаты и возвраты по месяцам
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_stat_enrollments_monthly(p_from DATE, p_to DATE)
RETURNS TABLE (month DATE, enrollments INTEGER, certificates INTEGER, refunds INTEGER)
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
DECLARE
    v_role    VARCHAR := fn_stat_require(ARRAY['admin', 'methodist', 'teacher']::VARCHAR[]);
    v_teacher INTEGER := CASE WHEN v_role = 'teacher' THEN fn_app_user_id() END;
BEGIN
    PERFORM fn_stat_check_period(p_from, p_to);
    RETURN QUERY
    WITH m AS (SELECT gs::DATE AS m0,
                      GREATEST(gs, p_from::TIMESTAMP)::TIMESTAMPTZ AS t0,
                      LEAST(gs + INTERVAL '1 month', (p_to + 1)::TIMESTAMP)::TIMESTAMPTZ AS t1
               FROM generate_series(date_trunc('month', p_from::TIMESTAMP),
                                    date_trunc('month', p_to::TIMESTAMP), INTERVAL '1 month') gs),
    vc AS (SELECT c.id FROM courses c
           WHERE v_teacher IS NULL
              OR EXISTS (SELECT 1 FROM lessons l WHERE l.course_id = c.id AND l.teacher_id = v_teacher))
    SELECT m.m0,
           (SELECT COUNT(*) FROM enrollments e
             WHERE e.course_id IN (SELECT id FROM vc) AND e.enrolled_at >= m.t0 AND e.enrolled_at < m.t1)::INTEGER,
           (SELECT COUNT(*) FROM certificates ct JOIN enrollments e ON e.id = ct.enrollment_id
             WHERE ct.status = 'issued' AND e.course_id IN (SELECT id FROM vc)
               AND ct.issued_at >= m.t0 AND ct.issued_at < m.t1)::INTEGER,
           (SELECT COUNT(*) FROM refunds r JOIN payments p ON p.id = r.payment_id
                   JOIN enrollments e ON e.id = p.enrollment_id
             WHERE e.course_id IN (SELECT id FROM vc)
               AND r.processed_at >= m.t0 AND r.processed_at < m.t1)::INTEGER
    FROM m ORDER BY m.m0;
END;
$$;

-- ---------------------------------------------------------------------
-- 7. Дисциплина выполнения домашних заданий по месяцам (по сроку сдачи)
--    on_time — сдано в срок, late — с опозданием, missed — срок прошёл,
--    работа не сдана, waiting — срок ещё не наступил
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_stat_homework_monthly(p_from DATE, p_to DATE)
RETURNS TABLE (month DATE, assigned INTEGER, on_time INTEGER, late INTEGER, missed INTEGER,
               waiting INTEGER, avg_score NUMERIC)
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
DECLARE
    v_role    VARCHAR := fn_stat_require(ARRAY['admin', 'methodist', 'teacher']::VARCHAR[]);
    v_teacher INTEGER := CASE WHEN v_role = 'teacher' THEN fn_app_user_id() END;
BEGIN
    PERFORM fn_stat_check_period(p_from, p_to);
    RETURN QUERY
    WITH m AS (SELECT gs::DATE AS m0,
                      GREATEST(gs, p_from::TIMESTAMP)::TIMESTAMPTZ AS t0,
                      LEAST(gs + INTERVAL '1 month', (p_to + 1)::TIMESTAMP)::TIMESTAMPTZ AS t1
               FROM generate_series(date_trunc('month', p_from::TIMESTAMP),
                                    date_trunc('month', p_to::TIMESTAMP), INTERVAL '1 month') gs),
    hw AS (SELECT h.deadline_at, h.submitted_at, h.score
           FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id
           WHERE h.deadline_at IS NOT NULL AND (v_teacher IS NULL OR l.teacher_id = v_teacher))
    SELECT m.m0,
           COUNT(hw.deadline_at)::INTEGER,
           COUNT(*) FILTER (WHERE hw.submitted_at <= hw.deadline_at)::INTEGER,
           COUNT(*) FILTER (WHERE hw.submitted_at > hw.deadline_at)::INTEGER,
           COUNT(*) FILTER (WHERE hw.submitted_at IS NULL AND hw.deadline_at < now())::INTEGER,
           COUNT(*) FILTER (WHERE hw.submitted_at IS NULL AND hw.deadline_at >= now())::INTEGER,
           ROUND(AVG(hw.score), 1)
    FROM m LEFT JOIN hw ON hw.deadline_at >= m.t0 AND hw.deadline_at < m.t1
    GROUP BY m.m0 ORDER BY m.m0;
END;
$$;

-- ---------------------------------------------------------------------
-- 8. Распределение оценок (по дате сдачи), шкала пятибалльная
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_stat_score_distribution(p_from DATE, p_to DATE, p_course_id INTEGER DEFAULT NULL)
RETURNS TABLE (grade INTEGER, title VARCHAR, score_range VARCHAR, works INTEGER, pct NUMERIC)
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
DECLARE
    v_role    VARCHAR := fn_stat_require(ARRAY['admin', 'methodist', 'teacher']::VARCHAR[]);
    v_teacher INTEGER := CASE WHEN v_role = 'teacher' THEN fn_app_user_id() END;
BEGIN
    PERFORM fn_stat_check_period(p_from, p_to);
    RETURN QUERY
    WITH g(grade, title, lo, hi, label) AS (VALUES (5, 'Отлично', 90, 100, '90–100'), (4, 'Хорошо', 75, 89.99, '75–89'),
                                                    (3, 'Удовлетворительно', 60, 74.99, '60–74'),
                                                    (2, 'Неудовлетворительно', 0, 59.99, '0–59')),
    hw AS (SELECT h.score FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id
           WHERE h.score IS NOT NULL
             AND h.submitted_at >= p_from::TIMESTAMPTZ AND h.submitted_at < (p_to + 1)::TIMESTAMPTZ
             AND (v_teacher IS NULL OR l.teacher_id = v_teacher)
             AND (p_course_id IS NULL OR l.course_id = p_course_id)),
    tot AS (SELECT COUNT(*) AS n FROM hw)
    SELECT g.grade, g.title::VARCHAR,
           g.label::VARCHAR,
           COUNT(hw.score)::INTEGER,
           CASE WHEN tot.n > 0 THEN ROUND(100.0 * COUNT(hw.score) / tot.n, 1) ELSE 0 END
    FROM g CROSS JOIN tot
    LEFT JOIN hw ON hw.score >= g.lo AND hw.score <= g.hi
    GROUP BY g.grade, g.title, g.label, tot.n
    ORDER BY g.grade DESC;
END;
$$;

-- ---------------------------------------------------------------------
-- 9. Показатели курсов для когорты, записавшейся в периоде
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_stat_courses(p_from DATE, p_to DATE)
RETURNS TABLE (course_id INTEGER, title VARCHAR, discipline VARCHAR, status VARCHAR, teachers TEXT,
               enrollments INTEGER, active INTEGER, completed INTEGER, dropped INTEGER,
               revenue NUMERIC, avg_score NUMERIC, on_time_pct NUMERIC, completion_pct NUMERIC,
               certificates INTEGER)
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
DECLARE
    v_role    VARCHAR := fn_stat_require(ARRAY['admin', 'methodist', 'teacher']::VARCHAR[]);
    v_teacher INTEGER := CASE WHEN v_role = 'teacher' THEN fn_app_user_id() END;
BEGIN
    PERFORM fn_stat_check_period(p_from, p_to);
    RETURN QUERY
    WITH coh AS (
        SELECT e.* FROM enrollments e
        WHERE e.enrolled_at >= p_from::TIMESTAMPTZ AND e.enrolled_at < (p_to + 1)::TIMESTAMPTZ),
    vc AS (SELECT c.* FROM courses c
           WHERE EXISTS (SELECT 1 FROM coh WHERE coh.course_id = c.id)
             AND (v_teacher IS NULL
                  OR EXISTS (SELECT 1 FROM lessons l WHERE l.course_id = c.id AND l.teacher_id = v_teacher))),
    hw AS (SELECT l.course_id, h.score, h.submitted_at, h.deadline_at
           FROM homework_submissions h
           JOIN lessons l ON l.id = h.lesson_id
           JOIN coh ON coh.student_user_id = h.student_user_id AND coh.course_id = l.course_id
           WHERE v_teacher IS NULL OR l.teacher_id = v_teacher)
    SELECT vc.id, vc.title, sp.discipline, vc.status,
           (SELECT string_agg(DISTINCT u.full_name, ', ') FROM lessons l JOIN users u ON u.id = l.teacher_id
             WHERE l.course_id = vc.id),
           (SELECT COUNT(*) FROM coh WHERE coh.course_id = vc.id)::INTEGER,
           (SELECT COUNT(*) FROM coh WHERE coh.course_id = vc.id AND coh.status IN ('active', 'suspended'))::INTEGER,
           (SELECT COUNT(*) FROM coh WHERE coh.course_id = vc.id AND coh.status = 'completed')::INTEGER,
           (SELECT COUNT(*) FROM coh WHERE coh.course_id = vc.id AND coh.status = 'dropped')::INTEGER,
           CASE WHEN v_role = 'admin' THEN
               (SELECT COALESCE(SUM(p.amount), 0) - COALESCE(SUM(r.amount), 0)
                FROM payments p JOIN coh ON coh.id = p.enrollment_id
                LEFT JOIN refunds r ON r.payment_id = p.id
                WHERE coh.course_id = vc.id AND p.status IN ('paid', 'refunded')) END,
           (SELECT ROUND(AVG(hw.score), 1) FROM hw WHERE hw.course_id = vc.id),
           (SELECT ROUND(100.0 * COUNT(*) FILTER (WHERE hw.submitted_at <= hw.deadline_at) / NULLIF(COUNT(*), 0), 1)
              FROM hw WHERE hw.course_id = vc.id AND hw.deadline_at < now()),
           (SELECT ROUND(100.0 * COUNT(*) FILTER (WHERE coh.status = 'completed')
                         / NULLIF(COUNT(*) FILTER (WHERE coh.status IN ('completed', 'dropped')), 0), 1)
              FROM coh WHERE coh.course_id = vc.id),
           (SELECT COUNT(*) FROM certificates ct JOIN coh ON coh.id = ct.enrollment_id
             WHERE coh.course_id = vc.id AND ct.status = 'issued')::INTEGER
    FROM vc JOIN study_plans sp ON sp.id = vc.study_plan_id
    ORDER BY 6 DESC, vc.title;
END;
$$;

-- ---------------------------------------------------------------------
-- 10. Показатели преподавателей (уроки за период, проверка работ)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_stat_teachers(p_from DATE, p_to DATE)
RETURNS TABLE (teacher_id INTEGER, teacher_name VARCHAR, courses INTEGER, lessons_planned INTEGER,
               lessons_completed INTEGER, lessons_cancelled INTEGER, works_graded INTEGER,
               works_waiting INTEGER, avg_score NUMERIC, on_time_pct NUMERIC)
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
DECLARE
    v_role    VARCHAR := fn_stat_require(ARRAY['admin', 'methodist', 'teacher']::VARCHAR[]);
    v_teacher INTEGER := CASE WHEN v_role = 'teacher' THEN fn_app_user_id() END;
BEGIN
    PERFORM fn_stat_check_period(p_from, p_to);
    RETURN QUERY
    WITH ls AS (SELECT l.* FROM lessons l
                WHERE l.scheduled_at >= p_from::TIMESTAMPTZ AND l.scheduled_at < (p_to + 1)::TIMESTAMPTZ
                  AND (v_teacher IS NULL OR l.teacher_id = v_teacher)),
    hw AS (SELECT ls.teacher_id, h.score, h.submitted_at, h.deadline_at
           FROM homework_submissions h JOIN ls ON ls.id = h.lesson_id)
    SELECT u.id, u.full_name,
           COUNT(DISTINCT ls.course_id)::INTEGER,
           COUNT(*) FILTER (WHERE ls.status IN ('planned', 'live'))::INTEGER,
           COUNT(*) FILTER (WHERE ls.status = 'completed')::INTEGER,
           COUNT(*) FILTER (WHERE ls.status = 'cancelled')::INTEGER,
           (SELECT COUNT(*) FROM hw WHERE hw.teacher_id = u.id AND hw.score IS NOT NULL)::INTEGER,
           (SELECT COUNT(*) FROM hw WHERE hw.teacher_id = u.id AND hw.score IS NULL
                                     AND hw.submitted_at IS NOT NULL)::INTEGER,
           (SELECT ROUND(AVG(hw.score), 1) FROM hw WHERE hw.teacher_id = u.id),
           (SELECT ROUND(100.0 * COUNT(*) FILTER (WHERE hw.submitted_at <= hw.deadline_at) / NULLIF(COUNT(*), 0), 1)
              FROM hw WHERE hw.teacher_id = u.id AND hw.deadline_at < now())
    FROM ls JOIN users u ON u.id = ls.teacher_id
    GROUP BY u.id, u.full_name
    ORDER BY 5 DESC, u.full_name;
END;
$$;

-- ---------------------------------------------------------------------
-- 11. Воронка обучения для когорты, записавшейся в периоде
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_stat_funnel(p_from DATE, p_to DATE)
RETURNS TABLE (step INTEGER, title VARCHAR, enrollments INTEGER, pct NUMERIC)
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
BEGIN
    PERFORM fn_stat_require(ARRAY['admin', 'methodist']::VARCHAR[]);
    PERFORM fn_stat_check_period(p_from, p_to);
    RETURN QUERY
    WITH coh AS (
        SELECT e.id, e.student_user_id, e.course_id, e.status,
               EXISTS (SELECT 1 FROM payments p WHERE p.enrollment_id = e.id
                       AND p.status IN ('paid', 'refunded')) AS paid,
               (SELECT COUNT(*) FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id
                 WHERE l.course_id = e.course_id AND h.student_user_id = e.student_user_id) AS works,
               (SELECT COUNT(*) FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id
                 WHERE l.course_id = e.course_id AND h.student_user_id = e.student_user_id
                   AND h.submitted_at IS NOT NULL) AS submitted,
               EXISTS (SELECT 1 FROM certificates ct WHERE ct.enrollment_id = e.id
                       AND ct.status = 'issued') AS cert
        FROM enrollments e
        WHERE e.enrolled_at >= p_from::TIMESTAMPTZ AND e.enrolled_at < (p_to + 1)::TIMESTAMPTZ),
    s(step, title, n) AS (
        SELECT 1, 'Записались', COUNT(*) FROM coh
        UNION ALL SELECT 2, 'Оплатили', COUNT(*) FILTER (WHERE paid) FROM coh
        UNION ALL SELECT 3, 'Приступили к заданиям', COUNT(*) FILTER (WHERE paid AND submitted > 0) FROM coh
        UNION ALL SELECT 4, 'Сдают 80 % заданий и больше',
                         COUNT(*) FILTER (WHERE paid AND works > 0 AND submitted >= 0.8 * works) FROM coh
        UNION ALL SELECT 5, 'Получили сертификат', COUNT(*) FILTER (WHERE cert) FROM coh)
    SELECT s.step, s.title::VARCHAR, s.n::INTEGER,
           ROUND(100.0 * s.n / NULLIF((SELECT n FROM s WHERE step = 1), 0), 1)
    FROM s ORDER BY s.step;
END;
$$;

-- ---------------------------------------------------------------------
-- 12. Уровни программы лояльности (ученики с хотя бы одним зачислением)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_stat_loyalty_levels()
RETURNS TABLE (level VARCHAR, students INTEGER, points INTEGER)
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
BEGIN
    PERFORM fn_stat_require(ARRAY['admin', 'methodist']::VARCHAR[]);
    RETURN QUERY
    WITH st AS (SELECT DISTINCT e.student_user_id AS id FROM enrollments e),
    lv AS (SELECT ls.loyalty_level, ls.total_points FROM st CROSS JOIN LATERAL fn_loyalty_summary(st.id) ls),
    lvl(level, ord) AS (VALUES ('Базовый', 1), ('Серебряный', 2), ('Золотой', 3))
    SELECT lvl.level::VARCHAR, COUNT(lv.loyalty_level)::INTEGER, COALESCE(SUM(lv.total_points), 0)::INTEGER
    FROM lvl LEFT JOIN lv ON lv.loyalty_level = lvl.level
    GROUP BY lvl.level, lvl.ord ORDER BY lvl.ord;
END;
$$;

-- ---------------------------------------------------------------------
-- 13. Прогресс ученика по курсам и динамика его оценок
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_stat_student_progress(p_student_id INTEGER)
RETURNS TABLE (enrollment_id INTEGER, course_id INTEGER, course_title VARCHAR, status VARCHAR,
               lessons_total INTEGER, lessons_completed INTEGER, works_total INTEGER,
               works_submitted INTEGER, works_on_time INTEGER, works_graded INTEGER,
               avg_score NUMERIC, min_score NUMERIC, debts INTEGER, certificate_no VARCHAR)
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
BEGIN
    PERFORM fn_stat_student_access(p_student_id);
    RETURN QUERY
    SELECT e.id, c.id, c.title, e.status,
           (SELECT COUNT(*) FROM lessons l WHERE l.course_id = c.id AND l.status <> 'cancelled')::INTEGER,
           (SELECT COUNT(*) FROM lessons l WHERE l.course_id = c.id AND l.status = 'completed')::INTEGER,
           COUNT(h.id)::INTEGER,
           COUNT(h.submitted_at)::INTEGER,
           COUNT(*) FILTER (WHERE h.submitted_at <= h.deadline_at OR h.submitted_at IS NOT NULL AND h.deadline_at IS NULL)::INTEGER,
           COUNT(h.score)::INTEGER,
           ROUND(AVG(h.score), 1),
           (sp.criteria_json ->> 'min_score')::NUMERIC,
           COUNT(*) FILTER (WHERE h.id IS NOT NULL AND h.score IS NULL
                              AND (h.submitted_at IS NOT NULL OR h.deadline_at < now()))::INTEGER,
           ct.certificate_no
    FROM enrollments e
    JOIN courses c      ON c.id = e.course_id
    JOIN study_plans sp ON sp.id = c.study_plan_id
    LEFT JOIN certificates ct ON ct.enrollment_id = e.id AND ct.status = 'issued'
    LEFT JOIN lessons l2 ON l2.course_id = c.id
    LEFT JOIN homework_submissions h ON h.lesson_id = l2.id AND h.student_user_id = e.student_user_id
    WHERE e.student_user_id = p_student_id
    GROUP BY e.id, c.id, c.title, e.status, sp.criteria_json, ct.certificate_no
    ORDER BY e.enrolled_at DESC;
END;
$$;

CREATE OR REPLACE FUNCTION fn_stat_student_scores(p_student_id INTEGER)
RETURNS TABLE (submitted_at TIMESTAMPTZ, course_title VARCHAR, lesson_title VARCHAR, score NUMERIC,
               on_time BOOLEAN)
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
BEGIN
    PERFORM fn_stat_student_access(p_student_id);
    RETURN QUERY
    SELECT h.submitted_at, c.title, l.title, h.score,
           (h.deadline_at IS NULL OR h.submitted_at <= h.deadline_at)
    FROM homework_submissions h
    JOIN lessons l ON l.id = h.lesson_id
    JOIN courses c ON c.id = l.course_id
    WHERE h.student_user_id = p_student_id AND h.score IS NOT NULL
    ORDER BY h.submitted_at;
END;
$$;

-- ---------------------------------------------------------------------
-- 14. Журнал выгрузки отчётов
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_stat_log_report(p_report VARCHAR, p_from DATE, p_to DATE, p_rows INTEGER)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_role VARCHAR := fn_stat_require(ARRAY['admin', 'methodist', 'teacher']::VARCHAR[]);
BEGIN
    IF p_report !~ '^[a-z_]{3,40}$' THEN
        RAISE EXCEPTION 'Некорректное имя отчёта' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    INSERT INTO audit_log (user_id, action, entity_type, entity_id, new_data)
    VALUES (fn_app_user_id(), 'REPORT_EXPORT', 'report', NULL,
            jsonb_build_object('report', p_report, 'from', p_from, 'to', p_to,
                               'rows', p_rows, 'role', v_role));
END;
$$;

-- ---------------------------------------------------------------------
-- 15. Права (RBAC): функции выдаются только нужным групповым ролям
-- ---------------------------------------------------------------------
REVOKE EXECUTE ON FUNCTION
    fn_stat_caller_role(), fn_stat_require(VARCHAR[]), fn_stat_check_period(DATE, DATE),
    fn_stat_student_access(INTEGER), fn_stat_overview(DATE, DATE), fn_stat_revenue_monthly(DATE, DATE),
    fn_stat_enrollments_monthly(DATE, DATE), fn_stat_homework_monthly(DATE, DATE),
    fn_stat_score_distribution(DATE, DATE, INTEGER), fn_stat_courses(DATE, DATE),
    fn_stat_teachers(DATE, DATE), fn_stat_funnel(DATE, DATE), fn_stat_loyalty_levels(),
    fn_stat_student_progress(INTEGER), fn_stat_student_scores(INTEGER)
FROM PUBLIC;
REVOKE EXECUTE ON PROCEDURE sp_stat_log_report(VARCHAR, DATE, DATE, INTEGER) FROM PUBLIC;

-- служебные проверки нужны всем, кто вызывает статистику
GRANT EXECUTE ON FUNCTION fn_stat_caller_role(), fn_stat_require(VARCHAR[]),
                          fn_stat_check_period(DATE, DATE), fn_stat_student_access(INTEGER)
    TO school_student, school_parent, school_teacher, school_methodist, school_admin;

-- администратор: вся статистика, включая финансовую
GRANT EXECUTE ON FUNCTION
    fn_stat_overview(DATE, DATE), fn_stat_revenue_monthly(DATE, DATE),
    fn_stat_enrollments_monthly(DATE, DATE), fn_stat_homework_monthly(DATE, DATE),
    fn_stat_score_distribution(DATE, DATE, INTEGER), fn_stat_courses(DATE, DATE),
    fn_stat_teachers(DATE, DATE), fn_stat_funnel(DATE, DATE), fn_stat_loyalty_levels(),
    fn_stat_student_progress(INTEGER), fn_stat_student_scores(INTEGER)
TO school_admin;

-- методист: учебная статистика без выручки по месяцам
GRANT EXECUTE ON FUNCTION
    fn_stat_overview(DATE, DATE), fn_stat_enrollments_monthly(DATE, DATE),
    fn_stat_homework_monthly(DATE, DATE), fn_stat_score_distribution(DATE, DATE, INTEGER),
    fn_stat_courses(DATE, DATE), fn_stat_teachers(DATE, DATE), fn_stat_funnel(DATE, DATE),
    fn_stat_loyalty_levels(), fn_stat_student_progress(INTEGER), fn_stat_student_scores(INTEGER)
TO school_methodist;

-- преподаватель: только по своим урокам и курсам (ограничение внутри функций)
GRANT EXECUTE ON FUNCTION
    fn_stat_overview(DATE, DATE), fn_stat_enrollments_monthly(DATE, DATE),
    fn_stat_homework_monthly(DATE, DATE), fn_stat_score_distribution(DATE, DATE, INTEGER),
    fn_stat_courses(DATE, DATE), fn_stat_teachers(DATE, DATE)
TO school_teacher;

-- ученик и родитель: прогресс (ученик — свой, родитель — своих детей)
GRANT EXECUTE ON FUNCTION fn_stat_student_progress(INTEGER), fn_stat_student_scores(INTEGER)
TO school_student, school_parent;

GRANT EXECUTE ON PROCEDURE sp_stat_log_report(VARCHAR, DATE, DATE, INTEGER)
TO school_admin, school_methodist, school_teacher;

COMMENT ON FUNCTION fn_stat_overview(DATE, DATE) IS 'Статистика: ключевые показатели за период и за предыдущий такой же период';
COMMENT ON FUNCTION fn_stat_revenue_monthly(DATE, DATE) IS 'Статистика: выручка, возвраты и средний чек по месяцам (администратор)';
COMMENT ON FUNCTION fn_stat_enrollments_monthly(DATE, DATE) IS 'Статистика: зачисления, сертификаты и возвраты по месяцам';
COMMENT ON FUNCTION fn_stat_homework_monthly(DATE, DATE) IS 'Статистика: сдача домашних заданий в срок, с опозданием и пропуски по месяцам';
COMMENT ON FUNCTION fn_stat_score_distribution(DATE, DATE, INTEGER) IS 'Статистика: распределение оценок по пятибалльной шкале';
COMMENT ON FUNCTION fn_stat_courses(DATE, DATE) IS 'Статистика: показатели курсов для когорты, записавшейся в периоде';
COMMENT ON FUNCTION fn_stat_teachers(DATE, DATE) IS 'Статистика: уроки и проверка работ по преподавателям';
COMMENT ON FUNCTION fn_stat_funnel(DATE, DATE) IS 'Статистика: воронка обучения от записи до сертификата';
COMMENT ON FUNCTION fn_stat_loyalty_levels() IS 'Статистика: распределение учеников по уровням лояльности';
COMMENT ON FUNCTION fn_stat_student_progress(INTEGER) IS 'Статистика: прогресс ученика по курсам';
COMMENT ON FUNCTION fn_stat_student_scores(INTEGER) IS 'Статистика: динамика оценок ученика';
