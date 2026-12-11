-- =====================================================================
-- НЕДЕЛЯ 6. Автотесты безопасности и администрирования
-- Шифрование, аутентификация, RBAC + RLS, аудит, архив, API панели,
-- мониторинг. Запуск от владельца БД (postgres) после всех скриптов.
-- Все изменения откатываются (ROLLBACK).
-- =====================================================================

BEGIN;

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

-- =====================================================================
-- 1. Хеширование паролей и шифрование телефонов
-- =====================================================================
SELECT pg_temp.assert_true(
    (SELECT bool_and(fn_is_bcrypt(password_hash)) FROM users),
    'S1: все пароли хранятся только как bcrypt-хеш');
SELECT pg_temp.assert_true(
    (SELECT bool_and(phone LIKE '%*%' AND phone_enc IS NOT NULL AND phone_key_id IS NOT NULL)
     FROM users WHERE phone IS NOT NULL),
    'S2: телефоны зашифрованы (phone_enc), в открытом поле только маска');
SELECT pg_temp.assert_true(
    (SELECT phone = '+7900*****77' FROM users WHERE id = 5),
    'S2: маска телефона ученика 5 = +7900*****77');
SELECT pg_temp.assert_true(
    fn_decrypt_phone(5, 1) = '+79005556677',
    'S3: администратор расшифровывает телефон');
SELECT pg_temp.expect_error(
    'SELECT fn_decrypt_phone(6, 5)', 'только администратору',
    'S4: расшифровка не администратором запрещена');
SELECT pg_temp.assert_true(
    EXISTS (SELECT 1 FROM audit_log WHERE action = 'DECRYPT_PHONE' AND entity_id = 5 AND user_id = 1),
    'S5: факт просмотра персональных данных записан в аудит');
SELECT pg_temp.expect_error(
    $q$UPDATE users SET phone = '+7900*****00' WHERE id = 5$q$,
    'Маскированный телефон', 'S6: подмена маски телефона запрещена');

INSERT INTO users (email, password_hash, full_name, phone)
VALUES ('plain.user@school.ru', 'Plain#2026x', 'Открытов Иван Петрович', '89991234567');
SELECT pg_temp.assert_true(
    (SELECT fn_is_bcrypt(password_hash) AND phone = '+7999*****67'
            AND pgp_sym_decrypt(phone_enc, (SELECT key_value FROM security.fn_active_key())) = '+79991234567'
     FROM users WHERE email = 'plain.user@school.ru'),
    'S7: открытый пароль из INSERT захеширован, телефон нормализован и зашифрован триггером');

-- ---- шифрование ФИО
SELECT pg_temp.assert_true(
    (SELECT bool_and(full_name_enc IS NOT NULL AND full_name_key_id IS NOT NULL
                     AND full_name = fn_mask_full_name(pgp_sym_decrypt(full_name_enc,
                         (SELECT key_value FROM security.encryption_keys k WHERE k.id = full_name_key_id))))
     FROM users),
    'S7a: ФИО всех пользователей зашифровано (full_name_enc), в открытом поле фамилия и инициалы');
SELECT pg_temp.assert_true(
    (SELECT full_name = 'Волков Н. А.' FROM users WHERE id = 5)
    AND fn_decrypt_full_name(5, 1) = 'Волков Никита Андреевич',
    'S7b: маска ФИО ученика 5 = «Волков Н. А.», администратор расшифровывает полное ФИО');
SELECT pg_temp.expect_error(
    'SELECT fn_decrypt_full_name(6, 5)', 'только администратору',
    'S7c: расшифровка ФИО не администратором запрещена');
SELECT pg_temp.assert_true(
    EXISTS (SELECT 1 FROM audit_log WHERE action = 'DECRYPT_FULL_NAME' AND entity_id = 5 AND user_id = 1),
    'S7c: просмотр ФИО записан в аудит');
SELECT pg_temp.assert_true(
    (SELECT full_name = 'Открытов И. П.'
            AND pgp_sym_decrypt(full_name_enc, (SELECT key_value FROM security.fn_active_key()))
                = 'Открытов Иван Петрович'
     FROM users WHERE email = 'plain.user@school.ru'),
    'S7d: ФИО из INSERT зашифровано триггером и заменено маской');
UPDATE users SET full_name = '  Открытов   Пётр  Ильич ' WHERE email = 'plain.user@school.ru';
SELECT pg_temp.assert_true(
    (SELECT full_name = 'Открытов П. И.'
            AND pgp_sym_decrypt(full_name_enc, (SELECT key_value FROM security.fn_active_key()))
                = 'Открытов Пётр Ильич'
     FROM users WHERE email = 'plain.user@school.ru'),
    'S7e: новое ФИО нормализовано (неделя 5), затем зашифровано; UPDATE других полей ФИО не меняет');
UPDATE users SET preferences_json = '{"theme":"light"}' WHERE email = 'plain.user@school.ru';
SELECT pg_temp.assert_true(
    (SELECT u.user_id = 5 AND u.full_name = 'Волков Никита Андреевич' AND u.phone = '+79005556677'
     FROM fn_decrypt_pii(ARRAY[5, 6], 1) u WHERE u.user_id = 5),
    'S7f: пакетная расшифровка для списка пользователей — ФИО и телефон');
SELECT pg_temp.assert_true(
    (SELECT COUNT(*) = 2 FROM audit_log WHERE action = 'DECRYPT_PII' AND entity_id IN (5, 6)),
    'S7f: пакетный просмотр записан в аудит отдельно по каждому пользователю');
SELECT pg_temp.assert_true(
    (SELECT COUNT(*) = 1 FROM fn_admin_users(1, 'никита') WHERE id = 5)
    AND (SELECT COUNT(*) = 0 FROM fn_admin_users(1, 'никита') WHERE id <> 5),
    'S7g: поиск в панели находит пользователя по зашифрованному имени (без учёта регистра)');
SELECT pg_temp.assert_true(
    NOT has_column_privilege('school_admin', 'users', 'full_name_enc', 'SELECT'),
    'S7h: шифртекст ФИО недоступен роли администратора напрямую');

-- =====================================================================
-- 2. Аутентификация и защита от подбора пароля
-- =====================================================================
SELECT pg_temp.assert_true(
    (SELECT status = 'ok' AND user_id = 1 AND roles = ARRAY['admin']
     FROM fn_authenticate(' ADMIN@school.ru ', 'Admin#2026')),
    'S8: вход администратора — ok, роли {admin}');
SELECT pg_temp.assert_true(
    (SELECT status = 'invalid' FROM fn_authenticate('nobody@school.ru', 'whatever1')),
    'S8: неизвестный email — invalid (без раскрытия наличия учётной записи)');
SELECT pg_temp.assert_true(
    (SELECT status = 'invalid' FROM fn_authenticate('student1@school.ru', 'wrong-1')),
    'S9: неверный пароль — invalid');
SELECT fn_authenticate('student1@school.ru', 'wrong-' || g) FROM generate_series(2, 5) g;
SELECT pg_temp.assert_true(
    (SELECT failed_logins = 5 AND locked_until > now() FROM users WHERE id = 5),
    'S9: после 5 неудачных попыток учётная запись заблокирована на 15 минут');
SELECT pg_temp.assert_true(
    (SELECT status = 'locked' FROM fn_authenticate('student1@school.ru', 'Student1#2026')),
    'S9: во время блокировки не принимается даже верный пароль');
SELECT pg_temp.assert_true(
    (SELECT COUNT(*) = 5 FROM audit_log WHERE action = 'LOGIN_FAILED' AND user_id = 5),
    'S9: неудачные попытки входа записаны в аудит');

SELECT pg_temp.expect_error($q$SELECT fn_validate_password('abc12', NULL)$q$,
    'не менее 8', 'S10: политика паролей — длина');
SELECT pg_temp.expect_error($q$SELECT fn_validate_password('onlyletters', NULL)$q$,
    'буквы и цифры', 'S10: политика паролей — буквы и цифры');
SELECT pg_temp.expect_error($q$SELECT fn_validate_password('petrov2026', 'petrov2026@school.ru')$q$,
    'совпадать с логином', 'S10: политика паролей — пароль равен логину');

SELECT fn_change_password(6, 'Student2#2026', 'Sokolova#2027');
SELECT pg_temp.assert_true(
    (SELECT status = 'ok' FROM fn_authenticate('student2@school.ru', 'Sokolova#2027')),
    'S11: смена пароля пользователем, вход с новым паролем');

-- =====================================================================
-- 3. Ротация ключа шифрования
-- =====================================================================
DO $$
DECLARE
    v_cnt INTEGER;
BEGIN
    CALL sp_rotate_encryption_key(1, v_cnt);
    IF v_cnt <> (SELECT COUNT(*) FROM users) THEN      -- у каждого зашифровано ФИО
        RAISE EXCEPTION 'FAIL S12: перешифровано % записей', v_cnt;
    END IF;
    RAISE NOTICE 'OK   S12: ротация ключа — перешифровано записей: %', v_cnt;
END $$;
SELECT pg_temp.assert_true(
    (SELECT COUNT(*) = 1 FROM security.encryption_keys WHERE is_active)
    AND fn_decrypt_phone(5, 1) = '+79005556677'
    AND fn_decrypt_full_name(5, 1) = 'Волков Никита Андреевич'
    AND (SELECT bool_and(phone_key_id = (SELECT key_id FROM security.fn_active_key()))
         FROM users WHERE phone_enc IS NOT NULL)
    AND (SELECT bool_and(full_name_key_id = (SELECT key_id FROM security.fn_active_key())) FROM users),
    'S12: после ротации один активный ключ, данные расшифровываются новым ключом');
SELECT pg_temp.expect_error('CALL sp_rotate_encryption_key(5, NULL)', 'только администратор',
    'S12: ротация ключа не администратором запрещена');

-- =====================================================================
-- 4. RBAC и построчная защита (RLS)
--    Проверки выполняются под демонстрационными ролями СУБД (SET ROLE)
--    с контекстом пользователя приложения app.user_id.
-- =====================================================================
SET LOCAL ROLE os_student;
SELECT set_config('app.user_id', '5', true);
DO $$
BEGIN
    IF (SELECT COUNT(*) FROM v_my_homework) <> 2 THEN RAISE EXCEPTION 'FAIL S13: v_my_homework'; END IF;
    IF (SELECT COUNT(*) FROM homework_submissions) <> 2 THEN RAISE EXCEPTION 'FAIL S13: RLS homework'; END IF;
    IF (SELECT COUNT(*) FROM payments) <> 1 THEN RAISE EXCEPTION 'FAIL S13: RLS payments'; END IF;
    IF (SELECT COUNT(*) FROM v_course_catalog) = 0 THEN RAISE EXCEPTION 'FAIL S13: каталог'; END IF;
    RAISE NOTICE 'OK   S13: ученик (os_student, app.user_id=5) видит только свои работы и платежи';
    BEGIN
        PERFORM * FROM users;
        RAISE EXCEPTION 'FAIL S14: ученик прочитал таблицу users';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'OK   S14: ученику запрещено чтение таблицы users  ->  %', SQLERRM;
    END;
    BEGIN
        CALL sp_grade_homework(3, 3, 100, 'Сам себе');
        RAISE EXCEPTION 'FAIL S14: ученик выставил оценку';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'OK   S14: ученику запрещён вызов sp_grade_homework  ->  %', SQLERRM;
    END;
END $$;
RESET ROLE;

SET LOCAL ROLE os_parent;
SELECT set_config('app.user_id', '7', true);
DO $$
BEGIN
    IF (SELECT COUNT(*) FROM payments) <> 1 OR (SELECT COUNT(*) FROM homework_submissions) <> 2
       OR (SELECT COUNT(*) FROM v_my_children) <> 1 THEN
        RAISE EXCEPTION 'FAIL S15: родитель';
    END IF;
    RAISE NOTICE 'OK   S15: родитель видит платежи и задания только своего ребёнка';
END $$;
RESET ROLE;

SET LOCAL ROLE os_teacher;
SELECT set_config('app.user_id', '3', true);
DO $$
DECLARE
    v_rows INTEGER;
BEGIN
    IF (SELECT COUNT(*) FROM homework_submissions) <> 3 THEN RAISE EXCEPTION 'FAIL S16: RLS teacher 3'; END IF;
    UPDATE lessons SET video_url = 'https://video.school.ru/hack' WHERE id = 4;   -- урок преподавателя 4
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows <> 0 THEN RAISE EXCEPTION 'FAIL S16: изменён чужой урок'; END IF;
    UPDATE lessons SET video_url = 'https://video.school.ru/l3' WHERE id = 3;     -- свой урок
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows <> 1 THEN RAISE EXCEPTION 'FAIL S16: не изменён свой урок'; END IF;
    RAISE NOTICE 'OK   S16: преподаватель видит работы и изменяет только свои уроки (RLS)';
END $$;
SELECT set_config('app.user_id', '4', true);
DO $$
BEGIN
    IF (SELECT COUNT(*) FROM homework_submissions) <> 0 THEN RAISE EXCEPTION 'FAIL S16: RLS teacher 4'; END IF;
    RAISE NOTICE 'OK   S16: преподаватель 4 не видит работы по урокам преподавателя 3';
END $$;
RESET ROLE;

SELECT set_config('test.payments_total', (SELECT COUNT(*) FROM payments)::TEXT, true);
SET LOCAL ROLE os_methodist;
DO $$
BEGIN
    -- методист видит все платежи школы (RLS не ограничивает)
    IF (SELECT COUNT(*) FROM payments) <> current_setting('test.payments_total')::BIGINT THEN
        RAISE EXCEPTION 'FAIL S17';
    END IF;
    BEGIN
        DELETE FROM courses WHERE id = 2;
        RAISE EXCEPTION 'FAIL S17: методист удалил курс';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'OK   S17: методисту запрещено удаление курсов  ->  %', SQLERRM;
    END;
END $$;
RESET ROLE;

SET LOCAL ROLE os_admin;
SELECT set_config('app.user_id', '1', true);
DO $$
BEGIN
    PERFORM email, phone FROM users;
    BEGIN
        PERFORM password_hash FROM users;
        RAISE EXCEPTION 'FAIL S18: администратор прочитал хеши паролей';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'OK   S18: администратору недоступен столбец password_hash (привилегии столбцов)';
    END;
    BEGIN
        DELETE FROM audit_log;
        RAISE EXCEPTION 'FAIL S18: администратор очистил журнал';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'OK   S18: администратору запрещено удаление записей аудита';
    END;
    IF (fn_admin_dashboard(1) ->> 'users_total')::INT < 7 THEN RAISE EXCEPTION 'FAIL S18: dashboard'; END IF;
    RAISE NOTICE 'OK   S18: панель администратора работает под ролью os_admin через API';
END $$;
RESET ROLE;

-- =====================================================================
-- 5. Журнал аудита
-- =====================================================================
SELECT set_config('app.user_id', '1', true);
UPDATE courses SET price = 16000 WHERE id = 1;
SELECT pg_temp.assert_true(
    (SELECT user_id = 1 AND old_data ->> 'price' = '15000.00' AND new_data ->> 'price' = '16000.00'
            AND NOT new_data ? 'title' AND db_user IS NOT NULL
     FROM audit_log WHERE action = 'ROW_UPDATE' AND entity_type = 'courses' AND entity_id = 1
     ORDER BY id DESC LIMIT 1),
    'S19: изменение курса записано с пользователем и значениями «до/после» (только изменённые поля)');
SELECT pg_temp.assert_true(
    NOT EXISTS (SELECT 1 FROM audit_log
                WHERE COALESCE(old_data::TEXT, '') || COALESCE(new_data::TEXT, '') LIKE '%$2a$%'),
    'S20: хеши паролей не попадают в журнал аудита');
SELECT pg_temp.expect_error($q$UPDATE audit_log SET action = 'X' WHERE id = 1$q$,
    'защищён от изменения', 'S21: изменение записи аудита запрещено даже владельцу');
SELECT pg_temp.expect_error($q$DELETE FROM audit_log$q$,
    'защищён от изменения', 'S21: удаление записей аудита запрещено');
SELECT pg_temp.expect_error($q$TRUNCATE audit_log$q$,
    'защищён от изменения', 'S21: TRUNCATE журнала аудита запрещён');

-- =====================================================================
-- 6. Архивирование
-- =====================================================================
SELECT pg_temp.expect_error($q$CALL sp_archive_teacher(3, 1, 'Увольнение', NULL, NULL)$q$,
    'укажите преподавателя-замену', 'S22: архивирование преподавателя с уроками без замены');
CALL sp_archive_teacher(3, 1, 'Увольнение по собственному желанию', 4, NULL);
SELECT pg_temp.assert_true(
    (SELECT NOT is_active FROM users WHERE id = 3)
    AND NOT fn_has_role(3, 'teacher')
    AND (SELECT teacher_id = 4 FROM lessons WHERE id = 3)
    AND (SELECT teacher_id = 3 FROM lessons WHERE id = 1)
    AND (SELECT lessons_total = 3 AND lessons_transferred = 1 FROM archive.teachers WHERE user_id = 3),
    'S22: преподаватель в архиве — будущий урок передан замене, история сохранена, вход закрыт');
SELECT pg_temp.assert_true(
    (SELECT status = 'inactive' FROM fn_authenticate('teacher1@school.ru', 'Teacher1#2026')),
    'S22: архивный преподаватель не может войти');
CALL sp_restore_teacher(3, 1);
SELECT pg_temp.assert_true(fn_has_role(3, 'teacher'), 'S22: восстановление преподавателя из архива');

UPDATE study_plans SET archived_at = now() WHERE id = 2;
SELECT pg_temp.assert_true(
    (SELECT jsonb_typeof(snapshot -> 'courses') = 'array' FROM archive.study_plan_snapshots WHERE study_plan_id = 2),
    'S23: при архивировании учебного плана сохранён снимок с курсами и уроками');

INSERT INTO audit_log (user_id, action, entity_type, changed_at)
VALUES (1, 'OLD_EVENT', 'test', now() - INTERVAL '400 days'),
       (1, 'OLD_EVENT', 'test', now() - INTERVAL '500 days');
DO $$
DECLARE
    v_rep JSONB;
BEGIN
    CALL sp_run_archive_policy(1, 1, v_rep);
    IF (v_rep ->> 'audit_log')::INT <> 2 OR NOT v_rep ? 'courses' THEN
        RAISE EXCEPTION 'FAIL S24: отчёт %', v_rep;
    END IF;
    RAISE NOTICE 'OK   S24: политика хранения применена: %', v_rep;
END $$;
SELECT pg_temp.assert_true(
    (SELECT COUNT(*) = 2 FROM archive.audit_log WHERE action = 'OLD_EVENT')
    AND NOT EXISTS (SELECT 1 FROM audit_log WHERE action = 'OLD_EVENT'),
    'S24: записи журнала старше 365 дней перенесены в archive.audit_log');
SELECT pg_temp.expect_error($q$DELETE FROM audit_log WHERE action = 'RUN_ARCHIVE_POLICY'$q$,
    'защищён от изменения', 'S24: после архивации защита журнала снова действует');

-- =====================================================================
-- 7. API панели администратора
-- =====================================================================
SELECT pg_temp.expect_error($q$SELECT fn_admin_dashboard(5)$q$,
    'только администратору', 'S25: API панели недоступно не администратору');
SELECT pg_temp.expect_error($q$CALL sp_admin_set_active(1, 1, FALSE, 'тест')$q$,
    'собственную', 'S26: нельзя заблокировать самого себя');
SELECT pg_temp.expect_error($q$CALL sp_admin_revoke_role(1, 1, 'admin')$q$,
    'самого себя', 'S26: нельзя снять с себя роль администратора');
SELECT pg_temp.expect_error(
    $q$SELECT fn_admin_create_user(1, 'new.teacher@school.ru', 'Новиков Олег Петрович', 'weak', NULL, ARRAY['teacher'])$q$,
    'не менее 8', 'S27: создание пользователя со слабым паролем');

SELECT fn_admin_create_user(1, 'new.teacher@school.ru', 'Новиков Олег Петрович', 'Teacher#2027',
                            '+7 912 000-11-22', ARRAY['teacher']) AS new_teacher_id \gset
SELECT pg_temp.assert_true(
    fn_has_role(:new_teacher_id, 'teacher')
    AND (SELECT phone = '+7912*****22' FROM users WHERE id = :new_teacher_id),
    'S27: администратор создал преподавателя (пароль захеширован, телефон зашифрован)');
SELECT pg_temp.expect_error(format('CALL sp_admin_set_active(1, %s, FALSE, %L)', :new_teacher_id, ''),
    'причину блокировки', 'S28: блокировка без причины');
CALL sp_admin_set_active(1, :new_teacher_id, FALSE, 'Нарушение правил');
SELECT pg_temp.assert_true(
    (SELECT status = 'inactive' FROM fn_authenticate('new.teacher@school.ru', 'Teacher#2027')),
    'S28: заблокированный пользователь не может войти');
CALL sp_admin_set_active(1, :new_teacher_id, TRUE, NULL);
CALL sp_admin_reset_password(1, :new_teacher_id, 'Reset#2028');
SELECT pg_temp.assert_true(
    (SELECT status = 'ok' FROM fn_authenticate('new.teacher@school.ru', 'Reset#2028')),
    'S29: разблокировка и сброс пароля администратором');
SELECT pg_temp.expect_error(format('CALL sp_admin_revoke_role(1, %s, %L)', :new_teacher_id, 'teacher'),
    'хотя бы одна роль', 'S30: нельзя оставить пользователя без ролей');
CALL sp_admin_grant_role(1, :new_teacher_id, 'methodist');
CALL sp_admin_revoke_role(1, :new_teacher_id, 'teacher');
SELECT pg_temp.assert_true(
    fn_has_role(:new_teacher_id, 'methodist') AND NOT fn_has_role(:new_teacher_id, 'teacher')
    AND EXISTS (SELECT 1 FROM audit_log WHERE action = 'REVOKE_ROLE' AND entity_id = :new_teacher_id),
    'S30: назначение и снятие ролей с записью в аудит');

CALL sp_admin_unlock(1, 5);
SELECT pg_temp.assert_true(
    (SELECT failed_logins = 0 AND locked_until IS NULL FROM users WHERE id = 5),
    'S31: администратор снял блокировку после подбора пароля');

CALL sp_register_backup(1, 'backup', 'online_school_test.dump', 123456, repeat('a', 64), 'success', now());
SELECT pg_temp.assert_true(
    (fn_admin_dashboard(1) -> 'last_backup' ->> 'file_name') = 'online_school_test.dump',
    'S32: резервная копия зарегистрирована и видна на главной странице панели');
SELECT pg_temp.assert_true(
    (SELECT COUNT(*) >= 20 FROM fn_admin_privileges(1))
    AND (SELECT COUNT(*) >= 9 FROM fn_admin_rls_policies(1))
    AND (SELECT COUNT(*) = 5 FROM fn_admin_roles(1)),
    'S33: матрица привилегий ролей СУБД и политики RLS доступны панели');

-- =====================================================================
-- 8. Мониторинг
-- =====================================================================
SELECT pg_temp.assert_true((SELECT COUNT(*) = 8 FROM fn_db_health()),
    'S34: показатели здоровья БД (8 метрик)');
SELECT pg_temp.assert_true((SELECT COUNT(*) >= 0 FROM fn_slow_queries(0, 5)),
    'S34: отчёт о медленных запросах (pg_stat_statements)');
SELECT pg_temp.assert_true((SELECT COUNT(*) >= 13 FROM fn_table_stats()),
    'S34: статистика таблиц');

ROLLBACK;
