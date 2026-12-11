-- =====================================================================
-- НЕДЕЛЯ 5. Автотесты транзакций (sql/03_transactions.sql)
-- Блоки 1–2 откатываются (ROLLBACK). Блок 3 фиксирует изменения пакетами
-- (COMMIT внутри процедуры), поэтому в конце состояние восстанавливается.
-- =====================================================================

-- =====================================================================
-- Блок 1. READ COMMITTED: процедура возврата должна отказаться работать
-- =====================================================================
BEGIN ISOLATION LEVEL READ COMMITTED;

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

SELECT pg_temp.expect_error(
    $q$CALL sp_refund_payment(1, 7, 'Переезд', NULL)$q$,
    'требует уровень изоляции', 'TX1: возврат на уровне READ COMMITTED запрещён');

ROLLBACK;

-- =====================================================================
-- Блок 2. SERIALIZABLE: возвраты и массовое зачисление
-- =====================================================================
BEGIN ISOLATION LEVEL SERIALIZABLE;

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

SELECT pg_temp.assert_true(current_setting('transaction_isolation') = 'serializable',
    'TX2: транзакция выполняется на уровне SERIALIZABLE');

-- Возврат родителем (плательщик 7) платежа 1: проведено 2 из 3 уроков
CALL sp_refund_payment(1, 7, 'Переезд в другой город', NULL);

SELECT pg_temp.assert_true(
    (SELECT r.amount = 5000.00 AND p.status = 'refunded' AND e.status = 'dropped'
     FROM refunds r
     JOIN payments p    ON p.id = r.payment_id
     JOIN enrollments e ON e.id = p.enrollment_id
     WHERE r.payment_id = 1),
    'TX3: возврат 5000.00 оформлен, платёж refunded, зачисление dropped — атомарно');

SELECT pg_temp.expect_error(
    $q$CALL sp_refund_payment(1, 7, 'Повторно', NULL)$q$,
    'только по проведённому платежу', 'TX4: повторный возврат того же платежа');
SELECT pg_temp.expect_error(
    $q$CALL sp_refund_payment(2, 5, 'Чужой платёж', NULL)$q$,
    'только плательщик или администратор', 'TX5: возврат чужого платежа');
SELECT pg_temp.expect_error(
    $q$CALL sp_refund_payment(2, 6, '   ', NULL)$q$,
    'причину возврата', 'TX6: возврат без причины');

-- Администратор возвращает платёж по курсу с выданным сертификатом: 0 руб.
CALL sp_refund_payment(3, 1, 'Проверка политики возврата', NULL);
SELECT pg_temp.assert_true(
    (SELECT amount = 0 FROM refunds WHERE payment_id = 3),
    'TX7: после сертификации сумма возврата 0');

-- Массовое зачисление с частичным откатом:
--   5 — успешно; 6 — уже записан; 7 — не ученик; 999 — нет пользователя
DO $$
DECLARE
    v_report JSONB;
BEGIN
    CALL sp_bulk_enroll(3, ARRAY[5, 6, 7, 999], 'ENG-A2-3', 2, FALSE, v_report);
    IF jsonb_array_length(v_report -> 'enrolled') <> 1
       OR jsonb_array_length(v_report -> 'failed') <> 3 THEN
        RAISE EXCEPTION 'FAIL TX8: неверный отчёт %', v_report;
    END IF;
    RAISE NOTICE 'OK   TX8: частичный откат — зачислен 1, отклонено 3: %', v_report -> 'failed';
END $$;

SELECT pg_temp.assert_true(
    (SELECT COUNT(*) = 1 FROM payments p JOIN enrollments e ON e.id = p.enrollment_id
     WHERE e.student_user_id = 5 AND e.course_id = 3 AND p.status = 'pending' AND p.paid_by_user_id = 7),
    'TX9: для зачисления создан платёж pending на подтверждённого родителя');

-- Режим «всё или ничего»: 1-й ученик зачисляется, на 2-м ошибка —
-- откатывается вся операция, включая зачисление 1-го
INSERT INTO users (email, password_hash, full_name)
VALUES ('student9@school.ru', 'Tmp#pass2026', 'Орлов Пётр Ильич');
INSERT INTO user_roles (user_id, role_id, assigned_by)
SELECT u.id, r.id, 1 FROM users u, roles r
WHERE u.email = 'student9@school.ru' AND r.code = 'student';

SELECT pg_temp.expect_error(
    format('CALL sp_bulk_enroll(1, ARRAY[%s, 7], %L, 2, TRUE, NULL)',
           (SELECT id FROM users WHERE email = 'student9@school.ru'), 'PY-2026-B'),
    'отменено полностью', 'TX10: режим «всё или ничего» — ошибка на 2-м ученике');
SELECT pg_temp.assert_true(
    NOT EXISTS (SELECT 1 FROM enrollments e JOIN users u ON u.id = e.student_user_id
                WHERE u.email = 'student9@school.ru'),
    'TX10: зачисление 1-го ученика тоже откатилось');

SELECT pg_temp.expect_error(
    $q$CALL sp_bulk_enroll(3, ARRAY[5], 'ENG-A2-3', 3, FALSE, NULL)$q$,
    'только методист', 'TX11: массовое зачисление не методистом');

ROLLBACK;

-- =====================================================================
-- Блок 3. COMMIT внутри процедуры (вызывается вне явной транзакции)
-- В тестовых данных одна просроченная работа (id = 3, срок 04.03.2026).
-- =====================================================================
CALL sp_mark_overdue_homework(1, NULL);

SELECT CASE WHEN status = 'late'
            THEN 'OK   TX12: просроченная работа переведена в late пакетной процедурой с COMMIT'
            ELSE 'FAIL TX12' END AS result
FROM homework_submissions WHERE id = 3;

-- восстановление исходного состояния
UPDATE homework_submissions SET status = 'pending' WHERE id = 3;
