-- =====================================================================
-- Платформа онлайн-школы — расширенная серверная логика (PostgreSQL 17)
-- НЕДЕЛЯ 5. Файл 2 из 3: функции и триггеры со сложной бизнес-логикой
-- Порядок запуска: БД/schema.sql -> seed.sql -> crud.sql -> views.sql
--   -> procedures.sql -> 01_validation.sql -> 02_functions_triggers.sql
--   -> 03_transactions.sql
-- Тесты: ../tests/test_functions_triggers.sql
-- =====================================================================


-- =====================================================================
-- ЧАСТЬ 1. ФУНКЦИИ
-- =====================================================================

-- ---------------------------------------------------------------------
-- F1. fn_certificate_eligibility — проверка готовности к сертификации.
-- Возвращает средний балл, порог min_score учебного плана, число
-- оценённых и неоценённых работ и текстовую причину отказа.
-- Используется методистом перед выдачей сертификата и в отчётах.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_certificate_eligibility(p_enrollment_id INTEGER)
RETURNS TABLE (
    is_eligible  BOOLEAN,
    avg_score    NUMERIC,
    min_score    NUMERIC,
    graded_count INTEGER,
    debts_count  INTEGER,
    reason       TEXT
)
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_student_id INTEGER;
    v_course_id  INTEGER;
    v_status     VARCHAR(20);
    v_has_cert   BOOLEAN;
BEGIN
    SELECT e.student_user_id, e.course_id, e.status,
           COALESCE((sp.criteria_json ->> 'min_score')::NUMERIC, 0),
           EXISTS (SELECT 1 FROM certificates ct WHERE ct.enrollment_id = e.id)
    INTO v_student_id, v_course_id, v_status, min_score, v_has_cert
    FROM enrollments e
    JOIN courses c      ON c.id = e.course_id
    JOIN study_plans sp ON sp.id = c.study_plan_id
    WHERE e.id = p_enrollment_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Зачисление % не найдено', p_enrollment_id;
    END IF;

    SELECT ROUND(AVG(h.score), 2),
           COUNT(*) FILTER (WHERE h.status = 'graded'),
           COUNT(*) FILTER (WHERE h.status <> 'graded')
    INTO avg_score, graded_count, debts_count
    FROM homework_submissions h
    JOIN lessons l ON l.id = h.lesson_id
    WHERE l.course_id = v_course_id
      AND h.student_user_id = v_student_id;

    reason := CASE
        WHEN v_has_cert                          THEN 'Сертификат уже выдан'
        WHEN v_status NOT IN ('active','completed')
                                                 THEN format('Зачисление в статусе %s', v_status)
        WHEN debts_count > 0                     THEN format('Неоценённых заданий: %s', debts_count)
        WHEN graded_count = 0                    THEN 'Нет оценённых заданий'
        WHEN avg_score < min_score               THEN format('Средний балл %s ниже порога %s', avg_score, min_score)
        ELSE 'Критерии выполнены'
    END;
    is_eligible := (reason = 'Критерии выполнены');
    RETURN NEXT;
END;
$$;

COMMENT ON FUNCTION fn_certificate_eligibility(INTEGER) IS
    'Проверка выполнения критериев учебного плана для выдачи сертификата';

-- ---------------------------------------------------------------------
-- F2. fn_loyalty_summary — баланс и уровень программы лояльности.
-- Баллы суммируются только по действующим (issued) сертификатам,
-- поэтому отзыв сертификата автоматически списывает баллы.
-- Уровни: Базовый < 200 <= Серебряный < 500 <= Золотой.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_loyalty_summary(p_student_id INTEGER)
RETURNS TABLE (
    total_points       INTEGER,
    certificates_count INTEGER,
    loyalty_level      VARCHAR,
    points_to_next     INTEGER
)
LANGUAGE sql STABLE AS $$
    WITH s AS (
        SELECT COALESCE(SUM(ct.loyalty_balance), 0)::INTEGER AS pts,
               COUNT(ct.id)::INTEGER                         AS cnt
        FROM enrollments e
        JOIN certificates ct ON ct.enrollment_id = e.id AND ct.status = 'issued'
        WHERE e.student_user_id = p_student_id
    )
    SELECT pts,
           cnt,
           (CASE WHEN pts >= 500 THEN 'Золотой'
                 WHEN pts >= 200 THEN 'Серебряный'
                 ELSE 'Базовый' END)::VARCHAR,
           CASE WHEN pts >= 500 THEN 0
                WHEN pts >= 200 THEN 500 - pts
                ELSE 200 - pts END
    FROM s;
$$;

COMMENT ON FUNCTION fn_loyalty_summary(INTEGER) IS
    'Баланс баллов лояльности ученика, уровень и баллы до следующего уровня';

-- ---------------------------------------------------------------------
-- F3. fn_verify_certificate — публичная проверка подлинности сертификата.
-- Возвращает минимально необходимые сведения: ФИО маскируется до
-- «Фамилия И. О.», email и иные персональные данные не раскрываются.
-- SECURITY DEFINER: функция выполняется с правами владельца, поэтому
-- роль «гость» (неделя 6) сможет проверять номер без доступа к таблицам.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_verify_certificate(p_certificate_no VARCHAR)
RETURNS TABLE (
    is_valid       BOOLEAN,
    certificate_no VARCHAR,
    student_short  VARCHAR,
    course_title   VARCHAR,
    issued_at      DATE,
    status         VARCHAR
)
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    RETURN QUERY
    SELECT ct.status = 'issued',
           ct.certificate_no,
           (split_part(s.full_name, ' ', 1)
             || CASE WHEN split_part(s.full_name, ' ', 2) <> ''
                     THEN ' ' || LEFT(split_part(s.full_name, ' ', 2), 1) || '.' ELSE '' END
             || CASE WHEN split_part(s.full_name, ' ', 3) <> ''
                     THEN ' ' || LEFT(split_part(s.full_name, ' ', 3), 1) || '.' ELSE '' END
           )::VARCHAR,
           c.title,
           ct.issued_at::DATE,
           ct.status
    FROM certificates ct
    JOIN enrollments e ON e.id = ct.enrollment_id
    JOIN users s       ON s.id = e.student_user_id
    JOIN courses c     ON c.id = e.course_id
    WHERE ct.certificate_no = UPPER(TRIM(p_certificate_no));

    IF NOT FOUND THEN
        RETURN QUERY
        SELECT FALSE, UPPER(TRIM(p_certificate_no))::VARCHAR,
               NULL::VARCHAR, NULL::VARCHAR, NULL::DATE, 'not_found'::VARCHAR;
    END IF;
END;
$$;

COMMENT ON FUNCTION fn_verify_certificate(VARCHAR) IS
    'Публичная проверка номера сертификата с маскированием персональных данных';

-- ---------------------------------------------------------------------
-- F4. fn_calc_refund_amount — расчёт суммы возврата по платежу.
-- Политика возврата:
--   * возвращается доля оплаты, пропорциональная непроведённым урокам;
--   * если в курсе нет уроков — возвращается вся сумма;
--   * после выдачи сертификата возврат равен 0;
--   * возврат возможен только по проведённому платежу (status = paid).
-- Используется процедурой возврата с контролем транзакции (неделя 5).
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_calc_refund_amount(p_payment_id INTEGER)
RETURNS NUMERIC(10,2)
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_pay      payments%ROWTYPE;
    v_course   INTEGER;
    v_has_cert BOOLEAN;
    v_total    INTEGER;
    v_done     INTEGER;
BEGIN
    SELECT * INTO v_pay FROM payments WHERE id = p_payment_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Платёж % не найден', p_payment_id;
    ELSIF v_pay.status <> 'paid' THEN
        RAISE EXCEPTION 'Возврат возможен только по проведённому платежу (статус %)', v_pay.status;
    END IF;

    SELECT e.course_id,
           EXISTS (SELECT 1 FROM certificates ct
                   WHERE ct.enrollment_id = e.id AND ct.status = 'issued')
    INTO v_course, v_has_cert
    FROM enrollments e
    WHERE e.id = v_pay.enrollment_id;

    IF v_has_cert THEN
        RETURN 0;
    END IF;

    SELECT COUNT(*) FILTER (WHERE l.status <> 'cancelled'),
           COUNT(*) FILTER (WHERE l.status = 'completed')
    INTO v_total, v_done
    FROM lessons l
    WHERE l.course_id = v_course;

    IF v_total = 0 THEN
        RETURN v_pay.amount;
    END IF;

    RETURN ROUND(v_pay.amount * (v_total - v_done)::NUMERIC / v_total, 2);
END;
$$;

COMMENT ON FUNCTION fn_calc_refund_amount(INTEGER) IS
    'Сумма возврата по платежу пропорционально непроведённым урокам';


-- =====================================================================
-- ЧАСТЬ 2. ТРИГГЕРЫ
-- =====================================================================

-- ---------------------------------------------------------------------
-- T1. Домашние задания: серверная валидация и автоматический статус.
--  * задание выдаётся только ученику с активным зачислением на курс;
--  * нельзя перенести работу на другой урок или другого ученика;
--  * оценённую работу нельзя вернуть в работу или пересдать;
--  * дата сдачи не может быть в будущем;
--  * оценка ставится только на сданную работу, статус -> graded;
--  * при сдаче статус вычисляется по сроку: submitted или late.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION trg_fn_homework_validate()
RETURNS TRIGGER
LANGUAGE plpgsql AS $$
DECLARE
    v_course_id      INTEGER;
    v_submit_changed BOOLEAN;
BEGIN
    IF TG_OP = 'INSERT' THEN
        SELECT course_id INTO v_course_id FROM lessons WHERE id = NEW.lesson_id;
        IF NOT EXISTS (
            SELECT 1 FROM enrollments e
            WHERE e.student_user_id = NEW.student_user_id
              AND e.course_id = v_course_id
              AND e.status = 'active'
        ) THEN
            RAISE EXCEPTION 'Ученик % не зачислен на курс урока % (нет активного зачисления)',
                NEW.student_user_id, NEW.lesson_id;
        END IF;
        v_submit_changed := NEW.submitted_at IS NOT NULL;
    ELSE
        IF NEW.lesson_id <> OLD.lesson_id OR NEW.student_user_id <> OLD.student_user_id THEN
            RAISE EXCEPTION 'Перенос работы % на другой урок или другого ученика запрещён', OLD.id;
        END IF;
        IF OLD.status = 'graded'
           AND (NEW.status <> 'graded' OR NEW.submitted_at IS DISTINCT FROM OLD.submitted_at) THEN
            RAISE EXCEPTION 'Работа % уже оценена: откат статуса и повторная сдача запрещены', OLD.id;
        END IF;
        v_submit_changed := NEW.submitted_at IS DISTINCT FROM OLD.submitted_at;
    END IF;

    IF NEW.submitted_at IS NOT NULL AND NEW.submitted_at > now() + INTERVAL '5 minutes' THEN
        RAISE EXCEPTION 'Дата сдачи работы не может быть в будущем';
    END IF;

    IF NEW.score IS NOT NULL THEN
        IF NEW.submitted_at IS NULL THEN
            RAISE EXCEPTION 'Нельзя оценить несданную работу (id %)', NEW.id;
        END IF;
        NEW.status := 'graded';
    ELSIF NEW.status = 'graded' THEN
        RAISE EXCEPTION 'Статус graded допускается только при выставленной оценке';
    ELSIF v_submit_changed AND NEW.submitted_at IS NOT NULL THEN
        NEW.status := CASE
                          WHEN NEW.deadline_at IS NOT NULL AND NEW.submitted_at > NEW.deadline_at
                          THEN 'late'
                          ELSE 'submitted'
                      END;
    END IF;

    RETURN NEW;
END;
$$;

CREATE OR REPLACE TRIGGER trg_homework_validate
    BEFORE INSERT OR UPDATE ON homework_submissions
    FOR EACH ROW EXECUTE FUNCTION trg_fn_homework_validate();

-- ---------------------------------------------------------------------
-- T2. Зачисления: правила записи и конечный автомат статусов.
--  INSERT: курс опубликован, пользователь — активный ученик,
--          на курсе есть свободные места (courses.max_students),
--          новое зачисление создаётся только в статусе active.
--          Строка курса блокируется (FOR NO KEY UPDATE), поэтому
--          параллельные записи на один курс выполняются по очереди и
--          не могут превысить лимит мест (защита от гонки).
--  UPDATE: ученик и курс неизменяемы; допустимые переходы:
--          active    -> completed | dropped | suspended
--          suspended -> active    | dropped
--          completed, dropped — конечные состояния;
--          completed возможен только при выданном сертификате.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION trg_fn_enrollment_validate()
RETURNS TRIGGER
LANGUAGE plpgsql AS $$
DECLARE
    v_course_status VARCHAR(20);
    v_max_students  INTEGER;
    v_taken         INTEGER;
BEGIN
    IF TG_OP = 'INSERT' THEN
        SELECT status, max_students INTO v_course_status, v_max_students
        FROM courses WHERE id = NEW.course_id
        FOR NO KEY UPDATE;
        IF v_course_status IS DISTINCT FROM 'published' THEN
            RAISE EXCEPTION 'Курс % не опубликован (статус %): запись невозможна',
                NEW.course_id, COALESCE(v_course_status, 'не найден');
        END IF;
        IF v_max_students IS NOT NULL THEN
            SELECT COUNT(*) INTO v_taken
            FROM enrollments
            WHERE course_id = NEW.course_id AND status IN ('active','suspended');
            IF v_taken >= v_max_students THEN
                RAISE EXCEPTION 'На курсе % нет свободных мест (занято % из %)',
                    NEW.course_id, v_taken, v_max_students;
            END IF;
        END IF;
        IF NOT fn_has_role(NEW.student_user_id, 'student') THEN
            RAISE EXCEPTION 'Пользователь % не является активным учеником', NEW.student_user_id;
        END IF;
        IF NEW.status <> 'active' THEN
            RAISE EXCEPTION 'Новое зачисление создаётся только в статусе active';
        END IF;
        RETURN NEW;
    END IF;

    IF NEW.student_user_id <> OLD.student_user_id OR NEW.course_id <> OLD.course_id THEN
        RAISE EXCEPTION 'Изменение ученика или курса в зачислении % запрещено', OLD.id;
    END IF;

    IF NEW.status = OLD.status THEN
        RETURN NEW;
    END IF;

    IF NOT (   (OLD.status = 'active'    AND NEW.status IN ('completed','dropped','suspended'))
            OR (OLD.status = 'suspended' AND NEW.status IN ('active','dropped'))) THEN
        RAISE EXCEPTION 'Недопустимый переход статуса зачисления %: % -> %',
            OLD.id, OLD.status, NEW.status;
    END IF;

    IF NEW.status = 'completed' AND NOT EXISTS (
        SELECT 1 FROM certificates ct
        WHERE ct.enrollment_id = NEW.id AND ct.status = 'issued'
    ) THEN
        RAISE EXCEPTION 'Зачисление % нельзя завершить без выданного сертификата', NEW.id;
    END IF;

    RETURN NEW;
END;
$$;

CREATE OR REPLACE TRIGGER trg_enrollment_validate
    BEFORE INSERT OR UPDATE ON enrollments
    FOR EACH ROW EXECUTE FUNCTION trg_fn_enrollment_validate();

-- ---------------------------------------------------------------------
-- T3. Сертификаты: защита реестра от подделки.
--  * физическое удаление запрещено (только отзыв status = revoked);
--  * реквизиты (номер, зачисление, кем и когда выдан, баллы) неизменяемы;
--  * отозванный сертификат восстановить нельзя.
-- Примечание: для служебных операций восстановления администратор БД
-- может временно отключить триггер: ALTER TABLE certificates DISABLE TRIGGER ...
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION trg_fn_certificate_protect()
RETURNS TRIGGER
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Удаление сертификата % запрещено — используйте отзыв (status = revoked)',
            OLD.certificate_no;
    END IF;

    IF (NEW.enrollment_id, NEW.certificate_no, NEW.issued_by, NEW.issued_at, NEW.loyalty_balance)
       IS DISTINCT FROM
       (OLD.enrollment_id, OLD.certificate_no, OLD.issued_by, OLD.issued_at, OLD.loyalty_balance) THEN
        RAISE EXCEPTION 'Реквизиты выданного сертификата % изменять запрещено', OLD.certificate_no;
    END IF;

    IF OLD.status = 'revoked' AND NEW.status <> 'revoked' THEN
        RAISE EXCEPTION 'Отозванный сертификат % восстановить нельзя', OLD.certificate_no;
    END IF;

    RETURN NEW;
END;
$$;

CREATE OR REPLACE TRIGGER trg_certificates_protect
    BEFORE UPDATE OR DELETE ON certificates
    FOR EACH ROW EXECUTE FUNCTION trg_fn_certificate_protect();

-- ---------------------------------------------------------------------
-- T4. Платежи: финансовая целостность.
--  INSERT: нельзя создать платёж сразу в статусе refunded;
--          paid_at заполняется только для проведённого платежа.
--  UPDATE: зачисление и плательщик неизменяемы; сумму можно менять
--          только у платежа в статусе pending; допустимые переходы:
--          pending -> paid | failed,  failed -> pending,  paid -> refunded;
--          при проведении paid_at проставляется автоматически.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION trg_fn_payment_validate()
RETURNS TRIGGER
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.status = 'refunded' THEN
            RAISE EXCEPTION 'Платёж не может быть создан в статусе refunded';
        END IF;
        IF NEW.status = 'paid' THEN
            NEW.paid_at := COALESCE(NEW.paid_at, now());
        ELSE
            NEW.paid_at := NULL;
        END IF;
        RETURN NEW;
    END IF;

    IF NEW.enrollment_id <> OLD.enrollment_id
       OR NEW.paid_by_user_id <> OLD.paid_by_user_id
       OR (NEW.amount <> OLD.amount AND OLD.status <> 'pending') THEN
        RAISE EXCEPTION 'Реквизиты платежа % в статусе % изменять запрещено', OLD.id, OLD.status;
    END IF;

    IF NEW.status <> OLD.status THEN
        IF NOT (   (OLD.status = 'pending' AND NEW.status IN ('paid','failed'))
                OR (OLD.status = 'failed'  AND NEW.status = 'pending')
                OR (OLD.status = 'paid'    AND NEW.status = 'refunded')) THEN
            RAISE EXCEPTION 'Недопустимый переход статуса платежа %: % -> %',
                OLD.id, OLD.status, NEW.status;
        END IF;
        IF NEW.status = 'paid' THEN
            NEW.paid_at := now();
        END IF;
    ELSIF NEW.paid_at IS DISTINCT FROM OLD.paid_at AND OLD.status IN ('paid','refunded') THEN
        RAISE EXCEPTION 'Дату проведённого платежа % изменять запрещено', OLD.id;
    END IF;

    RETURN NEW;
END;
$$;

CREATE OR REPLACE TRIGGER trg_payments_validate
    BEFORE INSERT OR UPDATE ON payments
    FOR EACH ROW EXECUTE FUNCTION trg_fn_payment_validate();
