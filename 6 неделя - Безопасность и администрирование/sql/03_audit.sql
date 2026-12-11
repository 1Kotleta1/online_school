-- =====================================================================
-- Платформа онлайн-школы — НЕДЕЛЯ 6. Файл 3 из 6
-- Журнал аудита: кто, когда, откуда и что изменил
--
--  * audit_log дополнен снимками «до/после» (JSONB), учётной записью СУБД,
--    IP-адресом клиента и номером транзакции;
--  * универсальный триггер trg_fn_audit_row фиксирует INSERT/UPDATE/DELETE
--    ключевых таблиц; для UPDATE сохраняются только изменённые поля;
--  * секретные поля (хеш пароля, шифртекст телефона) в журнал не попадают;
--  * журнал только дополняется: изменение и удаление записей запрещены
--    триггером; исключение — процедура архивации (флаг app.audit_maintenance).
-- =====================================================================

ALTER TABLE audit_log
    ADD COLUMN IF NOT EXISTS old_data    JSONB,
    ADD COLUMN IF NOT EXISTS new_data    JSONB,
    ADD COLUMN IF NOT EXISTS db_user     TEXT   NOT NULL DEFAULT session_user,
    ADD COLUMN IF NOT EXISTS client_addr INET            DEFAULT inet_client_addr(),
    ADD COLUMN IF NOT EXISTS txid        BIGINT          DEFAULT txid_current();

CREATE INDEX IF NOT EXISTS idx_audit_changed_at ON audit_log (changed_at);
CREATE INDEX IF NOT EXISTS idx_audit_action     ON audit_log (action);

COMMENT ON COLUMN audit_log.old_data    IS 'Значения изменённых полей до операции';
COMMENT ON COLUMN audit_log.new_data    IS 'Значения изменённых полей после операции';
COMMENT ON COLUMN audit_log.db_user     IS 'Учётная запись СУБД, открывшая сеанс';
COMMENT ON COLUMN audit_log.client_addr IS 'IP-адрес клиента';
COMMENT ON COLUMN audit_log.txid        IS 'Номер транзакции (связывает записи одной операции)';

-- ---------------------------------------------------------------------
-- 1. Универсальный построчный триггер аудита
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION trg_fn_audit_row()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    -- поля, которые не журналируются: секреты и служебные счётчики входа
    c_excluded CONSTANT TEXT[] := ARRAY['password_hash', 'phone_enc', 'full_name_enc',
                                         'failed_logins', 'last_login_at'];
    v_old JSONB;
    v_new JSONB;
    v_key TEXT;
    v_id  INTEGER;
BEGIN
    IF TG_OP IN ('UPDATE', 'DELETE') THEN
        v_old := to_jsonb(OLD) - c_excluded;
    END IF;
    IF TG_OP IN ('UPDATE', 'INSERT') THEN
        v_new := to_jsonb(NEW) - c_excluded;
    END IF;

    IF TG_OP = 'UPDATE' THEN
        -- оставляем только изменившиеся поля
        FOR v_key IN SELECT jsonb_object_keys(v_new) LOOP
            IF v_new -> v_key IS NOT DISTINCT FROM v_old -> v_key AND v_key <> 'id' THEN
                v_new := v_new - v_key;
                v_old := v_old - v_key;
            END IF;
        END LOOP;
        IF v_new = jsonb_build_object('id', v_new -> 'id') OR v_new = '{}'::jsonb THEN
            RETURN NULL;                          -- изменились только исключённые поля
        END IF;
        -- отметка о смене пароля без значения хеша
        IF to_jsonb(OLD) ->> 'password_hash' IS DISTINCT FROM to_jsonb(NEW) ->> 'password_hash' THEN
            v_new := v_new || '{"password_hash": "***changed***"}'::jsonb;
        END IF;
    END IF;

    v_id := COALESCE(v_new ->> 'id', v_old ->> 'id')::INTEGER;

    INSERT INTO audit_log (user_id, action, entity_type, entity_id, old_data, new_data)
    VALUES (fn_app_user_id(), 'ROW_' || TG_OP, TG_TABLE_NAME, v_id, v_old, v_new);
    RETURN NULL;
END;
$$;

DO $$
DECLARE
    t TEXT;
BEGIN
    FOREACH t IN ARRAY ARRAY['users', 'user_roles', 'parent_student_links', 'study_plans', 'courses',
                             'lessons', 'enrollments', 'homework_submissions', 'certificates',
                             'payments', 'refunds']
    LOOP
        EXECUTE format('DROP TRIGGER IF EXISTS trg_audit_row ON %I', t);
        EXECUTE format('CREATE TRIGGER trg_audit_row AFTER INSERT OR UPDATE OR DELETE ON %I '
                       'FOR EACH ROW EXECUTE FUNCTION trg_fn_audit_row()', t);
    END LOOP;
END $$;

-- ---------------------------------------------------------------------
-- 2. Неизменяемость журнала (append-only)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION trg_fn_audit_log_protect()
RETURNS TRIGGER
LANGUAGE plpgsql AS $$
BEGIN
    IF current_setting('app.audit_maintenance', true) = 'on' AND TG_OP = 'DELETE' THEN
        RETURN OLD;                               -- перенос в архив
    END IF;
    RAISE EXCEPTION 'Журнал аудита защищён от изменения: операция % запрещена', TG_OP
        USING ERRCODE = 'insufficient_privilege';
END;
$$;

DROP TRIGGER IF EXISTS trg_audit_log_protect ON audit_log;
CREATE TRIGGER trg_audit_log_protect
    BEFORE UPDATE OR DELETE ON audit_log
    FOR EACH ROW EXECUTE FUNCTION trg_fn_audit_log_protect();

DROP TRIGGER IF EXISTS trg_audit_log_no_truncate ON audit_log;
CREATE TRIGGER trg_audit_log_no_truncate
    BEFORE TRUNCATE ON audit_log
    FOR EACH STATEMENT EXECUTE FUNCTION trg_fn_audit_log_protect();

-- ---------------------------------------------------------------------
-- 3. Представление журнала для администратора
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_audit_log AS
SELECT a.id, a.changed_at, a.user_id, u.full_name AS user_name, u.email AS user_email,
       a.action, a.entity_type, a.entity_id, a.old_data, a.new_data,
       a.db_user, a.client_addr, a.txid
FROM audit_log a
LEFT JOIN users u ON u.id = a.user_id;

GRANT SELECT ON v_audit_log TO school_admin;

-- Сводка событий безопасности за период (для панели администратора)
CREATE OR REPLACE FUNCTION fn_security_events(p_hours INTEGER DEFAULT 24)
RETURNS TABLE (action VARCHAR, events BIGINT, last_at TIMESTAMPTZ)
LANGUAGE sql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT a.action, COUNT(*), MAX(a.changed_at)
    FROM audit_log a
    WHERE a.changed_at >= now() - make_interval(hours => p_hours)
      AND (a.action LIKE 'LOGIN%' OR a.action IN ('DECRYPT_PHONE', 'ROTATE_ENCRYPTION_KEY',
           'BLOCK_USER', 'UNBLOCK_USER', 'RESET_PASSWORD', 'ASSIGN_ROLE', 'REVOKE_ROLE',
           'CHANGE_PASSWORD', 'ARCHIVE_TEACHER', 'RUN_ARCHIVE_POLICY', 'BACKUP_CREATED'))
    GROUP BY a.action
    ORDER BY 2 DESC;
$$;
GRANT EXECUTE ON FUNCTION fn_security_events(INTEGER) TO school_admin;
