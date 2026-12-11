-- =====================================================================
-- Платформа онлайн-школы — НЕДЕЛЯ 5. Файл 3 из 3
-- Транзакции: уровни изоляции, частичный и полный откат, COMMIT в процедуре
--
--  sp_refund_payment          — возврат оплаты; требует REPEATABLE READ или
--                               SERIALIZABLE, блокирует платёж FOR UPDATE;
--  sp_bulk_enroll             — массовое зачисление: режим «всё или ничего»
--                               (полный ROLLBACK) или частичный откат
--                               ошибочных строк (неявные точки сохранения);
--  sp_mark_overdue_homework   — пакетная обработка просроченных заданий
--                               с COMMIT после каждого пакета.
-- Тесты: ../tests/test_transactions.sql, ../tests/concurrency_demo.py
-- =====================================================================

-- ---------------------------------------------------------------------
-- Таблица возвратов (1:1 с платежом: по платежу возможен один возврат)
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS refunds (
    id           SERIAL PRIMARY KEY,
    payment_id   INTEGER NOT NULL UNIQUE REFERENCES payments(id) ON DELETE RESTRICT,
    amount       NUMERIC(10,2) NOT NULL,
    reason       VARCHAR(500)  NOT NULL,
    processed_by INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    processed_at TIMESTAMPTZ   NOT NULL DEFAULT now(),
    CONSTRAINT chk_refund_amount CHECK (amount >= 0),
    CONSTRAINT chk_refund_reason CHECK (btrim(reason) <> '')
);
CREATE INDEX IF NOT EXISTS idx_refunds_processed_by ON refunds(processed_by);

COMMENT ON TABLE refunds IS 'Возвраты оплаты обучения';

-- ---------------------------------------------------------------------
-- P1. sp_refund_payment — возврат оплаты.
-- Контроль уровня изоляции: процедура отказывается работать на уровне
-- READ COMMITTED, т.к. сумма возврата вычисляется по нескольким таблицам
-- (платёж, уроки, сертификаты) и должна опираться на согласованный снимок.
-- Вызов:
--   BEGIN ISOLATION LEVEL SERIALIZABLE;
--   CALL sp_refund_payment(1, 7, 'Переезд в другой город', NULL);
--   COMMIT;
-- При конкурентном возврате того же платежа второй сеанс получает ошибку
-- сериализации (SQLSTATE 40001) — клиент повторяет транзакцию.
-- Возвращать может плательщик или администратор.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_refund_payment(
    p_payment_id    INTEGER,
    p_actor_id      INTEGER,
    p_reason        VARCHAR,
    INOUT p_refund_amount NUMERIC DEFAULT NULL
)
LANGUAGE plpgsql AS $$
DECLARE
    v_iso       TEXT := current_setting('transaction_isolation');
    v_pay       payments%ROWTYPE;
    v_refund_id INTEGER;
BEGIN
    IF v_iso NOT IN ('repeatable read', 'serializable') THEN
        RAISE EXCEPTION 'sp_refund_payment требует уровень изоляции REPEATABLE READ или SERIALIZABLE (текущий: %)', v_iso
            USING HINT = 'BEGIN ISOLATION LEVEL SERIALIZABLE; CALL sp_refund_payment(...); COMMIT;';
    END IF;

    IF p_reason IS NULL OR btrim(p_reason) = '' THEN
        RAISE EXCEPTION 'Укажите причину возврата';
    END IF;

    -- Пессимистическая блокировка: параллельный возврат того же платежа ждёт
    SELECT * INTO v_pay FROM payments WHERE id = p_payment_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Платёж % не найден', p_payment_id;
    END IF;

    IF p_actor_id <> v_pay.paid_by_user_id AND NOT fn_has_role(p_actor_id, 'admin') THEN
        RAISE EXCEPTION 'Оформить возврат может только плательщик или администратор';
    END IF;

    p_refund_amount := fn_calc_refund_amount(p_payment_id);   -- проверяет статус paid

    INSERT INTO refunds (payment_id, amount, reason, processed_by)
    VALUES (p_payment_id, p_refund_amount, btrim(p_reason), p_actor_id)
    RETURNING id INTO v_refund_id;

    UPDATE payments SET status = 'refunded' WHERE id = p_payment_id;

    UPDATE enrollments SET status = 'dropped'
    WHERE id = v_pay.enrollment_id AND status IN ('active', 'suspended');

    CALL sp_write_audit(p_actor_id, 'REFUND_PAYMENT', 'refunds', v_refund_id);
END;
$$;

-- ---------------------------------------------------------------------
-- P2. sp_bulk_enroll — массовое зачисление группы учеников методистом.
-- Для каждого ученика создаётся зачисление и платёж в статусе pending
-- (плательщик — подтверждённый родитель, иначе сам ученик).
--   p_all_or_nothing = TRUE  — при первой ошибке откатывается ВСЯ операция;
--   p_all_or_nothing = FALSE — ошибочная строка откатывается до неявной
--                              точки сохранения (блок BEGIN … EXCEPTION),
--                              остальные зачисления сохраняются.
-- Результат — JSON-отчёт {"enrolled":[…], "failed":[…]}.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_bulk_enroll(
    p_course_id      INTEGER,
    p_student_ids    INTEGER[],
    p_group_name     VARCHAR,
    p_actor_id       INTEGER,
    p_all_or_nothing BOOLEAN DEFAULT FALSE,
    INOUT p_report   JSONB   DEFAULT NULL
)
LANGUAGE plpgsql AS $$
DECLARE
    v_sid      INTEGER;
    v_eid      INTEGER;
    v_payer    INTEGER;
    v_price    NUMERIC(10,2);
    v_enrolled JSONB := '[]'::jsonb;
    v_failed   JSONB := '[]'::jsonb;
BEGIN
    IF NOT fn_has_role(p_actor_id, 'methodist') THEN
        RAISE EXCEPTION 'Массовое зачисление выполняет только методист';
    END IF;
    IF p_student_ids IS NULL OR cardinality(p_student_ids) = 0 THEN
        RAISE EXCEPTION 'Список учеников пуст';
    END IF;

    SELECT price INTO v_price FROM courses WHERE id = p_course_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Курс % не найден', p_course_id;
    END IF;

    FOREACH v_sid IN ARRAY p_student_ids LOOP
        BEGIN                                   -- неявный SAVEPOINT
            INSERT INTO enrollments (student_user_id, course_id, status, group_name)
            VALUES (v_sid, p_course_id, 'active', p_group_name)
            RETURNING id INTO v_eid;            -- проверки — в триггере T2

            SELECT psl.parent_user_id INTO v_payer
            FROM parent_student_links psl
            WHERE psl.student_user_id = v_sid AND psl.confirmed_at IS NOT NULL
            ORDER BY psl.confirmed_at
            LIMIT 1;

            INSERT INTO payments (enrollment_id, paid_by_user_id, amount, status)
            VALUES (v_eid, COALESCE(v_payer, v_sid), v_price, 'pending');

            v_enrolled := v_enrolled || jsonb_build_object('student_id', v_sid, 'enrollment_id', v_eid);
        EXCEPTION WHEN OTHERS THEN              -- ROLLBACK TO SAVEPOINT
            IF p_all_or_nothing THEN
                RAISE EXCEPTION 'Массовое зачисление отменено полностью: ученик %: %', v_sid, SQLERRM;
            END IF;
            v_failed := v_failed || jsonb_build_object('student_id', v_sid, 'error', SQLERRM);
        END;
    END LOOP;

    p_report := jsonb_build_object('enrolled', v_enrolled, 'failed', v_failed);
    CALL sp_write_audit(p_actor_id, 'BULK_ENROLL', 'courses', p_course_id);
END;
$$;

-- ---------------------------------------------------------------------
-- P3. sp_mark_overdue_homework — ночное задание: невыполненные работы
-- с истёкшим сроком переводятся в статус late пакетами по p_batch_size.
-- После каждого пакета выполняется COMMIT: длинная операция не держит
-- блокировки, а уже обработанные пакеты сохраняются даже при сбое.
-- FOR UPDATE SKIP LOCKED пропускает строки, занятые другими сеансами.
-- Вызывать вне явной транзакции:  CALL sp_mark_overdue_homework(100, NULL);
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_mark_overdue_homework(
    p_batch_size  INTEGER DEFAULT 100,
    INOUT p_total INTEGER DEFAULT NULL
)
LANGUAGE plpgsql AS $$
DECLARE
    v_cnt INTEGER;
BEGIN
    IF p_batch_size IS NULL OR p_batch_size < 1 THEN
        RAISE EXCEPTION 'Размер пакета должен быть положительным';
    END IF;
    p_total := 0;
    LOOP
        UPDATE homework_submissions
        SET status = 'late'
        WHERE id IN (
            SELECT id FROM homework_submissions
            WHERE status = 'pending' AND deadline_at < now()
            ORDER BY id
            LIMIT p_batch_size
            FOR UPDATE SKIP LOCKED
        );
        GET DIAGNOSTICS v_cnt = ROW_COUNT;
        EXIT WHEN v_cnt = 0;
        p_total := p_total + v_cnt;
        COMMIT;                                  -- фиксация пакета
    END LOOP;
    IF p_total > 0 THEN
        CALL sp_write_audit(NULL, 'MARK_OVERDUE_HOMEWORK: ' || p_total, 'homework', NULL);
    END IF;
END;
$$;
