-- =====================================================================
-- Платформа онлайн-школы — серверная логика: хранимые процедуры (PostgreSQL)
-- Каждая процедура выполняется в одной транзакции: при ошибке
-- все изменения откатываются, в журнал аудита пишутся только
-- успешно выполненные действия
-- =====================================================================
-- ---------------------------------------------------------------------
-- Вспомогательная функция: проверка наличия роли у пользователя

-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_has_role(p_user_id INTEGER, p_role_code VARCHAR)
RETURNS BOOLEAN
LANGUAGE sql STABLE AS $$
    SELECT EXISTS (
        SELECT 1
        FROM user_roles ur
        JOIN roles r ON r.id = ur.role_id
        JOIN users u ON u.id = ur.user_id
        WHERE ur.user_id = p_user_id
          AND r.code = p_role_code
          AND u.is_active
    );
$$;

-- ---------------------------------------------------------------------
-- sp_write_audit — запись в журнал аудита

-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_write_audit(
    p_user_id     INTEGER,
    p_action      VARCHAR,
    p_entity_type VARCHAR,
    p_entity_id   INTEGER
)
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO audit_log (user_id, action, entity_type, entity_id)
    VALUES (p_user_id, p_action, p_entity_type, p_entity_id);
END;
$$;

-- ---------------------------------------------------------------------
-- sp_assign_role — назначение роли пользователю (администратор)

-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_assign_role(
    p_user_id     INTEGER,
    p_role_code   VARCHAR,
    p_assigned_by INTEGER
)
LANGUAGE plpgsql AS $$
DECLARE
    v_role_id INTEGER;
    v_link_id INTEGER;
BEGIN
    IF NOT fn_has_role(p_assigned_by, 'admin') THEN
        RAISE EXCEPTION 'Назначать роли может только администратор';
    END IF;
    SELECT id INTO v_role_id FROM roles WHERE code = LOWER(p_role_code);
    IF v_role_id IS NULL THEN
        RAISE EXCEPTION 'Роль % не существует', p_role_code;
    END IF;
    INSERT INTO user_roles (user_id, role_id, assigned_by)
    VALUES (p_user_id, v_role_id, p_assigned_by)
    ON CONFLICT (user_id, role_id) DO NOTHING
    RETURNING id INTO v_link_id;
    IF v_link_id IS NULL THEN
        RAISE NOTICE 'Роль % уже назначена пользователю %', p_role_code, p_user_id;
    ELSE
        CALL sp_write_audit(p_assigned_by, 'ASSIGN_ROLE', 'user_roles', v_link_id);
    END IF;
END;
$$;

-- ---------------------------------------------------------------------
-- sp_enroll_and_pay — запись ученика на курс с оплатой.
-- Атомарная операция: зачисление + платёж + запись аудита.
-- Платить может сам ученик или подтверждённый родитель.

-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_enroll_and_pay(
    p_student_id    INTEGER,
    p_course_id     INTEGER,
    p_payer_id      INTEGER,
    p_group_name    VARCHAR,
    INOUT p_enrollment_id INTEGER DEFAULT NULL
)
LANGUAGE plpgsql AS $$
DECLARE
    v_price  NUMERIC(10,2);
    v_status VARCHAR(20);
    v_pay_id INTEGER;
BEGIN
    IF NOT fn_has_role(p_student_id, 'student') THEN
        RAISE EXCEPTION 'Пользователь % не является учеником', p_student_id;
    END IF;
    SELECT price, status INTO v_price, v_status FROM courses WHERE id = p_course_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Курс % не найден', p_course_id;
    ELSIF v_status <> 'published' THEN
        RAISE EXCEPTION 'Запись на курс % закрыта (статус %)', p_course_id, v_status;
    END IF;
    IF p_payer_id <> p_student_id AND NOT EXISTS (
        SELECT 1 FROM parent_student_links
        WHERE parent_user_id = p_payer_id
          AND student_user_id = p_student_id
          AND confirmed_at IS NOT NULL
    ) THEN
        RAISE EXCEPTION 'Плательщик % не связан с учеником %', p_payer_id, p_student_id;
    END IF;
    IF EXISTS (SELECT 1 FROM enrollments
               WHERE student_user_id = p_student_id AND course_id = p_course_id) THEN
        RAISE EXCEPTION 'Ученик % уже записан на курс %', p_student_id, p_course_id;
    END IF;
    INSERT INTO enrollments (student_user_id, course_id, status, group_name)
    VALUES (p_student_id, p_course_id, 'active', p_group_name)
    RETURNING id INTO p_enrollment_id;
    INSERT INTO payments (enrollment_id, paid_by_user_id, amount, status, paid_at)
    VALUES (p_enrollment_id, p_payer_id, v_price, 'paid', now())
    RETURNING id INTO v_pay_id;
    CALL sp_write_audit(p_payer_id, 'ENROLL_STUDENT', 'enrollments', p_enrollment_id);
    CALL sp_write_audit(p_payer_id, 'PAY_COURSE',     'payments',    v_pay_id);
END;
$$;

-- ---------------------------------------------------------------------
-- sp_assign_homework — выдача домашнего задания по уроку всем
-- активным ученикам курса (преподаватель урока)

-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_assign_homework(
    p_lesson_id   INTEGER,
    p_teacher_id  INTEGER,
    p_deadline_at TIMESTAMPTZ,
    INOUT p_assigned_count INTEGER DEFAULT NULL
)
LANGUAGE plpgsql AS $$
DECLARE
    v_course_id  INTEGER;
    v_teacher_id INTEGER;
BEGIN
    SELECT course_id, teacher_id INTO v_course_id, v_teacher_id
    FROM lessons WHERE id = p_lesson_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Урок % не найден', p_lesson_id;
    ELSIF v_teacher_id <> p_teacher_id THEN
        RAISE EXCEPTION 'Задание по уроку % может выдать только его преподаватель', p_lesson_id;
    ELSIF p_deadline_at <= now() THEN
        RAISE EXCEPTION 'Дедлайн должен быть позже текущего момента';
    END IF;
    INSERT INTO homework_submissions (lesson_id, student_user_id, deadline_at, status)
    SELECT p_lesson_id, e.student_user_id, p_deadline_at, 'pending'
    FROM enrollments e
    WHERE e.course_id = v_course_id AND e.status = 'active'
    ON CONFLICT (lesson_id, student_user_id) DO NOTHING;
    GET DIAGNOSTICS p_assigned_count = ROW_COUNT;
    CALL sp_write_audit(p_teacher_id, 'ASSIGN_HOMEWORK', 'lessons', p_lesson_id);
END;
$$;

-- ---------------------------------------------------------------------
-- sp_submit_homework — сдача домашнего задания учеником.
-- Если дедлайн прошёл, работа получает статус «late».

-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_submit_homework(
    p_lesson_id  INTEGER,
    p_student_id INTEGER
)
LANGUAGE plpgsql AS $$
DECLARE
    v_hw homework_submissions%ROWTYPE;
BEGIN
    SELECT * INTO v_hw
    FROM homework_submissions
    WHERE lesson_id = p_lesson_id AND student_user_id = p_student_id
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Задание по уроку % ученику % не выдавалось', p_lesson_id, p_student_id;
    ELSIF v_hw.status = 'graded' THEN
        RAISE EXCEPTION 'Задание уже проверено, повторная сдача невозможна';
    END IF;
    UPDATE homework_submissions
    SET submitted_at = now(),
        status = CASE WHEN deadline_at IS NOT NULL AND now() > deadline_at
                      THEN 'late' ELSE 'submitted' END
    WHERE id = v_hw.id;
    CALL sp_write_audit(p_student_id, 'SUBMIT_HOMEWORK', 'homework', v_hw.id);
END;
$$;

-- ---------------------------------------------------------------------
-- sp_grade_homework — проверка и оценивание задания преподавателем

-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_grade_homework(
    p_submission_id INTEGER,
    p_teacher_id    INTEGER,
    p_score         NUMERIC,
    p_feedback      TEXT
)
LANGUAGE plpgsql AS $$
DECLARE
    v_status     VARCHAR(20);
    v_teacher_id INTEGER;
BEGIN
    SELECT h.status, l.teacher_id INTO v_status, v_teacher_id
    FROM homework_submissions h
    JOIN lessons l ON l.id = h.lesson_id
    WHERE h.id = p_submission_id
    FOR UPDATE OF h;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Работа % не найдена', p_submission_id;
    ELSIF v_teacher_id <> p_teacher_id THEN
        RAISE EXCEPTION 'Оценивать работу может только преподаватель урока';
    ELSIF v_status NOT IN ('submitted','late') THEN
        RAISE EXCEPTION 'Работа % не сдана или уже оценена (статус %)', p_submission_id, v_status;
    ELSIF p_score < 0 OR p_score > 100 THEN
        RAISE EXCEPTION 'Оценка должна быть в диапазоне 0–100';
    END IF;
    UPDATE homework_submissions
    SET score = p_score, feedback = p_feedback, status = 'graded'
    WHERE id = p_submission_id;
    CALL sp_write_audit(p_teacher_id, 'GRADE_HOMEWORK', 'homework', p_submission_id);
END;
$$;

-- ---------------------------------------------------------------------
-- sp_issue_certificate — выдача сертификата методистом.
-- Условия: все задания курса оценены, средний балл не ниже
-- min_score из критериев учебного плана. Ученику начисляются
-- баллы лояльности курса, зачисление переводится в «completed».

-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_issue_certificate(
    p_enrollment_id  INTEGER,
    p_methodist_id   INTEGER,
    INOUT p_certificate_no VARCHAR DEFAULT NULL
)
LANGUAGE plpgsql AS $$
DECLARE
    v_student_id INTEGER;
    v_course_id  INTEGER;
    v_status     VARCHAR(20);
    v_min_score  NUMERIC;
    v_loyalty    INTEGER;
    v_avg        NUMERIC;
    v_debts      INTEGER;
    v_cert_id    INTEGER;
BEGIN
    IF NOT fn_has_role(p_methodist_id, 'methodist') THEN
        RAISE EXCEPTION 'Выдавать сертификаты может только методист';
    END IF;
    SELECT e.student_user_id, e.course_id, e.status,
           COALESCE((sp.criteria_json ->> 'min_score')::NUMERIC, 0),
           c.loyalty_points
    INTO v_student_id, v_course_id, v_status, v_min_score, v_loyalty
    FROM enrollments e
    JOIN courses c      ON c.id = e.course_id
    JOIN study_plans sp ON sp.id = c.study_plan_id
    WHERE e.id = p_enrollment_id
    FOR UPDATE OF e;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Зачисление % не найдено', p_enrollment_id;
    ELSIF v_status NOT IN ('active','completed') THEN
        RAISE EXCEPTION 'Зачисление % в статусе % — выдача невозможна', p_enrollment_id, v_status;
    ELSIF EXISTS (SELECT 1 FROM certificates WHERE enrollment_id = p_enrollment_id) THEN
        RAISE EXCEPTION 'Сертификат по зачислению % уже выдан', p_enrollment_id;
    END IF;
    SELECT COUNT(*) FILTER (WHERE h.status <> 'graded'),
           AVG(h.score)
    INTO v_debts, v_avg
    FROM homework_submissions h
    JOIN lessons l ON l.id = h.lesson_id
    WHERE l.course_id = v_course_id AND h.student_user_id = v_student_id;
    IF v_debts > 0 THEN
        RAISE EXCEPTION 'У ученика есть неоценённые задания: %', v_debts;
    ELSIF v_avg IS NULL THEN
        RAISE EXCEPTION 'У ученика нет оценённых заданий по курсу';
    ELSIF v_avg < v_min_score THEN
        RAISE EXCEPTION 'Средний балл % ниже порога %', ROUND(v_avg, 2), v_min_score;
    END IF;
    p_certificate_no := 'CERT-' || TO_CHAR(now(), 'YYYY') || '-'
                        || LPAD(v_course_id::TEXT, 3, '0') || '-'
                        || LPAD(p_enrollment_id::TEXT, 6, '0');
    INSERT INTO certificates (enrollment_id, certificate_no, issued_by, loyalty_balance)
    VALUES (p_enrollment_id, p_certificate_no, p_methodist_id, v_loyalty)
    RETURNING id INTO v_cert_id;
    UPDATE enrollments SET status = 'completed' WHERE id = p_enrollment_id;
    CALL sp_write_audit(p_methodist_id, 'ISSUE_CERTIFICATE', 'certificates', v_cert_id);
END;
$$;

-- ---------------------------------------------------------------------
-- sp_archive_study_plan — архивирование учебного плана и его курсов

-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_archive_study_plan(
    p_plan_id  INTEGER,
    p_actor_id INTEGER
)
LANGUAGE plpgsql AS $$
BEGIN
    IF NOT fn_has_role(p_actor_id, 'methodist') THEN
        RAISE EXCEPTION 'Архивировать учебные планы может только методист';
    END IF;
    IF EXISTS (
        SELECT 1 FROM enrollments e JOIN courses c ON c.id = e.course_id
        WHERE c.study_plan_id = p_plan_id AND e.status = 'active'
    ) THEN
        RAISE EXCEPTION 'По плану % есть активные зачисления', p_plan_id;
    END IF;
    UPDATE study_plans SET archived_at = now()
    WHERE id = p_plan_id AND archived_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Учебный план % не найден или уже в архиве', p_plan_id;
    END IF;
    UPDATE courses SET status = 'archived' WHERE study_plan_id = p_plan_id;
    CALL sp_write_audit(p_actor_id, 'ARCHIVE_PLAN', 'study_plans', p_plan_id);
END;
$$;
