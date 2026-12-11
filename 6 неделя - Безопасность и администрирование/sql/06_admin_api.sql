-- =====================================================================
-- Платформа онлайн-школы — НЕДЕЛЯ 6. Файл 6 из 6
-- Программный интерфейс панели администратора
--
-- Панель подключается к БД под ролью os_admin (группа school_admin) и
-- работает только через функции этого файла и представления, выданные
-- администратору. Каждая функция дополнительно проверяет, что
-- пользователь приложения (p_actor_id) имеет роль admin, и пишет аудит.
--
-- Защитные правила:
--  * нельзя заблокировать самого себя и снять с себя роль admin;
--  * нельзя заблокировать или лишить роли последнего администратора;
--  * пароль задаётся только с проверкой политики сложности;
--  * журнал резервных копий (backup_history) ведётся в БД.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. Проверка прав администратора (общая для всех функций)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_admin_assert(p_actor_id INTEGER)
RETURNS VOID
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF p_actor_id IS NULL OR NOT fn_has_role(p_actor_id, 'admin') THEN
        RAISE EXCEPTION 'Операция доступна только администратору'
            USING ERRCODE = 'insufficient_privilege';
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION fn_active_admins_count()
RETURNS INTEGER
LANGUAGE sql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT COUNT(*)::INTEGER
    FROM user_roles ur JOIN roles r ON r.id = ur.role_id JOIN users u ON u.id = ur.user_id
    WHERE r.code = 'admin' AND u.is_active;
$$;

-- ---------------------------------------------------------------------
-- 1. Журнал резервного копирования
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS backup_history (
    id          SERIAL PRIMARY KEY,
    kind        VARCHAR(20)  NOT NULL DEFAULT 'backup',
    file_name   VARCHAR(255) NOT NULL,
    file_size   BIGINT,
    format      VARCHAR(20)  NOT NULL DEFAULT 'custom',
    checksum    VARCHAR(64),
    status      VARCHAR(20)  NOT NULL,
    started_at  TIMESTAMPTZ  NOT NULL DEFAULT now(),
    finished_at TIMESTAMPTZ,
    created_by  INTEGER REFERENCES users(id) ON DELETE SET NULL,
    comment     TEXT,
    CONSTRAINT chk_backup_kind   CHECK (kind IN ('backup', 'restore_check')),
    CONSTRAINT chk_backup_status CHECK (status IN ('success', 'failed')),
    CONSTRAINT chk_backup_format CHECK (format IN ('custom', 'plain', 'directory', 'tar'))
);
COMMENT ON TABLE backup_history IS 'Журнал резервного копирования и проверок восстановления';

CREATE OR REPLACE PROCEDURE sp_register_backup(
    p_actor_id  INTEGER,
    p_kind      VARCHAR,
    p_file_name VARCHAR,
    p_file_size BIGINT,
    p_checksum  VARCHAR,
    p_status    VARCHAR,
    p_started   TIMESTAMPTZ,
    p_comment   TEXT DEFAULT NULL
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_id INTEGER;
BEGIN
    IF p_actor_id IS NOT NULL THEN
        PERFORM fn_admin_assert(p_actor_id);
    END IF;
    INSERT INTO backup_history (kind, file_name, file_size, checksum, status, started_at,
                                finished_at, created_by, comment)
    VALUES (p_kind, p_file_name, p_file_size, p_checksum, p_status, p_started, now(), p_actor_id, p_comment)
    RETURNING id INTO v_id;
    INSERT INTO audit_log (user_id, action, entity_type, entity_id, new_data)
    VALUES (p_actor_id, CASE p_kind WHEN 'backup' THEN 'BACKUP_CREATED' ELSE 'RESTORE_CHECK' END,
            'backup_history', v_id,
            jsonb_build_object('file', p_file_name, 'status', p_status, 'size', p_file_size));
END;
$$;

-- ---------------------------------------------------------------------
-- 2. Сводка для главной страницы панели
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_admin_dashboard(p_actor_id INTEGER)
RETURNS JSONB
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, archive, pg_temp
AS $$
BEGIN
    PERFORM fn_admin_assert(p_actor_id);
    RETURN jsonb_build_object(
        'users_total',    (SELECT COUNT(*) FROM users),
        'users_active',   (SELECT COUNT(*) FROM users WHERE is_active),
        'users_blocked',  (SELECT COUNT(*) FROM users WHERE NOT is_active),
        'users_locked',   (SELECT COUNT(*) FROM users WHERE locked_until > now()),
        'users_by_role',  (SELECT jsonb_object_agg(r.name, (SELECT COUNT(*) FROM user_roles ur
                                                            WHERE ur.role_id = r.id))
                           FROM roles r),
        'courses',        (SELECT jsonb_object_agg(status, cnt)
                           FROM (SELECT status, COUNT(*) cnt FROM courses GROUP BY status) s),
        'enrollments_active', (SELECT COUNT(*) FROM enrollments WHERE status = 'active'),
        'revenue_paid',   (SELECT COALESCE(SUM(amount), 0) FROM payments WHERE status = 'paid'),
        'refunds_total',  (SELECT COALESCE(SUM(amount), 0) FROM refunds),
        'certificates',   (SELECT COUNT(*) FROM certificates WHERE status = 'issued'),
        'audit_24h',      (SELECT COUNT(*) FROM audit_log WHERE changed_at > now() - INTERVAL '24 hours'),
        'failed_logins_24h', (SELECT COUNT(*) FROM audit_log
                              WHERE action LIKE 'LOGIN_FAILED%' AND changed_at > now() - INTERVAL '24 hours'),
        'db_size',        pg_size_pretty(pg_database_size(current_database())),
        'last_backup',    (SELECT to_jsonb(b) FROM (SELECT file_name, finished_at, status, file_size
                                                   FROM backup_history WHERE kind = 'backup'
                                                   ORDER BY id DESC LIMIT 1) b),
        'archived_teachers', (SELECT COUNT(*) FROM archive.teachers WHERE restored_at IS NULL),
        'active_key_age_days', (SELECT EXTRACT(DAY FROM now() - created_at)::INTEGER
                                FROM security.encryption_keys WHERE is_active)
    );
END;
$$;

-- ---------------------------------------------------------------------
-- 3. Пользователи: поиск, создание, блокировка, роли, пароль
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_admin_users(
    p_actor_id INTEGER,
    p_search   TEXT DEFAULT NULL,
    p_role     TEXT DEFAULT NULL,
    p_status   TEXT DEFAULT NULL      -- active | blocked | locked
)
RETURNS TABLE (id INTEGER, email VARCHAR, full_name VARCHAR, phone_masked VARCHAR, roles TEXT[],
               is_active BOOLEAN, locked_until TIMESTAMPTZ, failed_logins INTEGER,
               last_login_at TIMESTAMPTZ, created_at TIMESTAMPTZ)
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM fn_admin_assert(p_actor_id);
    RETURN QUERY
    SELECT u.id, u.email, u.full_name, u.phone,
           ARRAY(SELECT r.code::TEXT FROM user_roles ur JOIN roles r ON r.id = ur.role_id
                 WHERE ur.user_id = u.id ORDER BY r.code),
           u.is_active, u.locked_until, u.failed_logins, u.last_login_at, u.created_at
    FROM users u
    WHERE (p_search IS NULL OR p_search = ''
           OR u.email ILIKE '%' || p_search || '%' OR u.full_name ILIKE '%' || p_search || '%'
           -- поиск и по зашифрованному полному ФИО (расшифровка внутри СУБД, наружу не выдаётся)
           OR security.fn_full_name_matches(u.id, p_search))
      AND (p_role IS NULL OR p_role = '' OR EXISTS (
               SELECT 1 FROM user_roles ur JOIN roles r ON r.id = ur.role_id
               WHERE ur.user_id = u.id AND r.code = p_role))
      AND (p_status IS NULL OR p_status = ''
           OR (p_status = 'active'  AND u.is_active)
           OR (p_status = 'blocked' AND NOT u.is_active)
           OR (p_status = 'locked'  AND u.locked_until > now()))
    ORDER BY u.id;
END;
$$;

CREATE OR REPLACE FUNCTION fn_admin_create_user(
    p_actor_id  INTEGER,
    p_email     TEXT,
    p_full_name TEXT,
    p_password  TEXT,
    p_phone     TEXT   DEFAULT NULL,
    p_roles     TEXT[] DEFAULT ARRAY['student']
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_id   INTEGER;
    v_role TEXT;
BEGIN
    PERFORM fn_admin_assert(p_actor_id);
    PERFORM fn_validate_password(p_password, p_email);
    IF p_roles IS NULL OR cardinality(p_roles) = 0 THEN
        RAISE EXCEPTION 'Укажите хотя бы одну роль';
    END IF;
    IF EXISTS (SELECT 1 FROM users WHERE email = LOWER(btrim(p_email))) THEN
        RAISE EXCEPTION 'Пользователь с email % уже существует', LOWER(btrim(p_email));
    END IF;

    PERFORM set_config('app.user_id', p_actor_id::TEXT, true);
    INSERT INTO users (email, password_hash, full_name, phone)
    VALUES (p_email, crypt(p_password, gen_salt('bf', 10)), p_full_name, NULLIF(btrim(p_phone), ''))
    RETURNING id INTO v_id;
    UPDATE users SET password_changed_at = now() WHERE id = v_id;

    FOREACH v_role IN ARRAY p_roles LOOP
        CALL sp_assign_role(v_id, v_role, p_actor_id);
    END LOOP;

    INSERT INTO audit_log (user_id, action, entity_type, entity_id, new_data)
    VALUES (p_actor_id, 'CREATE_USER', 'users', v_id, jsonb_build_object('roles', p_roles));
    RETURN v_id;
END;
$$;

CREATE OR REPLACE PROCEDURE sp_admin_set_active(
    p_actor_id INTEGER,
    p_user_id  INTEGER,
    p_active   BOOLEAN,
    p_reason   TEXT DEFAULT NULL
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM fn_admin_assert(p_actor_id);
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_user_id) THEN
        RAISE EXCEPTION 'Пользователь % не найден', p_user_id;
    END IF;
    IF NOT p_active THEN
        IF p_user_id = p_actor_id THEN
            RAISE EXCEPTION 'Нельзя заблокировать собственную учётную запись';
        END IF;
        IF fn_has_role(p_user_id, 'admin') AND fn_active_admins_count() <= 1 THEN
            RAISE EXCEPTION 'Нельзя заблокировать последнего активного администратора';
        END IF;
        IF p_reason IS NULL OR btrim(p_reason) = '' THEN
            RAISE EXCEPTION 'Укажите причину блокировки';
        END IF;
    END IF;

    PERFORM set_config('app.user_id', p_actor_id::TEXT, true);
    UPDATE users
    SET is_active     = p_active,
        failed_logins = CASE WHEN p_active THEN 0 ELSE failed_logins END,
        locked_until  = CASE WHEN p_active THEN NULL ELSE locked_until END
    WHERE id = p_user_id;

    INSERT INTO audit_log (user_id, action, entity_type, entity_id, new_data)
    VALUES (p_actor_id, CASE WHEN p_active THEN 'UNBLOCK_USER' ELSE 'BLOCK_USER' END,
            'users', p_user_id, jsonb_build_object('reason', p_reason));
END;
$$;

CREATE OR REPLACE PROCEDURE sp_admin_grant_role(p_actor_id INTEGER, p_user_id INTEGER, p_role_code TEXT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM fn_admin_assert(p_actor_id);
    PERFORM set_config('app.user_id', p_actor_id::TEXT, true);
    CALL sp_assign_role(p_user_id, p_role_code, p_actor_id);
END;
$$;

CREATE OR REPLACE PROCEDURE sp_admin_revoke_role(p_actor_id INTEGER, p_user_id INTEGER, p_role_code TEXT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_link INTEGER;
BEGIN
    PERFORM fn_admin_assert(p_actor_id);
    IF p_role_code = 'admin' THEN
        IF p_user_id = p_actor_id THEN
            RAISE EXCEPTION 'Нельзя снять роль администратора с самого себя';
        ELSIF fn_has_role(p_user_id, 'admin') AND fn_active_admins_count() <= 1 THEN
            RAISE EXCEPTION 'Нельзя снять роль с последнего активного администратора';
        END IF;
    END IF;
    IF (SELECT COUNT(*) FROM user_roles WHERE user_id = p_user_id) <= 1 THEN
        RAISE EXCEPTION 'У пользователя должна остаться хотя бы одна роль — заблокируйте учётную запись';
    END IF;

    PERFORM set_config('app.user_id', p_actor_id::TEXT, true);
    DELETE FROM user_roles ur USING roles r
    WHERE ur.role_id = r.id AND ur.user_id = p_user_id AND r.code = p_role_code
    RETURNING ur.id INTO v_link;
    IF v_link IS NULL THEN
        RAISE EXCEPTION 'Роль % у пользователя % не назначена', p_role_code, p_user_id;
    END IF;
    INSERT INTO audit_log (user_id, action, entity_type, entity_id, new_data)
    VALUES (p_actor_id, 'REVOKE_ROLE', 'users', p_user_id, jsonb_build_object('role', p_role_code));
END;
$$;

CREATE OR REPLACE PROCEDURE sp_admin_reset_password(p_actor_id INTEGER, p_user_id INTEGER, p_new_password TEXT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_email TEXT;
BEGIN
    PERFORM fn_admin_assert(p_actor_id);
    SELECT email INTO v_email FROM users WHERE id = p_user_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Пользователь % не найден', p_user_id;
    END IF;
    PERFORM fn_validate_password(p_new_password, v_email);
    PERFORM set_config('app.user_id', p_actor_id::TEXT, true);
    UPDATE users
    SET password_hash = crypt(p_new_password, gen_salt('bf', 10)),
        password_changed_at = now(), failed_logins = 0, locked_until = NULL
    WHERE id = p_user_id;
    INSERT INTO audit_log (user_id, action, entity_type, entity_id)
    VALUES (p_actor_id, 'RESET_PASSWORD', 'users', p_user_id);
END;
$$;

CREATE OR REPLACE PROCEDURE sp_admin_unlock(p_actor_id INTEGER, p_user_id INTEGER)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM fn_admin_assert(p_actor_id);
    PERFORM set_config('app.user_id', p_actor_id::TEXT, true);
    UPDATE users SET failed_logins = 0, locked_until = NULL WHERE id = p_user_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Пользователь % не найден', p_user_id;
    END IF;
    INSERT INTO audit_log (user_id, action, entity_type, entity_id)
    VALUES (p_actor_id, 'UNLOCK_USER', 'users', p_user_id);
END;
$$;

-- ---------------------------------------------------------------------
-- 4. Ролевая модель: роли приложения и роли СУБД
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_admin_roles(p_actor_id INTEGER)
RETURNS TABLE (code VARCHAR, name VARCHAR, description TEXT, users_count BIGINT, db_role TEXT,
               db_members TEXT)
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM fn_admin_assert(p_actor_id);
    RETURN QUERY
    SELECT r.code, r.name, r.description,
           (SELECT COUNT(*) FROM user_roles ur WHERE ur.role_id = r.id),
           'school_' || r.code,
           (SELECT string_agg(m.rolname, ', ' ORDER BY m.rolname)
            FROM pg_auth_members am
            JOIN pg_roles g ON g.oid = am.roleid
            JOIN pg_roles m ON m.oid = am.member
            WHERE g.rolname = 'school_' || r.code AND m.rolcanlogin)
    FROM roles r
    ORDER BY r.id;
END;
$$;

CREATE OR REPLACE FUNCTION fn_admin_privileges(p_actor_id INTEGER)
RETURNS TABLE (db_role TEXT, object_type TEXT, object_name TEXT, privileges TEXT)
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM fn_admin_assert(p_actor_id);
    RETURN QUERY
    SELECT v.db_role::TEXT, v.object_type, v.object_name, v.privileges
    FROM v_role_privileges v
    ORDER BY 1, 2, 3;
END;
$$;

-- RLS-политики (для страницы «Роли и права»)
CREATE OR REPLACE FUNCTION fn_admin_rls_policies(p_actor_id INTEGER)
RETURNS TABLE (table_name TEXT, policy_name TEXT, command TEXT, roles TEXT, using_expr TEXT)
LANGUAGE plpgsql STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    PERFORM fn_admin_assert(p_actor_id);
    RETURN QUERY
    SELECT p.tablename::TEXT, p.policyname::TEXT, p.cmd::TEXT,
           array_to_string(p.roles, ', '), p.qual
    FROM pg_policies p
    WHERE p.schemaname = 'public'
    ORDER BY 1, 2;
END;
$$;

-- ---------------------------------------------------------------------
-- 5. Права на интерфейс панели
-- ---------------------------------------------------------------------
GRANT SELECT ON backup_history TO school_admin;
GRANT EXECUTE ON FUNCTION fn_admin_assert(INTEGER), fn_active_admins_count(),
                          fn_admin_dashboard(INTEGER),
                          fn_admin_users(INTEGER, TEXT, TEXT, TEXT),
                          fn_admin_create_user(INTEGER, TEXT, TEXT, TEXT, TEXT, TEXT[]),
                          fn_admin_roles(INTEGER), fn_admin_privileges(INTEGER),
                          fn_admin_rls_policies(INTEGER)
      TO school_admin;
-- служебный сценарий backup.ps1 (роль os_backup) регистрирует копии с p_actor_id = NULL
GRANT EXECUTE ON PROCEDURE sp_register_backup(INTEGER, VARCHAR, VARCHAR, BIGINT, VARCHAR, VARCHAR, TIMESTAMPTZ, TEXT)
      TO school_backup;
GRANT EXECUTE ON FUNCTION fn_admin_assert(INTEGER) TO school_backup;
GRANT EXECUTE ON PROCEDURE sp_register_backup(INTEGER, VARCHAR, VARCHAR, BIGINT, VARCHAR, VARCHAR, TIMESTAMPTZ, TEXT),
                           sp_admin_set_active(INTEGER, INTEGER, BOOLEAN, TEXT),
                           sp_admin_grant_role(INTEGER, INTEGER, TEXT),
                           sp_admin_revoke_role(INTEGER, INTEGER, TEXT),
                           sp_admin_reset_password(INTEGER, INTEGER, TEXT),
                           sp_admin_unlock(INTEGER, INTEGER)
      TO school_admin;
