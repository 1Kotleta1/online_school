-- =====================================================================
-- Платформа онлайн-школы — НЕДЕЛЯ 6. Файл 1 из 6
-- Хеширование паролей и шифрование персональных данных (pgcrypto)
--
--  * пароли хранятся только в виде bcrypt-хеша (crypt + gen_salt('bf', 10));
--  * персональные данные шифруются AES-256 (pgp_sym_encrypt):
--      телефон -> phone_enc,     в поле phone остаётся маска «+7900*****33»;
--      ФИО     -> full_name_enc, в поле full_name остаётся «Иванов И. П.»
--    (фамилия с инициалами нужна отчётам, расписанию и реестру сертификатов,
--    полные имя и отчество хранятся только в зашифрованном виде);
--  * ключ шифрования хранится в закрытой схеме security, доступ к нему —
--    только через функции SECURITY DEFINER;
--  * вход в систему: fn_authenticate с блокировкой после 5 неудачных попыток;
--  * ротация ключа: sp_rotate_encryption_key перешифровывает данные атомарно.
-- Требуется расширение pgcrypto (входит в стандартную поставку PostgreSQL).
-- =====================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ---------------------------------------------------------------------
-- 1. Закрытая схема для ключей шифрования
-- ---------------------------------------------------------------------
CREATE SCHEMA IF NOT EXISTS security;
REVOKE ALL ON SCHEMA security FROM PUBLIC;

CREATE TABLE IF NOT EXISTS security.encryption_keys (
    id         SERIAL PRIMARY KEY,
    key_value  TEXT        NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    retired_at TIMESTAMPTZ,
    is_active  BOOLEAN     NOT NULL DEFAULT TRUE,
    CONSTRAINT chk_key_length CHECK (char_length(key_value) >= 32)
);
-- активным может быть только один ключ
CREATE UNIQUE INDEX IF NOT EXISTS uq_encryption_keys_active
    ON security.encryption_keys (is_active) WHERE is_active;

REVOKE ALL ON security.encryption_keys FROM PUBLIC;

COMMENT ON TABLE security.encryption_keys IS
    'Ключи симметричного шифрования персональных данных (доступ только через SECURITY DEFINER)';

-- первичный ключ: 256 бит из криптостойкого генератора
INSERT INTO security.encryption_keys (key_value)
SELECT encode(gen_random_bytes(32), 'hex')
WHERE NOT EXISTS (SELECT 1 FROM security.encryption_keys WHERE is_active);

CREATE OR REPLACE FUNCTION security.fn_active_key(OUT key_id INTEGER, OUT key_value TEXT)
LANGUAGE sql STABLE
SECURITY DEFINER
SET search_path = security, public, pg_temp
AS $$
    SELECT k.id, k.key_value FROM security.encryption_keys k WHERE k.is_active;
$$;
REVOKE EXECUTE ON FUNCTION security.fn_active_key() FROM PUBLIC;

-- ---------------------------------------------------------------------
-- 2. Новые столбцы пользователя
-- ---------------------------------------------------------------------
ALTER TABLE users
    ADD COLUMN IF NOT EXISTS phone_enc           BYTEA,
    ADD COLUMN IF NOT EXISTS phone_key_id        INTEGER REFERENCES security.encryption_keys(id),
    ADD COLUMN IF NOT EXISTS full_name_enc       BYTEA,
    ADD COLUMN IF NOT EXISTS full_name_key_id    INTEGER REFERENCES security.encryption_keys(id),
    ADD COLUMN IF NOT EXISTS failed_logins       INTEGER NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS locked_until        TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS last_login_at       TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS password_changed_at TIMESTAMPTZ;

COMMENT ON COLUMN users.phone        IS 'Маска телефона для отображения (+7900*****33)';
COMMENT ON COLUMN users.phone_enc    IS 'Телефон, зашифрованный AES-256 (pgp_sym_encrypt)';
COMMENT ON COLUMN users.phone_key_id IS 'Ключ, которым зашифрован телефон';
COMMENT ON COLUMN users.full_name        IS 'Фамилия и инициалы для отображения (Иванов И. П.)';
COMMENT ON COLUMN users.full_name_enc    IS 'Полное ФИО, зашифрованное AES-256 (pgp_sym_encrypt)';
COMMENT ON COLUMN users.full_name_key_id IS 'Ключ, которым зашифровано ФИО';

-- ---------------------------------------------------------------------
-- 3. Вспомогательные функции
-- ---------------------------------------------------------------------
-- Маска телефона: первые символы и две последние цифры
CREATE OR REPLACE FUNCTION fn_mask_phone(p_phone TEXT)
RETURNS TEXT
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE
               WHEN p_phone IS NULL THEN NULL
               ELSE LEFT(p_phone, LEAST(5, char_length(p_phone) - 5))
                    || repeat('*', char_length(p_phone) - LEAST(5, char_length(p_phone) - 5) - 2)
                    || RIGHT(p_phone, 2)
           END;
$$;

-- Маска ФИО: фамилия и инициалы («Иванов Иван Петрович» -> «Иванов И. П.»).
-- Маска сама удовлетворяет правилам недели 5 (только буквы, точки, дефисы),
-- поэтому отчёты, представления и проверка сертификата продолжают работать.
CREATE OR REPLACE FUNCTION fn_mask_full_name(p_full_name TEXT)
RETURNS TEXT
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN m IS NULL OR char_length(m) >= 5 THEN m
                ELSE rpad(m, 5, '.') END    -- не короче 5 символов (ограничение chk_users_full_name)
    FROM (SELECT string_agg(CASE WHEN w.n = 1 THEN w.word ELSE LEFT(w.word, 1) || '.' END, ' '
                            ORDER BY w.n) AS m
          FROM regexp_split_to_table(btrim(p_full_name), '\s+') WITH ORDINALITY AS w(word, n)) t;
$$;

-- Признак bcrypt-хеша
CREATE OR REPLACE FUNCTION fn_is_bcrypt(p_value TEXT)
RETURNS BOOLEAN
LANGUAGE sql IMMUTABLE AS $$
    SELECT p_value ~ '^\$2[abxy]\$[0-9]{2}\$[./A-Za-z0-9]{53}$';
$$;

-- Политика сложности пароля: не менее 8 символов, буквы и цифры,
-- пароль не совпадает с логином (частью email до «@»)
CREATE OR REPLACE FUNCTION fn_validate_password(p_password TEXT, p_email TEXT DEFAULT NULL)
RETURNS VOID
LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF p_password IS NULL OR char_length(p_password) < 8 THEN
        RAISE EXCEPTION 'Пароль должен содержать не менее 8 символов';
    ELSIF p_password !~ '[A-Za-zА-Яа-яЁё]' OR p_password !~ '[0-9]' THEN
        RAISE EXCEPTION 'Пароль должен содержать буквы и цифры';
    ELSIF p_email IS NOT NULL AND LOWER(p_password) = LOWER(split_part(p_email, '@', 1)) THEN
        RAISE EXCEPTION 'Пароль не должен совпадать с логином';
    END IF;
END;
$$;

-- ---------------------------------------------------------------------
-- 4. Триггер защиты секретов пользователя
--    Срабатывает после trg_users_normalize (порядок — по имени триггера).
--    * пароль, не являющийся bcrypt-хешем, хешируется автоматически —
--      открытый пароль не может попасть в таблицу ни одним способом;
--    * новый телефон шифруется активным ключом и заменяется маской;
--    * маску нельзя «отредактировать» — только ввести номер заново;
--    * новое ФИО (при INSERT или изменении) шифруется и заменяется
--      фамилией с инициалами; UPDATE других полей ФИО не затрагивает.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION trg_fn_users_protect_secrets()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, security, pg_temp
AS $$
DECLARE
    v_key_id INTEGER;
    v_key    TEXT;
BEGIN
    IF NEW.password_hash IS NOT NULL AND NOT fn_is_bcrypt(NEW.password_hash) THEN
        NEW.password_hash       := crypt(NEW.password_hash, gen_salt('bf', 10));
        NEW.password_changed_at := now();
    END IF;

    IF NEW.phone IS NULL THEN
        NEW.phone_enc    := NULL;
        NEW.phone_key_id := NULL;
    ELSIF position('*' IN NEW.phone) = 0 THEN
        SELECT k.key_id, k.key_value INTO v_key_id, v_key FROM security.fn_active_key() k;
        IF v_key IS NULL THEN
            RAISE EXCEPTION 'Не задан активный ключ шифрования';
        END IF;
        NEW.phone_enc    := pgp_sym_encrypt(NEW.phone, v_key, 'cipher-algo=aes256');
        NEW.phone_key_id := v_key_id;
        NEW.phone        := fn_mask_phone(NEW.phone);
    ELSIF TG_OP = 'UPDATE' AND NEW.phone IS DISTINCT FROM OLD.phone THEN
        RAISE EXCEPTION 'Маскированный телефон изменять нельзя — укажите номер полностью';
    END IF;

    IF TG_OP = 'INSERT' OR NEW.full_name_enc IS NULL
       OR NEW.full_name IS DISTINCT FROM OLD.full_name THEN
        IF v_key IS NULL THEN
            SELECT k.key_id, k.key_value INTO v_key_id, v_key FROM security.fn_active_key() k;
        END IF;
        IF v_key IS NULL THEN
            RAISE EXCEPTION 'Не задан активный ключ шифрования';
        END IF;
        NEW.full_name_enc    := pgp_sym_encrypt(NEW.full_name, v_key, 'cipher-algo=aes256');
        NEW.full_name_key_id := v_key_id;
        NEW.full_name        := fn_mask_full_name(NEW.full_name);
    END IF;

    RETURN NEW;
END;
$$;

CREATE OR REPLACE TRIGGER trg_users_protect_secrets
    BEFORE INSERT OR UPDATE ON users
    FOR EACH ROW EXECUTE FUNCTION trg_fn_users_protect_secrets();

-- ---------------------------------------------------------------------
-- 5. Миграция тестовых данных
--    Заглушки «hash_…» заменяются тестовыми паролями (см. README недели 6),
--    которые триггер сразу хеширует; телефоны шифруются.
--    Прежнее ограничение chk_users_phone (только цифры) несовместимо
--    с маской, поэтому снимается до миграции.
-- ---------------------------------------------------------------------
ALTER TABLE users DROP CONSTRAINT IF EXISTS chk_users_phone;

UPDATE users SET password_hash = CASE email
        WHEN 'admin@school.ru'    THEN 'Admin#2026'
        WHEN 'method@school.ru'   THEN 'Method#2026'
        WHEN 'teacher1@school.ru' THEN 'Teacher1#2026'
        WHEN 'teacher2@school.ru' THEN 'Teacher2#2026'
        WHEN 'student1@school.ru' THEN 'Student1#2026'
        WHEN 'student2@school.ru' THEN 'Student2#2026'
        WHEN 'parent1@school.ru'  THEN 'Parent1#2026'
        ELSE password_hash
    END
WHERE NOT fn_is_bcrypt(password_hash);

UPDATE users SET phone = phone
WHERE phone IS NOT NULL AND position('*' IN phone) = 0;

-- ФИО: триггер шифрует строки, у которых ещё нет full_name_enc
UPDATE users SET full_name = full_name WHERE full_name_enc IS NULL;

-- ---------------------------------------------------------------------
-- 6. Ограничения, гарантирующие отсутствие открытых данных
-- ---------------------------------------------------------------------
ALTER TABLE users DROP CONSTRAINT IF EXISTS chk_users_password_bcrypt;
ALTER TABLE users ADD CONSTRAINT chk_users_password_bcrypt
    CHECK (fn_is_bcrypt(password_hash));

ALTER TABLE users DROP CONSTRAINT IF EXISTS chk_users_phone_masked;
ALTER TABLE users ADD CONSTRAINT chk_users_phone_masked
    CHECK (phone IS NULL OR (phone ~ '^\+?[0-9*]{7,16}$' AND position('*' IN phone) > 0));

ALTER TABLE users DROP CONSTRAINT IF EXISTS chk_users_phone_encrypted;
ALTER TABLE users ADD CONSTRAINT chk_users_phone_encrypted
    CHECK ((phone IS NULL) = (phone_enc IS NULL));

ALTER TABLE users DROP CONSTRAINT IF EXISTS chk_users_full_name_encrypted;
ALTER TABLE users ADD CONSTRAINT chk_users_full_name_encrypted
    CHECK (full_name_enc IS NOT NULL AND full_name_key_id IS NOT NULL);

ALTER TABLE users DROP CONSTRAINT IF EXISTS chk_users_failed_logins;
ALTER TABLE users ADD CONSTRAINT chk_users_failed_logins CHECK (failed_logins >= 0);

-- ---------------------------------------------------------------------
-- 7. Аутентификация с защитой от подбора пароля
--    Возвращает статус: ok | invalid | locked | inactive.
--    Ошибочный вход не вызывает исключение, чтобы счётчик неудачных
--    попыток сохранился (исключение откатило бы UPDATE).
--    После 5 неудачных попыток подряд учётная запись блокируется на 15 минут.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_authenticate(p_email TEXT, p_password TEXT)
RETURNS TABLE (status TEXT, user_id INTEGER, full_name VARCHAR, roles TEXT[])
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
DECLARE
    c_max_attempts CONSTANT INTEGER  := 5;
    c_lock_period  CONSTANT INTERVAL := INTERVAL '15 minutes';
    v_u users%ROWTYPE;
BEGIN
    SELECT * INTO v_u FROM users u WHERE u.email = LOWER(TRIM(p_email)) FOR UPDATE;

    IF NOT FOUND THEN
        -- холостое хеширование выравнивает время ответа (нельзя узнать, есть ли email)
        PERFORM crypt(COALESCE(p_password, ''), gen_salt('bf', 10));
        INSERT INTO audit_log (user_id, action, entity_type, entity_id)
        VALUES (NULL, 'LOGIN_FAILED_UNKNOWN_USER', 'users', NULL);
        RETURN QUERY SELECT 'invalid'::TEXT, NULL::INTEGER, NULL::VARCHAR, NULL::TEXT[];
        RETURN;
    END IF;

    IF NOT v_u.is_active THEN
        INSERT INTO audit_log (user_id, action, entity_type, entity_id)
        VALUES (v_u.id, 'LOGIN_DENIED_INACTIVE', 'users', v_u.id);
        RETURN QUERY SELECT 'inactive'::TEXT, NULL::INTEGER, NULL::VARCHAR, NULL::TEXT[];
        RETURN;
    END IF;

    IF v_u.locked_until IS NOT NULL AND v_u.locked_until > now() THEN
        INSERT INTO audit_log (user_id, action, entity_type, entity_id)
        VALUES (v_u.id, 'LOGIN_DENIED_LOCKED', 'users', v_u.id);
        RETURN QUERY SELECT 'locked'::TEXT, NULL::INTEGER, NULL::VARCHAR, NULL::TEXT[];
        RETURN;
    END IF;

    IF v_u.password_hash = crypt(COALESCE(p_password, ''), v_u.password_hash) THEN
        UPDATE users SET failed_logins = 0, locked_until = NULL, last_login_at = now()
        WHERE id = v_u.id;
        INSERT INTO audit_log (user_id, action, entity_type, entity_id)
        VALUES (v_u.id, 'LOGIN_OK', 'users', v_u.id);
        RETURN QUERY
        SELECT 'ok'::TEXT, v_u.id, v_u.full_name,
               ARRAY(SELECT r.code::TEXT FROM user_roles ur JOIN roles r ON r.id = ur.role_id
                     WHERE ur.user_id = v_u.id ORDER BY r.code);
    ELSE
        UPDATE users
        SET failed_logins = failed_logins + 1,
            locked_until  = CASE WHEN failed_logins + 1 >= c_max_attempts
                                 THEN now() + c_lock_period ELSE locked_until END
        WHERE id = v_u.id;
        INSERT INTO audit_log (user_id, action, entity_type, entity_id)
        VALUES (v_u.id, 'LOGIN_FAILED', 'users', v_u.id);
        RETURN QUERY SELECT 'invalid'::TEXT, NULL::INTEGER, NULL::VARCHAR, NULL::TEXT[];
    END IF;
END;
$$;

-- ---------------------------------------------------------------------
-- 8. Смена пароля пользователем (с проверкой старого пароля)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_change_password(p_user_id INTEGER, p_old_password TEXT, p_new_password TEXT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_hash  TEXT;
    v_email TEXT;
BEGIN
    SELECT password_hash, email INTO v_hash, v_email FROM users WHERE id = p_user_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Пользователь % не найден', p_user_id;
    ELSIF v_hash <> crypt(COALESCE(p_old_password, ''), v_hash) THEN
        RAISE EXCEPTION 'Текущий пароль указан неверно';
    END IF;
    PERFORM fn_validate_password(p_new_password, v_email);
    UPDATE users SET password_hash = crypt(p_new_password, gen_salt('bf', 10)),
                     password_changed_at = now()
    WHERE id = p_user_id;
    INSERT INTO audit_log (user_id, action, entity_type, entity_id)
    VALUES (p_user_id, 'CHANGE_PASSWORD', 'users', p_user_id);
END;
$$;

-- ---------------------------------------------------------------------
-- 9. Расшифровка телефона — только администратор; каждый просмотр
--    фиксируется в журнале аудита
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_decrypt_phone(p_user_id INTEGER, p_actor_id INTEGER)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, security, pg_temp
AS $$
DECLARE
    v_phone TEXT;
BEGIN
    IF NOT fn_has_role(p_actor_id, 'admin') THEN
        RAISE EXCEPTION 'Просмотр персональных данных доступен только администратору';
    END IF;
    SELECT pgp_sym_decrypt(u.phone_enc, k.key_value) INTO v_phone
    FROM users u
    JOIN security.encryption_keys k ON k.id = u.phone_key_id
    WHERE u.id = p_user_id;
    INSERT INTO audit_log (user_id, action, entity_type, entity_id)
    VALUES (p_actor_id, 'DECRYPT_PHONE', 'users', p_user_id);
    RETURN v_phone;
END;
$$;

-- Расшифровка полного ФИО — только администратор, с записью в аудит
CREATE OR REPLACE FUNCTION fn_decrypt_full_name(p_user_id INTEGER, p_actor_id INTEGER)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, security, pg_temp
AS $$
DECLARE
    v_name TEXT;
BEGIN
    IF NOT fn_has_role(p_actor_id, 'admin') THEN
        RAISE EXCEPTION 'Просмотр персональных данных доступен только администратору';
    END IF;
    SELECT pgp_sym_decrypt(u.full_name_enc, k.key_value) INTO v_name
    FROM users u
    JOIN security.encryption_keys k ON k.id = u.full_name_key_id
    WHERE u.id = p_user_id;
    INSERT INTO audit_log (user_id, action, entity_type, entity_id)
    VALUES (p_actor_id, 'DECRYPT_FULL_NAME', 'users', p_user_id);
    RETURN v_name;
END;
$$;

-- Пакетная расшифровка ФИО и телефона для списка пользователей в панели.
-- Каждый пользователь, чьи данные показаны, фиксируется отдельной записью аудита.
CREATE OR REPLACE FUNCTION fn_decrypt_pii(p_user_ids INTEGER[], p_actor_id INTEGER)
RETURNS TABLE (user_id INTEGER, full_name TEXT, phone TEXT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, security, pg_temp
AS $$
BEGIN
    IF NOT fn_has_role(p_actor_id, 'admin') THEN
        RAISE EXCEPTION 'Просмотр персональных данных доступен только администратору';
    END IF;
    IF cardinality(p_user_ids) > 200 THEN
        RAISE EXCEPTION 'За один раз можно расшифровать не более 200 записей';
    END IF;
    INSERT INTO audit_log (user_id, action, entity_type, entity_id)
    SELECT p_actor_id, 'DECRYPT_PII', 'users', u.id
    FROM users u WHERE u.id = ANY (p_user_ids);
    RETURN QUERY
    SELECT u.id, pgp_sym_decrypt(u.full_name_enc, kn.key_value),
           CASE WHEN u.phone_enc IS NOT NULL THEN pgp_sym_decrypt(u.phone_enc, kp.key_value) END
    FROM users u
    JOIN security.encryption_keys kn ON kn.id = u.full_name_key_id
    LEFT JOIN security.encryption_keys kp ON kp.id = u.phone_key_id
    WHERE u.id = ANY (p_user_ids)
    ORDER BY u.id;
END;
$$;

-- Служебная проверка «содержит ли расшифрованное ФИО строку» — для поиска
-- в панели; само ФИО наружу не возвращается. Доступна только владельцу функций.
-- Приведение к нижнему регистру, не зависящее от локали кластера
-- (в локали C функции lower/ILIKE не меняют регистр кириллицы).
CREATE OR REPLACE FUNCTION fn_ci(p_text TEXT)
RETURNS TEXT
LANGUAGE sql IMMUTABLE AS $$
    SELECT translate(lower(p_text), 'АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯ',
                                    'абвгдеёжзийклмнопрстуфхцчшщъыьэюя');
$$;

CREATE OR REPLACE FUNCTION security.fn_full_name_matches(p_user_id INTEGER, p_search TEXT)
RETURNS BOOLEAN
LANGUAGE sql STABLE
SECURITY DEFINER
SET search_path = public, security, pg_temp
AS $$
    SELECT strpos(fn_ci(pgp_sym_decrypt(u.full_name_enc, k.key_value)), fn_ci(p_search)) > 0
    FROM users u JOIN security.encryption_keys k ON k.id = u.full_name_key_id
    WHERE u.id = p_user_id;
$$;
REVOKE EXECUTE ON FUNCTION security.fn_full_name_matches(INTEGER, TEXT) FROM PUBLIC;

-- ---------------------------------------------------------------------
-- 10. Ротация ключа шифрования (администратор).
--     Атомарная транзакция: новый ключ -> перешифрование всех телефонов и ФИО ->
--     вывод старого ключа из эксплуатации. Любая ошибка откатывает всё.
--     p_reencrypted — число перешифрованных учётных записей.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_rotate_encryption_key(
    p_actor_id INTEGER,
    INOUT p_reencrypted INTEGER DEFAULT NULL
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, security, pg_temp
AS $$
DECLARE
    v_old_id INTEGER;
    v_new_id INTEGER;
    v_new    TEXT;
BEGIN
    IF NOT fn_has_role(p_actor_id, 'admin') THEN
        RAISE EXCEPTION 'Ротацию ключа выполняет только администратор';
    END IF;

    LOCK TABLE security.encryption_keys IN EXCLUSIVE MODE;

    SELECT id INTO v_old_id FROM security.encryption_keys WHERE is_active;
    UPDATE security.encryption_keys SET is_active = FALSE, retired_at = now() WHERE id = v_old_id;

    INSERT INTO security.encryption_keys (key_value)
    VALUES (encode(gen_random_bytes(32), 'hex'))
    RETURNING id, key_value INTO v_new_id, v_new;

    UPDATE users u
    SET phone_enc        = CASE WHEN u.phone_enc IS NULL THEN NULL ELSE pgp_sym_encrypt(
                               pgp_sym_decrypt(u.phone_enc,
                                   (SELECT k.key_value FROM security.encryption_keys k WHERE k.id = u.phone_key_id)),
                               v_new, 'cipher-algo=aes256') END,
        phone_key_id     = CASE WHEN u.phone_enc IS NULL THEN NULL ELSE v_new_id END,
        full_name_enc    = pgp_sym_encrypt(
                               pgp_sym_decrypt(u.full_name_enc,
                                   (SELECT k.key_value FROM security.encryption_keys k WHERE k.id = u.full_name_key_id)),
                               v_new, 'cipher-algo=aes256'),
        full_name_key_id = v_new_id
    WHERE u.full_name_key_id <> v_new_id
       OR (u.phone_enc IS NOT NULL AND u.phone_key_id <> v_new_id);
    GET DIAGNOSTICS p_reencrypted = ROW_COUNT;

    INSERT INTO audit_log (user_id, action, entity_type, entity_id)
    VALUES (p_actor_id, 'ROTATE_ENCRYPTION_KEY', 'encryption_keys', v_new_id);
END;
$$;

-- Сведения о ключах без самих ключей (для панели администратора)
CREATE OR REPLACE FUNCTION fn_encryption_status()
RETURNS TABLE (key_id INTEGER, created_at TIMESTAMPTZ, retired_at TIMESTAMPTZ,
               is_active BOOLEAN, encrypted_records BIGINT)
LANGUAGE sql STABLE
SECURITY DEFINER
SET search_path = public, security, pg_temp
AS $$
    SELECT k.id, k.created_at, k.retired_at, k.is_active,
           -- число зашифрованных значений (телефоны + ФИО)
           (SELECT COUNT(*) FROM users u WHERE u.phone_key_id = k.id)
         + (SELECT COUNT(*) FROM users u WHERE u.full_name_key_id = k.id)
    FROM security.encryption_keys k
    ORDER BY k.id DESC;
$$;
