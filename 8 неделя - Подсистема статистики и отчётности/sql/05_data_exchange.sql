-- =====================================================================
-- Платформа онлайн-школы — НЕДЕЛЯ 8. Файл 5
-- Экспорт и импорт данных в форматах CSV и SQL
--
-- Панель администратора выгружает таблицы справочников и учебного
-- каталога в CSV и SQL (инструкции INSERT) и загружает такие файлы
-- обратно. Панель работает под ролью os_admin без прав на изменение
-- таблиц, поэтому обмен идёт только через функции этого файла
-- (SECURITY DEFINER), которые:
--  * пропускают только администратора (fn_admin_assert);
--  * работают только с таблицами из белого списка data_exchange_tables,
--    часть таблиц разрешено только выгружать;
--  * принимают только известные столбцы таблицы, имена подставляются
--    через format('%I'), значения — параметром, без склейки SQL;
--  * загружают все строки одной инструкцией: при любой ошибке
--    (тип, CHECK, внешний ключ, дубликат ключа) откатывается весь файл;
--  * пишут в журнал аудита DATA_EXPORT и DATA_IMPORT, построчные
--    изменения дополнительно фиксируют триггеры аудита таблиц.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Белый список таблиц обмена
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS data_exchange_tables (
    table_name    VARCHAR(63)  PRIMARY KEY,
    title         VARCHAR(120) NOT NULL,
    can_import    BOOLEAN      NOT NULL DEFAULT FALSE,
    excluded_cols TEXT[]       NOT NULL DEFAULT '{}',
    position      SMALLINT     NOT NULL DEFAULT 0,
    CONSTRAINT chk_dx_table_name CHECK (table_name ~ '^[a-z_][a-z0-9_]{0,62}$'),
    CONSTRAINT chk_dx_title CHECK (btrim(title) <> '')
);
COMMENT ON TABLE data_exchange_tables IS
    'Таблицы, доступные для экспорта и импорта CSV/SQL в панели администратора';

INSERT INTO data_exchange_tables (table_name, title, can_import, position) VALUES
    ('directions',           'Направления обучения',            TRUE,  1),
    ('study_plans',          'Учебные планы',                   TRUE,  2),
    ('courses',              'Курсы',                           TRUE,  3),
    ('course_modules',       'Модули курсов',                   TRUE,  4),
    ('lessons',              'Уроки',                           TRUE,  5),
    ('library_items',        'Библиотека: статьи и разборы',    TRUE,  6),
    ('loyalty_rules',        'Правила начисления баллов',       TRUE,  7),
    ('loyalty_promos',       'Акции лояльности',                TRUE,  8),
    ('enrollments',          'Зачисления (только выгрузка)',    FALSE, 9),
    ('payments',             'Оплаты (только выгрузка)',        FALSE, 10),
    ('homework_submissions', 'Домашние задания (только выгрузка)', FALSE, 11),
    ('certificates',         'Сертификаты (только выгрузка)',   FALSE, 12)
ON CONFLICT (table_name) DO UPDATE
    SET title = EXCLUDED.title, can_import = EXCLUDED.can_import, position = EXCLUDED.position;

-- ---------------------------------------------------------------------
-- 2. Служебные функции: таблица из списка и её столбцы
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_dx_table(p_table TEXT)
RETURNS data_exchange_tables
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_row data_exchange_tables;
BEGIN
    SELECT * INTO v_row FROM data_exchange_tables WHERE table_name = p_table;
    IF NOT FOUND OR to_regclass('public.' || quote_ident(p_table)) IS NULL THEN
        RAISE EXCEPTION 'Таблица «%» недоступна для обмена данными', p_table
            USING ERRCODE = 'insufficient_privilege';
    END IF;
    RETURN v_row;
END;
$$;

CREATE OR REPLACE FUNCTION fn_dx_columns(p_table TEXT)
RETURNS TABLE (column_name TEXT, type_name TEXT, is_key BOOLEAN, is_json BOOLEAN, col_no SMALLINT)
LANGUAGE sql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT a.attname::TEXT,
           format_type(a.atttypid, a.atttypmod),
           COALESCE(a.attnum = ANY (i.indkey::SMALLINT[]), FALSE),
           a.atttypid IN ('json'::regtype, 'jsonb'::regtype),
           a.attnum
    FROM data_exchange_tables t
    JOIN pg_attribute a ON a.attrelid = ('public.' || quote_ident(t.table_name))::regclass
    LEFT JOIN pg_index i ON i.indrelid = a.attrelid AND i.indisprimary
    WHERE t.table_name = p_table
      AND a.attnum > 0 AND NOT a.attisdropped AND a.attgenerated = ''
      AND a.attname <> ALL (t.excluded_cols)
    ORDER BY a.attnum;
$$;

-- ---------------------------------------------------------------------
-- 3. Перечень таблиц обмена для страницы панели
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_data_tables(p_actor_id INTEGER)
RETURNS TABLE (table_name TEXT, title TEXT, can_import BOOLEAN, row_count BIGINT,
               columns TEXT[], key_columns TEXT[])
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    t data_exchange_tables;
BEGIN
    PERFORM fn_admin_assert(p_actor_id);
    FOR t IN SELECT * FROM data_exchange_tables ORDER BY position, table_name LOOP
        CONTINUE WHEN to_regclass('public.' || quote_ident(t.table_name)) IS NULL;
        table_name := t.table_name;
        title      := t.title;
        can_import := t.can_import;
        EXECUTE format('SELECT COUNT(*) FROM public.%I', t.table_name) INTO row_count;
        SELECT array_agg(c.column_name ORDER BY c.col_no),
               array_agg(c.column_name ORDER BY c.col_no) FILTER (WHERE c.is_key)
          INTO columns, key_columns
          FROM fn_dx_columns(t.table_name) c;
        RETURN NEXT;
    END LOOP;
END;
$$;

-- ---------------------------------------------------------------------
-- 4. Экспорт: строки таблицы в виде JSON-объектов с текстовыми значениями
--    (текстовое представление PostgreSQL — его же принимает импорт,
--    поэтому даты, массивы и JSON переносятся без потерь)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_data_export(p_actor_id INTEGER, p_table VARCHAR, p_format VARCHAR DEFAULT 'csv')
RETURNS SETOF JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_fields TEXT;
    v_order  TEXT;
    v_rows   BIGINT;
BEGIN
    PERFORM fn_admin_assert(p_actor_id);
    PERFORM fn_dx_table(p_table);
    IF p_format NOT IN ('csv', 'sql') THEN
        RAISE EXCEPTION 'Формат выгрузки: csv или sql' USING ERRCODE = 'invalid_parameter_value';
    END IF;

    SELECT string_agg(format('%L, t.%I::text', c.column_name, c.column_name), ', ' ORDER BY c.col_no),
           COALESCE(string_agg(format('t.%I', c.column_name), ', ' ORDER BY c.col_no) FILTER (WHERE c.is_key), '1')
      INTO v_fields, v_order
      FROM fn_dx_columns(p_table) c;

    RETURN QUERY EXECUTE format('SELECT jsonb_build_object(%s) FROM public.%I t ORDER BY %s',
                                v_fields, p_table, v_order);
    GET DIAGNOSTICS v_rows = ROW_COUNT;

    INSERT INTO audit_log (user_id, action, entity_type, entity_id, new_data)
    VALUES (p_actor_id, 'DATA_EXPORT', p_table, NULL,
            jsonb_build_object('format', p_format, 'rows', v_rows));
END;
$$;

-- ---------------------------------------------------------------------
-- 5. Импорт: массив JSON-объектов (строки CSV или INSERT из SQL-файла)
--    p_mode = 'insert' — только новые строки, совпадение ключа = ошибка;
--    p_mode = 'upsert' — новые строки добавляются, существующие обновляются.
--    Пустая строка считается NULL (в CSV нет отдельного обозначения NULL).
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_data_import(
    p_actor_id INTEGER,
    p_table    VARCHAR,
    p_rows     JSONB,
    p_mode     VARCHAR DEFAULT 'insert',
    INOUT p_inserted INTEGER DEFAULT NULL,
    INOUT p_updated  INTEGER DEFAULT NULL
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_table   data_exchange_tables;
    v_keys    TEXT[];
    v_allowed TEXT[];
    v_pk      TEXT[];
    v_json    TEXT[];
    v_bad     TEXT[];
    v_rows    JSONB;
    v_cols    TEXT;
    v_exprs   TEXT;
    v_set     TEXT;
    v_tail    TEXT := '';
    v_count   INTEGER;
    v_col     TEXT;
    v_seq     TEXT;
BEGIN
    PERFORM fn_admin_assert(p_actor_id);
    v_table := fn_dx_table(p_table);
    IF NOT v_table.can_import THEN
        RAISE EXCEPTION 'Таблицу «%» можно только выгружать, импорт в неё запрещён', p_table
            USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF p_mode IS NULL OR p_mode NOT IN ('insert', 'upsert') THEN
        RAISE EXCEPTION 'Режим импорта: insert или upsert' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    IF p_rows IS NULL OR jsonb_typeof(p_rows) <> 'array' OR jsonb_array_length(p_rows) = 0 THEN
        RAISE EXCEPTION 'В файле нет строк данных' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    v_count := jsonb_array_length(p_rows);
    IF v_count > 10000 THEN
        RAISE EXCEPTION 'За один раз можно загрузить не более 10 000 строк (в файле %)', v_count
            USING ERRCODE = 'program_limit_exceeded';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_rows) r WHERE jsonb_typeof(r) <> 'object') THEN
        RAISE EXCEPTION 'Каждая строка должна быть набором «столбец — значение»'
            USING ERRCODE = 'invalid_parameter_value';
    END IF;

    -- столбцы файла и допустимые столбцы таблицы
    SELECT array_agg(DISTINCT k ORDER BY k) INTO v_keys
      FROM jsonb_array_elements(p_rows) r, jsonb_object_keys(r) k;
    SELECT array_agg(column_name ORDER BY col_no),
           array_agg(column_name ORDER BY col_no) FILTER (WHERE is_key),
           array_agg(column_name) FILTER (WHERE is_json)
      INTO v_allowed, v_pk, v_json
      FROM fn_dx_columns(p_table);
    SELECT array_agg(k ORDER BY k) INTO v_bad FROM unnest(v_keys) k WHERE k <> ALL (v_allowed);
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'В таблице «%» нет столбцов: %', p_table, array_to_string(v_bad, ', ')
            USING ERRCODE = 'undefined_column';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_rows) r
               WHERE (SELECT COUNT(*) FROM jsonb_object_keys(r)) <> cardinality(v_keys)) THEN
        RAISE EXCEPTION 'Во всех строках должен быть одинаковый набор столбцов'
            USING ERRCODE = 'invalid_parameter_value';
    END IF;
    IF p_mode = 'upsert' AND NOT (v_pk <@ v_keys) THEN
        RAISE EXCEPTION 'Для обновления существующих строк в файле нужен ключ: %', array_to_string(v_pk, ', ')
            USING ERRCODE = 'invalid_parameter_value';
    END IF;

    -- нормализация: '' -> NULL, JSON в виде текста -> JSON
    SELECT jsonb_agg(
             (SELECT jsonb_object_agg(e.key,
                       CASE WHEN e.value = '""'::jsonb THEN 'null'::jsonb
                            WHEN e.key = ANY (COALESCE(v_json, '{}')) AND jsonb_typeof(e.value) = 'string'
                                 THEN (e.value #>> '{}')::jsonb
                            ELSE e.value END)
                FROM jsonb_each(x.r) e)
             ORDER BY x.n)
      INTO v_rows
      FROM jsonb_array_elements(p_rows) WITH ORDINALITY AS x(r, n);

    SELECT string_agg(format('%I', k), ', ' ORDER BY array_position(v_allowed, k)) INTO v_cols
      FROM unnest(v_keys) k;
    -- пустой ключ у новой строки: номер выдаёт последовательность таблицы
    SELECT string_agg(CASE WHEN s.seq IS NULL THEN format('%I', k)
                           ELSE format('COALESCE(%I, nextval(%L))', k, s.seq) END,
                      ', ' ORDER BY array_position(v_allowed, k))
      INTO v_exprs
      FROM unnest(v_keys) k
      LEFT JOIN LATERAL (SELECT pg_get_serial_sequence('public.' || quote_ident(p_table), k) AS seq
                         WHERE k = ANY (COALESCE(v_pk, '{}'))) s ON TRUE;
    IF p_mode = 'upsert' THEN
        SELECT string_agg(format('%I = EXCLUDED.%I', k, k), ', ' ORDER BY array_position(v_allowed, k))
          INTO v_set FROM unnest(v_keys) k WHERE k <> ALL (v_pk);
        v_tail := format(' ON CONFLICT (%s) DO %s',
                         (SELECT string_agg(format('%I', k), ', ') FROM unnest(v_pk) k),
                         CASE WHEN v_set IS NULL THEN 'NOTHING' ELSE 'UPDATE SET ' || v_set END);
    END IF;

    -- последовательность ключа сдвигается за максимальный ключ таблицы и файла,
    -- чтобы новые номера строк с пустым ключом не совпали с явными ключами
    FOREACH v_col IN ARRAY COALESCE(v_pk, '{}') LOOP
        v_seq := pg_get_serial_sequence('public.' || quote_ident(p_table), v_col);
        IF v_seq IS NOT NULL AND v_col = ANY (v_keys) THEN
            EXECUTE format('SELECT setval(%L, GREATEST((SELECT COALESCE(MAX(%I), 0) FROM public.%I), '
                           '(SELECT COALESCE(MAX((r ->> %L)::BIGINT), 0) FROM jsonb_array_elements($1) r '
                           ' WHERE r ->> %L ~ ''^[0-9]{1,18}$''), 1))',
                           v_seq, v_col, p_table, v_col, v_col)
              USING v_rows;
        END IF;
    END LOOP;

    -- одна инструкция INSERT: ошибка в любой строке откатывает весь файл
    EXECUTE format('WITH ins AS (INSERT INTO public.%I (%s) SELECT %s FROM jsonb_populate_recordset(NULL::public.%I, $1)%s '
                   'RETURNING (xmax = 0) AS created) '
                   'SELECT COUNT(*) FILTER (WHERE created)::INT, COUNT(*) FILTER (WHERE NOT created)::INT FROM ins',
                   p_table, v_cols, v_exprs, p_table, v_tail)
       INTO p_inserted, p_updated
      USING v_rows;

    -- после загрузки строк с явными ключами сдвигаем последовательности
    FOREACH v_col IN ARRAY COALESCE(v_pk, '{}') LOOP
        v_seq := pg_get_serial_sequence('public.' || quote_ident(p_table), v_col);
        IF v_seq IS NOT NULL AND v_col = ANY (v_keys) THEN
            EXECUTE format('SELECT setval(%L, GREATEST((SELECT COALESCE(MAX(%I), 0) FROM public.%I), 1))',
                           v_seq, v_col, p_table);
        END IF;
    END LOOP;

    INSERT INTO audit_log (user_id, action, entity_type, entity_id, new_data)
    VALUES (p_actor_id, 'DATA_IMPORT', p_table, NULL,
            jsonb_build_object('mode', p_mode, 'rows', v_count, 'inserted', p_inserted,
                               'updated', p_updated, 'skipped', v_count - p_inserted - p_updated,
                               'columns', to_jsonb(v_keys)));
END;
$$;

-- ---------------------------------------------------------------------
-- 6. Права: только администратор (группа school_admin)
-- ---------------------------------------------------------------------
REVOKE ALL ON data_exchange_tables FROM PUBLIC;
GRANT SELECT ON data_exchange_tables TO school_admin;
REVOKE EXECUTE ON FUNCTION fn_dx_table(TEXT), fn_dx_columns(TEXT), fn_data_tables(INTEGER),
                           fn_data_export(INTEGER, VARCHAR, VARCHAR) FROM PUBLIC;
REVOKE EXECUTE ON PROCEDURE sp_data_import(INTEGER, VARCHAR, JSONB, VARCHAR, INTEGER, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION fn_data_tables(INTEGER), fn_data_export(INTEGER, VARCHAR, VARCHAR) TO school_admin;
GRANT EXECUTE ON PROCEDURE sp_data_import(INTEGER, VARCHAR, JSONB, VARCHAR, INTEGER, INTEGER) TO school_admin;

COMMENT ON FUNCTION fn_data_tables(INTEGER) IS 'Обмен данными: таблицы, число строк, столбцы и ключ';
COMMENT ON FUNCTION fn_data_export(INTEGER, VARCHAR, VARCHAR) IS 'Обмен данными: выгрузка таблицы (CSV или SQL) с записью в аудит';
COMMENT ON PROCEDURE sp_data_import(INTEGER, VARCHAR, JSONB, VARCHAR, INTEGER, INTEGER) IS
    'Обмен данными: загрузка строк CSV/SQL одной транзакцией (insert или upsert) с записью в аудит';
