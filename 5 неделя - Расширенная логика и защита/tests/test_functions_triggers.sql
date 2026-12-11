-- =====================================================================
-- Платформа онлайн-школы — автотесты функций и триггеров (неделя 5)
-- Запуск: на чистой БД после скриптов недель 3–4 и sql/01–03 недели 5
--         (demo.sql не запускать).
-- Все изменения выполняются в одной транзакции и откатываются (ROLLBACK),
-- поэтому тестовые данные после прогона остаются прежними.
-- Каждая проверка выводит строку «OK ...»; при ошибке выполнение
-- прерывается сообщением «FAIL ...».
-- =====================================================================

BEGIN;

-- ---------------------------------------------------------------------
-- Вспомогательные функции (временные, существуют только в этом сеансе)
-- ---------------------------------------------------------------------
-- Проверка условия
CREATE FUNCTION pg_temp.assert_true(p_cond BOOLEAN, p_title TEXT)
RETURNS TEXT LANGUAGE plpgsql AS $$
BEGIN
    IF p_cond IS TRUE THEN
        RETURN 'OK   ' || p_title;
    END IF;
    RAISE EXCEPTION 'FAIL %', p_title;
END $$;

-- Проверка, что SQL-команда завершается ожидаемой ошибкой.
-- Изменения команды откатываются за счёт блока EXCEPTION (неявная точка сохранения).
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


-- =====================================================================
-- 1. ФУНКЦИИ
-- =====================================================================

-- F1. fn_certificate_eligibility
SELECT pg_temp.assert_true(
    (SELECT NOT is_eligible AND debts_count = 1 FROM fn_certificate_eligibility(1)),
    'F1: зачисление 1 — есть неоценённое задание, сертификат не положен');
SELECT pg_temp.assert_true(
    (SELECT is_eligible AND avg_score = 92 AND min_score = 60 FROM fn_certificate_eligibility(2)),
    'F1: зачисление 2 — средний балл 92 >= 60, критерии выполнены');
SELECT pg_temp.assert_true(
    (SELECT NOT is_eligible AND reason = 'Сертификат уже выдан' FROM fn_certificate_eligibility(3)),
    'F1: зачисление 3 — сертификат уже выдан');
SELECT pg_temp.expect_error(
    'SELECT * FROM fn_certificate_eligibility(999)', 'не найдено',
    'F1: несуществующее зачисление');

-- F2. fn_loyalty_summary
SELECT pg_temp.assert_true(
    (SELECT total_points = 120 AND certificates_count = 1
            AND loyalty_level = 'Базовый' AND points_to_next = 80
     FROM fn_loyalty_summary(6)),
    'F2: ученица 6 — 120 баллов, уровень «Базовый», до следующего 80');
SELECT pg_temp.assert_true(
    (SELECT total_points = 0 AND certificates_count = 0 FROM fn_loyalty_summary(5)),
    'F2: ученик 5 без сертификатов — 0 баллов');

-- F3. fn_verify_certificate
SELECT pg_temp.assert_true(
    (SELECT is_valid AND student_short = 'Соколова А. М.'
     FROM fn_verify_certificate('  cert-eng-a2-000123 ')),
    'F3: публичная проверка — номер нормализован, ФИО замаскировано');
SELECT pg_temp.assert_true(
    (SELECT NOT is_valid AND status = 'not_found' FROM fn_verify_certificate('CERT-FAKE-1')),
    'F3: несуществующий номер — not_found');

-- F4. fn_calc_refund_amount
SELECT pg_temp.assert_true(fn_calc_refund_amount(1) = 5000.00,
    'F4: курс 1 — проведено 2 из 3 уроков, возврат 15000 * 1/3 = 5000.00');
SELECT pg_temp.assert_true(fn_calc_refund_amount(3) = 0,
    'F4: по зачислению выдан сертификат — возврат 0');


-- =====================================================================
-- 2. ТРИГГЕРЫ
-- =====================================================================

-- T1. homework_submissions
SELECT pg_temp.expect_error(
    $q$INSERT INTO homework_submissions (lesson_id, student_user_id) VALUES (4, 5)$q$,
    'не зачислен', 'T1: задание ученику, не зачисленному на курс');
SELECT pg_temp.expect_error(
    $q$UPDATE homework_submissions SET status = 'pending' WHERE id = 1$q$,
    'уже оценена', 'T1: откат статуса оценённой работы');
SELECT pg_temp.expect_error(
    $q$UPDATE homework_submissions SET score = 50 WHERE id = 3$q$,
    'несданную', 'T1: оценка несданной работы');
SELECT pg_temp.expect_error(
    $q$UPDATE homework_submissions SET submitted_at = now() + INTERVAL '1 day' WHERE id = 3$q$,
    'в будущем', 'T1: дата сдачи в будущем');

UPDATE homework_submissions SET submitted_at = now() WHERE id = 3;
SELECT pg_temp.assert_true(
    (SELECT status = 'late' FROM homework_submissions WHERE id = 3),
    'T1: сдача после дедлайна — статус late вычислен автоматически');

UPDATE homework_submissions SET score = 75, feedback = 'Принято с опозданием' WHERE id = 3;
SELECT pg_temp.assert_true(
    (SELECT status = 'graded' FROM homework_submissions WHERE id = 3),
    'T1: выставление оценки — статус graded вычислен автоматически');

-- T2. enrollments
SELECT pg_temp.expect_error(
    $q$INSERT INTO enrollments (student_user_id, course_id) VALUES (5, 2)$q$,
    'не опубликован', 'T2: запись на курс-черновик');
SELECT pg_temp.expect_error(
    $q$INSERT INTO enrollments (student_user_id, course_id) VALUES (7, 3)$q$,
    'не является активным учеником', 'T2: зачисление пользователя без роли ученика');
SELECT pg_temp.expect_error(
    $q$UPDATE enrollments SET status = 'completed' WHERE id = 1$q$,
    'без выданного сертификата', 'T2: завершение обучения без сертификата');
SELECT pg_temp.expect_error(
    $q$UPDATE enrollments SET status = 'active' WHERE id = 3$q$,
    'Недопустимый переход', 'T2: переход completed -> active');
SELECT pg_temp.expect_error(
    $q$UPDATE enrollments SET course_id = 3 WHERE id = 1$q$,
    'запрещено', 'T2: подмена курса в зачислении');

UPDATE enrollments SET status = 'suspended' WHERE id = 1;
UPDATE enrollments SET status = 'active'    WHERE id = 1;
SELECT pg_temp.assert_true(
    (SELECT status = 'active' FROM enrollments WHERE id = 1),
    'T2: допустимые переходы active -> suspended -> active');

-- T3. certificates
SELECT pg_temp.expect_error(
    $q$UPDATE certificates SET loyalty_balance = 999 WHERE id = 1$q$,
    'Реквизиты', 'T3: изменение баллов в выданном сертификате');
SELECT pg_temp.expect_error(
    $q$DELETE FROM certificates WHERE id = 1$q$,
    'Удаление сертификата', 'T3: физическое удаление сертификата');

UPDATE certificates SET status = 'revoked' WHERE id = 1;
SELECT pg_temp.assert_true(
    (SELECT total_points = 0 FROM fn_loyalty_summary(6)),
    'T3 + F2: после отзыва сертификата баллы лояльности списаны');
SELECT pg_temp.expect_error(
    $q$UPDATE certificates SET status = 'issued' WHERE id = 1$q$,
    'восстановить нельзя', 'T3: восстановление отозванного сертификата');

-- T4. payments
SELECT pg_temp.expect_error(
    $q$UPDATE payments SET amount = 1 WHERE id = 1$q$,
    'Реквизиты', 'T4: изменение суммы проведённого платежа');
SELECT pg_temp.expect_error(
    $q$UPDATE payments SET status = 'pending' WHERE id = 1$q$,
    'Недопустимый переход', 'T4: переход paid -> pending');
SELECT pg_temp.expect_error(
    $q$INSERT INTO payments (enrollment_id, paid_by_user_id, amount, status) VALUES (1, 7, 100, 'refunded')$q$,
    'refunded', 'T4: создание платежа сразу в статусе refunded');

INSERT INTO payments (enrollment_id, paid_by_user_id, amount, status)
VALUES (1, 7, 100, 'pending');
UPDATE payments SET status = 'paid' WHERE id = currval('payments_id_seq');
SELECT pg_temp.assert_true(
    (SELECT paid_at IS NOT NULL FROM payments WHERE id = currval('payments_id_seq')),
    'T4: при проведении платежа paid_at проставлен автоматически');

UPDATE payments SET status = 'refunded' WHERE id = 1;
SELECT pg_temp.assert_true(
    (SELECT status = 'refunded' FROM payments WHERE id = 1),
    'T4: допустимый переход paid -> refunded');


-- =====================================================================
-- 3. Совместимость с хранимыми процедурами недели 4
-- =====================================================================
DO $$
DECLARE
    v_enr  INTEGER;
    v_cnt  INTEGER;
    v_cert VARCHAR;
    v_hw   INTEGER;
BEGIN
    CALL sp_enroll_and_pay(5, 3, 7, 'ENG-A2-2', v_enr);
    CALL sp_assign_homework(4, 4, now() + INTERVAL '7 days', v_cnt);
    CALL sp_submit_homework(4, 5);
    SELECT id INTO v_hw FROM homework_submissions WHERE lesson_id = 4 AND student_user_id = 5;
    CALL sp_grade_homework(v_hw, 4, 88, 'Времена употреблены верно');
    CALL sp_issue_certificate(v_enr, 2, v_cert);
    IF (SELECT status FROM enrollments WHERE id = v_enr) <> 'completed' THEN
        RAISE EXCEPTION 'FAIL сквозной сценарий: зачисление не завершено';
    END IF;
    RAISE NOTICE 'OK   Сквозной сценарий процедур с включёнными триггерами: сертификат %', v_cert;
END $$;

ROLLBACK;
