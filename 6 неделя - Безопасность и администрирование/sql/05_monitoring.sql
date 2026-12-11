-- =====================================================================
-- Платформа онлайн-школы — НЕДЕЛЯ 6. Файл 5 из 6
-- Мониторинг: медленные запросы и состояние БД
--
--  * pg_stat_statements — статистика выполнения всех запросов
--    (требуется shared_preload_libraries = 'pg_stat_statements'
--    в postgresql.conf и перезапуск сервера);
--  * log_min_duration_statement — запись в журнал сервера запросов
--    дольше 500 мс;
--  * функции для панели администратора: медленные запросы, показатели
--    здоровья БД, статистика таблиц, активные сеансы, ожидания блокировок.
--  Если расширение не загружено, функции возвращают пустой результат
--  с предупреждением, а не ошибку.
-- =====================================================================

DO $$
BEGIN
    BEGIN
        CREATE EXTENSION IF NOT EXISTS pg_stat_statements;
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'pg_stat_statements недоступно: %', SQLERRM;
    END;
    EXECUTE format('ALTER DATABASE %I SET log_min_duration_statement = %L', current_database(), '500ms');
END $$;

-- ---------------------------------------------------------------------
-- 1. Медленные запросы (по среднему времени выполнения)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_slow_queries(p_min_mean_ms NUMERIC DEFAULT 0, p_limit INTEGER DEFAULT 20)
RETURNS TABLE (query TEXT, calls BIGINT, total_ms NUMERIC, mean_ms NUMERIC, max_ms NUMERIC,
               rows_total BIGINT, cache_hit_pct NUMERIC)
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_stat_statements') THEN
        RAISE WARNING 'Расширение pg_stat_statements не установлено';
        RETURN;
    END IF;
    BEGIN
        RETURN QUERY EXECUTE
            'SELECT s.query, s.calls,
                    ROUND(s.total_exec_time::numeric, 2), ROUND(s.mean_exec_time::numeric, 2),
                    ROUND(s.max_exec_time::numeric, 2), s.rows,
                    ROUND(100.0 * s.shared_blks_hit / NULLIF(s.shared_blks_hit + s.shared_blks_read, 0), 1)
             FROM pg_stat_statements s
             WHERE s.dbid = (SELECT oid FROM pg_database WHERE datname = current_database())
               AND s.mean_exec_time >= $1
               AND s.query NOT ILIKE ''%pg_stat_statements%''
             ORDER BY s.mean_exec_time DESC
             LIMIT $2'
        USING p_min_mean_ms, p_limit;
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'pg_stat_statements не загружено (shared_preload_libraries): %', SQLERRM;
    END;
END;
$$;

-- ---------------------------------------------------------------------
-- 2. Показатели здоровья БД: значение и оценка ok / warn / crit
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_db_health()
RETURNS TABLE (metric TEXT, value TEXT, status TEXT, hint TEXT)
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_conn   INTEGER;
    v_max    INTEGER;
    v_hit    NUMERIC;
    v_dead   NUMERIC;
    v_txage  INTERVAL;
    v_wait   INTEGER;
    v_dl     BIGINT;
    v_temp   BIGINT;
BEGIN
    metric := 'Размер базы данных';
    value  := pg_size_pretty(pg_database_size(current_database()));
    status := 'ok'; hint := 'Контролировать рост и свободное место на диске';
    RETURN NEXT;

    SELECT COUNT(*) INTO v_conn FROM pg_stat_activity WHERE datname IS NOT NULL;
    v_max := current_setting('max_connections')::INTEGER;
    metric := 'Подключения';
    value  := v_conn || ' из ' || v_max;
    status := CASE WHEN v_conn > v_max * 0.9 THEN 'crit' WHEN v_conn > v_max * 0.7 THEN 'warn' ELSE 'ok' END;
    hint   := 'При > 70% — пул соединений (PgBouncer)';
    RETURN NEXT;

    SELECT ROUND(100.0 * blks_hit / NULLIF(blks_hit + blks_read, 0), 2), deadlocks, temp_files
    INTO v_hit, v_dl, v_temp
    FROM pg_stat_database WHERE datname = current_database();
    metric := 'Попадание в кеш (cache hit)';
    value  := COALESCE(v_hit::TEXT, '—') || ' %';
    status := CASE WHEN v_hit IS NULL OR v_hit >= 99 THEN 'ok' WHEN v_hit >= 95 THEN 'warn' ELSE 'crit' END;
    hint   := 'Норма ≥ 99%; ниже — увеличить shared_buffers';
    RETURN NEXT;

    metric := 'Взаимоблокировки (deadlocks)';
    value  := v_dl::TEXT;
    status := CASE WHEN v_dl = 0 THEN 'ok' ELSE 'warn' END;
    hint   := 'Единый порядок блокировок в транзакциях';
    RETURN NEXT;

    metric := 'Временные файлы';
    value  := v_temp::TEXT;
    status := CASE WHEN v_temp = 0 THEN 'ok' ELSE 'warn' END;
    hint   := 'Сортировки не помещаются в work_mem';
    RETURN NEXT;

    SELECT ROUND(100.0 * SUM(n_dead_tup) / NULLIF(SUM(n_live_tup + n_dead_tup), 0), 1)
    INTO v_dead FROM pg_stat_user_tables;
    metric := 'Доля «мёртвых» строк';
    value  := COALESCE(v_dead, 0) || ' %';
    status := CASE WHEN COALESCE(v_dead, 0) < 10 THEN 'ok' WHEN v_dead < 20 THEN 'warn' ELSE 'crit' END;
    hint   := 'Проверить работу autovacuum, при необходимости VACUUM ANALYZE';
    RETURN NEXT;

    SELECT MAX(now() - xact_start) INTO v_txage
    FROM pg_stat_activity WHERE datname = current_database() AND state <> 'idle' AND pid <> pg_backend_pid();
    metric := 'Самая долгая транзакция';
    value  := COALESCE(date_trunc('second', v_txage)::TEXT, 'нет');
    status := CASE WHEN v_txage IS NULL OR v_txage < INTERVAL '1 minute' THEN 'ok'
                   WHEN v_txage < INTERVAL '10 minutes' THEN 'warn' ELSE 'crit' END;
    hint   := 'Длинные транзакции мешают VACUUM и держат блокировки';
    RETURN NEXT;

    SELECT COUNT(*) INTO v_wait FROM pg_stat_activity
    WHERE datname = current_database() AND wait_event_type = 'Lock';
    metric := 'Сеансы в ожидании блокировок';
    value  := v_wait::TEXT;
    status := CASE WHEN v_wait = 0 THEN 'ok' WHEN v_wait < 5 THEN 'warn' ELSE 'crit' END;
    hint   := 'См. список блокировок';
    RETURN NEXT;
END;
$$;

-- ---------------------------------------------------------------------
-- 3. Статистика таблиц
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_table_stats()
RETURNS TABLE (table_name TEXT, live_rows BIGINT, dead_rows BIGINT, seq_scan BIGINT, idx_scan BIGINT,
               total_size TEXT, last_autovacuum TIMESTAMPTZ, last_autoanalyze TIMESTAMPTZ)
LANGUAGE sql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT s.schemaname || '.' || s.relname, s.n_live_tup, s.n_dead_tup, s.seq_scan, s.idx_scan,
           pg_size_pretty(pg_total_relation_size(s.relid)), s.last_autovacuum, s.last_autoanalyze
    FROM pg_stat_user_tables s
    ORDER BY pg_total_relation_size(s.relid) DESC;
$$;

-- ---------------------------------------------------------------------
-- 4. Активные сеансы и ожидания блокировок
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_active_sessions()
RETURNS TABLE (pid INTEGER, usename TEXT, client_addr INET, state TEXT, wait_event TEXT,
               duration INTERVAL, blocked_by INTEGER[], query TEXT)
LANGUAGE sql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT a.pid, a.usename::TEXT, a.client_addr, a.state,
           CASE WHEN a.wait_event_type IS NOT NULL THEN a.wait_event_type || ': ' || a.wait_event END,
           date_trunc('second', now() - COALESCE(a.xact_start, a.backend_start)),
           pg_blocking_pids(a.pid), LEFT(a.query, 300)
    FROM pg_stat_activity a
    WHERE a.datname = current_database() AND a.pid <> pg_backend_pid()
    ORDER BY a.xact_start NULLS LAST;
$$;

-- ---------------------------------------------------------------------
-- 5. Сброс статистики запросов (начало нового периода наблюдения)
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_reset_query_stats(p_actor_id INTEGER)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NOT fn_has_role(p_actor_id, 'admin') THEN
        RAISE EXCEPTION 'Сброс статистики доступен только администратору';
    END IF;
    BEGIN
        EXECUTE 'SELECT pg_stat_statements_reset()';
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'pg_stat_statements недоступно: %', SQLERRM;
    END;
    INSERT INTO audit_log (user_id, action, entity_type, entity_id)
    VALUES (p_actor_id, 'RESET_QUERY_STATS', 'monitoring', NULL);
END;
$$;

GRANT EXECUTE ON FUNCTION fn_slow_queries(NUMERIC, INTEGER), fn_db_health(), fn_table_stats(),
                          fn_active_sessions()
      TO school_admin;
GRANT EXECUTE ON PROCEDURE sp_reset_query_stats(INTEGER) TO school_admin;
