-- =====================================================================
-- Платформа онлайн-школы — НЕДЕЛЯ 6. Файл 4 из 6
-- Политика архивирования и доступ к архиву
--
--  * отдельная схема archive: оперативные таблицы не разрастаются,
--    доступ к архиву выдаётся отдельно (администратор, методист);
--  * archive.audit_log — перенос старых записей журнала аудита;
--  * archive.study_plan_snapshots — снимок учебного плана с курсами и
--    уроками в момент архивирования (сохраняется автоматически триггером);
--  * archive.teachers — архивирование преподавателя: снимок карточки и
--    нагрузки, передача будущих уроков замене, деактивация учётной записи;
--  * archive.policies — настраиваемые сроки хранения, sp_run_archive_policy
--    применяет их (ручной запуск из панели или планировщиком).
-- =====================================================================

CREATE SCHEMA IF NOT EXISTS archive;
REVOKE ALL ON SCHEMA archive FROM PUBLIC;
GRANT USAGE ON SCHEMA archive TO school_admin, school_methodist, school_backup;

-- ---------------------------------------------------------------------
-- 1. Архивные таблицы
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS archive.audit_log (
    id          INTEGER PRIMARY KEY,
    user_id     INTEGER,
    action      VARCHAR(100) NOT NULL,
    changed_at  TIMESTAMPTZ  NOT NULL,
    entity_type VARCHAR(50)  NOT NULL,
    entity_id   INTEGER,
    old_data    JSONB,
    new_data    JSONB,
    db_user     TEXT,
    client_addr INET,
    txid        BIGINT,
    archived_at TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_arch_audit_changed ON archive.audit_log (changed_at);
COMMENT ON TABLE archive.audit_log IS 'Архив журнала аудита (записи старше срока хранения)';

CREATE TABLE IF NOT EXISTS archive.study_plan_snapshots (
    id            SERIAL PRIMARY KEY,
    study_plan_id INTEGER      NOT NULL,
    title         VARCHAR(200) NOT NULL,
    snapshot      JSONB        NOT NULL,
    archived_at   TIMESTAMPTZ  NOT NULL DEFAULT now(),
    archived_by   INTEGER
);
COMMENT ON TABLE archive.study_plan_snapshots IS 'Снимки учебных планов на момент архивирования';

CREATE TABLE IF NOT EXISTS archive.teachers (
    id                  SERIAL PRIMARY KEY,
    user_id             INTEGER      NOT NULL,
    full_name           VARCHAR(200) NOT NULL,
    email               VARCHAR(255) NOT NULL,
    lessons_total       INTEGER      NOT NULL,
    lessons_transferred INTEGER      NOT NULL DEFAULT 0,
    replacement_id      INTEGER,
    workload            JSONB        NOT NULL,
    reason              VARCHAR(500) NOT NULL,
    archived_by         INTEGER      NOT NULL,
    archived_at         TIMESTAMPTZ  NOT NULL DEFAULT now(),
    restored_at         TIMESTAMPTZ
);
COMMENT ON TABLE archive.teachers IS 'Архив преподавателей (уволенные/выбывшие)';

CREATE TABLE IF NOT EXISTS archive.policies (
    entity      VARCHAR(50) PRIMARY KEY,
    description VARCHAR(300) NOT NULL,
    retain_days INTEGER      NOT NULL,
    is_enabled  BOOLEAN      NOT NULL DEFAULT TRUE,
    last_run_at TIMESTAMPTZ,
    last_rows   INTEGER,
    CONSTRAINT chk_policy_days CHECK (retain_days BETWEEN 1 AND 3650)
);
COMMENT ON TABLE archive.policies IS 'Политики хранения данных (сроки и признак включения)';

INSERT INTO archive.policies (entity, description, retain_days) VALUES
    ('audit_log', 'Перенос записей журнала аудита старше срока в archive.audit_log', 365),
    ('courses',   'Перевод в статус archived опубликованных курсов без активных учеников и без уроков за срок', 180)
ON CONFLICT (entity) DO NOTHING;

GRANT SELECT ON ALL TABLES IN SCHEMA archive TO school_admin, school_methodist;
GRANT UPDATE (retain_days, is_enabled) ON archive.policies TO school_admin;

-- ---------------------------------------------------------------------
-- 2. Автоматический снимок учебного плана при архивировании
--    (sp_archive_study_plan недели 4 проставляет archived_at)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION trg_fn_study_plan_snapshot()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, archive, pg_temp
AS $$
BEGIN
    IF OLD.archived_at IS NULL AND NEW.archived_at IS NOT NULL THEN
        INSERT INTO archive.study_plan_snapshots (study_plan_id, title, snapshot, archived_by)
        SELECT NEW.id, NEW.title,
               jsonb_build_object(
                   'plan', to_jsonb(NEW),
                   'courses', COALESCE((
                       SELECT jsonb_agg(to_jsonb(c) || jsonb_build_object(
                                  'lessons', (SELECT COALESCE(jsonb_agg(to_jsonb(l) ORDER BY l.id), '[]')
                                              FROM lessons l WHERE l.course_id = c.id),
                                  'enrollments', (SELECT COUNT(*) FROM enrollments e WHERE e.course_id = c.id))
                              ORDER BY c.id)
                       FROM courses c WHERE c.study_plan_id = NEW.id), '[]')),
               fn_app_user_id();
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_study_plan_snapshot ON study_plans;
CREATE TRIGGER trg_study_plan_snapshot
    AFTER UPDATE OF archived_at ON study_plans
    FOR EACH ROW EXECUTE FUNCTION trg_fn_study_plan_snapshot();

-- ---------------------------------------------------------------------
-- 3. sp_archive_teacher — архивирование преподавателя (администратор)
--    * будущие (planned) уроки передаются преподавателю-замене;
--      без замены операция невозможна, если такие уроки есть;
--    * проведённые уроки остаются за архивным преподавателем (история);
--    * учётная запись деактивируется (вход и fn_has_role — запрещены),
--      роли сохраняются для возможного восстановления.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_archive_teacher(
    p_teacher_id     INTEGER,
    p_actor_id       INTEGER,
    p_reason         VARCHAR,
    p_replacement_id INTEGER DEFAULT NULL,
    INOUT p_transferred INTEGER DEFAULT NULL
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, archive, pg_temp
AS $$
DECLARE
    v_u        users%ROWTYPE;
    v_planned  INTEGER;
    v_total    INTEGER;
    v_workload JSONB;
    v_arch_id  INTEGER;
BEGIN
    IF NOT fn_has_role(p_actor_id, 'admin') THEN
        RAISE EXCEPTION 'Архивировать преподавателя может только администратор';
    END IF;
    IF p_reason IS NULL OR btrim(p_reason) = '' THEN
        RAISE EXCEPTION 'Укажите причину архивирования';
    END IF;

    SELECT * INTO v_u FROM users WHERE id = p_teacher_id FOR UPDATE;
    IF NOT FOUND OR NOT fn_has_role(p_teacher_id, 'teacher') THEN
        RAISE EXCEPTION 'Пользователь % не является активным преподавателем', p_teacher_id;
    END IF;

    SELECT COUNT(*), COUNT(*) FILTER (WHERE status IN ('planned', 'live'))
    INTO v_total, v_planned
    FROM lessons WHERE teacher_id = p_teacher_id;

    IF v_planned > 0 THEN
        IF p_replacement_id IS NULL THEN
            RAISE EXCEPTION 'У преподавателя % запланировано уроков: % — укажите преподавателя-замену',
                p_teacher_id, v_planned;
        ELSIF p_replacement_id = p_teacher_id OR NOT fn_has_role(p_replacement_id, 'teacher') THEN
            RAISE EXCEPTION 'Замена % не является активным преподавателем', p_replacement_id;
        END IF;
    END IF;

    SELECT jsonb_build_object(
               'courses', COALESCE(jsonb_agg(DISTINCT c.title), '[]'),
               'lessons', COALESCE(jsonb_agg(jsonb_build_object('id', l.id, 'title', l.title,
                                   'status', l.status, 'scheduled_at', l.scheduled_at) ORDER BY l.id), '[]'),
               'graded_homework', (SELECT COUNT(*) FROM homework_submissions hs
                                   JOIN lessons l2 ON l2.id = hs.lesson_id
                                   WHERE l2.teacher_id = p_teacher_id AND hs.status = 'graded'))
    INTO v_workload
    FROM lessons l JOIN courses c ON c.id = l.course_id
    WHERE l.teacher_id = p_teacher_id;

    UPDATE lessons SET teacher_id = p_replacement_id
    WHERE teacher_id = p_teacher_id AND status IN ('planned', 'live');
    GET DIAGNOSTICS p_transferred = ROW_COUNT;

    INSERT INTO archive.teachers (user_id, full_name, email, lessons_total, lessons_transferred,
                                  replacement_id, workload, reason, archived_by)
    VALUES (v_u.id, v_u.full_name, v_u.email, v_total, p_transferred,
            CASE WHEN p_transferred > 0 THEN p_replacement_id END,
            COALESCE(v_workload, '{}'), btrim(p_reason), p_actor_id)
    RETURNING id INTO v_arch_id;

    UPDATE users SET is_active = FALSE WHERE id = p_teacher_id;

    INSERT INTO audit_log (user_id, action, entity_type, entity_id, new_data)
    VALUES (p_actor_id, 'ARCHIVE_TEACHER', 'users', p_teacher_id,
            jsonb_build_object('archive_id', v_arch_id, 'transferred', p_transferred,
                               'replacement_id', p_replacement_id, 'reason', btrim(p_reason)));
END;
$$;

-- Восстановление преподавателя из архива
CREATE OR REPLACE PROCEDURE sp_restore_teacher(p_teacher_id INTEGER, p_actor_id INTEGER)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, archive, pg_temp
AS $$
BEGIN
    IF NOT fn_has_role(p_actor_id, 'admin') THEN
        RAISE EXCEPTION 'Восстанавливать преподавателя может только администратор';
    END IF;
    UPDATE archive.teachers SET restored_at = now()
    WHERE user_id = p_teacher_id AND restored_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Преподаватель % не найден в архиве', p_teacher_id;
    END IF;
    UPDATE users SET is_active = TRUE, failed_logins = 0, locked_until = NULL WHERE id = p_teacher_id;
    INSERT INTO audit_log (user_id, action, entity_type, entity_id)
    VALUES (p_actor_id, 'RESTORE_TEACHER', 'users', p_teacher_id);
END;
$$;

-- ---------------------------------------------------------------------
-- 4. sp_run_archive_policy — применение политик хранения.
--    Выполняется одной транзакцией (SECURITY DEFINER не допускает COMMIT
--    внутри процедуры), перенос журнала — пакетами по p_batch_size строк,
--    чтобы каждая команда обрабатывала ограниченный объём данных.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_run_archive_policy(
    p_actor_id   INTEGER,
    p_batch_size INTEGER DEFAULT 1000,
    INOUT p_report JSONB DEFAULT NULL
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, archive, pg_temp
AS $$
DECLARE
    v_pol    archive.policies%ROWTYPE;
    v_rows   INTEGER;
    v_total  INTEGER;
BEGIN
    IF NOT fn_has_role(p_actor_id, 'admin') THEN
        RAISE EXCEPTION 'Запуск политики архивирования доступен только администратору';
    END IF;
    p_report := '{}'::jsonb;

    FOR v_pol IN SELECT * FROM archive.policies WHERE is_enabled ORDER BY entity FOR UPDATE LOOP
        v_total := 0;

        IF v_pol.entity = 'audit_log' THEN
            PERFORM set_config('app.audit_maintenance', 'on', true);   -- до конца транзакции
            LOOP
                WITH moved AS (
                    DELETE FROM public.audit_log
                    WHERE id IN (SELECT id FROM public.audit_log
                                 WHERE changed_at < now() - make_interval(days => v_pol.retain_days)
                                 ORDER BY id LIMIT p_batch_size)
                    RETURNING *
                )
                INSERT INTO archive.audit_log (id, user_id, action, changed_at, entity_type, entity_id,
                                               old_data, new_data, db_user, client_addr, txid)
                SELECT id, user_id, action, changed_at, entity_type, entity_id,
                       old_data, new_data, db_user, client_addr, txid
                FROM moved;
                GET DIAGNOSTICS v_rows = ROW_COUNT;
                EXIT WHEN v_rows = 0;
                v_total := v_total + v_rows;
            END LOOP;
            PERFORM set_config('app.audit_maintenance', 'off', true);

        ELSIF v_pol.entity = 'courses' THEN
            UPDATE courses c SET status = 'archived'
            WHERE c.status = 'published'
              AND NOT EXISTS (SELECT 1 FROM enrollments e
                              WHERE e.course_id = c.id AND e.status IN ('active', 'suspended'))
              AND NOT EXISTS (SELECT 1 FROM lessons l
                              WHERE l.course_id = c.id
                                AND (l.scheduled_at IS NULL
                                     OR l.scheduled_at >= now() - make_interval(days => v_pol.retain_days)));
            GET DIAGNOSTICS v_total = ROW_COUNT;
        END IF;

        UPDATE archive.policies SET last_run_at = now(), last_rows = v_total WHERE entity = v_pol.entity;
        p_report := p_report || jsonb_build_object(v_pol.entity, v_total);
    END LOOP;

    INSERT INTO audit_log (user_id, action, entity_type, entity_id, new_data)
    VALUES (p_actor_id, 'RUN_ARCHIVE_POLICY', 'archive', NULL, p_report);
END;
$$;

-- Сводка по архиву для панели
CREATE OR REPLACE FUNCTION fn_archive_summary()
RETURNS TABLE (object_name TEXT, rows_count BIGINT, last_archived TIMESTAMPTZ)
LANGUAGE sql STABLE
SECURITY DEFINER
SET search_path = public, archive, pg_temp
AS $$
    SELECT 'archive.audit_log', COUNT(*), MAX(archived_at) FROM archive.audit_log
    UNION ALL
    SELECT 'archive.study_plan_snapshots', COUNT(*), MAX(archived_at) FROM archive.study_plan_snapshots
    UNION ALL
    SELECT 'archive.teachers', COUNT(*), MAX(archived_at) FROM archive.teachers;
$$;

GRANT EXECUTE ON PROCEDURE sp_archive_teacher(INTEGER, INTEGER, VARCHAR, INTEGER, INTEGER),
                           sp_restore_teacher(INTEGER, INTEGER),
                           sp_run_archive_policy(INTEGER, INTEGER, JSONB)
      TO school_admin;
GRANT EXECUTE ON FUNCTION fn_archive_summary() TO school_admin, school_methodist;
