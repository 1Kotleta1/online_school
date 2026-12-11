-- =====================================================================
-- Платформа онлайн-школы — НЕДЕЛЯ 5. Серверная валидация данных
-- Файл 1 из 3. Запускается после скриптов недель 3–4:
--   БД/schema.sql -> seed.sql -> crud.sql -> views.sql -> procedures.sql
--   -> 01_validation.sql -> 02_functions_triggers.sql -> 03_transactions.sql
--
-- Состав:
--   1) новый бизнес-атрибут courses.max_students (вместимость курса);
--   2) дополнительные ограничения CHECK (формат, диапазоны, JSON-схема);
--   3) триггер нормализации и проверки данных пользователя.
-- Скрипт идемпотентен: его можно запускать повторно.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Вместимость курса. NULL — без ограничения.
--    Проверка свободных мест выполняется триггером зачислений (файл 02).
-- ---------------------------------------------------------------------
ALTER TABLE courses ADD COLUMN IF NOT EXISTS max_students INTEGER;

ALTER TABLE courses DROP CONSTRAINT IF EXISTS chk_courses_max_students;
ALTER TABLE courses ADD CONSTRAINT chk_courses_max_students
    CHECK (max_students IS NULL OR max_students BETWEEN 1 AND 500);

COMMENT ON COLUMN courses.max_students IS 'Максимальное число учеников в потоке (NULL — без ограничения)';

UPDATE courses SET max_students = 20 WHERE id = 1 AND max_students IS NULL;
UPDATE courses SET max_students = 15 WHERE id = 2 AND max_students IS NULL;
UPDATE courses SET max_students = 10 WHERE id = 3 AND max_students IS NULL;

-- ---------------------------------------------------------------------
-- 2. Дополнительные ограничения целостности.
--    Каждое ограничение пересоздаётся (DROP IF EXISTS + ADD), поэтому
--    скрипт можно выполнять повторно.
-- ---------------------------------------------------------------------

-- ФИО: не короче 5 символов, без цифр и служебных символов
ALTER TABLE users DROP CONSTRAINT IF EXISTS chk_users_full_name;
ALTER TABLE users ADD CONSTRAINT chk_users_full_name
    CHECK (char_length(full_name) >= 5 AND full_name !~ '[0-9<>{}@#$%^&*=_|\\/]');

-- Настройки пользователя — только JSON-объект
ALTER TABLE users DROP CONSTRAINT IF EXISTS chk_users_prefs_object;
ALTER TABLE users ADD CONSTRAINT chk_users_prefs_object
    CHECK (jsonb_typeof(preferences_json) = 'object');

-- Критерии учебного плана: JSON-объект; min_score — число от 0 до 100.
-- CASE гарантирует, что приведение к NUMERIC выполняется только для чисел.
ALTER TABLE study_plans DROP CONSTRAINT IF EXISTS chk_plans_criteria;
ALTER TABLE study_plans ADD CONSTRAINT chk_plans_criteria
    CHECK (
        jsonb_typeof(criteria_json) = 'object'
        AND CASE
                WHEN NOT (criteria_json ? 'min_score') THEN TRUE
                WHEN jsonb_typeof(criteria_json -> 'min_score') <> 'number' THEN FALSE
                ELSE (criteria_json ->> 'min_score')::NUMERIC BETWEEN 0 AND 100
            END
    );

-- Названия не могут состоять из пробелов
ALTER TABLE study_plans DROP CONSTRAINT IF EXISTS chk_plans_title;
ALTER TABLE study_plans ADD CONSTRAINT chk_plans_title
    CHECK (btrim(title) <> '' AND btrim(discipline) <> '');

ALTER TABLE courses DROP CONSTRAINT IF EXISTS chk_courses_title;
ALTER TABLE courses ADD CONSTRAINT chk_courses_title CHECK (btrim(title) <> '');

ALTER TABLE lessons DROP CONSTRAINT IF EXISTS chk_lessons_title;
ALTER TABLE lessons ADD CONSTRAINT chk_lessons_title CHECK (btrim(title) <> '');

-- Ссылка на видео — только защищённый протокол HTTPS
ALTER TABLE lessons DROP CONSTRAINT IF EXISTS chk_lessons_video_url;
ALTER TABLE lessons ADD CONSTRAINT chk_lessons_video_url
    CHECK (video_url IS NULL OR video_url ~* '^https://[^[:space:]]+$');

-- Дата урока — в разумном диапазоне
ALTER TABLE lessons DROP CONSTRAINT IF EXISTS chk_lessons_scheduled_range;
ALTER TABLE lessons ADD CONSTRAINT chk_lessons_scheduled_range
    CHECK (scheduled_at IS NULL OR scheduled_at BETWEEN '2020-01-01' AND '2100-01-01');

-- Тип связи «родитель — ученик» — из справочного перечня
ALTER TABLE parent_student_links DROP CONSTRAINT IF EXISTS chk_psl_relation;
ALTER TABLE parent_student_links ADD CONSTRAINT chk_psl_relation
    CHECK (relation_type IN ('parent', 'guardian', 'trustee'));

-- Код учебной группы: заглавные буквы, цифры и дефис (PY-2026-A)
ALTER TABLE enrollments DROP CONSTRAINT IF EXISTS chk_enroll_group;
ALTER TABLE enrollments ADD CONSTRAINT chk_enroll_group
    CHECK (group_name IS NULL OR group_name ~ '^[A-ZА-ЯЁ0-9][A-ZА-ЯЁ0-9-]{1,49}$');

-- Номер сертификата: CERT-<заглавные буквы, цифры, дефис>
ALTER TABLE certificates DROP CONSTRAINT IF EXISTS chk_cert_no_format;
ALTER TABLE certificates ADD CONSTRAINT chk_cert_no_format
    CHECK (certificate_no ~ '^CERT-[A-Z0-9-]{4,59}$');

-- Отзыв преподавателя не длиннее 2000 символов
ALTER TABLE homework_submissions DROP CONSTRAINT IF EXISTS chk_hw_feedback_len;
ALTER TABLE homework_submissions ADD CONSTRAINT chk_hw_feedback_len
    CHECK (feedback IS NULL OR char_length(feedback) <= 2000);

-- ---------------------------------------------------------------------
-- 3. Триггер нормализации и проверки данных пользователя.
--    * email приводится к нижнему регистру, пробелы по краям удаляются;
--    * в ФИО схлопываются лишние пробелы; ФИО — минимум два слова из букв;
--    * телефон очищается от пробелов, скобок и дефисов,
--      «8XXXXXXXXXX» приводится к «+7XXXXXXXXXX»;
--    * маскированный телефон (содержит «*», неделя 6) не обрабатывается.
--    Понятные сообщения об ошибках выдаются раньше срабатывания CHECK.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION trg_fn_users_normalize()
RETURNS TRIGGER
LANGUAGE plpgsql AS $$
DECLARE
    v_phone TEXT;
BEGIN
    NEW.email := LOWER(TRIM(NEW.email));
    IF NEW.email !~ '^[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}$' THEN
        RAISE EXCEPTION 'Некорректный email: %', NEW.email
            USING ERRCODE = 'check_violation';
    END IF;

    NEW.full_name := regexp_replace(TRIM(NEW.full_name), '\s+', ' ', 'g');
    IF NEW.full_name !~ '^[A-Za-zА-Яа-яЁё''-]+( [A-Za-zА-Яа-яЁё''.-]+)+$' THEN
        RAISE EXCEPTION 'ФИО «%» должно состоять минимум из двух слов и содержать только буквы', NEW.full_name
            USING ERRCODE = 'check_violation';
    END IF;

    IF NEW.phone IS NOT NULL AND btrim(NEW.phone) = '' THEN
        NEW.phone := NULL;
    END IF;

    IF NEW.phone IS NOT NULL AND position('*' IN NEW.phone) = 0 THEN
        v_phone := regexp_replace(NEW.phone, '[[:space:]()-]', '', 'g');
        IF v_phone ~ '^8[0-9]{10}$' THEN
            v_phone := '+7' || substr(v_phone, 2);
        END IF;
        IF v_phone !~ '^\+?[0-9]{7,15}$' THEN
            RAISE EXCEPTION 'Некорректный номер телефона: %', NEW.phone
                USING ERRCODE = 'check_violation';
        END IF;
        NEW.phone := v_phone;
    END IF;

    NEW.preferences_json := COALESCE(NEW.preferences_json, '{}'::jsonb);
    RETURN NEW;
END;
$$;

CREATE OR REPLACE TRIGGER trg_users_normalize
    BEFORE INSERT OR UPDATE ON users
    FOR EACH ROW EXECUTE FUNCTION trg_fn_users_normalize();
