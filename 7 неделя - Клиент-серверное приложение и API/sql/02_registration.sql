-- Upgrade for both freshly installed and existing online_school databases.
-- The function and its restrictive ACL become visible in the same transaction.
DO $registration_migration$
BEGIN
    EXECUTE $definition$
    CREATE OR REPLACE FUNCTION public.fn_api_register(
        p_full_name TEXT, p_email TEXT, p_password TEXT, p_role TEXT
    )
    RETURNS INTEGER
    LANGUAGE plpgsql
    SECURITY DEFINER
    SET search_path = pg_catalog, pg_temp
    AS $function$
    DECLARE
        v_email TEXT := lower(btrim(p_email));
        v_name TEXT := regexp_replace(btrim(p_full_name), '\s+', ' ', 'g');
        v_uid INTEGER;
        v_role_id INTEGER;
    BEGIN
        IF p_role IS NULL OR p_role NOT IN ('student', 'parent') THEN
            RAISE EXCEPTION 'Регистрация доступна только ученикам и родителям'
                USING ERRCODE = '22023';
        END IF;
        IF v_name IS NULL OR char_length(v_name) NOT BETWEEN 5 AND 200 THEN
            RAISE EXCEPTION 'Укажите имя и фамилию' USING ERRCODE = '22023';
        END IF;
        IF v_email IS NULL OR char_length(v_email) > 255
            OR v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN
            RAISE EXCEPTION 'Укажите корректный email' USING ERRCODE = '22023';
        END IF;
        IF p_password IS NULL OR octet_length(p_password) > 72 THEN
            RAISE EXCEPTION 'Пароль слишком длинный' USING ERRCODE = '22023';
        END IF;
        PERFORM public.fn_validate_password(p_password, v_email);
        SELECT id INTO STRICT v_role_id FROM public.roles WHERE code = p_role;

        INSERT INTO public.users (email, full_name, password_hash, is_active)
        VALUES (v_email, v_name, public.crypt(p_password, public.gen_salt('bf', 10)), TRUE)
        ON CONFLICT (email) DO NOTHING
        RETURNING id INTO v_uid;
        IF v_uid IS NULL THEN
            RAISE EXCEPTION 'Этот email уже зарегистрирован' USING ERRCODE = '23505';
        END IF;

        PERFORM set_config('app.user_id', v_uid::TEXT, TRUE);
        INSERT INTO public.user_roles (user_id, role_id) VALUES (v_uid, v_role_id);
        INSERT INTO public.audit_log (user_id, action, entity_type, entity_id, new_data)
        VALUES (v_uid, 'SELF_REGISTER', 'users', v_uid, jsonb_build_object('role', p_role));

        RETURN v_uid;
    END;
    $function$;
    $definition$;

    REVOKE ALL ON FUNCTION public.fn_api_register(TEXT, TEXT, TEXT, TEXT) FROM PUBLIC;
    GRANT EXECUTE ON FUNCTION public.fn_api_register(TEXT, TEXT, TEXT, TEXT) TO os_guest;
END;
$registration_migration$;
