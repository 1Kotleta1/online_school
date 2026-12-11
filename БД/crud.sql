-- =====================================================================
-- Платформа онлайн-школы — серверная логика: CRUD-операции (PostgreSQL)
-- Функции создания, чтения, изменения и удаления записей
-- Порядок запуска: schema.sql -> seed.sql -> crud.sql -> views.sql -> procedures.sql
-- =====================================================================
-- ---------------------------------------------------------------------
-- users: пользователи

-- ---------------------------------------------------------------------
-- Создание пользователя, возвращает id новой записи
CREATE OR REPLACE FUNCTION fn_users_create(
    p_email         VARCHAR,
    p_password_hash VARCHAR,
    p_full_name     VARCHAR,
    p_phone         VARCHAR DEFAULT NULL,
    p_preferences   JSONB   DEFAULT '{}'::jsonb
) RETURNS INTEGER
LANGUAGE plpgsql AS $$
DECLARE
    v_id INTEGER;
BEGIN
    IF EXISTS (SELECT 1 FROM users WHERE LOWER(email) = LOWER(p_email)) THEN
        RAISE EXCEPTION 'Пользователь с email % уже существует', p_email;
    END IF;
    INSERT INTO users (email, password_hash, full_name, phone, preferences_json)
    VALUES (LOWER(TRIM(p_email)), p_password_hash, TRIM(p_full_name), p_phone,
            COALESCE(p_preferences, '{}'::jsonb))
    RETURNING id INTO v_id;
    RETURN v_id;
END;
$$;
-- Чтение пользователя по id (без хэша пароля); NULL — все пользователи
CREATE OR REPLACE FUNCTION fn_users_get(p_id INTEGER DEFAULT NULL)
RETURNS TABLE (
    id               INTEGER,
    email            VARCHAR,
    full_name        VARCHAR,
    phone            VARCHAR,
    preferences_json JSONB,
    is_active        BOOLEAN,
    created_at       TIMESTAMPTZ
)
LANGUAGE sql STABLE AS $$
    SELECT u.id, u.email, u.full_name, u.phone, u.preferences_json, u.is_active, u.created_at
    FROM users u
    WHERE p_id IS NULL OR u.id = p_id
    ORDER BY u.id;
$$;
-- Изменение данных пользователя; NULL в параметре — поле не меняется
CREATE OR REPLACE FUNCTION fn_users_update(
    p_id          INTEGER,
    p_full_name   VARCHAR DEFAULT NULL,
    p_phone       VARCHAR DEFAULT NULL,
    p_preferences JSONB   DEFAULT NULL
) RETURNS VOID
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE users
    SET full_name        = COALESCE(TRIM(p_full_name), full_name),
        phone            = COALESCE(p_phone, phone),
        preferences_json = COALESCE(p_preferences, preferences_json)
    WHERE id = p_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Пользователь с id % не найден', p_id;
    END IF;
END;
$$;
-- Удаление пользователя: логическое (блокировка учётной записи),
-- т.к. на пользователя ссылаются зачисления, платежи и сертификаты
CREATE OR REPLACE FUNCTION fn_users_delete(p_id INTEGER)
RETURNS VOID
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE users SET is_active = FALSE WHERE id = p_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Пользователь с id % не найден', p_id;
    END IF;
END;
$$;

-- ---------------------------------------------------------------------
-- study_plans: учебные планы

-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_study_plans_create(
    p_title        VARCHAR,
    p_discipline   VARCHAR,
    p_methodist_id INTEGER,
    p_criteria     JSONB DEFAULT '{}'::jsonb
) RETURNS INTEGER
LANGUAGE plpgsql AS $$
DECLARE
    v_id INTEGER;
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM user_roles ur JOIN roles r ON r.id = ur.role_id
        WHERE ur.user_id = p_methodist_id AND r.code = 'methodist'
    ) THEN
        RAISE EXCEPTION 'Пользователь % не является методистом', p_methodist_id;
    END IF;
    INSERT INTO study_plans (title, discipline, methodist_id, criteria_json)
    VALUES (TRIM(p_title), TRIM(p_discipline), p_methodist_id, COALESCE(p_criteria, '{}'::jsonb))
    RETURNING id INTO v_id;
    RETURN v_id;
END;
$$;
CREATE OR REPLACE FUNCTION fn_study_plans_get(p_id INTEGER DEFAULT NULL)
RETURNS SETOF study_plans
LANGUAGE sql STABLE AS $$
    SELECT * FROM study_plans
    WHERE p_id IS NULL OR id = p_id
    ORDER BY id;
$$;
CREATE OR REPLACE FUNCTION fn_study_plans_update(
    p_id         INTEGER,
    p_title      VARCHAR DEFAULT NULL,
    p_discipline VARCHAR DEFAULT NULL,
    p_criteria   JSONB   DEFAULT NULL
) RETURNS VOID
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE study_plans
    SET title         = COALESCE(TRIM(p_title), title),
        discipline    = COALESCE(TRIM(p_discipline), discipline),
        criteria_json = COALESCE(p_criteria, criteria_json)
    WHERE id = p_id AND archived_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Учебный план % не найден или находится в архиве', p_id;
    END IF;
END;
$$;
-- Удаление плана допускается только при отсутствии курсов (FK RESTRICT)
CREATE OR REPLACE FUNCTION fn_study_plans_delete(p_id INTEGER)
RETURNS VOID
LANGUAGE plpgsql AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM courses WHERE study_plan_id = p_id) THEN
        RAISE EXCEPTION 'Учебный план % содержит курсы — используйте архивирование', p_id;
    END IF;
    DELETE FROM study_plans WHERE id = p_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Учебный план % не найден', p_id;
    END IF;
END;
$$;

-- ---------------------------------------------------------------------
-- courses: курсы

-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_courses_create(
    p_study_plan_id  INTEGER,
    p_title          VARCHAR,
    p_price          NUMERIC DEFAULT 0,
    p_loyalty_points INTEGER DEFAULT 0
) RETURNS INTEGER
LANGUAGE plpgsql AS $$
DECLARE
    v_id INTEGER;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM study_plans WHERE id = p_study_plan_id AND archived_at IS NULL) THEN
        RAISE EXCEPTION 'Учебный план % не найден или находится в архиве', p_study_plan_id;
    END IF;
    INSERT INTO courses (study_plan_id, title, price, loyalty_points, status)
    VALUES (p_study_plan_id, TRIM(p_title), p_price, p_loyalty_points, 'draft')
    RETURNING id INTO v_id;
    RETURN v_id;
END;
$$;
-- Чтение курсов с фильтром по статусу (NULL — все статусы)
CREATE OR REPLACE FUNCTION fn_courses_get(
    p_id     INTEGER DEFAULT NULL,
    p_status VARCHAR DEFAULT NULL
) RETURNS SETOF courses
LANGUAGE sql STABLE AS $$
    SELECT * FROM courses
    WHERE (p_id IS NULL OR id = p_id)
      AND (p_status IS NULL OR status = p_status)
    ORDER BY id;
$$;
CREATE OR REPLACE FUNCTION fn_courses_update(
    p_id             INTEGER,
    p_title          VARCHAR DEFAULT NULL,
    p_price          NUMERIC DEFAULT NULL,
    p_loyalty_points INTEGER DEFAULT NULL,
    p_status         VARCHAR DEFAULT NULL
) RETURNS VOID
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE courses
    SET title          = COALESCE(TRIM(p_title), title),
        price          = COALESCE(p_price, price),
        loyalty_points = COALESCE(p_loyalty_points, loyalty_points),
        status         = COALESCE(p_status, status)
    WHERE id = p_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Курс % не найден', p_id;
    END IF;
END;
$$;
-- Курс с зачислениями физически не удаляется, а переводится в архив
CREATE OR REPLACE FUNCTION fn_courses_delete(p_id INTEGER)
RETURNS VOID
LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM courses WHERE id = p_id) THEN
        RAISE EXCEPTION 'Курс % не найден', p_id;
    END IF;
    IF EXISTS (SELECT 1 FROM enrollments WHERE course_id = p_id) THEN
        UPDATE courses SET status = 'archived' WHERE id = p_id;
    ELSE
        DELETE FROM courses WHERE id = p_id;   -- уроки удаляются каскадно
    END IF;
END;
$$;

-- ---------------------------------------------------------------------
-- lessons: уроки

-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_lessons_create(
    p_course_id    INTEGER,
    p_teacher_id   INTEGER,
    p_title        VARCHAR,
    p_scheduled_at TIMESTAMPTZ DEFAULT NULL,
    p_video_url    VARCHAR     DEFAULT NULL
) RETURNS INTEGER
LANGUAGE plpgsql AS $$
DECLARE
    v_id INTEGER;
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM user_roles ur JOIN roles r ON r.id = ur.role_id
        WHERE ur.user_id = p_teacher_id AND r.code = 'teacher'
    ) THEN
        RAISE EXCEPTION 'Пользователь % не является преподавателем', p_teacher_id;
    END IF;
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at)
    VALUES (p_course_id, p_teacher_id, TRIM(p_title), p_video_url, p_scheduled_at)
    RETURNING id INTO v_id;
    RETURN v_id;
END;
$$;
-- Чтение уроков курса (NULL — уроки всех курсов)
CREATE OR REPLACE FUNCTION fn_lessons_get(p_course_id INTEGER DEFAULT NULL)
RETURNS SETOF lessons
LANGUAGE sql STABLE AS $$
    SELECT * FROM lessons
    WHERE p_course_id IS NULL OR course_id = p_course_id
    ORDER BY scheduled_at NULLS LAST, id;
$$;
CREATE OR REPLACE FUNCTION fn_lessons_update(
    p_id           INTEGER,
    p_title        VARCHAR     DEFAULT NULL,
    p_scheduled_at TIMESTAMPTZ DEFAULT NULL,
    p_video_url    VARCHAR     DEFAULT NULL,
    p_status       VARCHAR     DEFAULT NULL
) RETURNS VOID
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE lessons
    SET title        = COALESCE(TRIM(p_title), title),
        scheduled_at = COALESCE(p_scheduled_at, scheduled_at),
        video_url    = COALESCE(p_video_url, video_url),
        status       = COALESCE(p_status, status)
    WHERE id = p_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Урок % не найден', p_id;
    END IF;
END;
$$;
-- Урок с выданными домашними заданиями не удаляется, а отменяется
CREATE OR REPLACE FUNCTION fn_lessons_delete(p_id INTEGER)
RETURNS VOID
LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lessons WHERE id = p_id) THEN
        RAISE EXCEPTION 'Урок % не найден', p_id;
    END IF;
    IF EXISTS (SELECT 1 FROM homework_submissions WHERE lesson_id = p_id) THEN
        UPDATE lessons SET status = 'cancelled' WHERE id = p_id;
    ELSE
        DELETE FROM lessons WHERE id = p_id;
    END IF;
END;
$$;

-- ---------------------------------------------------------------------
-- enrollments: зачисления

-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_enrollments_create(
    p_student_id INTEGER,
    p_course_id  INTEGER,
    p_group_name VARCHAR DEFAULT NULL
) RETURNS INTEGER
LANGUAGE plpgsql AS $$
DECLARE
    v_id INTEGER;
BEGIN
    INSERT INTO enrollments (student_user_id, course_id, group_name)
    VALUES (p_student_id, p_course_id, p_group_name)
    RETURNING id INTO v_id;
    RETURN v_id;
EXCEPTION
    WHEN unique_violation THEN
        RAISE EXCEPTION 'Ученик % уже зачислен на курс %', p_student_id, p_course_id;
END;
$$;
-- Чтение зачислений ученика (NULL — все зачисления)
CREATE OR REPLACE FUNCTION fn_enrollments_get(p_student_id INTEGER DEFAULT NULL)
RETURNS SETOF enrollments
LANGUAGE sql STABLE AS $$
    SELECT * FROM enrollments
    WHERE p_student_id IS NULL OR student_user_id = p_student_id
    ORDER BY id;
$$;
CREATE OR REPLACE FUNCTION fn_enrollments_update(
    p_id         INTEGER,
    p_status     VARCHAR DEFAULT NULL,
    p_group_name VARCHAR DEFAULT NULL
) RETURNS VOID
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE enrollments
    SET status     = COALESCE(p_status, status),
        group_name = COALESCE(p_group_name, group_name)
    WHERE id = p_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Зачисление % не найдено', p_id;
    END IF;
END;
$$;
-- Зачисление с платежами не удаляется, а переводится в статус «отчислен»
CREATE OR REPLACE FUNCTION fn_enrollments_delete(p_id INTEGER)
RETURNS VOID
LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM enrollments WHERE id = p_id) THEN
        RAISE EXCEPTION 'Зачисление % не найдено', p_id;
    END IF;
    IF EXISTS (SELECT 1 FROM payments WHERE enrollment_id = p_id) THEN
        UPDATE enrollments SET status = 'dropped' WHERE id = p_id;
    ELSE
        DELETE FROM enrollments WHERE id = p_id;
    END IF;
END;
$$;
