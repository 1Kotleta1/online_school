-- =====================================================================
-- НЕДЕЛЯ 8. Автотесты экспорта и импорта данных (CSV и SQL)
--  * перечень таблиц обмена и выгрузка с текстовыми значениями;
--  * импорт: добавление, обновление, пустой ключ, '' -> NULL, JSON;
--  * атомарность: ошибка в одной строке откатывает весь файл;
--  * защита: белый список таблиц, «только выгрузка», неизвестные
--    столбцы, только администратор, права роли os_admin;
--  * журнал аудита DATA_EXPORT и DATA_IMPORT.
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

-- администратор и ученик из исходных данных
CREATE FUNCTION pg_temp.admin_id() RETURNS INTEGER LANGUAGE sql STABLE AS
$$ SELECT u.id FROM users u JOIN user_roles ur ON ur.user_id = u.id JOIN roles r ON r.id = ur.role_id
   WHERE r.code = 'admin' AND u.is_active ORDER BY u.id LIMIT 1 $$;
CREATE FUNCTION pg_temp.student_id() RETURNS INTEGER LANGUAGE sql STABLE AS
$$ SELECT u.id FROM users u JOIN user_roles ur ON ur.user_id = u.id JOIN roles r ON r.id = ur.role_id
   WHERE r.code = 'student' AND NOT fn_has_role(u.id, 'admin') ORDER BY u.id LIMIT 1 $$;

SELECT set_config('app.user_id', pg_temp.admin_id()::TEXT, true);

-- =====================================================================
-- 1. Перечень таблиц и выгрузка
-- =====================================================================
SELECT pg_temp.assert_true(
    (SELECT COUNT(*) = 12 AND COUNT(*) FILTER (WHERE can_import) = 8
     FROM fn_data_tables(pg_temp.admin_id())),
    'DX1: 12 таблиц обмена, 8 из них доступны для импорта');

SELECT pg_temp.assert_true(
    (SELECT row_count = (SELECT COUNT(*) FROM courses) AND key_columns = '{id}'
            AND columns[1] = 'id' AND 'title' = ANY (columns)
     FROM fn_data_tables(pg_temp.admin_id()) WHERE table_name = 'courses'),
    'DX1: число строк, столбцы и ключ таблицы courses');

SELECT pg_temp.assert_true(
    (SELECT COUNT(*) = (SELECT COUNT(*) FROM courses)
            AND bool_and(jsonb_typeof(r -> 'id') = 'string' AND jsonb_typeof(r -> 'price') = 'string')
     FROM fn_data_export(pg_temp.admin_id(), 'courses', 'csv') r),
    'DX2: выгрузка courses — все строки, значения в текстовом виде PostgreSQL');

SELECT pg_temp.assert_true(
    (SELECT (r ->> 'skills_json')::JSONB = c.skills_json
     FROM fn_data_export(pg_temp.admin_id(), 'courses', 'sql') r
     JOIN courses c ON c.id = (r ->> 'id')::INT
     WHERE c.skills_json IS NOT NULL LIMIT 1),
    'DX2: JSON-столбец выгружается текстом и читается обратно без потерь');

SELECT pg_temp.assert_true(
    (SELECT user_id = pg_temp.admin_id() AND entity_type = 'courses' AND new_data ->> 'format' = 'sql'
            AND (new_data ->> 'rows')::INT = (SELECT COUNT(*) FROM courses)
     FROM audit_log WHERE action = 'DATA_EXPORT' ORDER BY id DESC LIMIT 1),
    'DX3: выгрузка записана в журнал аудита (DATA_EXPORT)');

DO $$
BEGIN
    PERFORM fn_data_export(pg_temp.admin_id(), 'users');
    RAISE EXCEPTION 'FAIL DX4: выгружена таблица users вне белого списка';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'OK   DX4: таблица вне белого списка (users) не выгружается';
END $$;

DO $$
BEGIN
    PERFORM fn_data_export(pg_temp.student_id(), 'courses');
    RAISE EXCEPTION 'FAIL DX4: ученик выгрузил таблицу';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'OK   DX4: выгрузка доступна только администратору';
END $$;

-- =====================================================================
-- 2. Импорт
-- =====================================================================
DO $$
DECLARE
    v_ins INT; v_upd INT;
    v_max INT := (SELECT COALESCE(MAX(id), 0) FROM loyalty_promos);
BEGIN
    CALL sp_data_import(pg_temp.admin_id(), 'loyalty_promos',
        jsonb_build_array(
            jsonb_build_object('id', (v_max + 10)::TEXT, 'title', 'Тест DX: весна', 'multiplier', '1,5',
                               'starts_on', '2027-03-01', 'ends_on', '2027-03-31', 'active', 'true')),
        'insert', v_ins, v_upd);
    RAISE EXCEPTION 'FAIL DX5: принято число с десятичной запятой';
EXCEPTION WHEN invalid_text_representation THEN
    RAISE NOTICE 'OK   DX5: некорректное значение отклонено сервером (тип numeric)';
END $$;

DO $$
DECLARE
    v_ins INT; v_upd INT;
    v_max INT := (SELECT COALESCE(MAX(id), 0) FROM loyalty_promos);
BEGIN
    CALL sp_data_import(pg_temp.admin_id(), 'loyalty_promos',
        jsonb_build_array(
            jsonb_build_object('id', (v_max + 10)::TEXT, 'title', 'Тест DX: весна', 'multiplier', '1.5',
                               'starts_on', '2027-03-01', 'ends_on', '2027-03-31', 'active', 'true'),
            jsonb_build_object('id', '', 'title', 'Тест DX: лето', 'multiplier', '2',
                               'starts_on', '2027-06-01', 'ends_on', '2027-06-30', 'active', 'false')),
        'insert', v_ins, v_upd);
    IF v_ins <> 2 OR v_upd <> 0 THEN
        RAISE EXCEPTION 'FAIL DX5: ожидалось добавлено 2, обновлено 0 (получено %, %)', v_ins, v_upd;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM loyalty_promos WHERE id = v_max + 10 AND multiplier = 1.5
                   AND starts_on = DATE '2027-03-01' AND active)
       OR NOT EXISTS (SELECT 1 FROM loyalty_promos WHERE title = 'Тест DX: лето' AND id > v_max + 10) THEN
        RAISE EXCEPTION 'FAIL DX5: строки загружены неверно';
    END IF;
    RAISE NOTICE 'OK   DX5: добавление строк, явный ключ и пустой ключ (номер из последовательности)';
END $$;

SELECT pg_temp.assert_true(
    (SELECT user_id = pg_temp.admin_id() AND entity_type = 'loyalty_promos' AND new_data ->> 'mode' = 'insert'
            AND (new_data ->> 'inserted')::INT = 2
     FROM audit_log WHERE action = 'DATA_IMPORT' ORDER BY id DESC LIMIT 1),
    'DX6: импорт записан в журнал аудита (DATA_IMPORT)');

DO $$
DECLARE
    v_ins INT; v_upd INT;
    v_id  INT := (SELECT id FROM loyalty_promos WHERE title = 'Тест DX: весна');
BEGIN
    CALL sp_data_import(pg_temp.admin_id(), 'loyalty_promos',
        jsonb_build_array(
            jsonb_build_object('id', v_id::TEXT, 'title', 'Тест DX: весна (изменено)', 'multiplier', '3',
                               'starts_on', '2027-03-01', 'ends_on', '2027-04-30', 'active', 'true'),
            jsonb_build_object('id', '', 'title', 'Тест DX: осень', 'multiplier', '1',
                               'starts_on', '2027-09-01', 'ends_on', '2027-09-30', 'active', 'true')),
        'upsert', v_ins, v_upd);
    IF v_ins <> 1 OR v_upd <> 1
       OR NOT EXISTS (SELECT 1 FROM loyalty_promos WHERE id = v_id AND multiplier = 3
                      AND title = 'Тест DX: весна (изменено)') THEN
        RAISE EXCEPTION 'FAIL DX7: режим upsert (получено добавлено %, обновлено %)', v_ins, v_upd;
    END IF;
    RAISE NOTICE 'OK   DX7: режим «добавить и обновить»: 1 строка добавлена, 1 обновлена';
END $$;

DO $$
DECLARE
    v_before INT := (SELECT COUNT(*) FROM loyalty_promos);
    v_id     INT := (SELECT id FROM loyalty_promos WHERE title = 'Тест DX: осень');
    v_ins INT; v_upd INT;
BEGIN
    BEGIN
        CALL sp_data_import(pg_temp.admin_id(), 'loyalty_promos',
            jsonb_build_array(
                jsonb_build_object('id', '', 'title', 'Тест DX: зима', 'multiplier', '1',
                                   'starts_on', '2027-12-01', 'ends_on', '2027-12-31', 'active', 'true'),
                jsonb_build_object('id', v_id::TEXT, 'title', 'Дубликат ключа', 'multiplier', '1',
                                   'starts_on', '2027-01-01', 'ends_on', '2027-01-31', 'active', 'true')),
            'insert', v_ins, v_upd);
        RAISE EXCEPTION 'FAIL DX8: дубликат ключа принят';
    EXCEPTION WHEN unique_violation THEN
        NULL;
    END;
    IF (SELECT COUNT(*) FROM loyalty_promos) <> v_before
       OR EXISTS (SELECT 1 FROM loyalty_promos WHERE title = 'Тест DX: зима') THEN
        RAISE EXCEPTION 'FAIL DX8: после ошибки часть строк осталась в таблице';
    END IF;
    RAISE NOTICE 'OK   DX8: дубликат ключа в режиме insert — откат всего файла, таблица не изменилась';
END $$;

DO $$
DECLARE
    v_before INT := (SELECT COUNT(*) FROM loyalty_promos);
    v_ins INT; v_upd INT;
BEGIN
    BEGIN
        CALL sp_data_import(pg_temp.admin_id(), 'loyalty_promos',
            jsonb_build_array(
                jsonb_build_object('title', 'Тест DX: верная', 'multiplier', '2',
                                   'starts_on', '2028-01-01', 'ends_on', '2028-01-31', 'active', 'true'),
                jsonb_build_object('title', 'Тест DX: ошибка CHECK', 'multiplier', '50',
                                   'starts_on', '2028-02-01', 'ends_on', '2028-02-28', 'active', 'true')),
            'insert', v_ins, v_upd);
        RAISE EXCEPTION 'FAIL DX8: нарушение CHECK принято';
    EXCEPTION WHEN check_violation THEN
        NULL;
    END;
    IF (SELECT COUNT(*) FROM loyalty_promos) <> v_before THEN
        RAISE EXCEPTION 'FAIL DX8: верная строка сохранилась при ошибке в соседней';
    END IF;
    RAISE NOTICE 'OK   DX8: нарушение ограничения CHECK — весь файл отменён';
END $$;

DO $$
DECLARE
    v_ins INT; v_upd INT;
    v_plan INT := (SELECT MAX(id) FROM study_plans) + 100;
    v_methodist INT := (SELECT u.id FROM users u WHERE fn_has_role(u.id, 'methodist') ORDER BY u.id LIMIT 1);
    v_rows JSONB;
BEGIN
    v_rows := jsonb_build_array(jsonb_build_object(
        'id', v_plan::TEXT, 'title', 'Тест DX: план', 'discipline', 'Тест',
        'methodist_id', v_methodist::TEXT, 'criteria_json', '{"min_score": 60}', 'archived_at', ''));
    CALL sp_data_import(pg_temp.admin_id(), 'study_plans', v_rows, 'insert', v_ins, v_upd);
    IF NOT EXISTS (SELECT 1 FROM study_plans WHERE id = v_plan AND archived_at IS NULL
                   AND criteria_json = '{"min_score": 60}'::JSONB) THEN
        RAISE EXCEPTION 'FAIL DX9: JSON из текста или пустое значение загружены неверно';
    END IF;
    RAISE NOTICE 'OK   DX9: JSON-столбец из текста CSV и пустое значение -> NULL';
END $$;

-- =====================================================================
-- 3. Ограничения импорта
-- =====================================================================
DO $$
DECLARE v_ins INT; v_upd INT;
BEGIN
    CALL sp_data_import(pg_temp.admin_id(), 'payments',
        '[{"enrollment_id": "1", "paid_by_user_id": "1", "amount": "1", "status": "paid"}]', 'insert', v_ins, v_upd);
    RAISE EXCEPTION 'FAIL DX10: импорт в таблицу «только выгрузка» принят';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'OK   DX10: таблицу payments можно только выгружать';
END $$;

DO $$
DECLARE v_ins INT; v_upd INT;
BEGIN
    CALL sp_data_import(pg_temp.admin_id(), 'users',
        '[{"email": "x@x.ru", "full_name": "Взлом Тест"}]', 'insert', v_ins, v_upd);
    RAISE EXCEPTION 'FAIL DX10: импорт в users принят';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'OK   DX10: импорт в таблицу вне белого списка (users) запрещён';
END $$;

DO $$
DECLARE v_ins INT; v_upd INT;
BEGIN
    CALL sp_data_import(pg_temp.admin_id(), 'loyalty_rules',
        '[{"code": "dx", "title": "Тест", "points": "1", "active": "true", "is_admin": "true"}]', 'insert', v_ins, v_upd);
    RAISE EXCEPTION 'FAIL DX11: принят неизвестный столбец';
EXCEPTION WHEN undefined_column THEN
    RAISE NOTICE 'OK   DX11: неизвестный столбец отклонён';
END $$;

DO $$
DECLARE v_ins INT; v_upd INT;
BEGIN
    CALL sp_data_import(pg_temp.admin_id(), 'loyalty_rules',
        '[{"code": "dx1", "title": "Тест", "points": "1", "active": "true"}, {"code": "dx2", "title": "Тест"}]',
        'insert', v_ins, v_upd);
    RAISE EXCEPTION 'FAIL DX11: принят разный набор столбцов';
EXCEPTION WHEN invalid_parameter_value THEN
    RAISE NOTICE 'OK   DX11: разный набор столбцов в строках отклонён';
END $$;

DO $$
DECLARE v_ins INT; v_upd INT;
BEGIN
    CALL sp_data_import(pg_temp.admin_id(), 'loyalty_rules',
        '[{"title": "Без ключа", "points": "1", "active": "true"}]', 'upsert', v_ins, v_upd);
    RAISE EXCEPTION 'FAIL DX11: upsert без ключевого столбца принят';
EXCEPTION WHEN invalid_parameter_value THEN
    RAISE NOTICE 'OK   DX11: для режима upsert нужен ключевой столбец';
END $$;

DO $$
DECLARE v_ins INT; v_upd INT;
BEGIN
    CALL sp_data_import(pg_temp.student_id(), 'loyalty_rules',
        '[{"code": "dx", "title": "Тест", "points": "1", "active": "true"}]', 'insert', v_ins, v_upd);
    RAISE EXCEPTION 'FAIL DX12: ученик загрузил данные';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'OK   DX12: импорт доступен только администратору';
END $$;

-- круговая проверка: выгрузка и обратная загрузка не меняют данные
DO $$
DECLARE
    v_before TEXT := (SELECT md5(string_agg(t::TEXT, '|' ORDER BY code)) FROM loyalty_rules t);
    v_rows   JSONB := (SELECT jsonb_agg(r) FROM fn_data_export(pg_temp.admin_id(), 'loyalty_rules', 'csv') r);
    v_ins INT; v_upd INT;
BEGIN
    CALL sp_data_import(pg_temp.admin_id(), 'loyalty_rules', v_rows, 'upsert', v_ins, v_upd);
    IF v_ins <> 0 OR v_upd <> jsonb_array_length(v_rows)
       OR (SELECT md5(string_agg(t::TEXT, '|' ORDER BY code)) FROM loyalty_rules t) <> v_before THEN
        RAISE EXCEPTION 'FAIL DX13: выгрузка и обратная загрузка изменили данные';
    END IF;
    RAISE NOTICE 'OK   DX13: выгрузка -> загрузка (upsert) возвращает те же данные (% строк)', v_upd;
END $$;

-- права ролей СУБД: функции обмена выданы только группе администраторов
SELECT pg_temp.assert_true(
    has_function_privilege('school_admin', 'fn_data_export(integer, character varying, character varying)', 'EXECUTE')
    AND has_function_privilege('school_admin', 'sp_data_import(integer, character varying, jsonb, character varying, integer, integer)', 'EXECUTE')
    AND NOT has_function_privilege('school_student', 'fn_data_export(integer, character varying, character varying)', 'EXECUTE')
    AND NOT has_function_privilege('school_methodist', 'sp_data_import(integer, character varying, jsonb, character varying, integer, integer)', 'EXECUTE')
    AND NOT has_table_privilege('school_admin', 'loyalty_promos', 'INSERT'),
    'DX14: обмен данными выдан только school_admin, прямой записи в таблицы у администратора нет');

ROLLBACK;
