-- =====================================================================
-- Платформа онлайн-школы: возрастное правило, заявки и счета, модули курсов,
-- контрольная оценка результатов (КОР), чат, почтовые уведомления,
-- лояльность, матрица прав (RBAC) и внешние сервисы (видеохостинг,
-- почта, платёжный шлюз, проверка сертификатов).
--
-- Скрипт идемпотентный: его можно выполнить на уже развёрнутой БД.
-- Вся бизнес-логика — функции SECURITY DEFINER с фиксированным search_path;
-- каждая функция сама проверяет пользователя (fn_app_user_id()) и его роль,
-- возвращает JSONB для экранов веб-кабинета. Права EXECUTE выдаются только
-- нужным групповым ролям (school_*), у PUBLIC отозваны.
-- =====================================================================
SET client_min_messages = warning;

-- ---------------------------------------------------------------------
-- 1. Изменения существующих таблиц
-- ---------------------------------------------------------------------
ALTER TABLE users ADD COLUMN IF NOT EXISTS birth_date DATE;
ALTER TABLE parent_student_links ADD COLUMN IF NOT EXISTS progress_access BOOLEAN NOT NULL DEFAULT TRUE;
ALTER TABLE parent_student_links ADD COLUMN IF NOT EXISTS requested_by INTEGER REFERENCES users(id) ON DELETE SET NULL;
ALTER TABLE courses ADD COLUMN IF NOT EXISTS age_group VARCHAR(5) NOT NULL DEFAULT '11-14';
ALTER TABLE courses ADD COLUMN IF NOT EXISTS description TEXT;
ALTER TABLE lessons ADD COLUMN IF NOT EXISTS module_id INTEGER;
ALTER TABLE lessons ADD COLUMN IF NOT EXISTS homework_task TEXT;
ALTER TABLE lessons ADD COLUMN IF NOT EXISTS duration_min INTEGER NOT NULL DEFAULT 45;
ALTER TABLE lessons ADD COLUMN IF NOT EXISTS review_text TEXT;
ALTER TABLE lessons ADD COLUMN IF NOT EXISTS review_published_at TIMESTAMPTZ;
ALTER TABLE homework_submissions ADD COLUMN IF NOT EXISTS answer_text TEXT;
ALTER TABLE homework_submissions ADD COLUMN IF NOT EXISTS attachment_name VARCHAR(255);
ALTER TABLE homework_submissions ADD COLUMN IF NOT EXISTS reviewed_at TIMESTAMPTZ;
ALTER TABLE homework_submissions ADD COLUMN IF NOT EXISTS returned_count INTEGER NOT NULL DEFAULT 0;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_users_birth_date') THEN
        ALTER TABLE users ADD CONSTRAINT chk_users_birth_date
            CHECK (birth_date IS NULL OR birth_date BETWEEN DATE '1920-01-01' AND DATE '2100-01-01');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_courses_age_group') THEN
        ALTER TABLE courses ADD CONSTRAINT chk_courses_age_group
            CHECK (age_group IN ('7-10', '11-14', '15-17', '18+'));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_lessons_duration') THEN
        ALTER TABLE lessons ADD CONSTRAINT chk_lessons_duration CHECK (duration_min BETWEEN 10 AND 300);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_hw_answer_len') THEN
        ALTER TABLE homework_submissions ADD CONSTRAINT chk_hw_answer_len
            CHECK (answer_text IS NULL OR char_length(answer_text) <= 10000);
    END IF;
END $$;

-- статусы работы: ожидает → отправлено (submitted/late) → на проверке (reviewing)
--                 → оценено (graded) | возвращено на доработку (returned) → отправлено …
ALTER TABLE homework_submissions DROP CONSTRAINT IF EXISTS chk_hw_status;
ALTER TABLE homework_submissions ADD CONSTRAINT chk_hw_status
    CHECK (status IN ('pending', 'submitted', 'late', 'reviewing', 'returned', 'graded'));

-- ---------------------------------------------------------------------
-- 2. Новые таблицы
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS course_modules (
    id          SERIAL PRIMARY KEY,
    course_id   INTEGER NOT NULL REFERENCES courses(id) ON DELETE CASCADE,
    position    INTEGER NOT NULL DEFAULT 1 CHECK (position BETWEEN 1 AND 100),
    title       VARCHAR(200) NOT NULL CHECK (btrim(title) <> ''),
    goals       TEXT,
    teacher_id  INTEGER REFERENCES users(id) ON DELETE SET NULL,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (course_id, position)
);
CREATE INDEX IF NOT EXISTS idx_modules_course ON course_modules(course_id);
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'lessons_module_id_fkey') THEN
        ALTER TABLE lessons ADD CONSTRAINT lessons_module_id_fkey
            FOREIGN KEY (module_id) REFERENCES course_modules(id) ON DELETE SET NULL;
    END IF;
END $$;
CREATE INDEX IF NOT EXISTS idx_lessons_module ON lessons(module_id);

-- заявки на запись: ученик младше 18 лет → родителю; 18+ и родитель — сразу «одобрена»
CREATE TABLE IF NOT EXISTS enrollment_requests (
    id               SERIAL PRIMARY KEY,
    student_user_id  INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    course_id        INTEGER NOT NULL REFERENCES courses(id) ON DELETE CASCADE,
    parent_user_id   INTEGER REFERENCES users(id) ON DELETE SET NULL,
    created_by       INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    group_name       VARCHAR(100),
    status           VARCHAR(20) NOT NULL DEFAULT 'pending'
                     CHECK (status IN ('pending', 'approved', 'rejected', 'paid', 'cancelled')),
    student_comment  VARCHAR(500),
    parent_comment   VARCHAR(500),
    created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    decided_at       TIMESTAMPTZ,
    enrollment_id    INTEGER REFERENCES enrollments(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS idx_requests_student ON enrollment_requests(student_user_id);
CREATE INDEX IF NOT EXISTS idx_requests_parent ON enrollment_requests(parent_user_id);
CREATE UNIQUE INDEX IF NOT EXISTS uq_requests_open ON enrollment_requests(student_user_id, course_id)
    WHERE status IN ('pending', 'approved');

-- код приглашения родителя: ученик младше 18 регистрируется сам, выбирает курс и передаёт
-- родителю ссылку и отдельно код; родитель вводит код при регистрации или в кабинете —
-- связь подтверждается сразу, заявки ребёнка переходят к нему на оплату.
-- Код одноразовый, действует 14 дней; новый код отменяет прежний.
CREATE TABLE IF NOT EXISTS parent_invites (
    id               SERIAL PRIMARY KEY,
    student_user_id  INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    code             VARCHAR(9) NOT NULL UNIQUE CHECK (code ~ '^[2-9A-HJ-NP-Z]{4}-[2-9A-HJ-NP-Z]{4}$'),
    created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at       TIMESTAMPTZ NOT NULL DEFAULT now() + INTERVAL '14 days',
    used_at          TIMESTAMPTZ,
    used_by          INTEGER REFERENCES users(id) ON DELETE SET NULL,
    revoked_at       TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_invites_student ON parent_invites(student_user_id);

-- счета на оплату (оплачиваются через платёжный шлюз)
CREATE TABLE IF NOT EXISTS invoices (
    id               SERIAL PRIMARY KEY,
    invoice_no       VARCHAR(32) NOT NULL UNIQUE,
    request_id       INTEGER REFERENCES enrollment_requests(id) ON DELETE SET NULL,
    payer_user_id    INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    student_user_id  INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    course_id        INTEGER NOT NULL REFERENCES courses(id) ON DELETE RESTRICT,
    group_name       VARCHAR(100),
    amount           NUMERIC(10,2) NOT NULL CHECK (amount >= 0),
    status           VARCHAR(20) NOT NULL DEFAULT 'issued'
                     CHECK (status IN ('issued', 'paid', 'cancelled', 'failed')),
    created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    paid_at          TIMESTAMPTZ,
    gateway          VARCHAR(40) NOT NULL DEFAULT 'VectorPay (демо)',
    gateway_tx       VARCHAR(64),
    receipt_no       VARCHAR(32) UNIQUE,
    payment_id       INTEGER REFERENCES payments(id) ON DELETE SET NULL,
    enrollment_id    INTEGER REFERENCES enrollments(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS idx_invoices_payer ON invoices(payer_user_id);

-- просмотры видеоуроков (видеохостинг сообщает прогресс)
CREATE TABLE IF NOT EXISTS lesson_views (
    student_user_id  INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    lesson_id        INTEGER NOT NULL REFERENCES lessons(id) ON DELETE CASCADE,
    progress_pct     INTEGER NOT NULL DEFAULT 0 CHECK (progress_pct BETWEEN 0 AND 100),
    completed        BOOLEAN NOT NULL DEFAULT FALSE,
    first_viewed_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (student_user_id, lesson_id)
);

-- КОР: итоговый контроль по курсу, допуск и попытки
CREATE TABLE IF NOT EXISTS kor_tests (
    course_id       INTEGER PRIMARY KEY REFERENCES courses(id) ON DELETE CASCADE,
    title           VARCHAR(200) NOT NULL,
    criteria_json   JSONB NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(criteria_json) = 'array'),
    questions_json  JSONB NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(questions_json) = 'array'),
    min_avg         NUMERIC(5,2) NOT NULL DEFAULT 60 CHECK (min_avg BETWEEN 0 AND 100),
    pass_score      NUMERIC(5,2) NOT NULL DEFAULT 60 CHECK (pass_score BETWEEN 0 AND 100),
    max_attempts    INTEGER NOT NULL DEFAULT 3 CHECK (max_attempts BETWEEN 1 AND 10),
    updated_by      INTEGER REFERENCES users(id) ON DELETE SET NULL,
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS kor_access (
    enrollment_id  INTEGER PRIMARY KEY REFERENCES enrollments(id) ON DELETE CASCADE,
    opened_by      INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    opened_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS kor_attempts (
    id             SERIAL PRIMARY KEY,
    enrollment_id  INTEGER NOT NULL REFERENCES enrollments(id) ON DELETE CASCADE,
    started_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    finished_at    TIMESTAMPTZ,
    score          NUMERIC(5,2) CHECK (score IS NULL OR score BETWEEN 0 AND 100),
    passed         BOOLEAN,
    answers_json   JSONB
);
CREATE INDEX IF NOT EXISTS idx_kor_attempts_enr ON kor_attempts(enrollment_id);

-- реестр сервиса проверки сертификатов
CREATE TABLE IF NOT EXISTS certificate_registry (
    certificate_id  INTEGER PRIMARY KEY REFERENCES certificates(id) ON DELETE CASCADE,
    synced_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    service         VARCHAR(60) NOT NULL DEFAULT 'Реестр сертификатов «Вектор·Проверка»',
    public_path     VARCHAR(200) NOT NULL
);

-- чат: ученик ↔ преподаватель, родитель ↔ преподаватель; «разбор задания»
CREATE TABLE IF NOT EXISTS messages (
    id            SERIAL PRIMARY KEY,
    sender_id     INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    recipient_id  INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    kind          VARCHAR(20) NOT NULL DEFAULT 'chat' CHECK (kind IN ('chat', 'review_request', 'review')),
    lesson_id     INTEGER REFERENCES lessons(id) ON DELETE SET NULL,
    body          TEXT NOT NULL CHECK (char_length(btrim(body)) BETWEEN 1 AND 4000),
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    read_at       TIMESTAMPTZ,
    CHECK (sender_id <> recipient_id)
);
CREATE INDEX IF NOT EXISTS idx_messages_pair ON messages(LEAST(sender_id, recipient_id), GREATEST(sender_id, recipient_id));
CREATE INDEX IF NOT EXISTS idx_messages_recipient ON messages(recipient_id) WHERE read_at IS NULL;

-- исходящая почта (почтовый сервис забирает письма из очереди)
CREATE TABLE IF NOT EXISTS notifications (
    id          SERIAL PRIMARY KEY,
    user_id     INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    kind        VARCHAR(40) NOT NULL,
    subject     VARCHAR(200) NOT NULL,
    body        TEXT NOT NULL,
    email       VARCHAR(255),
    delivered   BOOLEAN NOT NULL DEFAULT TRUE,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    read_at     TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_notifications_user ON notifications(user_id, created_at DESC);

-- лояльность: правила начисления, акции, события
CREATE TABLE IF NOT EXISTS loyalty_rules (
    code     VARCHAR(40) PRIMARY KEY,
    title    VARCHAR(200) NOT NULL,
    points   INTEGER NOT NULL CHECK (points BETWEEN 0 AND 10000),
    active   BOOLEAN NOT NULL DEFAULT TRUE
);
CREATE TABLE IF NOT EXISTS loyalty_promos (
    id          SERIAL PRIMARY KEY,
    title       VARCHAR(200) NOT NULL,
    multiplier  NUMERIC(4,2) NOT NULL DEFAULT 2 CHECK (multiplier BETWEEN 1 AND 10),
    starts_on   DATE NOT NULL,
    ends_on     DATE NOT NULL,
    active      BOOLEAN NOT NULL DEFAULT TRUE,
    CHECK (ends_on >= starts_on)
);
CREATE TABLE IF NOT EXISTS loyalty_events (
    id               SERIAL PRIMARY KEY,
    student_user_id  INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    rule_code        VARCHAR(40) NOT NULL REFERENCES loyalty_rules(code) ON DELETE CASCADE,
    ref_id           INTEGER NOT NULL,
    points           INTEGER NOT NULL CHECK (points >= 0),
    created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (student_user_id, rule_code, ref_id)
);

-- матрица прав: 5 ролей × права, с условиями (возрастное правило)
CREATE TABLE IF NOT EXISTS rbac_permissions (
    role_code   VARCHAR(20) NOT NULL,
    perm        VARCHAR(40) NOT NULL,
    title       VARCHAR(200) NOT NULL,
    allowed     BOOLEAN NOT NULL,
    condition   VARCHAR(200),
    updated_by  INTEGER REFERENCES users(id) ON DELETE SET NULL,
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (role_code, perm)
);

-- журналирование новых таблиц общим триггером аудита (неделя 6)
DO $$
DECLARE
    t TEXT;
BEGIN
    FOREACH t IN ARRAY ARRAY['course_modules', 'enrollment_requests', 'invoices', 'kor_tests', 'kor_access',
                             'loyalty_rules', 'loyalty_promos', 'rbac_permissions', 'parent_invites']
    LOOP
        EXECUTE format('DROP TRIGGER IF EXISTS trg_audit_row ON %I', t);
        EXECUTE format('CREATE TRIGGER trg_audit_row AFTER INSERT OR UPDATE OR DELETE ON %I '
                       'FOR EACH ROW EXECUTE FUNCTION trg_fn_audit_row()', t);
    END LOOP;
END $$;

-- справочные данные
INSERT INTO loyalty_rules (code, title, points) VALUES
    ('lesson_viewed', 'Просмотрен видеоурок', 5),
    ('hw_submitted',  'Домашнее задание отправлено', 10),
    ('hw_excellent',  'Работа оценена на 90 баллов и выше', 15),
    ('kor_passed',    'Итоговый контроль (КОР) сдан', 50),
    ('certificate',   'Получен сертификат', 100)
ON CONFLICT (code) DO NOTHING;

INSERT INTO rbac_permissions (role_code, perm, title, allowed, condition) VALUES
    ('student',   'catalog.view',     'Просмотр каталога',                 TRUE,  NULL),
    ('student',   'course.enroll',    'Заявка на запись',                  TRUE,  '<18 — заявка родителю, 18+ — сам'),
    ('student',   'course.pay',       'Оплата курса',                      TRUE,  'только 18+'),
    ('student',   'homework.submit',  'Сдача домашних заданий',            TRUE,  NULL),
    ('student',   'chat.send',        'Чат с преподавателем',              TRUE,  NULL),
    ('student',   'kor.take',         'Прохождение итогового контроля',    TRUE,  'после допуска методистом'),
    ('parent',    'catalog.view',     'Просмотр каталога',                 TRUE,  NULL),
    ('parent',    'course.enroll',    'Запись ребёнка на курс',            TRUE,  'свои дети младше 18'),
    ('parent',    'course.pay',       'Оплата курса',                      TRUE,  'свои дети младше 18'),
    ('parent',    'progress.view',    'Просмотр прогресса ребёнка',        TRUE,  '18+ — с согласия ребёнка'),
    ('parent',    'chat.send',        'Чат с преподавателем',              TRUE,  NULL),
    ('teacher',   'homework.review',  'Проверка ДЗ и возврат на доработку',TRUE,  'свои уроки'),
    ('teacher',   'chat.send',        'Чат с учениками и родителями',      TRUE,  NULL),
    ('teacher',   'review.publish',   'Публикация разбора задания',        TRUE,  NULL),
    ('methodist', 'plan.edit',        'Конструктор планов, модулей, уроков', TRUE, NULL),
    ('methodist', 'kor.open',         'Открытие КОР',                      TRUE,  'допуск: все ДЗ + средний балл'),
    ('methodist', 'certificate.fix',  'Фиксация сертификатов',             TRUE,  'после сдачи КОР'),
    ('methodist', 'loyalty.rules',    'Правила лояльности и акции',        TRUE,  NULL),
    ('admin',     'rbac.manage',      'Управление матрицей прав',          TRUE,  'нельзя отозвать'),
    ('admin',     'backup.run',       'Резервные копии и восстановление',  TRUE,  NULL),
    ('admin',     'audit.view',       'Журнал аудита и экспорт',           TRUE,  NULL),
    ('admin',     'monitoring.view',  'Мониторинг и EXPLAIN',              TRUE,  NULL),
    ('student',   'plan.edit',        'Конструктор планов, модулей, уроков', FALSE, NULL),
    ('parent',    'homework.submit',  'Сдача домашних заданий',            FALSE, 'сдаёт сам ученик'),
    ('teacher',   'course.pay',       'Оплата курса',                      FALSE, NULL),
    ('methodist', 'course.pay',       'Оплата курса',                      FALSE, NULL),
    ('admin',     'course.pay',       'Оплата курса',                      FALSE, NULL)
ON CONFLICT (role_code, perm) DO NOTHING;

-- ---------------------------------------------------------------------
-- 3. Возраст и общие помощники
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_user_age(p_user_id INTEGER)
RETURNS INTEGER
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT date_part('year', age(current_date, birth_date))::INTEGER FROM users WHERE id = p_user_id;
$$;

-- TRUE — младше 18, FALSE — 18+, NULL — дата рождения не указана (старые учётные записи)
CREATE OR REPLACE FUNCTION fn_is_minor(p_user_id INTEGER)
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT fn_user_age(p_user_id) < 18;
$$;

-- роль, под которой работает сеанс (учётная запись СУБД os_<роль>, неделя 6)
CREATE OR REPLACE FUNCTION fn_pl_session_role()
RETURNS TEXT
LANGUAGE sql STABLE AS $$
    SELECT CASE session_user WHEN 'os_student' THEN 'student' WHEN 'os_parent' THEN 'parent'
                             WHEN 'os_teacher' THEN 'teacher' WHEN 'os_methodist' THEN 'methodist'
                             WHEN 'os_admin' THEN 'admin' END;
$$;

-- текущий пользователь с обязательной ролью (если роль указана)
CREATE OR REPLACE FUNCTION fn_pl_me(p_role TEXT DEFAULT NULL)
RETURNS INTEGER
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_app_user_id();
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Требуется вход в систему' USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF p_role IS NOT NULL AND NOT fn_has_role(v_uid, p_role) THEN
        RAISE EXCEPTION 'Операция доступна только роли «%»', p_role USING ERRCODE = 'insufficient_privilege';
    END IF;
    RETURN v_uid;
END;
$$;

-- проверка права по матрице RBAC (администратор может отозвать право у роли)
CREATE OR REPLACE FUNCTION fn_pl_perm(p_role TEXT, p_perm TEXT)
RETURNS VOID
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_row rbac_permissions%ROWTYPE;
BEGIN
    SELECT * INTO v_row FROM rbac_permissions WHERE role_code = p_role AND perm = p_perm;
    IF FOUND AND NOT v_row.allowed THEN
        RAISE EXCEPTION 'Право «%» для этой роли отозвано администратором', v_row.title
            USING ERRCODE = 'insufficient_privilege';
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_name(p_user_id INTEGER)
RETURNS TEXT
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT full_name FROM users WHERE id = p_user_id;
$$;

-- письмо в очередь почтового сервиса (с учётом настроек уведомлений)
CREATE OR REPLACE FUNCTION fn_pl_notify(p_user_id INTEGER, p_kind TEXT, p_subject TEXT, p_body TEXT)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_email TEXT;
    v_prefs JSONB;
BEGIN
    SELECT email, preferences_json INTO v_email, v_prefs FROM users WHERE id = p_user_id;
    IF NOT FOUND THEN
        RETURN;
    END IF;
    INSERT INTO notifications (user_id, kind, subject, body, email, delivered)
    VALUES (p_user_id, p_kind, left(p_subject, 200), p_body, v_email,
            COALESCE((v_prefs -> 'notify' ->> 'email')::BOOLEAN, TRUE)
            AND COALESCE((v_prefs -> 'notify' ->> p_kind)::BOOLEAN, TRUE));
END;
$$;

-- начисление баллов лояльности по правилу (однократно для пары правило+объект)
CREATE OR REPLACE FUNCTION fn_pl_award(p_student INTEGER, p_rule TEXT, p_ref INTEGER)
RETURNS INTEGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_points INTEGER;
    v_mult   NUMERIC := 1;
BEGIN
    SELECT points INTO v_points FROM loyalty_rules WHERE code = p_rule AND active;
    IF NOT FOUND OR v_points = 0 THEN
        RETURN 0;
    END IF;
    SELECT COALESCE(max(multiplier), 1) INTO v_mult FROM loyalty_promos
    WHERE active AND current_date BETWEEN starts_on AND ends_on;
    v_points := round(v_points * v_mult);
    INSERT INTO loyalty_events (student_user_id, rule_code, ref_id, points)
    VALUES (p_student, p_rule, p_ref, v_points)
    ON CONFLICT DO NOTHING;
    RETURN v_points;
END;
$$;

-- родитель может видеть прогресс ребёнка: подтверждённая связь и
-- (ребёнок младше 18 | возраст не указан | совершеннолетний дал согласие)
CREATE OR REPLACE FUNCTION fn_pl_can_view_child(p_parent INTEGER, p_student INTEGER)
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM parent_student_links l
                   WHERE l.parent_user_id = p_parent AND l.student_user_id = p_student
                     AND l.confirmed_at IS NOT NULL
                     AND (COALESCE(fn_is_minor(p_student), TRUE) OR l.progress_access));
$$;

CREATE OR REPLACE FUNCTION fn_pl_assert_child(p_parent INTEGER, p_student INTEGER)
RETURNS VOID
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    IF NOT fn_pl_can_view_child(p_parent, p_student) THEN
        RAISE EXCEPTION 'Нет доступа к данным ученика: нет подтверждённой связи или совершеннолетний ученик не дал согласия'
            USING ERRCODE = 'insufficient_privilege';
    END IF;
END;
$$;

-- баллы лояльности: сертификаты (неделя 5) + события платформы; уровни как в fn_loyalty_summary
CREATE OR REPLACE FUNCTION fn_pl_loyalty_points(p_student INTEGER)
RETURNS INTEGER
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT (COALESCE((SELECT sum(c.loyalty_balance) FROM certificates c JOIN enrollments e ON e.id = c.enrollment_id
                      WHERE e.student_user_id = p_student AND c.status = 'issued'), 0)
          + COALESCE((SELECT sum(points) FROM loyalty_events WHERE student_user_id = p_student), 0))::INTEGER;
$$;

CREATE OR REPLACE FUNCTION fn_pl_level(p_points INTEGER)
RETURNS JSONB
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN p_points >= 500 THEN jsonb_build_object('level', 'Золотой', 'next', NULL, 'to_next', 0, 'floor', 500)
                WHEN p_points >= 200 THEN jsonb_build_object('level', 'Серебряный', 'next', 'Золотой', 'to_next', 500 - p_points, 'floor', 200, 'ceil', 500)
                ELSE jsonb_build_object('level', 'Базовый', 'next', 'Серебряный', 'to_next', 200 - p_points, 'floor', 0, 'ceil', 200) END;
$$;

-- ---------------------------------------------------------------------
-- 4. Возрастное правило в процедуре записи и оплаты (неделя 5)
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_enroll_and_pay(
    p_student_id    INTEGER,
    p_course_id     INTEGER,
    p_payer_id      INTEGER,
    p_group_name    VARCHAR,
    INOUT p_enrollment_id INTEGER DEFAULT NULL
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_price  NUMERIC(10,2);
    v_status VARCHAR(20);
    v_age    VARCHAR(5);
    v_minor  BOOLEAN;
    v_pay_id INTEGER;
BEGIN
    IF NOT fn_has_role(p_student_id, 'student') THEN
        RAISE EXCEPTION 'Пользователь % не является учеником', p_student_id;
    END IF;
    SELECT price, status, age_group INTO v_price, v_status, v_age FROM courses WHERE id = p_course_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Курс % не найден', p_course_id;
    ELSIF v_status <> 'published' THEN
        RAISE EXCEPTION 'Запись на курс % закрыта (статус %)', p_course_id, v_status;
    END IF;
    IF p_payer_id <> p_student_id AND NOT EXISTS (
        SELECT 1 FROM parent_student_links
        WHERE parent_user_id = p_payer_id
          AND student_user_id = p_student_id
          AND confirmed_at IS NOT NULL
    ) THEN
        RAISE EXCEPTION 'Плательщик % не связан с учеником %', p_payer_id, p_student_id;
    END IF;
    -- возрастное правило: младше 18 — платит только родитель, 18+ — только сам ученик
    v_minor := fn_is_minor(p_student_id);
    IF v_minor IS TRUE AND p_payer_id = p_student_id THEN
        RAISE EXCEPTION 'Ученик младше 18 лет не может оплатить курс сам: оплату выполняет родитель';
    ELSIF v_minor IS FALSE AND p_payer_id <> p_student_id THEN
        RAISE EXCEPTION 'Совершеннолетний ученик записывается и оплачивает обучение самостоятельно';
    ELSIF v_minor IS TRUE AND v_age = '18+' THEN
        RAISE EXCEPTION 'Курс доступен ученикам с 18 лет';
    END IF;
    IF EXISTS (SELECT 1 FROM enrollments
               WHERE student_user_id = p_student_id AND course_id = p_course_id) THEN
        RAISE EXCEPTION 'Ученик % уже записан на курс %', p_student_id, p_course_id;
    END IF;
    INSERT INTO enrollments (student_user_id, course_id, status, group_name)
    VALUES (p_student_id, p_course_id, 'active', p_group_name)
    RETURNING id INTO p_enrollment_id;
    INSERT INTO payments (enrollment_id, paid_by_user_id, amount, status, paid_at)
    VALUES (p_enrollment_id, p_payer_id, v_price, 'paid', now())
    RETURNING id INTO v_pay_id;
    CALL sp_write_audit(p_payer_id, 'ENROLL_STUDENT', 'enrollments', p_enrollment_id);
    CALL sp_write_audit(p_payer_id, 'PAY_COURSE',     'payments',    v_pay_id);
END;
$$;

-- оценивание допускает работы «на проверке» (reviewing)
CREATE OR REPLACE PROCEDURE sp_grade_homework(
    p_submission_id INTEGER,
    p_teacher_id    INTEGER,
    p_score         NUMERIC,
    p_feedback      TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_status     VARCHAR(20);
    v_teacher_id INTEGER;
BEGIN
    SELECT h.status, l.teacher_id INTO v_status, v_teacher_id
    FROM homework_submissions h
    JOIN lessons l ON l.id = h.lesson_id
    WHERE h.id = p_submission_id
    FOR UPDATE OF h;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Работа % не найдена', p_submission_id;
    ELSIF v_teacher_id <> p_teacher_id THEN
        RAISE EXCEPTION 'Оценивать работу может только преподаватель урока';
    ELSIF v_status NOT IN ('submitted', 'late', 'reviewing') THEN
        RAISE EXCEPTION 'Работа % не сдана или уже оценена (статус %)', p_submission_id, v_status;
    ELSIF p_score < 0 OR p_score > 100 THEN
        RAISE EXCEPTION 'Оценка должна быть в диапазоне 0–100';
    END IF;
    UPDATE homework_submissions
    SET score = p_score, feedback = p_feedback, status = 'graded', reviewed_at = now()
    WHERE id = p_submission_id;
    CALL sp_write_audit(p_teacher_id, 'GRADE_HOMEWORK', 'homework', p_submission_id);
END;
$$;

-- ---------------------------------------------------------------------
-- 5. Регистрация с датой рождения, профиль, связи «родитель — ребёнок»
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_api_register_v2(
    p_full_name TEXT, p_email TEXT, p_password TEXT, p_role TEXT, p_birth_date DATE, p_topics JSONB
)
RETURNS INTEGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER;
BEGIN
    IF p_role = 'student' AND p_birth_date IS NULL THEN
        RAISE EXCEPTION 'Укажите дату рождения ученика' USING ERRCODE = '22023';
    END IF;
    IF p_birth_date IS NOT NULL AND (p_birth_date > current_date - INTERVAL '6 years'
                                     OR p_birth_date < DATE '1920-01-01') THEN
        RAISE EXCEPTION 'Проверьте дату рождения' USING ERRCODE = '22023';
    END IF;
    IF p_role = 'parent' AND p_birth_date IS NOT NULL AND age(current_date, p_birth_date) < INTERVAL '18 years' THEN
        RAISE EXCEPTION 'Родитель должен быть совершеннолетним' USING ERRCODE = '22023';
    END IF;
    v_uid := fn_api_register(p_full_name, p_email, p_password, p_role);
    UPDATE users
    SET birth_date = p_birth_date,
        preferences_json = preferences_json || jsonb_build_object(
            'topics', CASE WHEN jsonb_typeof(p_topics) = 'array' THEN p_topics ELSE '[]'::jsonb END,
            'notify', jsonb_build_object('email', TRUE))
    WHERE id = v_uid;
    PERFORM fn_pl_notify(v_uid, 'welcome', 'Добро пожаловать в «Вектор»',
        'Регистрация завершена. Выберите направление в каталоге — первые уроки ждут вас.');
    RETURN v_uid;
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_profile()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v JSONB;
BEGIN
    SELECT jsonb_build_object(
        'id', u.id, 'full_name', u.full_name, 'email', u.email, 'birth_date', u.birth_date,
        'age', fn_user_age(u.id), 'is_minor', fn_is_minor(u.id), 'preferences', u.preferences_json,
        'created_at', u.created_at,
        'roles', (SELECT jsonb_agg(r.code ORDER BY r.code) FROM user_roles ur JOIN roles r ON r.id = ur.role_id WHERE ur.user_id = u.id),
        'parents', COALESCE((SELECT jsonb_agg(jsonb_build_object('link_id', l.id, 'parent_id', l.parent_user_id,
                        'name', p.full_name, 'email', p.email, 'confirmed', l.confirmed_at IS NOT NULL,
                        'progress_access', l.progress_access, 'requested_by_me', l.requested_by = u.id) ORDER BY l.id)
                     FROM parent_student_links l JOIN users p ON p.id = l.parent_user_id
                     WHERE l.student_user_id = u.id), '[]'),
        'children', COALESCE((SELECT jsonb_agg(jsonb_build_object('link_id', l.id, 'student_id', l.student_user_id,
                        'name', s.full_name, 'email', s.email, 'confirmed', l.confirmed_at IS NOT NULL,
                        'age', fn_user_age(s.id), 'is_minor', fn_is_minor(s.id),
                        'progress_access', l.progress_access, 'requested_by_me', l.requested_by = u.id) ORDER BY l.id)
                     FROM parent_student_links l JOIN users s ON s.id = l.student_user_id
                     WHERE l.parent_user_id = u.id), '[]'),
        'unread_mail', (SELECT count(*) FROM notifications WHERE user_id = u.id AND read_at IS NULL),
        'unread_chat', (SELECT count(*) FROM messages WHERE recipient_id = u.id AND read_at IS NULL))
    INTO v FROM users u WHERE u.id = v_uid;
    RETURN v;
END;
$$;

-- настройки: темы, уведомления; дата рождения задаётся один раз (если не была указана)
CREATE OR REPLACE FUNCTION fn_pl_update_profile(p_birth_date DATE, p_prefs JSONB)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v_clean JSONB := '{}';
BEGIN
    IF p_prefs IS NOT NULL THEN
        IF jsonb_typeof(p_prefs) <> 'object' THEN
            RAISE EXCEPTION 'Настройки должны быть объектом' USING ERRCODE = '22023';
        END IF;
        IF p_prefs ? 'topics' AND jsonb_typeof(p_prefs -> 'topics') = 'array' THEN
            v_clean := v_clean || jsonb_build_object('topics', p_prefs -> 'topics');
        END IF;
        IF p_prefs ? 'notify' AND jsonb_typeof(p_prefs -> 'notify') = 'object' THEN
            v_clean := v_clean || jsonb_build_object('notify', p_prefs -> 'notify');
        END IF;
        UPDATE users SET preferences_json = preferences_json || v_clean WHERE id = v_uid;
    END IF;
    IF p_birth_date IS NOT NULL THEN
        IF p_birth_date > current_date - INTERVAL '6 years' OR p_birth_date < DATE '1920-01-01' THEN
            RAISE EXCEPTION 'Проверьте дату рождения' USING ERRCODE = '22023';
        END IF;
        UPDATE users SET birth_date = p_birth_date WHERE id = v_uid AND birth_date IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Дата рождения уже указана; изменить её может администратор';
        END IF;
    END IF;
    RETURN fn_pl_profile();
END;
$$;

-- запрос связи по email (ученик → родитель или родитель → ребёнок); другая сторона подтверждает
CREATE OR REPLACE FUNCTION fn_pl_link_request(p_email TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid   INTEGER := fn_pl_me();
    v_other INTEGER;
    v_parent INTEGER;
    v_student INTEGER;
    v_id    INTEGER;
BEGIN
    SELECT id INTO v_other FROM users WHERE email = lower(btrim(p_email)) AND is_active;
    IF NOT FOUND OR v_other = v_uid THEN
        RAISE EXCEPTION 'Пользователь с таким email не найден';
    END IF;
    IF fn_pl_session_role() = 'parent' OR (fn_pl_session_role() IS NULL AND fn_has_role(v_uid, 'parent')) THEN
        v_parent := v_uid; v_student := v_other;
        IF NOT fn_has_role(v_other, 'student') THEN
            RAISE EXCEPTION 'Указанный пользователь не ученик';
        END IF;
    ELSE
        v_parent := v_other; v_student := v_uid;
        IF NOT fn_has_role(v_other, 'parent') THEN
            RAISE EXCEPTION 'Указанный пользователь не зарегистрирован как родитель';
        END IF;
    END IF;
    IF EXISTS (SELECT 1 FROM parent_student_links WHERE parent_user_id = v_parent AND student_user_id = v_student) THEN
        RAISE EXCEPTION 'Связь уже существует или ожидает подтверждения';
    END IF;
    INSERT INTO parent_student_links (parent_user_id, student_user_id, relation_type, confirmed_at, requested_by,
                                      progress_access)
    VALUES (v_parent, v_student, 'parent', NULL, v_uid, COALESCE(fn_is_minor(v_student), TRUE))
    RETURNING id INTO v_id;
    PERFORM fn_pl_notify(v_other, 'link', 'Запрос на связь «родитель — ученик»',
        fn_pl_name(v_uid) || ' просит подтвердить связь в личном кабинете (раздел «Профиль»).');
    RETURN jsonb_build_object('link_id', v_id, 'status', 'pending');
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_link_confirm(p_link_id INTEGER, p_accept BOOLEAN)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v_link parent_student_links%ROWTYPE;
BEGIN
    SELECT * INTO v_link FROM parent_student_links WHERE id = p_link_id FOR UPDATE;
    IF NOT FOUND OR v_uid NOT IN (v_link.parent_user_id, v_link.student_user_id) OR v_link.requested_by = v_uid THEN
        RAISE EXCEPTION 'Запрос связи не найден' USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF v_link.confirmed_at IS NOT NULL THEN
        RAISE EXCEPTION 'Связь уже подтверждена';
    END IF;
    IF p_accept THEN
        UPDATE parent_student_links SET confirmed_at = now() WHERE id = p_link_id;
    ELSE
        DELETE FROM parent_student_links WHERE id = p_link_id;
    END IF;
    PERFORM fn_pl_notify(v_link.requested_by, 'link', 'Связь «родитель — ученик»',
        fn_pl_name(v_uid) || CASE WHEN p_accept THEN ' подтвердил(а) связь.' ELSE ' отклонил(а) запрос связи.' END);
    RETURN fn_pl_profile();
END;
$$;

-- совершеннолетний ученик разрешает или запрещает родителю видеть прогресс
CREATE OR REPLACE FUNCTION fn_pl_set_progress_access(p_parent_id INTEGER, p_allow BOOLEAN)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('student');
BEGIN
    IF fn_is_minor(v_uid) IS DISTINCT FROM FALSE THEN
        RAISE EXCEPTION 'Управлять доступом родителя может только совершеннолетний ученик';
    END IF;
    UPDATE parent_student_links SET progress_access = p_allow
    WHERE parent_user_id = p_parent_id AND student_user_id = v_uid;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Связь с этим родителем не найдена';
    END IF;
    CALL sp_write_audit(v_uid, CASE WHEN p_allow THEN 'GRANT_PARENT_ACCESS' ELSE 'REVOKE_PARENT_ACCESS' END,
                        'parent_student_links', p_parent_id);
    PERFORM fn_pl_notify(p_parent_id, 'access', 'Доступ к прогрессу ученика',
        fn_pl_name(v_uid) || CASE WHEN p_allow THEN ' открыл(а) вам просмотр прогресса.' ELSE ' закрыл(а) просмотр прогресса.' END);
    RETURN fn_pl_profile();
END;
$$;

-- код приглашения: 8 символов без похожих (0/O, 1/I), 32 варианта на символ — без смещения
-- распределения при взятии байта по модулю; ~1,1·10^12 комбинаций
CREATE OR REPLACE FUNCTION fn_pl_new_invite_code()
RETURNS TEXT
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_abc   CONSTANT TEXT := '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
    v_bytes BYTEA;
    v_code  TEXT;
BEGIN
    LOOP
        v_bytes := gen_random_bytes(8);
        v_code := '';
        FOR i IN 0..7 LOOP
            v_code := v_code || substr(v_abc, get_byte(v_bytes, i) % 32 + 1, 1);
            IF i = 3 THEN v_code := v_code || '-'; END IF;
        END LOOP;
        EXIT WHEN NOT EXISTS (SELECT 1 FROM parent_invites WHERE code = v_code);
    END LOOP;
    RETURN v_code;
END;
$$;

-- приводит ввод пользователя к виду XXXX-XXXX (регистр, пробелы, дефис)
CREATE OR REPLACE FUNCTION fn_pl_norm_code(p_code TEXT)
RETURNS TEXT
LANGUAGE sql IMMUTABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT CASE WHEN length(c) = 8 THEN substr(c, 1, 4) || '-' || substr(c, 5, 4) ELSE c END
    FROM (SELECT upper(regexp_replace(COALESCE(p_code, ''), '[^0-9A-Za-z]', '', 'g')) AS c) s;
$$;

-- ученик: действующий код для родителя (p_renew — выдать новый, прежний отменяется)
CREATE OR REPLACE FUNCTION fn_pl_parent_invite(p_renew BOOLEAN DEFAULT FALSE)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('student');
    v_inv parent_invites%ROWTYPE;
BEGIN
    IF p_renew THEN
        UPDATE parent_invites SET revoked_at = now()
        WHERE student_user_id = v_uid AND used_at IS NULL AND revoked_at IS NULL;
    END IF;
    SELECT * INTO v_inv FROM parent_invites
    WHERE student_user_id = v_uid AND used_at IS NULL AND revoked_at IS NULL AND expires_at > now()
    ORDER BY id DESC LIMIT 1;
    IF NOT FOUND THEN
        INSERT INTO parent_invites (student_user_id, code) VALUES (v_uid, fn_pl_new_invite_code())
        RETURNING * INTO v_inv;
        CALL sp_write_audit(v_uid, 'PARENT_INVITE_ISSUED', 'parent_invites', v_inv.id);
    END IF;
    RETURN jsonb_build_object(
        'code', v_inv.code, 'expires_at', v_inv.expires_at,
        'age', fn_user_age(v_uid), 'is_minor', fn_is_minor(v_uid),
        'parents', COALESCE((SELECT jsonb_agg(jsonb_build_object('parent_id', l.parent_user_id,
                        'name', fn_pl_name(l.parent_user_id), 'confirmed', l.confirmed_at IS NOT NULL) ORDER BY l.id)
                     FROM parent_student_links l WHERE l.student_user_id = v_uid), '[]'),
        'waiting', COALESCE((SELECT jsonb_agg(jsonb_build_object('request_id', r.id, 'course_id', r.course_id,
                        'course_title', c.title, 'price', c.price, 'created_at', r.created_at) ORDER BY r.id)
                     FROM enrollment_requests r JOIN courses c ON c.id = r.course_id
                     WHERE r.student_user_id = v_uid AND r.status = 'pending' AND r.parent_user_id IS NULL), '[]'));
END;
$$;

-- привязка родителя по коду (общая часть для регистрации и кабинета родителя): связь
-- подтверждается сразу — код получен от самого ученика; ожидающие заявки уходят родителю
CREATE OR REPLACE FUNCTION fn_pl_apply_invite(p_parent INTEGER, p_code TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_inv  parent_invites%ROWTYPE;
    v_link INTEGER;
    v_reqs INTEGER;
    v_titles TEXT;
BEGIN
    IF NOT fn_has_role(p_parent, 'parent') THEN
        RAISE EXCEPTION 'Код приглашения вводит родитель' USING ERRCODE = 'insufficient_privilege';
    END IF;
    SELECT * INTO v_inv FROM parent_invites WHERE code = fn_pl_norm_code(p_code) FOR UPDATE;
    IF NOT FOUND OR v_inv.revoked_at IS NOT NULL THEN
        RAISE EXCEPTION 'Код приглашения не найден — проверьте его или попросите ребёнка прислать новый'
            USING ERRCODE = 'no_data_found';
    ELSIF v_inv.used_at IS NOT NULL THEN
        RAISE EXCEPTION 'Этот код уже использован — попросите ребёнка выдать новый в разделе «Родитель»'
            USING ERRCODE = 'no_data_found';
    ELSIF v_inv.expires_at <= now() THEN
        RAISE EXCEPTION 'Срок действия кода истёк — попросите ребёнка выдать новый' USING ERRCODE = 'no_data_found';
    ELSIF v_inv.student_user_id = p_parent THEN
        RAISE EXCEPTION 'Нельзя привязать самого себя';
    END IF;

    SELECT id INTO v_link FROM parent_student_links
    WHERE parent_user_id = p_parent AND student_user_id = v_inv.student_user_id;
    IF FOUND THEN
        UPDATE parent_student_links SET confirmed_at = COALESCE(confirmed_at, now()) WHERE id = v_link;
    ELSE
        INSERT INTO parent_student_links (parent_user_id, student_user_id, relation_type, confirmed_at, requested_by,
                                          progress_access)
        VALUES (p_parent, v_inv.student_user_id, 'parent', now(), v_inv.student_user_id,
                COALESCE(fn_is_minor(v_inv.student_user_id), TRUE))
        RETURNING id INTO v_link;
    END IF;
    UPDATE parent_invites SET used_at = now(), used_by = p_parent WHERE id = v_inv.id;

    WITH moved AS (
        UPDATE enrollment_requests r SET parent_user_id = p_parent
        WHERE r.student_user_id = v_inv.student_user_id AND r.status = 'pending' AND r.parent_user_id IS NULL
        RETURNING r.course_id)
    SELECT count(*), string_agg('«' || c.title || '»', ', ') INTO v_reqs, v_titles
    FROM moved m JOIN courses c ON c.id = m.course_id;

    CALL sp_write_audit(p_parent, 'PARENT_LINKED_BY_CODE', 'parent_student_links', v_link);
    PERFORM fn_pl_notify(v_inv.student_user_id, 'link', 'Родитель привязан',
        fn_pl_name(p_parent) || ' подключился(лась) к вашему кабинету'
        || CASE WHEN v_reqs > 0 THEN ' и получил(а) ваши заявки на оплату.' ELSE '.' END);
    IF v_reqs > 0 THEN
        PERFORM fn_pl_notify(p_parent, 'request', 'Заявки ребёнка ждут оплаты',
            fn_pl_name(v_inv.student_user_id) || ' выбрал(а) ' || v_titles
            || '. Подтвердите и оплатите заявки в разделе «Заявки».');
    END IF;
    RETURN jsonb_build_object('student_id', v_inv.student_user_id, 'student', fn_pl_name(v_inv.student_user_id),
                              'age', fn_user_age(v_inv.student_user_id), 'requests', v_reqs);
END;
$$;

-- родитель вводит код в кабинете; неверные попытки журналируются и ограничены (10 в час)
CREATE OR REPLACE FUNCTION fn_pl_link_by_code(p_code TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('parent');
BEGIN
    IF (SELECT count(*) FROM audit_log WHERE user_id = v_uid AND action = 'PARENT_CODE_FAILED'
        AND changed_at > now() - INTERVAL '1 hour') >= 10 THEN
        RAISE EXCEPTION 'Слишком много неверных попыток. Повторите через час' USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM parent_invites WHERE code = fn_pl_norm_code(p_code)) THEN
        -- запись о неудаче должна сохраниться, поэтому не исключение, а ответ с ошибкой
        CALL sp_write_audit(v_uid, 'PARENT_CODE_FAILED', 'parent_invites', NULL);
        RETURN jsonb_build_object('error', 'Код приглашения не найден — проверьте его или попросите ребёнка прислать новый');
    END IF;
    RETURN fn_pl_apply_invite(v_uid, p_code);
END;
$$;

-- регистрация с кодом приглашения: родитель создаёт аккаунт и сразу привязывается к ребёнку
CREATE OR REPLACE FUNCTION fn_api_register_v3(
    p_full_name TEXT, p_email TEXT, p_password TEXT, p_role TEXT, p_birth_date DATE, p_topics JSONB, p_invite TEXT
)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid  INTEGER;
    v_link JSONB;
BEGIN
    IF NULLIF(btrim(p_invite), '') IS NOT NULL AND p_role <> 'parent' THEN
        RAISE EXCEPTION 'Код приглашения вводит родитель — выберите «Я родитель»' USING ERRCODE = '22023';
    END IF;
    v_uid := fn_api_register_v2(p_full_name, p_email, p_password, p_role, p_birth_date, p_topics);
    IF NULLIF(btrim(p_invite), '') IS NOT NULL THEN
        v_link := fn_pl_apply_invite(v_uid, p_invite);   -- при неверном коде регистрация откатывается
    END IF;
    RETURN jsonb_build_object('user_id', v_uid, 'linked', v_link);
END;
$$;

-- почта (исходящие письма пользователя)
CREATE OR REPLACE FUNCTION fn_pl_mailbox(p_mark_read BOOLEAN DEFAULT FALSE)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v JSONB;
BEGIN
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'kind', kind, 'subject', subject, 'body', body,
               'email', email, 'delivered', delivered, 'created_at', created_at, 'read', read_at IS NOT NULL)
               ORDER BY created_at DESC, id DESC), '[]')
    INTO v FROM (SELECT * FROM notifications WHERE user_id = v_uid ORDER BY created_at DESC, id DESC LIMIT 100) n;
    IF p_mark_read THEN
        UPDATE notifications SET read_at = now() WHERE user_id = v_uid AND read_at IS NULL;
    END IF;
    RETURN v;
END;
$$;

-- ---------------------------------------------------------------------
-- 6. Каталог, карточка курса, персональная главная
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_pl_course_json(p_course_id INTEGER)
RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT jsonb_build_object(
        'course_id', c.id, 'title', c.title, 'description', c.description, 'price', c.price,
        'loyalty_points', c.loyalty_points, 'age_group', c.age_group, 'status', c.status,
        'max_students', c.max_students, 'study_plan_id', sp.id, 'study_plan', sp.title, 'discipline', sp.discipline,
        'min_score', (sp.criteria_json ->> 'min_score')::NUMERIC,
        'lessons_count', (SELECT count(*) FROM lessons l WHERE l.course_id = c.id AND l.status <> 'cancelled'),
        'modules_count', (SELECT count(*) FROM course_modules m WHERE m.course_id = c.id),
        'students_count', (SELECT count(*) FROM enrollments e WHERE e.course_id = c.id AND e.status IN ('active', 'completed')),
        'next_lesson_at', (SELECT min(l.scheduled_at) FROM lessons l WHERE l.course_id = c.id AND l.scheduled_at > now()
                             AND l.status = 'planned'),
        'teachers', COALESCE((SELECT jsonb_agg(DISTINCT u.full_name) FROM lessons l JOIN users u ON u.id = l.teacher_id
                              WHERE l.course_id = c.id), '[]'),
        'has_kor', EXISTS (SELECT 1 FROM kor_tests k WHERE k.course_id = c.id))
    FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id
    WHERE c.id = p_course_id;
$$;

CREATE OR REPLACE FUNCTION fn_pl_catalog()
RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT COALESCE(jsonb_agg(fn_pl_course_json(c.id) ORDER BY sp.discipline, c.title), '[]')
    FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id
    WHERE c.status = 'published' AND sp.archived_at IS NULL;
$$;

CREATE OR REPLACE FUNCTION fn_pl_course_card(p_course_id INTEGER)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v JSONB;
    v_disc TEXT;
BEGIN
    SELECT sp.discipline INTO v_disc FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id
    WHERE c.id = p_course_id AND (c.status = 'published' OR fn_app_user_id() IS NOT NULL);
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Курс не найден' USING ERRCODE = 'no_data_found';
    END IF;
    v := fn_pl_course_json(p_course_id);
    v := v || jsonb_build_object(
        'modules', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', m.id, 'position', m.position, 'title', m.title,
                       'goals', m.goals, 'teacher', fn_pl_name(m.teacher_id),
                       'lessons', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', l.id, 'title', l.title,
                                     'scheduled_at', l.scheduled_at, 'duration_min', l.duration_min) ORDER BY l.scheduled_at, l.id)
                                  FROM lessons l WHERE l.module_id = m.id AND l.status <> 'cancelled'), '[]'))
                       ORDER BY m.position) FROM course_modules m WHERE m.course_id = p_course_id), '[]'),
        'similar', COALESCE((SELECT jsonb_agg(fn_pl_course_json(c.id) ORDER BY (sp.discipline = v_disc) DESC, c.title)
                       FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id
                       WHERE c.status = 'published' AND c.id <> p_course_id AND sp.archived_at IS NULL), '[]'));
    RETURN v;
END;
$$;

-- главная после входа: выбранные направления, ближайшие занятия, мои курсы, похожие направления
CREATE OR REPLACE FUNCTION fn_pl_home()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v_students INTEGER[];
    v_disc TEXT[];
    v_topics JSONB;
BEGIN
    -- чьи занятия показывать: свои (ученик), детей (родитель), свои уроки (преподаватель)
    v_students := ARRAY[v_uid] || COALESCE((SELECT array_agg(student_user_id) FROM parent_student_links
                                            WHERE parent_user_id = v_uid AND fn_pl_can_view_child(v_uid, student_user_id)), '{}');
    SELECT preferences_json -> 'topics' INTO v_topics FROM users WHERE id = v_uid;
    SELECT array_agg(DISTINCT sp.discipline) INTO v_disc
    FROM enrollments e JOIN courses c ON c.id = e.course_id JOIN study_plans sp ON sp.id = c.study_plan_id
    WHERE e.student_user_id = ANY (v_students) AND e.status IN ('active', 'completed');
    IF v_disc IS NULL THEN
        SELECT array_agg(DISTINCT sp.discipline) INTO v_disc
        FROM lessons l JOIN courses c ON c.id = l.course_id JOIN study_plans sp ON sp.id = c.study_plan_id
        WHERE l.teacher_id = v_uid;
    END IF;
    IF v_disc IS NULL AND jsonb_typeof(v_topics) = 'array' THEN
        SELECT array_agg(value) INTO v_disc FROM jsonb_array_elements_text(v_topics);
    END IF;
    RETURN jsonb_build_object(
        'name', fn_pl_name(v_uid),
        'disciplines', to_jsonb(COALESCE(v_disc, '{}')),
        'topics', COALESCE(v_topics, '[]'),
        'my_courses', COALESCE((SELECT jsonb_agg(fn_pl_course_json(x.course_id) || jsonb_build_object(
                                    'enrollment_id', x.id, 'enrollment_status', x.status, 'student', fn_pl_name(x.student_user_id),
                                    'student_id', x.student_user_id,
                                    'progress', (SELECT round(100.0 * count(*) FILTER (WHERE lv.completed) / NULLIF(count(*), 0))
                                                 FROM lessons l LEFT JOIN lesson_views lv ON lv.lesson_id = l.id
                                                      AND lv.student_user_id = x.student_user_id
                                                 WHERE l.course_id = x.course_id AND l.status <> 'cancelled'))
                                  ORDER BY x.status, x.enrolled_at DESC)
                                FROM enrollments x WHERE x.student_user_id = ANY (v_students)
                                  AND x.status IN ('active', 'completed')), '[]'),
        'upcoming', COALESCE((SELECT jsonb_agg(t ORDER BY t.scheduled_at) FROM (
                                SELECT DISTINCT ON (l.id) l.id AS lesson_id, l.title, l.scheduled_at, l.duration_min,
                                       c.title AS course_title, sp.discipline, fn_pl_name(l.teacher_id) AS teacher,
                                       m.title AS module_title
                                FROM lessons l JOIN courses c ON c.id = l.course_id
                                JOIN study_plans sp ON sp.id = c.study_plan_id
                                LEFT JOIN course_modules m ON m.id = l.module_id
                                LEFT JOIN enrollments e ON e.course_id = l.course_id AND e.status = 'active'
                                     AND e.student_user_id = ANY (v_students)
                                WHERE l.scheduled_at > now() - INTERVAL '2 hours' AND l.status IN ('planned', 'live')
                                  AND (e.id IS NOT NULL OR l.teacher_id = v_uid)
                                ORDER BY l.id, l.scheduled_at LIMIT 40) t
                              ), '[]'),
        'recommended', COALESCE((SELECT jsonb_agg(fn_pl_course_json(c.id) ORDER BY c.title)
                                 FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id
                                 WHERE c.status = 'published' AND sp.archived_at IS NULL
                                   AND sp.discipline = ANY (COALESCE(v_disc, '{}'))
                                   AND NOT EXISTS (SELECT 1 FROM enrollments e WHERE e.course_id = c.id
                                                   AND e.student_user_id = ANY (v_students))), '[]'),
        'similar', COALESCE((SELECT jsonb_agg(fn_pl_course_json(c.id) ORDER BY sp.discipline, c.title)
                             FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id
                             WHERE c.status = 'published' AND sp.archived_at IS NULL
                               AND NOT (sp.discipline = ANY (COALESCE(v_disc, '{}')))), '[]'));
END;
$$;

-- ---------------------------------------------------------------------
-- 7. Ученик: дашборд, расписание, курс (модули и видео), ДЗ, оценки, КОР
-- ---------------------------------------------------------------------
-- сводка по зачислению: прогресс, ДЗ, средний балл, допуск к КОР
CREATE OR REPLACE FUNCTION fn_pl_enrollment_summary(p_enrollment_id INTEGER)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    e enrollments%ROWTYPE;
    v_k kor_tests%ROWTYPE;
    v_total INT; v_viewed INT; v_hw INT; v_sub INT; v_open INT; v_avg NUMERIC; v_min NUMERIC;
    v_lessons_done INT; v_lessons INT; v_passed BOOLEAN; v_attempts INT; v_best NUMERIC;
    v_cert TEXT;
BEGIN
    SELECT * INTO e FROM enrollments WHERE id = p_enrollment_id;
    IF NOT FOUND THEN
        RETURN NULL;
    END IF;
    SELECT * INTO v_k FROM kor_tests WHERE course_id = e.course_id;
    SELECT count(*) FILTER (WHERE l.status <> 'cancelled'),
           count(*) FILTER (WHERE l.status = 'completed'),
           count(*) FILTER (WHERE lv.completed)
    INTO v_lessons, v_lessons_done, v_viewed
    FROM lessons l LEFT JOIN lesson_views lv ON lv.lesson_id = l.id AND lv.student_user_id = e.student_user_id
    WHERE l.course_id = e.course_id;
    SELECT count(*), count(*) FILTER (WHERE h.status IN ('submitted', 'late', 'reviewing', 'graded')),
           count(*) FILTER (WHERE h.status IN ('pending', 'returned')), avg(h.score)
    INTO v_hw, v_sub, v_open, v_avg
    FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id
    WHERE l.course_id = e.course_id AND h.student_user_id = e.student_user_id;
    v_min := COALESCE(v_k.min_avg, (SELECT (sp.criteria_json ->> 'min_score')::NUMERIC FROM courses c
                                     JOIN study_plans sp ON sp.id = c.study_plan_id WHERE c.id = e.course_id), 0);
    SELECT bool_or(passed), count(*), max(score) INTO v_passed, v_attempts, v_best
    FROM kor_attempts WHERE enrollment_id = e.id AND finished_at IS NOT NULL;
    SELECT certificate_no INTO v_cert FROM certificates WHERE enrollment_id = e.id;
    v_total := v_lessons;
    RETURN jsonb_build_object(
        'enrollment_id', e.id, 'course_id', e.course_id, 'student_id', e.student_user_id, 'status', e.status,
        'group_name', e.group_name, 'enrolled_at', e.enrolled_at,
        'lessons_total', v_total, 'lessons_completed', v_lessons_done, 'lessons_viewed', v_viewed,
        'progress', CASE WHEN v_total > 0 THEN round(100.0 * v_viewed / v_total) ELSE 0 END,
        'hw_total', v_hw, 'hw_submitted', v_sub, 'hw_open', v_open, 'avg_score', round(v_avg, 1),
        'kor', jsonb_build_object(
            'exists', v_k.course_id IS NOT NULL, 'title', v_k.title, 'min_avg', v_min, 'pass_score', v_k.pass_score,
            'all_submitted', v_hw > 0 AND v_open = 0, 'avg_ok', v_avg IS NOT NULL AND v_avg >= v_min,
            'admitted', v_hw > 0 AND v_open = 0 AND v_avg IS NOT NULL AND v_avg >= v_min,
            'opened', EXISTS (SELECT 1 FROM kor_access a WHERE a.enrollment_id = e.id),
            'attempts', v_attempts, 'max_attempts', COALESCE(v_k.max_attempts, 3),
            'best_score', v_best, 'passed', COALESCE(v_passed, FALSE)),
        'certificate_no', v_cert);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_student_dashboard()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('student');
    v_points INTEGER := fn_pl_loyalty_points(v_uid);
BEGIN
    RETURN jsonb_build_object(
        'age', fn_user_age(v_uid), 'is_minor', fn_is_minor(v_uid),
        'next_lesson', (SELECT jsonb_build_object('lesson_id', l.id, 'title', l.title, 'scheduled_at', l.scheduled_at,
                                'course_title', c.title, 'teacher', fn_pl_name(l.teacher_id), 'duration_min', l.duration_min)
                        FROM lessons l JOIN courses c ON c.id = l.course_id
                        JOIN enrollments e ON e.course_id = l.course_id AND e.student_user_id = v_uid AND e.status = 'active'
                        WHERE l.scheduled_at > now() - INTERVAL '1 hour' AND l.status IN ('planned', 'live')
                        ORDER BY l.scheduled_at LIMIT 1),
        'courses', COALESCE((SELECT jsonb_agg(fn_pl_enrollment_summary(e.id) || jsonb_build_object('title', c.title,
                                 'discipline', sp.discipline) ORDER BY e.status, e.enrolled_at DESC)
                             FROM enrollments e JOIN courses c ON c.id = e.course_id JOIN study_plans sp ON sp.id = c.study_plan_id
                             WHERE e.student_user_id = v_uid AND e.status IN ('active', 'completed')), '[]'),
        'loyalty', jsonb_build_object('points', v_points) || fn_pl_level(v_points),
        'fresh_grades', COALESCE((SELECT jsonb_agg(t) FROM (
                                    SELECT h.id, l.title AS lesson_title, c.title AS course_title, h.score, h.feedback,
                                           h.reviewed_at, h.submitted_at
                                    FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id
                                    JOIN courses c ON c.id = l.course_id
                                    WHERE h.student_user_id = v_uid AND h.status = 'graded'
                                    ORDER BY COALESCE(h.reviewed_at, h.submitted_at) DESC NULLS LAST LIMIT 5) t), '[]'),
        'hw_todo', (SELECT count(*) FROM homework_submissions WHERE student_user_id = v_uid AND status IN ('pending', 'returned')),
        'requests', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', r.id, 'course_title', c.title, 'status', r.status,
                                  'parent', fn_pl_name(r.parent_user_id), 'parent_comment', r.parent_comment,
                                  'created_at', r.created_at) ORDER BY r.created_at DESC)
                              FROM enrollment_requests r JOIN courses c ON c.id = r.course_id
                              WHERE r.student_user_id = v_uid AND r.created_at > now() - INTERVAL '90 days'), '[]'),
        'unpaid', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', i.id, 'invoice_no', i.invoice_no, 'amount', i.amount,
                                'course_title', c.title))
                            FROM invoices i JOIN courses c ON c.id = i.course_id
                            WHERE i.payer_user_id = v_uid AND i.status = 'issued'), '[]'));
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_student_schedule()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('student');
BEGIN
    RETURN COALESCE((SELECT jsonb_agg(jsonb_build_object(
                'lesson_id', l.id, 'title', l.title, 'scheduled_at', l.scheduled_at, 'duration_min', l.duration_min,
                'status', l.status, 'course_id', c.id, 'course_title', c.title, 'discipline', sp.discipline,
                'module_title', m.title, 'teacher', fn_pl_name(l.teacher_id), 'video_url', l.video_url,
                'viewed', COALESCE(lv.completed, FALSE), 'progress_pct', COALESCE(lv.progress_pct, 0),
                'hw_status', h.status) ORDER BY l.scheduled_at, l.id)
            FROM lessons l JOIN courses c ON c.id = l.course_id JOIN study_plans sp ON sp.id = c.study_plan_id
            JOIN enrollments e ON e.course_id = c.id AND e.student_user_id = v_uid AND e.status IN ('active', 'completed')
            LEFT JOIN course_modules m ON m.id = l.module_id
            LEFT JOIN lesson_views lv ON lv.lesson_id = l.id AND lv.student_user_id = v_uid
            LEFT JOIN homework_submissions h ON h.lesson_id = l.id AND h.student_user_id = v_uid
            WHERE l.status <> 'cancelled'), '[]');
END;
$$;

-- курс глазами ученика (или родителя с доступом): модули → уроки → видео и ДЗ
CREATE OR REPLACE FUNCTION fn_pl_course_learning(p_course_id INTEGER, p_student INTEGER DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v_sid INTEGER := COALESCE(p_student, v_uid);
    v_enr INTEGER;
BEGIN
    IF v_sid <> v_uid THEN
        PERFORM fn_pl_assert_child(v_uid, v_sid);
    END IF;
    SELECT id INTO v_enr FROM enrollments WHERE student_user_id = v_sid AND course_id = p_course_id
      AND status IN ('active', 'completed', 'suspended');
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ученик не записан на этот курс' USING ERRCODE = 'insufficient_privilege';
    END IF;
    RETURN fn_pl_course_json(p_course_id) || fn_pl_enrollment_summary(v_enr) || jsonb_build_object(
        'modules', COALESCE((SELECT jsonb_agg(s.x ORDER BY s.pos) FROM (
            SELECT COALESCE(m.position, 999) AS pos, jsonb_build_object(
                'id', m.id, 'position', m.position, 'title', COALESCE(m.title, 'Без модуля'), 'goals', m.goals,
                'teacher', fn_pl_name(m.teacher_id),
                'lessons', jsonb_agg(jsonb_build_object(
                    'lesson_id', l.id, 'title', l.title, 'scheduled_at', l.scheduled_at, 'status', l.status,
                    'duration_min', l.duration_min, 'video_url', l.video_url, 'teacher', fn_pl_name(l.teacher_id),
                    'teacher_id', l.teacher_id,
                    'homework_task', COALESCE(l.homework_task, CASE WHEN h.id IS NOT NULL THEN
                        'Выполните практическое задание по теме «' || l.title || '» и опишите ход решения.' END),
                    'review_text', l.review_text, 'review_published_at', l.review_published_at,
                    'viewed', COALESCE(lv.completed, FALSE), 'progress_pct', COALESCE(lv.progress_pct, 0),
                    'hw', CASE WHEN h.id IS NULL THEN NULL ELSE jsonb_build_object(
                        'id', h.id, 'status', h.status, 'deadline_at', h.deadline_at, 'submitted_at', h.submitted_at,
                        'score', h.score, 'feedback', h.feedback, 'answer_text', h.answer_text,
                        'attachment_name', h.attachment_name, 'returned_count', h.returned_count,
                        'reviewed_at', h.reviewed_at) END)
                  ORDER BY l.scheduled_at, l.id)) AS x
            FROM lessons l
            LEFT JOIN course_modules m ON m.id = l.module_id
            LEFT JOIN lesson_views lv ON lv.lesson_id = l.id AND lv.student_user_id = v_sid
            LEFT JOIN homework_submissions h ON h.lesson_id = l.id AND h.student_user_id = v_sid
            WHERE l.course_id = p_course_id AND l.status <> 'cancelled'
            GROUP BY m.id, m.position, m.title, m.goals, m.teacher_id) s), '[]'));
END;
$$;

-- видеохостинг сообщает прогресс просмотра; ≥ 90 % — урок просмотрен (+ баллы)
CREATE OR REPLACE FUNCTION fn_pl_lesson_progress(p_lesson_id INTEGER, p_progress INTEGER)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('student');
    v_done BOOLEAN;
    v_pts INTEGER := 0;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lessons l JOIN enrollments e ON e.course_id = l.course_id
                   WHERE l.id = p_lesson_id AND e.student_user_id = v_uid AND e.status IN ('active', 'completed')) THEN
        RAISE EXCEPTION 'Урок недоступен: нет зачисления на курс' USING ERRCODE = 'insufficient_privilege';
    END IF;
    p_progress := GREATEST(0, LEAST(100, COALESCE(p_progress, 0)));
    INSERT INTO lesson_views (student_user_id, lesson_id, progress_pct, completed)
    VALUES (v_uid, p_lesson_id, p_progress, p_progress >= 90)
    ON CONFLICT (student_user_id, lesson_id) DO UPDATE
        SET progress_pct = GREATEST(lesson_views.progress_pct, EXCLUDED.progress_pct),
            completed = lesson_views.completed OR EXCLUDED.completed,
            updated_at = now()
    RETURNING completed INTO v_done;
    IF v_done THEN
        v_pts := fn_pl_award(v_uid, 'lesson_viewed', p_lesson_id);
    END IF;
    RETURN jsonb_build_object('lesson_id', p_lesson_id, 'completed', v_done, 'points_awarded', v_pts,
                              'progress_pct', (SELECT progress_pct FROM lesson_views
                                               WHERE student_user_id = v_uid AND lesson_id = p_lesson_id));
END;
$$;

-- данные для страницы видеохостинга (только ученикам курса, преподавателю и персоналу)
CREATE OR REPLACE FUNCTION fn_pl_video(p_lesson_id INTEGER)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v JSONB;
BEGIN
    IF NOT (EXISTS (SELECT 1 FROM lessons l JOIN enrollments e ON e.course_id = l.course_id
                    WHERE l.id = p_lesson_id AND e.status IN ('active', 'completed')
                      AND (e.student_user_id = v_uid OR fn_pl_can_view_child(v_uid, e.student_user_id)))
            OR EXISTS (SELECT 1 FROM lessons WHERE id = p_lesson_id AND teacher_id = v_uid)
            OR fn_has_role(v_uid, 'methodist') OR fn_has_role(v_uid, 'admin')) THEN
        RAISE EXCEPTION 'Видео недоступно' USING ERRCODE = 'insufficient_privilege';
    END IF;
    SELECT jsonb_build_object('lesson_id', l.id, 'title', l.title, 'course_title', c.title, 'discipline', sp.discipline,
               'module_title', m.title, 'teacher', fn_pl_name(l.teacher_id), 'duration_min', l.duration_min,
               'video_url', l.video_url,
               'progress_pct', (SELECT progress_pct FROM lesson_views WHERE lesson_id = l.id AND student_user_id = v_uid),
               'chapters', jsonb_build_array('Введение', 'Теория', 'Разбор примера', 'Практика', 'Итоги'))
    INTO v
    FROM lessons l JOIN courses c ON c.id = l.course_id JOIN study_plans sp ON sp.id = c.study_plan_id
    LEFT JOIN course_modules m ON m.id = l.module_id WHERE l.id = p_lesson_id;
    RETURN v;
END;
$$;

-- сдача ДЗ (текст и имя файла); повторная сдача после возврата на доработку
CREATE OR REPLACE FUNCTION fn_pl_hw_submit(p_lesson_id INTEGER, p_text TEXT, p_attachment TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('student');
    v_hw homework_submissions%ROWTYPE;
    v_lesson lessons%ROWTYPE;
    v_deadline TIMESTAMPTZ;
BEGIN
    PERFORM fn_pl_perm('student', 'homework.submit');
    IF COALESCE(btrim(p_text), '') = '' AND COALESCE(btrim(p_attachment), '') = '' THEN
        RAISE EXCEPTION 'Добавьте ответ текстом или прикрепите файл';
    END IF;
    SELECT * INTO v_lesson FROM lessons WHERE id = p_lesson_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Урок не найден';
    END IF;
    SELECT * INTO v_hw FROM homework_submissions WHERE lesson_id = p_lesson_id AND student_user_id = v_uid FOR UPDATE;
    IF NOT FOUND THEN
        -- ученик записался после выдачи задания или задание есть в уроке — создаём работу
        IF v_lesson.homework_task IS NULL AND NOT EXISTS (SELECT 1 FROM homework_submissions WHERE lesson_id = p_lesson_id) THEN
            RAISE EXCEPTION 'По этому уроку задание не выдавалось';
        END IF;
        SELECT max(deadline_at) INTO v_deadline FROM homework_submissions WHERE lesson_id = p_lesson_id;
        INSERT INTO homework_submissions (lesson_id, student_user_id, deadline_at, status)
        VALUES (p_lesson_id, v_uid, GREATEST(COALESCE(v_deadline, now()), now() + INTERVAL '3 days'), 'pending')
        RETURNING * INTO v_hw;
    END IF;
    IF v_hw.status NOT IN ('pending', 'returned') THEN
        RAISE EXCEPTION 'Работа уже отправлена (статус «%»)', v_hw.status;
    END IF;
    UPDATE homework_submissions SET answer_text = left(p_text, 10000), attachment_name = left(p_attachment, 255)
    WHERE id = v_hw.id;
    CALL sp_submit_homework(p_lesson_id, v_uid);
    PERFORM fn_pl_award(v_uid, 'hw_submitted', v_hw.id);
    RETURN (SELECT jsonb_build_object('id', id, 'status', status, 'submitted_at', submitted_at)
            FROM homework_submissions WHERE id = v_hw.id);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_student_homework(p_student INTEGER DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v_sid INTEGER := COALESCE(p_student, v_uid);
BEGIN
    IF v_sid <> v_uid THEN
        PERFORM fn_pl_assert_child(v_uid, v_sid);
    END IF;
    RETURN COALESCE((SELECT jsonb_agg(jsonb_build_object(
                'id', h.id, 'lesson_id', l.id, 'lesson_title', l.title, 'course_id', c.id, 'course_title', c.title,
                'module_title', m.title, 'teacher', fn_pl_name(l.teacher_id), 'teacher_id', l.teacher_id,
                'task', COALESCE(l.homework_task, 'Выполните практическое задание по теме «' || l.title || '» и опишите ход решения.'),
                'status', h.status, 'deadline_at', h.deadline_at, 'submitted_at', h.submitted_at, 'score', h.score,
                'feedback', h.feedback, 'answer_text', h.answer_text, 'attachment_name', h.attachment_name,
                'returned_count', h.returned_count, 'reviewed_at', h.reviewed_at,
                'review_text', l.review_text, 'review_published_at', l.review_published_at)
              ORDER BY CASE h.status WHEN 'returned' THEN 0 WHEN 'pending' THEN 1 WHEN 'reviewing' THEN 2
                                     WHEN 'submitted' THEN 3 WHEN 'late' THEN 3 ELSE 4 END,
                       h.deadline_at DESC NULLS LAST)
            FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id JOIN courses c ON c.id = l.course_id
            LEFT JOIN course_modules m ON m.id = l.module_id
            WHERE h.student_user_id = v_sid), '[]');
END;
$$;

-- журнал оценок по модулям, средний балл, допуск к КОР
CREATE OR REPLACE FUNCTION fn_pl_grades(p_student INTEGER DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v_sid INTEGER := COALESCE(p_student, v_uid);
BEGIN
    IF v_sid <> v_uid THEN
        PERFORM fn_pl_assert_child(v_uid, v_sid);
    END IF;
    RETURN jsonb_build_object(
        'student_id', v_sid, 'student', fn_pl_name(v_sid),
        'avg_score', (SELECT round(avg(score), 1) FROM homework_submissions WHERE student_user_id = v_sid AND score IS NOT NULL),
        'courses', COALESCE((SELECT jsonb_agg(fn_pl_enrollment_summary(e.id) || jsonb_build_object(
                'title', c.title, 'discipline', sp.discipline,
                'modules', COALESCE((SELECT jsonb_agg(s.mm ORDER BY s.pos) FROM (
                    SELECT COALESCE(m.position, 999) AS pos, jsonb_build_object(
                        'title', COALESCE(m.title, 'Без модуля'),
                        'avg', round(avg(h.score), 1),
                        'works', jsonb_agg(jsonb_build_object('lesson_title', l.title, 'score', h.score, 'status', h.status,
                                           'submitted_at', h.submitted_at, 'deadline_at', h.deadline_at)
                                           ORDER BY l.scheduled_at, l.id)) AS mm
                    FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id
                    LEFT JOIN course_modules m ON m.id = l.module_id
                    WHERE l.course_id = e.course_id AND h.student_user_id = v_sid
                    GROUP BY m.id, m.position, m.title) s), '[]'))
              ORDER BY e.status, e.enrolled_at DESC)
            FROM enrollments e JOIN courses c ON c.id = e.course_id JOIN study_plans sp ON sp.id = c.study_plan_id
            WHERE e.student_user_id = v_sid AND e.status IN ('active', 'completed')), '[]'));
END;
$$;

-- КОР: начать попытку (вопросы без правильных ответов)
CREATE OR REPLACE FUNCTION fn_pl_kor_start(p_enrollment_id INTEGER)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('student');
    v_sum JSONB;
    v_k kor_tests%ROWTYPE;
    v_att INTEGER;
BEGIN
    PERFORM fn_pl_perm('student', 'kor.take');
    IF NOT EXISTS (SELECT 1 FROM enrollments WHERE id = p_enrollment_id AND student_user_id = v_uid) THEN
        RAISE EXCEPTION 'Зачисление не найдено' USING ERRCODE = 'insufficient_privilege';
    END IF;
    v_sum := fn_pl_enrollment_summary(p_enrollment_id) -> 'kor';
    SELECT k.* INTO v_k FROM kor_tests k JOIN enrollments e ON e.course_id = k.course_id WHERE e.id = p_enrollment_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Для курса не настроен итоговый контроль';
    ELSIF NOT (v_sum ->> 'opened')::BOOLEAN THEN
        RAISE EXCEPTION 'Итоговый контроль ещё не открыт методистом';
    ELSIF (v_sum ->> 'passed')::BOOLEAN THEN
        RAISE EXCEPTION 'Итоговый контроль уже сдан';
    ELSIF (v_sum ->> 'attempts')::INTEGER >= v_k.max_attempts THEN
        RAISE EXCEPTION 'Попытки закончились (%)', v_k.max_attempts;
    END IF;
    SELECT id INTO v_att FROM kor_attempts WHERE enrollment_id = p_enrollment_id AND finished_at IS NULL;
    IF NOT FOUND THEN
        INSERT INTO kor_attempts (enrollment_id) VALUES (p_enrollment_id) RETURNING id INTO v_att;
    END IF;
    RETURN jsonb_build_object('attempt_id', v_att, 'title', v_k.title, 'pass_score', v_k.pass_score,
        'criteria', v_k.criteria_json,
        'questions', COALESCE((SELECT jsonb_agg(jsonb_build_object('n', n - 1, 'q', q -> 'q', 'options', q -> 'options') ORDER BY n)
                               FROM jsonb_array_elements(v_k.questions_json) WITH ORDINALITY AS t(q, n)), '[]'));
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_kor_submit(p_enrollment_id INTEGER, p_answers JSONB)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('student');
    v_k kor_tests%ROWTYPE;
    v_att INTEGER;
    v_total INTEGER;
    v_ok INTEGER := 0;
    v_score NUMERIC;
    v_passed BOOLEAN;
    q JSONB;
    n INTEGER;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM enrollments WHERE id = p_enrollment_id AND student_user_id = v_uid) THEN
        RAISE EXCEPTION 'Зачисление не найдено' USING ERRCODE = 'insufficient_privilege';
    END IF;
    SELECT id INTO v_att FROM kor_attempts WHERE enrollment_id = p_enrollment_id AND finished_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Нет начатой попытки итогового контроля';
    END IF;
    SELECT k.* INTO v_k FROM kor_tests k JOIN enrollments e ON e.course_id = k.course_id WHERE e.id = p_enrollment_id;
    v_total := jsonb_array_length(v_k.questions_json);
    FOR q, n IN SELECT value, ordinality - 1 FROM jsonb_array_elements(v_k.questions_json) WITH ORDINALITY LOOP
        IF (p_answers ->> n::TEXT) IS NOT NULL AND (p_answers ->> n::TEXT) = (q ->> 'answer') THEN
            v_ok := v_ok + 1;
        END IF;
    END LOOP;
    v_score := CASE WHEN v_total > 0 THEN round(100.0 * v_ok / v_total, 1) ELSE 0 END;
    v_passed := v_score >= v_k.pass_score;
    UPDATE kor_attempts SET finished_at = now(), score = v_score, passed = v_passed, answers_json = p_answers
    WHERE id = v_att;
    CALL sp_write_audit(v_uid, CASE WHEN v_passed THEN 'KOR_PASSED' ELSE 'KOR_FAILED' END, 'kor_attempts', v_att);
    IF v_passed THEN
        PERFORM fn_pl_award(v_uid, 'kor_passed', p_enrollment_id);
        PERFORM fn_pl_notify(m.id, 'kor', 'КОР сдан — можно фиксировать сертификат',
                             fn_pl_name(v_uid) || ' сдал(а) итоговый контроль «' || v_k.title || '» на ' || v_score || ' баллов.')
        FROM (SELECT DISTINCT sp.methodist_id AS id FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id
              WHERE c.id = v_k.course_id) m;
    END IF;
    RETURN jsonb_build_object('score', v_score, 'passed', v_passed, 'correct', v_ok, 'total', v_total,
                              'pass_score', v_k.pass_score);
END;
$$;

-- лояльность (свои баллы или ребёнка)
CREATE OR REPLACE FUNCTION fn_pl_loyalty(p_student INTEGER DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v_sid INTEGER := COALESCE(p_student, v_uid);
    v_points INTEGER;
    v_views INTEGER; v_hw INTEGER; v_exc INTEGER; v_cert INTEGER; v_kor INTEGER;
BEGIN
    IF v_sid <> v_uid THEN
        PERFORM fn_pl_assert_child(v_uid, v_sid);
    END IF;
    v_points := fn_pl_loyalty_points(v_sid);
    SELECT count(*) FILTER (WHERE completed) INTO v_views FROM lesson_views WHERE student_user_id = v_sid;
    SELECT count(*) FILTER (WHERE submitted_at IS NOT NULL), count(*) FILTER (WHERE score >= 90)
    INTO v_hw, v_exc FROM homework_submissions WHERE student_user_id = v_sid;
    SELECT count(*) INTO v_cert FROM certificates c JOIN enrollments e ON e.id = c.enrollment_id
    WHERE e.student_user_id = v_sid AND c.status = 'issued';
    SELECT count(*) INTO v_kor FROM kor_attempts a JOIN enrollments e ON e.id = a.enrollment_id
    WHERE e.student_user_id = v_sid AND a.passed;
    RETURN jsonb_build_object('points', v_points) || fn_pl_level(v_points) || jsonb_build_object(
        'from_certificates', COALESCE((SELECT sum(c.loyalty_balance) FROM certificates c JOIN enrollments e ON e.id = c.enrollment_id
                                       WHERE e.student_user_id = v_sid AND c.status = 'issued'), 0),
        'events', COALESCE((SELECT jsonb_agg(jsonb_build_object('rule', r.title, 'points', le.points, 'created_at', le.created_at)
                                             ORDER BY le.created_at DESC)
                            FROM (SELECT * FROM loyalty_events WHERE student_user_id = v_sid ORDER BY created_at DESC LIMIT 30) le
                            JOIN loyalty_rules r ON r.code = le.rule_code), '[]'),
        'rules', (SELECT jsonb_agg(jsonb_build_object('code', code, 'title', title, 'points', points) ORDER BY points)
                  FROM loyalty_rules WHERE active),
        'promos', COALESCE((SELECT jsonb_agg(jsonb_build_object('title', title, 'multiplier', multiplier, 'ends_on', ends_on))
                            FROM loyalty_promos WHERE active AND current_date BETWEEN starts_on AND ends_on), '[]'),
        'badges', jsonb_build_array(
            jsonb_build_object('code', 'first_lesson', 'title', 'Первый урок', 'icon', '▶', 'earned', v_views >= 1, 'hint', 'Посмотрите первый видеоурок'),
            jsonb_build_object('code', 'marathon', 'title', 'Марафонец', 'icon', '⚡', 'earned', v_views >= 10, 'hint', '10 просмотренных уроков'),
            jsonb_build_object('code', 'five_hw', 'title', 'Пять заданий', 'icon', '✎', 'earned', v_hw >= 5, 'hint', 'Сдайте 5 домашних заданий'),
            jsonb_build_object('code', 'excellent', 'title', 'Отличник', 'icon', '★', 'earned', v_exc >= 3, 'hint', '3 работы на 90+ баллов'),
            jsonb_build_object('code', 'kor', 'title', 'Итоговый контроль', 'icon', '◆', 'earned', v_kor >= 1, 'hint', 'Сдайте КОР'),
            jsonb_build_object('code', 'certified', 'title', 'Сертифицирован', 'icon', '✦', 'earned', v_cert >= 1, 'hint', 'Получите сертификат')));
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_certificates(p_student INTEGER DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v_sid INTEGER := COALESCE(p_student, v_uid);
BEGIN
    IF v_sid <> v_uid THEN
        PERFORM fn_pl_assert_child(v_uid, v_sid);
    END IF;
    RETURN COALESCE((SELECT jsonb_agg(jsonb_build_object(
                'certificate_no', ct.certificate_no, 'issued_at', ct.issued_at, 'status', ct.status,
                'course_title', c.title, 'discipline', sp.discipline, 'student', fn_pl_name(e.student_user_id),
                'issued_by', fn_pl_name(ct.issued_by), 'loyalty_balance', ct.loyalty_balance,
                'synced', r.certificate_id IS NOT NULL, 'synced_at', r.synced_at,
                'public_path', COALESCE(r.public_path, '/verify/' || ct.certificate_no),
                'kor_score', (SELECT max(score) FROM kor_attempts a WHERE a.enrollment_id = e.id AND a.passed),
                'avg_score', (SELECT round(avg(h.score), 1) FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id
                              WHERE l.course_id = e.course_id AND h.student_user_id = e.student_user_id))
              ORDER BY ct.issued_at DESC)
            FROM certificates ct JOIN enrollments e ON e.id = ct.enrollment_id JOIN courses c ON c.id = e.course_id
            JOIN study_plans sp ON sp.id = c.study_plan_id
            LEFT JOIN certificate_registry r ON r.certificate_id = ct.id
            WHERE e.student_user_id = v_sid), '[]');
END;
$$;

-- публичная проверка сертификата (сервис проверки): только безопасные поля
CREATE OR REPLACE FUNCTION fn_pl_verify_certificate(p_no TEXT)
RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT COALESCE((SELECT jsonb_build_object('valid', ct.status = 'issued', 'status', ct.status,
                        'certificate_no', ct.certificate_no, 'issued_at', ct.issued_at,
                        'student', fn_mask_full_name(u.full_name), 'course_title', c.title, 'discipline', sp.discipline,
                        'registry', r.service, 'synced_at', r.synced_at)
                     FROM certificates ct JOIN enrollments e ON e.id = ct.enrollment_id
                     JOIN users u ON u.id = e.student_user_id JOIN courses c ON c.id = e.course_id
                     JOIN study_plans sp ON sp.id = c.study_plan_id
                     LEFT JOIN certificate_registry r ON r.certificate_id = ct.id
                     WHERE ct.certificate_no = upper(btrim(p_no))),
                    jsonb_build_object('valid', FALSE, 'status', 'not_found', 'certificate_no', p_no));
$$;

-- ---------------------------------------------------------------------
-- 8. Заявки, счета и оплата через платёжный шлюз (возрастное правило)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_pl_issue_invoice(p_request_id INTEGER, p_payer INTEGER)
RETURNS INTEGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    r enrollment_requests%ROWTYPE;
    v_id INTEGER;
BEGIN
    SELECT * INTO r FROM enrollment_requests WHERE id = p_request_id;
    SELECT id INTO v_id FROM invoices WHERE request_id = p_request_id AND status = 'issued';
    IF FOUND THEN
        RETURN v_id;
    END IF;
    INSERT INTO invoices (invoice_no, request_id, payer_user_id, student_user_id, course_id, group_name, amount)
    SELECT 'INV-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('invoices_id_seq')::TEXT, 6, '0'),
           r.id, p_payer, r.student_user_id, r.course_id, r.group_name, c.price
    FROM courses c WHERE c.id = r.course_id
    RETURNING id INTO v_id;
    -- номер совпадает с id (nextval выше уже занял значение) — выравниваем
    UPDATE invoices SET invoice_no = 'INV-' || to_char(created_at, 'YYYY') || '-' || lpad(id::TEXT, 6, '0') WHERE id = v_id;
    PERFORM fn_pl_notify(p_payer, 'invoice', 'Счёт на оплату курса',
        'Выставлен счёт ' || (SELECT invoice_no || ' на ' || amount || ' ₽' FROM invoices WHERE id = v_id)
        || '. Оплатите его в личном кабинете через платёжный шлюз.');
    RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_default_group(p_course_id INTEGER)
RETURNS TEXT
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT COALESCE((SELECT group_name FROM enrollments WHERE course_id = p_course_id AND group_name IS NOT NULL
                     GROUP BY group_name ORDER BY count(*) DESC, group_name LIMIT 1), 'GR-' || p_course_id);
$$;

-- ученик: заявка на курс. <18 → родителю (уведомление по почте); 18+ → сразу счёт
CREATE OR REPLACE FUNCTION fn_pl_request_course(p_course_id INTEGER, p_parent_id INTEGER, p_comment TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('student');
    v_minor BOOLEAN := fn_is_minor(v_uid);
    v_course RECORD;
    v_parent INTEGER;
    v_req INTEGER;
    v_inv INTEGER;
BEGIN
    PERFORM fn_pl_perm('student', 'course.enroll');
    SELECT c.*, sp.archived_at INTO v_course FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id WHERE c.id = p_course_id;
    IF NOT FOUND OR v_course.status <> 'published' OR v_course.archived_at IS NOT NULL THEN
        RAISE EXCEPTION 'Запись на курс закрыта';
    END IF;
    IF v_minor IS NULL THEN
        RAISE EXCEPTION 'Укажите дату рождения в профиле — от неё зависит порядок записи и оплаты';
    END IF;
    IF v_minor AND v_course.age_group = '18+' THEN
        RAISE EXCEPTION 'Курс доступен ученикам с 18 лет';
    END IF;
    IF EXISTS (SELECT 1 FROM enrollments WHERE student_user_id = v_uid AND course_id = p_course_id) THEN
        RAISE EXCEPTION 'Вы уже записаны на этот курс';
    END IF;
    IF EXISTS (SELECT 1 FROM enrollment_requests WHERE student_user_id = v_uid AND course_id = p_course_id
               AND status IN ('pending', 'approved')) THEN
        RAISE EXCEPTION 'Заявка на этот курс уже отправлена';
    END IF;
    IF v_minor THEN
        SELECT parent_user_id INTO v_parent FROM parent_student_links
        WHERE student_user_id = v_uid AND confirmed_at IS NOT NULL
          AND (p_parent_id IS NULL OR parent_user_id = p_parent_id)
        ORDER BY id LIMIT 1;
        IF NOT FOUND THEN
            IF p_parent_id IS NOT NULL THEN
                RAISE EXCEPTION 'Этот родитель не привязан к вашему кабинету';
            END IF;
            -- родителя ещё нет: заявка ждёт его; ученик передаёт родителю ссылку и код
            INSERT INTO enrollment_requests (student_user_id, course_id, parent_user_id, created_by, group_name,
                                             status, student_comment)
            VALUES (v_uid, p_course_id, NULL, v_uid, fn_pl_default_group(p_course_id), 'pending', left(p_comment, 500))
            RETURNING id INTO v_req;
            CALL sp_write_audit(v_uid, 'REQUEST_WAITING_PARENT', 'enrollment_requests', v_req);
            RETURN jsonb_build_object('request_id', v_req, 'status', 'pending', 'parent', NULL, 'next', 'invite_parent',
                                      'invite', fn_pl_parent_invite(FALSE));
        END IF;
        INSERT INTO enrollment_requests (student_user_id, course_id, parent_user_id, created_by, group_name,
                                         status, student_comment)
        VALUES (v_uid, p_course_id, v_parent, v_uid, fn_pl_default_group(p_course_id), 'pending', left(p_comment, 500))
        RETURNING id INTO v_req;
        PERFORM fn_pl_notify(v_parent, 'request', 'Заявка на курс от ребёнка',
            fn_pl_name(v_uid) || ' просит записать его(её) на курс «' || v_course.title || '» (' || v_course.price
            || ' ₽). Подтвердите и оплатите заявку в разделе «Заявки».');
        CALL sp_write_audit(v_uid, 'REQUEST_TO_PARENT', 'enrollment_requests', v_req);
        RETURN jsonb_build_object('request_id', v_req, 'status', 'pending', 'parent', fn_pl_name(v_parent), 'next', 'wait_parent');
    END IF;
    INSERT INTO enrollment_requests (student_user_id, course_id, parent_user_id, created_by, group_name, status,
                                     student_comment, decided_at)
    VALUES (v_uid, p_course_id, NULL, v_uid, fn_pl_default_group(p_course_id), 'approved', left(p_comment, 500), now())
    RETURNING id INTO v_req;
    v_inv := fn_pl_issue_invoice(v_req, v_uid);
    CALL sp_write_audit(v_uid, 'REQUEST_SELF', 'enrollment_requests', v_req);
    RETURN jsonb_build_object('request_id', v_req, 'status', 'approved', 'invoice_id', v_inv, 'next', 'pay');
END;
$$;

-- родитель: запись своего ребёнка младше 18 лет (заявка сразу одобрена, счёт родителю)
CREATE OR REPLACE FUNCTION fn_pl_parent_request(p_student INTEGER, p_course_id INTEGER, p_group TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('parent');
    v_course courses%ROWTYPE;
    v_req INTEGER;
    v_inv INTEGER;
BEGIN
    PERFORM fn_pl_perm('parent', 'course.enroll');
    IF NOT EXISTS (SELECT 1 FROM parent_student_links WHERE parent_user_id = v_uid AND student_user_id = p_student
                   AND confirmed_at IS NOT NULL) THEN
        RAISE EXCEPTION 'Ученик не связан с вами' USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF fn_is_minor(p_student) IS FALSE THEN
        RAISE EXCEPTION 'Совершеннолетний ученик записывается и оплачивает обучение самостоятельно';
    END IF;
    SELECT * INTO v_course FROM courses WHERE id = p_course_id;
    IF NOT FOUND OR v_course.status <> 'published' THEN
        RAISE EXCEPTION 'Запись на курс закрыта';
    ELSIF v_course.age_group = '18+' THEN
        RAISE EXCEPTION 'Курс доступен ученикам с 18 лет';
    END IF;
    IF EXISTS (SELECT 1 FROM enrollments WHERE student_user_id = p_student AND course_id = p_course_id) THEN
        RAISE EXCEPTION 'Ребёнок уже записан на этот курс';
    END IF;
    SELECT id INTO v_req FROM enrollment_requests WHERE student_user_id = p_student AND course_id = p_course_id
      AND status IN ('pending', 'approved') FOR UPDATE;
    IF FOUND THEN
        UPDATE enrollment_requests SET status = 'approved', decided_at = now(), parent_user_id = v_uid,
               group_name = COALESCE(NULLIF(p_group, ''), group_name)
        WHERE id = v_req;
    ELSE
        INSERT INTO enrollment_requests (student_user_id, course_id, parent_user_id, created_by, group_name, status, decided_at)
        VALUES (p_student, p_course_id, v_uid, v_uid, COALESCE(NULLIF(p_group, ''), fn_pl_default_group(p_course_id)),
                'approved', now())
        RETURNING id INTO v_req;
    END IF;
    v_inv := fn_pl_issue_invoice(v_req, v_uid);
    RETURN jsonb_build_object('request_id', v_req, 'invoice_id', v_inv, 'next', 'pay');
END;
$$;

-- родитель: подтвердить (→ счёт) или отклонить заявку ребёнка с комментарием
CREATE OR REPLACE FUNCTION fn_pl_request_decide(p_request_id INTEGER, p_approve BOOLEAN, p_comment TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('parent');
    r enrollment_requests%ROWTYPE;
    v_inv INTEGER;
BEGIN
    SELECT * INTO r FROM enrollment_requests WHERE id = p_request_id FOR UPDATE;
    IF NOT FOUND OR r.parent_user_id IS DISTINCT FROM v_uid THEN
        RAISE EXCEPTION 'Заявка не найдена' USING ERRCODE = 'insufficient_privilege';
    ELSIF r.status <> 'pending' THEN
        RAISE EXCEPTION 'Заявка уже рассмотрена (статус %)', r.status;
    END IF;
    IF NOT p_approve AND COALESCE(btrim(p_comment), '') = '' THEN
        RAISE EXCEPTION 'Укажите причину отказа — ребёнок увидит комментарий';
    END IF;
    UPDATE enrollment_requests SET status = CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
           parent_comment = left(p_comment, 500), decided_at = now()
    WHERE id = p_request_id;
    IF p_approve THEN
        v_inv := fn_pl_issue_invoice(p_request_id, v_uid);
    END IF;
    PERFORM fn_pl_notify(r.student_user_id, 'request', 'Решение по заявке на курс',
        'Родитель ' || CASE WHEN p_approve THEN 'подтвердил заявку и получил счёт на оплату.'
                            ELSE 'отклонил заявку: ' || p_comment END);
    CALL sp_write_audit(v_uid, CASE WHEN p_approve THEN 'REQUEST_APPROVED' ELSE 'REQUEST_REJECTED' END,
                        'enrollment_requests', p_request_id);
    RETURN jsonb_build_object('request_id', p_request_id, 'status', CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
                              'invoice_id', v_inv);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_requests()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
BEGIN
    RETURN COALESCE((SELECT jsonb_agg(jsonb_build_object(
                'id', r.id, 'student_id', r.student_user_id, 'student', fn_pl_name(r.student_user_id),
                'student_age', fn_user_age(r.student_user_id), 'course_id', r.course_id, 'course_title', c.title,
                'price', c.price, 'age_group', c.age_group, 'parent', fn_pl_name(r.parent_user_id), 'status', r.status,
                'student_comment', r.student_comment, 'parent_comment', r.parent_comment, 'created_at', r.created_at,
                'decided_at', r.decided_at, 'group_name', r.group_name,
                'invoice', (SELECT jsonb_build_object('id', i.id, 'invoice_no', i.invoice_no, 'status', i.status,
                                                      'amount', i.amount, 'receipt_no', i.receipt_no)
                            FROM invoices i WHERE i.request_id = r.id ORDER BY i.id DESC LIMIT 1))
              ORDER BY (r.status = 'pending') DESC, r.created_at DESC)
            FROM enrollment_requests r JOIN courses c ON c.id = r.course_id
            WHERE r.student_user_id = v_uid OR r.parent_user_id = v_uid), '[]');
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_invoice_json(p_id INTEGER)
RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT jsonb_build_object('id', i.id, 'invoice_no', i.invoice_no, 'status', i.status, 'amount', i.amount,
               'course_id', i.course_id, 'course_title', c.title, 'student_id', i.student_user_id,
               'student', fn_pl_name(i.student_user_id), 'payer_id', i.payer_user_id, 'payer', fn_pl_name(i.payer_user_id),
               'group_name', i.group_name, 'created_at', i.created_at, 'paid_at', i.paid_at, 'gateway', i.gateway,
               'gateway_tx', i.gateway_tx, 'receipt_no', i.receipt_no, 'enrollment_id', i.enrollment_id)
    FROM invoices i JOIN courses c ON c.id = i.course_id WHERE i.id = p_id;
$$;

CREATE OR REPLACE FUNCTION fn_pl_invoices()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
BEGIN
    RETURN COALESCE((SELECT jsonb_agg(fn_pl_invoice_json(i.id) ORDER BY (i.status = 'issued') DESC, i.created_at DESC)
                     FROM invoices i WHERE i.payer_user_id = v_uid), '[]');
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_invoice(p_id INTEGER)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
BEGIN
    IF NOT EXISTS (SELECT 1 FROM invoices WHERE id = p_id AND (payer_user_id = v_uid OR student_user_id = v_uid)) THEN
        RAISE EXCEPTION 'Счёт не найден' USING ERRCODE = 'insufficient_privilege';
    END IF;
    RETURN fn_pl_invoice_json(p_id);
END;
$$;

-- оплата счёта (подтверждение платёжного шлюза): зачисление + платёж одной транзакцией
CREATE OR REPLACE FUNCTION fn_pl_pay_invoice(p_id INTEGER, p_gateway_tx TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v_role TEXT := COALESCE(fn_pl_session_role(), CASE WHEN fn_has_role(fn_app_user_id(), 'parent') THEN 'parent' ELSE 'student' END);
    i invoices%ROWTYPE;
    v_enr INTEGER;
    v_pay INTEGER;
    v_title TEXT;
BEGIN
    PERFORM fn_pl_perm(v_role, 'course.pay');
    SELECT * INTO i FROM invoices WHERE id = p_id FOR UPDATE;
    IF NOT FOUND OR i.payer_user_id <> v_uid THEN
        RAISE EXCEPTION 'Счёт не найден' USING ERRCODE = 'insufficient_privilege';
    ELSIF i.status <> 'issued' THEN
        RAISE EXCEPTION 'Счёт уже обработан (статус %)', i.status;
    END IF;
    IF v_role = 'student' AND fn_is_minor(v_uid) IS DISTINCT FROM FALSE THEN
        RAISE EXCEPTION 'Ученик младше 18 лет не может оплатить курс сам: отправьте заявку родителю';
    END IF;
    CALL sp_enroll_and_pay(i.student_user_id, i.course_id, v_uid, i.group_name, v_enr);
    SELECT id INTO v_pay FROM payments WHERE enrollment_id = v_enr ORDER BY id DESC LIMIT 1;
    UPDATE invoices SET status = 'paid', paid_at = now(),
           gateway_tx = COALESCE(NULLIF(left(p_gateway_tx, 64), ''), 'VP-' || upper(substr(md5(random()::TEXT), 1, 12))),
           receipt_no = 'R-' || to_char(now(), 'YYYY') || '-' || lpad(id::TEXT, 6, '0'),
           payment_id = v_pay, enrollment_id = v_enr
    WHERE id = p_id;
    UPDATE enrollment_requests SET status = 'paid', enrollment_id = v_enr WHERE id = i.request_id;
    SELECT title INTO v_title FROM courses WHERE id = i.course_id;
    CALL sp_write_audit(v_uid, 'INVOICE_PAID', 'invoices', p_id);
    PERFORM fn_pl_notify(v_uid, 'receipt', 'Чек об оплате курса',
        'Оплачен курс «' || v_title || '»: ' || i.amount || ' ₽. Чек R-' || to_char(now(), 'YYYY') || '-' || lpad(p_id::TEXT, 6, '0') || '.');
    IF i.student_user_id <> v_uid THEN
        PERFORM fn_pl_notify(i.student_user_id, 'enrolled', 'Вы зачислены на курс',
            'Родитель оплатил курс «' || v_title || '». Расписание уже в личном кабинете.');
    END IF;
    RETURN fn_pl_invoice_json(p_id);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_cancel_invoice(p_id INTEGER)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    i invoices%ROWTYPE;
BEGIN
    SELECT * INTO i FROM invoices WHERE id = p_id FOR UPDATE;
    IF NOT FOUND OR i.payer_user_id <> v_uid THEN
        RAISE EXCEPTION 'Счёт не найден' USING ERRCODE = 'insufficient_privilege';
    ELSIF i.status <> 'issued' THEN
        RAISE EXCEPTION 'Счёт уже обработан (статус %)', i.status;
    END IF;
    UPDATE invoices SET status = 'cancelled' WHERE id = p_id;
    UPDATE enrollment_requests SET status = 'cancelled' WHERE id = i.request_id AND status IN ('approved', 'pending');
    RETURN fn_pl_invoice_json(p_id);
END;
$$;

-- ---------------------------------------------------------------------
-- 9. Родитель: дети, учебный план ребёнка, отчёт за период
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_pl_parent_dashboard()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('parent');
BEGIN
    RETURN jsonb_build_object(
        'children', COALESCE((SELECT jsonb_agg(jsonb_build_object(
                'student_id', s.id, 'name', s.full_name, 'age', fn_user_age(s.id), 'is_minor', fn_is_minor(s.id),
                'confirmed', l.confirmed_at IS NOT NULL, 'progress_access', l.progress_access,
                'can_view', fn_pl_can_view_child(v_uid, s.id),
                'courses', CASE WHEN fn_pl_can_view_child(v_uid, s.id) THEN COALESCE((
                    SELECT jsonb_agg(fn_pl_enrollment_summary(e.id) || jsonb_build_object('title', c.title, 'discipline', sp.discipline))
                    FROM enrollments e JOIN courses c ON c.id = e.course_id JOIN study_plans sp ON sp.id = c.study_plan_id
                    WHERE e.student_user_id = s.id AND e.status IN ('active', 'completed')), '[]') ELSE '[]' END,
                'avg_score', CASE WHEN fn_pl_can_view_child(v_uid, s.id) THEN
                    (SELECT round(avg(score), 1) FROM homework_submissions WHERE student_user_id = s.id AND score IS NOT NULL) END,
                'next_lesson', CASE WHEN fn_pl_can_view_child(v_uid, s.id) THEN
                    (SELECT jsonb_build_object('title', l2.title, 'scheduled_at', l2.scheduled_at, 'course_title', c.title)
                     FROM lessons l2 JOIN courses c ON c.id = l2.course_id
                     JOIN enrollments e ON e.course_id = c.id AND e.student_user_id = s.id AND e.status = 'active'
                     WHERE l2.scheduled_at > now() AND l2.status = 'planned' ORDER BY l2.scheduled_at LIMIT 1) END,
                'loyalty', CASE WHEN fn_pl_can_view_child(v_uid, s.id) THEN fn_pl_loyalty_points(s.id) END)
              ORDER BY s.full_name)
            FROM parent_student_links l JOIN users s ON s.id = l.student_user_id
            WHERE l.parent_user_id = v_uid AND l.confirmed_at IS NOT NULL), '[]'),
        'unpaid', COALESCE((SELECT jsonb_agg(fn_pl_invoice_json(i.id) ORDER BY i.created_at DESC)
                            FROM invoices i WHERE i.payer_user_id = v_uid AND i.status = 'issued'), '[]'),
        'incoming', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', r.id, 'student', fn_pl_name(r.student_user_id),
                                   'course_title', c.title, 'price', c.price, 'created_at', r.created_at,
                                   'student_comment', r.student_comment) ORDER BY r.created_at DESC)
                              FROM enrollment_requests r JOIN courses c ON c.id = r.course_id
                              WHERE r.parent_user_id = v_uid AND r.status = 'pending'), '[]'));
END;
$$;

-- учебный план ребёнка: курсы → модули → цели, преподаватели; динамика оценок
CREATE OR REPLACE FUNCTION fn_pl_child_plan(p_student INTEGER)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('parent');
BEGIN
    PERFORM fn_pl_assert_child(v_uid, p_student);
    RETURN jsonb_build_object(
        'student_id', p_student, 'student', fn_pl_name(p_student), 'age', fn_user_age(p_student),
        'is_minor', fn_is_minor(p_student),
        'courses', COALESCE((SELECT jsonb_agg(fn_pl_enrollment_summary(e.id) || jsonb_build_object(
                'title', c.title, 'discipline', sp.discipline, 'study_plan', sp.title,
                'modules', COALESCE((SELECT jsonb_agg(jsonb_build_object('position', m.position, 'title', m.title,
                               'goals', m.goals, 'teacher', fn_pl_name(m.teacher_id), 'teacher_id', m.teacher_id,
                               'lessons', (SELECT count(*) FROM lessons l WHERE l.module_id = m.id))
                               ORDER BY m.position) FROM course_modules m WHERE m.course_id = c.id), '[]'),
                'scores', COALESCE((SELECT jsonb_agg(jsonb_build_object('lesson_title', l.title, 'score', h.score,
                               'at', COALESCE(h.reviewed_at, h.submitted_at)) ORDER BY COALESCE(h.reviewed_at, h.submitted_at))
                               FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id
                               WHERE l.course_id = c.id AND h.student_user_id = p_student AND h.score IS NOT NULL), '[]'))
              ORDER BY e.status, e.enrolled_at DESC)
            FROM enrollments e JOIN courses c ON c.id = e.course_id JOIN study_plans sp ON sp.id = c.study_plan_id
            WHERE e.student_user_id = p_student AND e.status IN ('active', 'completed')), '[]'));
END;
$$;

-- отчёт за период (отправляется родителю письмом)
CREATE OR REPLACE FUNCTION fn_pl_period_report(p_student INTEGER, p_from DATE, p_to DATE)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('parent');
    v JSONB;
BEGIN
    PERFORM fn_pl_assert_child(v_uid, p_student);
    IF p_from IS NULL OR p_to IS NULL OR p_from > p_to THEN
        RAISE EXCEPTION 'Неверный период' USING ERRCODE = '22023';
    END IF;
    SELECT jsonb_build_object(
        'student', fn_pl_name(p_student), 'from', p_from, 'to', p_to,
        'lessons_viewed', (SELECT count(*) FROM lesson_views WHERE student_user_id = p_student AND completed
                             AND updated_at::DATE BETWEEN p_from AND p_to),
        'works_submitted', count(*) FILTER (WHERE h.submitted_at::DATE BETWEEN p_from AND p_to),
        'works_graded', count(*) FILTER (WHERE h.score IS NOT NULL AND h.submitted_at::DATE BETWEEN p_from AND p_to),
        'avg_score', round(avg(h.score) FILTER (WHERE h.submitted_at::DATE BETWEEN p_from AND p_to), 1),
        'late', count(*) FILTER (WHERE h.status = 'late' OR (h.submitted_at > h.deadline_at AND h.submitted_at::DATE BETWEEN p_from AND p_to)),
        'debts', count(*) FILTER (WHERE h.status IN ('pending', 'returned') AND h.deadline_at < now()))
    INTO v
    FROM homework_submissions h WHERE h.student_user_id = p_student;
    PERFORM fn_pl_notify(v_uid, 'report', 'Отчёт об успеваемости: ' || fn_pl_name(p_student),
        'Период ' || to_char(p_from, 'DD.MM.YYYY') || ' – ' || to_char(p_to, 'DD.MM.YYYY') || ': просмотрено уроков '
        || (v ->> 'lessons_viewed') || ', сдано работ ' || (v ->> 'works_submitted') || ', средний балл '
        || COALESCE(v ->> 'avg_score', '—') || ', задолженностей ' || (v ->> 'debts') || '.');
    RETURN v;
END;
$$;

-- ---------------------------------------------------------------------
-- 10. Чат и «разбор задания»
-- ---------------------------------------------------------------------
-- разрешённые собеседники: ученик ↔ преподаватели своих курсов; родитель ↔ преподаватели детей
-- (для совершеннолетнего ребёнка — только с его согласия)
CREATE OR REPLACE FUNCTION fn_pl_contacts_of(p_uid INTEGER)
RETURNS TABLE (contact_id INTEGER, relation TEXT)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT DISTINCT l.teacher_id, 'Преподаватель · ' || c.title
    FROM enrollments e JOIN lessons l ON l.course_id = e.course_id JOIN courses c ON c.id = e.course_id
    WHERE e.student_user_id = p_uid AND e.status IN ('active', 'completed')
    UNION
    SELECT DISTINCT l.teacher_id, 'Преподаватель ребёнка · ' || fn_pl_name(e.student_user_id)
    FROM parent_student_links ps JOIN enrollments e ON e.student_user_id = ps.student_user_id
    JOIN lessons l ON l.course_id = e.course_id
    WHERE ps.parent_user_id = p_uid AND fn_pl_can_view_child(p_uid, ps.student_user_id) AND e.status IN ('active', 'completed')
    UNION
    SELECT DISTINCT e.student_user_id, 'Ученик · ' || c.title
    FROM lessons l JOIN enrollments e ON e.course_id = l.course_id JOIN courses c ON c.id = l.course_id
    WHERE l.teacher_id = p_uid AND e.status = 'active'
    UNION
    SELECT DISTINCT ps.parent_user_id, 'Родитель · ' || fn_pl_name(e.student_user_id)
    FROM lessons l JOIN enrollments e ON e.course_id = l.course_id
    JOIN parent_student_links ps ON ps.student_user_id = e.student_user_id
    WHERE l.teacher_id = p_uid AND e.status = 'active' AND fn_pl_can_view_child(ps.parent_user_id, e.student_user_id);
$$;

CREATE OR REPLACE FUNCTION fn_pl_chat_contacts()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
BEGIN
    RETURN COALESCE((SELECT jsonb_agg(jsonb_build_object('id', x.contact_id, 'name', fn_pl_name(x.contact_id),
                'relation', x.relation,
                'unread', (SELECT count(*) FROM messages m WHERE m.sender_id = x.contact_id AND m.recipient_id = v_uid AND m.read_at IS NULL),
                'last', (SELECT jsonb_build_object('body', left(m.body, 120), 'at', m.created_at, 'mine', m.sender_id = v_uid)
                         FROM messages m WHERE (m.sender_id = v_uid AND m.recipient_id = x.contact_id)
                            OR (m.sender_id = x.contact_id AND m.recipient_id = v_uid)
                         ORDER BY m.created_at DESC LIMIT 1))
              ORDER BY (SELECT max(m.created_at) FROM messages m WHERE (m.sender_id = v_uid AND m.recipient_id = x.contact_id)
                          OR (m.sender_id = x.contact_id AND m.recipient_id = v_uid)) DESC NULLS LAST, fn_pl_name(x.contact_id))
            FROM (SELECT contact_id, string_agg(relation, '; ' ORDER BY relation) AS relation
                  FROM fn_pl_contacts_of(v_uid) WHERE contact_id <> v_uid GROUP BY contact_id) x), '[]');
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_chat_thread(p_other INTEGER)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v JSONB;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM fn_pl_contacts_of(v_uid) WHERE contact_id = p_other)
       AND NOT EXISTS (SELECT 1 FROM messages WHERE sender_id = p_other AND recipient_id = v_uid) THEN
        RAISE EXCEPTION 'Переписка с этим пользователем недоступна' USING ERRCODE = 'insufficient_privilege';
    END IF;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', m.id, 'mine', m.sender_id = v_uid, 'body', m.body,
               'kind', m.kind, 'lesson_title', l.title, 'at', m.created_at, 'read', m.read_at IS NOT NULL)
               ORDER BY m.created_at, m.id), '[]')
    INTO v
    FROM messages m LEFT JOIN lessons l ON l.id = m.lesson_id
    WHERE (m.sender_id = v_uid AND m.recipient_id = p_other) OR (m.sender_id = p_other AND m.recipient_id = v_uid);
    UPDATE messages SET read_at = now() WHERE sender_id = p_other AND recipient_id = v_uid AND read_at IS NULL;
    RETURN jsonb_build_object('with', jsonb_build_object('id', p_other, 'name', fn_pl_name(p_other)), 'messages', v);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_chat_send(p_other INTEGER, p_body TEXT, p_kind TEXT, p_lesson INTEGER)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v_id INTEGER;
BEGIN
    PERFORM fn_pl_perm(COALESCE(fn_pl_session_role(), 'student'), 'chat.send');
    IF NOT EXISTS (SELECT 1 FROM fn_pl_contacts_of(v_uid) WHERE contact_id = p_other) THEN
        RAISE EXCEPTION 'Писать можно только своим преподавателям, ученикам и родителям учеников'
            USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF COALESCE(p_kind, 'chat') NOT IN ('chat', 'review_request') THEN
        RAISE EXCEPTION 'Недопустимый тип сообщения' USING ERRCODE = '22023';
    END IF;
    INSERT INTO messages (sender_id, recipient_id, kind, lesson_id, body)
    VALUES (v_uid, p_other, COALESCE(p_kind, 'chat'), p_lesson, btrim(p_body))
    RETURNING id INTO v_id;
    IF p_kind = 'review_request' THEN
        PERFORM fn_pl_notify(p_other, 'chat', 'Запрос разбора задания', fn_pl_name(v_uid) || ': ' || left(p_body, 300));
    END IF;
    RETURN jsonb_build_object('id', v_id);
END;
$$;

-- преподаватель публикует «Разбор задания» по уроку: видят все ученики урока
CREATE OR REPLACE FUNCTION fn_pl_publish_review(p_lesson INTEGER, p_text TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('teacher');
    v_title TEXT;
BEGIN
    PERFORM fn_pl_perm('teacher', 'review.publish');
    IF COALESCE(btrim(p_text), '') = '' THEN
        RAISE EXCEPTION 'Текст разбора пуст';
    END IF;
    UPDATE lessons SET review_text = left(p_text, 8000), review_published_at = now()
    WHERE id = p_lesson AND teacher_id = v_uid RETURNING title INTO v_title;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Урок не найден среди ваших' USING ERRCODE = 'insufficient_privilege';
    END IF;
    PERFORM fn_pl_notify(h.student_user_id, 'review', 'Опубликован разбор задания',
                         'Преподаватель опубликовал разбор задания по уроку «' || v_title || '».')
    FROM homework_submissions h WHERE h.lesson_id = p_lesson;
    RETURN jsonb_build_object('lesson_id', p_lesson, 'published', TRUE);
END;
$$;

-- ---------------------------------------------------------------------
-- 11. Преподаватель: дашборд, очередь проверки, отчёты, группы
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_pl_teacher_dashboard()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('teacher');
BEGIN
    RETURN jsonb_build_object(
        'queue', (SELECT jsonb_build_object('submitted', count(*) FILTER (WHERE h.status = 'submitted'),
                                            'late', count(*) FILTER (WHERE h.status = 'late'),
                                            'reviewing', count(*) FILTER (WHERE h.status = 'reviewing'),
                                            'returned', count(*) FILTER (WHERE h.status = 'returned'),
                                            'oldest', min(h.submitted_at) FILTER (WHERE h.status IN ('submitted', 'late', 'reviewing')))
                  FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id WHERE l.teacher_id = v_uid),
        'today', COALESCE((SELECT jsonb_agg(jsonb_build_object('lesson_id', l.id, 'title', l.title, 'scheduled_at', l.scheduled_at,
                              'course_title', c.title, 'status', l.status, 'duration_min', l.duration_min,
                              'students', (SELECT count(*) FROM enrollments e WHERE e.course_id = c.id AND e.status = 'active'))
                              ORDER BY l.scheduled_at)
                           FROM lessons l JOIN courses c ON c.id = l.course_id
                           WHERE l.teacher_id = v_uid AND l.status <> 'cancelled'
                             AND l.scheduled_at >= date_trunc('day', now()) AND l.scheduled_at < date_trunc('day', now()) + INTERVAL '7 days'), '[]'),
        'unread', (SELECT count(*) FROM messages WHERE recipient_id = v_uid AND read_at IS NULL),
        'workload', (SELECT jsonb_build_object(
                        'courses', count(DISTINCT l.course_id),
                        'lessons_week', count(*) FILTER (WHERE l.scheduled_at >= date_trunc('week', now())
                                                     AND l.scheduled_at < date_trunc('week', now()) + INTERVAL '7 days'),
                        'lessons_month', count(*) FILTER (WHERE l.scheduled_at >= date_trunc('month', now())
                                                      AND l.scheduled_at < date_trunc('month', now()) + INTERVAL '1 month'),
                        'hours_month', round(sum(l.duration_min) FILTER (WHERE l.scheduled_at >= date_trunc('month', now())
                                                      AND l.scheduled_at < date_trunc('month', now()) + INTERVAL '1 month') / 60.0, 1),
                        'students', (SELECT count(DISTINCT e.student_user_id) FROM enrollments e
                                     WHERE e.status = 'active' AND e.course_id IN (SELECT course_id FROM lessons WHERE teacher_id = v_uid)))
                     FROM lessons l WHERE l.teacher_id = v_uid AND l.status <> 'cancelled'));
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_teacher_queue(p_course INTEGER, p_module INTEGER, p_status TEXT)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('teacher');
BEGIN
    RETURN jsonb_build_object(
        'items', COALESCE((SELECT jsonb_agg(jsonb_build_object(
                'id', h.id, 'student_id', h.student_user_id, 'student', fn_pl_name(h.student_user_id),
                'group_name', e.group_name, 'lesson_id', l.id, 'lesson_title', l.title, 'course_id', c.id,
                'course_title', c.title, 'module_id', m.id, 'module_title', m.title,
                'task', COALESCE(l.homework_task, 'Выполните практическое задание по теме «' || l.title || '» и опишите ход решения.'),
                'status', h.status, 'deadline_at', h.deadline_at, 'submitted_at', h.submitted_at, 'score', h.score,
                'feedback', h.feedback, 'answer_text', h.answer_text, 'attachment_name', h.attachment_name,
                'returned_count', h.returned_count, 'reviewed_at', h.reviewed_at,
                'criteria', COALESCE(k.criteria_json, '[]'), 'min_score', (sp.criteria_json ->> 'min_score')::NUMERIC)
              ORDER BY CASE h.status WHEN 'reviewing' THEN 0 WHEN 'late' THEN 1 WHEN 'submitted' THEN 1 WHEN 'returned' THEN 2
                                     WHEN 'pending' THEN 3 ELSE 4 END, h.submitted_at NULLS LAST, h.id)
            FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id JOIN courses c ON c.id = l.course_id
            JOIN study_plans sp ON sp.id = c.study_plan_id
            LEFT JOIN course_modules m ON m.id = l.module_id
            LEFT JOIN kor_tests k ON k.course_id = c.id
            LEFT JOIN enrollments e ON e.course_id = c.id AND e.student_user_id = h.student_user_id
            WHERE l.teacher_id = v_uid
              AND (p_course IS NULL OR c.id = p_course)
              AND (p_module IS NULL OR m.id = p_module)
              AND (CASE WHEN p_status IS NULL THEN h.status IN ('submitted', 'late', 'reviewing')
                        WHEN p_status = 'all' THEN TRUE
                        WHEN p_status = 'waiting' THEN h.status IN ('submitted', 'late', 'reviewing')
                        ELSE h.status = p_status END)), '[]'),
        'courses', COALESCE((SELECT jsonb_agg(DISTINCT jsonb_build_object('id', c.id, 'title', c.title))
                             FROM lessons l JOIN courses c ON c.id = l.course_id WHERE l.teacher_id = v_uid), '[]'),
        'modules', COALESCE((SELECT jsonb_agg(DISTINCT jsonb_build_object('id', m.id, 'title', m.title, 'course_id', m.course_id))
                             FROM lessons l JOIN course_modules m ON m.id = l.module_id WHERE l.teacher_id = v_uid), '[]'));
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_hw_take(p_id INTEGER)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('teacher');
BEGIN
    PERFORM fn_pl_perm('teacher', 'homework.review');
    UPDATE homework_submissions h SET status = 'reviewing'
    FROM lessons l
    WHERE h.id = p_id AND l.id = h.lesson_id AND l.teacher_id = v_uid AND h.status IN ('submitted', 'late');
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Работа не найдена или не ожидает проверки';
    END IF;
    RETURN jsonb_build_object('id', p_id, 'status', 'reviewing');
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_hw_return(p_id INTEGER, p_comment TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('teacher');
    v_student INTEGER;
    v_title TEXT;
BEGIN
    PERFORM fn_pl_perm('teacher', 'homework.review');
    IF COALESCE(btrim(p_comment), '') = '' THEN
        RAISE EXCEPTION 'Напишите, что нужно доработать';
    END IF;
    UPDATE homework_submissions h SET status = 'returned', feedback = left(p_comment, 2000),
           returned_count = h.returned_count + 1, reviewed_at = now()
    FROM lessons l
    WHERE h.id = p_id AND l.id = h.lesson_id AND l.teacher_id = v_uid AND h.status IN ('submitted', 'late', 'reviewing')
    RETURNING h.student_user_id, l.title INTO v_student, v_title;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Работа не найдена или не ожидает проверки';
    END IF;
    CALL sp_write_audit(v_uid, 'RETURN_HOMEWORK', 'homework', p_id);
    PERFORM fn_pl_notify(v_student, 'grades', 'Работа возвращена на доработку',
        'Урок «' || v_title || '»: ' || left(p_comment, 400));
    RETURN jsonb_build_object('id', p_id, 'status', 'returned');
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_hw_grade(p_id INTEGER, p_score NUMERIC, p_comment TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('teacher');
    v_student INTEGER;
    v_title TEXT;
BEGIN
    PERFORM fn_pl_perm('teacher', 'homework.review');
    CALL sp_grade_homework(p_id, v_uid, p_score, NULLIF(btrim(p_comment), ''));
    SELECT h.student_user_id, l.title INTO v_student, v_title
    FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id WHERE h.id = p_id;
    IF p_score >= 90 THEN
        PERFORM fn_pl_award(v_student, 'hw_excellent', p_id);
    END IF;
    PERFORM fn_pl_notify(v_student, 'grades', 'Работа оценена: ' || p_score || ' баллов',
        'Урок «' || v_title || '». ' || COALESCE('Комментарий преподавателя: ' || p_comment, ''));
    RETURN jsonb_build_object('id', p_id, 'status', 'graded', 'score', p_score);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_teacher_reports()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('teacher');
BEGIN
    RETURN jsonb_build_object(
        'total', (SELECT jsonb_build_object(
                    'checked', count(*) FILTER (WHERE h.status = 'graded'),
                    'checked_30d', count(*) FILTER (WHERE h.status = 'graded' AND COALESCE(h.reviewed_at, h.submitted_at) > now() - INTERVAL '30 days'),
                    'returned', sum(h.returned_count),
                    'waiting', count(*) FILTER (WHERE h.status IN ('submitted', 'late', 'reviewing')),
                    'avg_score', round(avg(h.score), 1),
                    'avg_check_hours', round(extract(epoch FROM avg(h.reviewed_at - h.submitted_at)
                                       FILTER (WHERE h.reviewed_at IS NOT NULL AND h.reviewed_at >= h.submitted_at)) / 3600.0, 1))
                  FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id WHERE l.teacher_id = v_uid),
        'by_group', COALESCE((SELECT jsonb_agg(g ORDER BY g.course_title, g.group_name) FROM (
                    SELECT c.title AS course_title, COALESCE(e.group_name, '—') AS group_name,
                           count(*) FILTER (WHERE h.status = 'graded') AS checked,
                           round(avg(h.score), 1) AS avg_score,
                           count(*) FILTER (WHERE h.score >= 90) AS g5,
                           count(*) FILTER (WHERE h.score >= 75 AND h.score < 90) AS g4,
                           count(*) FILTER (WHERE h.score >= 60 AND h.score < 75) AS g3,
                           count(*) FILTER (WHERE h.score < 60) AS g2
                    FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id JOIN courses c ON c.id = l.course_id
                    LEFT JOIN enrollments e ON e.course_id = c.id AND e.student_user_id = h.student_user_id
                    WHERE l.teacher_id = v_uid GROUP BY c.title, e.group_name) g), '[]'),
        'by_month', COALESCE((SELECT jsonb_agg(t ORDER BY t.month) FROM (
                    SELECT to_char(date_trunc('month', COALESCE(h.reviewed_at, h.submitted_at)), 'YYYY-MM-DD') AS month,
                           count(*) AS checked
                    FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id
                    WHERE l.teacher_id = v_uid AND h.status = 'graded'
                      AND COALESCE(h.reviewed_at, h.submitted_at) > date_trunc('month', now()) - INTERVAL '11 months'
                    GROUP BY 1) t), '[]'));
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_teacher_groups()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('teacher');
BEGIN
    RETURN COALESCE((SELECT jsonb_agg(jsonb_build_object(
                'course_id', c.id, 'course_title', c.title, 'discipline', sp.discipline, 'age_group', c.age_group,
                'groups', COALESCE((SELECT jsonb_agg(jsonb_build_object('group_name', g.group_name, 'students', g.students))
                           FROM (SELECT COALESCE(e.group_name, '—') AS group_name,
                                        jsonb_agg(jsonb_build_object('id', e.student_user_id, 'name', fn_pl_name(e.student_user_id),
                                                  'age', fn_user_age(e.student_user_id)) ORDER BY fn_pl_name(e.student_user_id)) AS students
                                 FROM enrollments e WHERE e.course_id = c.id AND e.status = 'active'
                                 GROUP BY e.group_name) g), '[]'),
                'modules', COALESCE((SELECT jsonb_agg(jsonb_build_object('title', m.title, 'goals', m.goals, 'position', m.position,
                              'lessons', (SELECT jsonb_agg(jsonb_build_object('id', l.id, 'title', l.title, 'scheduled_at', l.scheduled_at,
                                             'status', l.status, 'video_url', l.video_url, 'homework_task', l.homework_task,
                                             'mine', l.teacher_id = v_uid, 'review_published', l.review_published_at IS NOT NULL)
                                             ORDER BY l.scheduled_at) FROM lessons l WHERE l.module_id = m.id))
                              ORDER BY m.position) FROM course_modules m WHERE m.course_id = c.id), '[]'))
              ORDER BY c.title)
            FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id
            WHERE c.id IN (SELECT course_id FROM lessons WHERE teacher_id = v_uid) AND c.status <> 'draft'), '[]');
END;
$$;

-- ---------------------------------------------------------------------
-- 12. Методист: дашборд, конструктор, КОР, сертификация, лояльность, загрузка
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_pl_methodist_dashboard()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('methodist');
BEGIN
    RETURN jsonb_build_object(
        'active', COALESCE((SELECT jsonb_agg(fn_pl_course_json(c.id) ORDER BY c.title) FROM courses c WHERE c.status = 'published'), '[]'),
        'drafts', (SELECT count(*) FROM courses WHERE status = 'draft'),
        'archived', (SELECT count(*) FROM courses WHERE status = 'archived'),
        'to_certify', COALESCE((SELECT jsonb_agg(jsonb_build_object('enrollment_id', e.id, 'student', fn_pl_name(e.student_user_id),
                                    'course_title', c.title, 'kor_score', (SELECT max(score) FROM kor_attempts a WHERE a.enrollment_id = e.id AND a.passed)))
                                FROM enrollments e JOIN courses c ON c.id = e.course_id
                                WHERE e.status = 'active' AND NOT EXISTS (SELECT 1 FROM certificates ct WHERE ct.enrollment_id = e.id)
                                  AND EXISTS (SELECT 1 FROM kor_attempts a WHERE a.enrollment_id = e.id AND a.passed)), '[]'),
        'admitted_waiting', (SELECT count(*) FROM enrollments e WHERE e.status = 'active'
                               AND NOT EXISTS (SELECT 1 FROM kor_access a WHERE a.enrollment_id = e.id)
                               AND EXISTS (SELECT 1 FROM kor_tests k WHERE k.course_id = e.course_id)
                               AND (fn_pl_enrollment_summary(e.id) -> 'kor' ->> 'admitted')::BOOLEAN),
        'teachers', COALESCE((SELECT jsonb_agg(t ORDER BY t.lessons_month DESC) FROM (
                        SELECT u.id, u.full_name AS name,
                               count(l.id) FILTER (WHERE l.scheduled_at >= date_trunc('month', now())
                                                   AND l.scheduled_at < date_trunc('month', now()) + INTERVAL '1 month') AS lessons_month,
                               count(DISTINCT l.course_id) FILTER (WHERE c.status = 'published') AS courses
                        FROM users u JOIN user_roles ur ON ur.user_id = u.id JOIN roles r ON r.id = ur.role_id AND r.code = 'teacher'
                        LEFT JOIN lessons l ON l.teacher_id = u.id AND l.status <> 'cancelled'
                        LEFT JOIN courses c ON c.id = l.course_id
                        WHERE u.is_active GROUP BY u.id, u.full_name) t), '[]'));
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_teachers()
RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', u.id, 'name', u.full_name) ORDER BY u.full_name), '[]')
    FROM users u JOIN user_roles ur ON ur.user_id = u.id JOIN roles r ON r.id = ur.role_id
    WHERE r.code = 'teacher' AND u.is_active;
$$;

-- дерево конструктора: планы → курсы → модули → уроки
CREATE OR REPLACE FUNCTION fn_pl_constructor()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('methodist');
BEGIN
    RETURN jsonb_build_object('teachers', fn_pl_teachers(), 'plans', COALESCE((SELECT jsonb_agg(jsonb_build_object(
            'id', sp.id, 'title', sp.title, 'discipline', sp.discipline, 'archived_at', sp.archived_at,
            'min_score', (sp.criteria_json ->> 'min_score')::NUMERIC, 'methodist', fn_pl_name(sp.methodist_id),
            'courses', COALESCE((SELECT jsonb_agg(fn_pl_course_json(c.id) || jsonb_build_object(
                'modules', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', m.id, 'position', m.position, 'title', m.title,
                    'goals', m.goals, 'teacher_id', m.teacher_id, 'teacher', fn_pl_name(m.teacher_id),
                    'lessons', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', l.id, 'title', l.title, 'scheduled_at', l.scheduled_at,
                        'teacher_id', l.teacher_id, 'teacher', fn_pl_name(l.teacher_id), 'status', l.status,
                        'video_url', l.video_url, 'homework_task', l.homework_task, 'duration_min', l.duration_min,
                        'hw_count', (SELECT count(*) FROM homework_submissions h WHERE h.lesson_id = l.id))
                        ORDER BY l.scheduled_at NULLS LAST, l.id) FROM lessons l WHERE l.module_id = m.id), '[]'))
                    ORDER BY m.position) FROM course_modules m WHERE m.course_id = c.id), '[]'),
                'unassigned_lessons', (SELECT count(*) FROM lessons l WHERE l.course_id = c.id AND l.module_id IS NULL))
              ORDER BY (c.status = 'archived'), c.title) FROM courses c WHERE c.study_plan_id = sp.id), '[]'))
          ORDER BY sp.archived_at NULLS FIRST, sp.discipline, sp.title) FROM study_plans sp), '[]'));
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_plan_save(p_id INTEGER, p_title TEXT, p_discipline TEXT, p_min_score NUMERIC)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('methodist');
    v_id INTEGER;
BEGIN
    PERFORM fn_pl_perm('methodist', 'plan.edit');
    IF COALESCE(btrim(p_title), '') = '' OR COALESCE(btrim(p_discipline), '') = '' THEN
        RAISE EXCEPTION 'Укажите название плана и дисциплину';
    END IF;
    IF p_id IS NULL THEN
        INSERT INTO study_plans (title, discipline, methodist_id, criteria_json)
        VALUES (btrim(p_title), btrim(p_discipline), v_uid, jsonb_build_object('min_score', COALESCE(p_min_score, 60)))
        RETURNING id INTO v_id;
    ELSE
        UPDATE study_plans SET title = btrim(p_title), discipline = btrim(p_discipline),
               criteria_json = criteria_json || jsonb_build_object('min_score', COALESCE(p_min_score, 60))
        WHERE id = p_id AND archived_at IS NULL RETURNING id INTO v_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'План не найден или находится в архиве';
        END IF;
    END IF;
    RETURN jsonb_build_object('id', v_id);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_course_save(p_id INTEGER, p_plan INTEGER, p_title TEXT, p_price NUMERIC, p_points INTEGER,
                                             p_age_group TEXT, p_description TEXT, p_max INTEGER, p_status TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('methodist');
    v_id INTEGER;
BEGIN
    PERFORM fn_pl_perm('methodist', 'plan.edit');
    IF p_id IS NULL THEN
        INSERT INTO courses (study_plan_id, title, price, loyalty_points, age_group, description, max_students, status)
        VALUES (p_plan, btrim(p_title), COALESCE(p_price, 0), COALESCE(p_points, 0), COALESCE(p_age_group, '11-14'),
                p_description, COALESCE(p_max, 30), 'draft')
        RETURNING id INTO v_id;
    ELSE
        IF EXISTS (SELECT 1 FROM courses WHERE id = p_id AND status = 'archived') AND COALESCE(p_status, 'archived') = 'archived' THEN
            RAISE EXCEPTION 'Курс в архиве: только просмотр';
        END IF;
        UPDATE courses SET title = COALESCE(NULLIF(btrim(p_title), ''), title), price = COALESCE(p_price, price),
               loyalty_points = COALESCE(p_points, loyalty_points), age_group = COALESCE(p_age_group, age_group),
               description = COALESCE(p_description, description), max_students = COALESCE(p_max, max_students),
               status = COALESCE(p_status, status)
        WHERE id = p_id RETURNING id INTO v_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Курс не найден';
        END IF;
    END IF;
    RETURN fn_pl_course_json(v_id);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_module_save(p_id INTEGER, p_course INTEGER, p_position INTEGER, p_title TEXT,
                                             p_goals TEXT, p_teacher INTEGER)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('methodist');
    v_id INTEGER;
    v_course INTEGER;
BEGIN
    PERFORM fn_pl_perm('methodist', 'plan.edit');
    IF p_teacher IS NOT NULL AND NOT fn_has_role(p_teacher, 'teacher') THEN
        RAISE EXCEPTION 'Назначить можно только преподавателя';
    END IF;
    IF p_id IS NULL THEN
        IF EXISTS (SELECT 1 FROM courses WHERE id = p_course AND status = 'archived') THEN
            RAISE EXCEPTION 'Курс в архиве: только просмотр';
        END IF;
        INSERT INTO course_modules (course_id, position, title, goals, teacher_id)
        VALUES (p_course, COALESCE(p_position, (SELECT COALESCE(max(position), 0) + 1 FROM course_modules WHERE course_id = p_course)),
                btrim(p_title), p_goals, p_teacher)
        RETURNING id, course_id INTO v_id, v_course;
    ELSE
        UPDATE course_modules SET position = COALESCE(p_position, position), title = COALESCE(NULLIF(btrim(p_title), ''), title),
               goals = COALESCE(p_goals, goals), teacher_id = p_teacher
        WHERE id = p_id RETURNING id, course_id INTO v_id, v_course;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Модуль не найден';
        END IF;
        -- преподаватель модуля ведёт все его будущие уроки
        IF p_teacher IS NOT NULL THEN
            UPDATE lessons SET teacher_id = p_teacher
            WHERE module_id = v_id AND status = 'planned' AND teacher_id <> p_teacher;
        END IF;
    END IF;
    RETURN jsonb_build_object('id', v_id, 'course_id', v_course);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_module_delete(p_id INTEGER)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('methodist');
BEGIN
    PERFORM fn_pl_perm('methodist', 'plan.edit');
    IF EXISTS (SELECT 1 FROM lessons WHERE module_id = p_id) THEN
        RAISE EXCEPTION 'В модуле есть уроки — сначала перенесите или удалите их';
    END IF;
    DELETE FROM course_modules WHERE id = p_id;
    RETURN jsonb_build_object('id', p_id, 'deleted', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_lesson_save(p_id INTEGER, p_module INTEGER, p_title TEXT, p_at TIMESTAMPTZ,
                                             p_teacher INTEGER, p_video TEXT, p_task TEXT, p_duration INTEGER)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('methodist');
    v_course INTEGER;
    v_teacher INTEGER;
    v_id INTEGER;
BEGIN
    PERFORM fn_pl_perm('methodist', 'plan.edit');
    SELECT m.course_id, COALESCE(p_teacher, m.teacher_id) INTO v_course, v_teacher
    FROM course_modules m JOIN courses c ON c.id = m.course_id WHERE m.id = p_module AND c.status <> 'archived';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Модуль не найден или курс в архиве';
    END IF;
    IF v_teacher IS NULL OR NOT fn_has_role(v_teacher, 'teacher') THEN
        RAISE EXCEPTION 'Назначьте преподавателя уроку или модулю';
    END IF;
    IF p_video IS NOT NULL AND p_video <> '' AND p_video !~ '^https://\S+$' THEN
        RAISE EXCEPTION 'Ссылка на видео должна начинаться с https://' USING ERRCODE = '22023';
    END IF;
    IF p_id IS NULL THEN
        INSERT INTO lessons (course_id, module_id, teacher_id, title, scheduled_at, video_url, homework_task, duration_min)
        VALUES (v_course, p_module, v_teacher, btrim(p_title), p_at, NULLIF(p_video, ''), NULLIF(btrim(p_task), ''),
                COALESCE(p_duration, 45))
        RETURNING id INTO v_id;
        IF NULLIF(p_video, '') IS NULL THEN
            UPDATE lessons SET video_url = 'https://video.vector.school/watch/' || v_id WHERE id = v_id;
        END IF;
    ELSE
        UPDATE lessons SET module_id = p_module, course_id = v_course, teacher_id = v_teacher,
               title = COALESCE(NULLIF(btrim(p_title), ''), title), scheduled_at = COALESCE(p_at, scheduled_at),
               video_url = COALESCE(NULLIF(p_video, ''), video_url), homework_task = COALESCE(NULLIF(btrim(p_task), ''), homework_task),
               duration_min = COALESCE(p_duration, duration_min)
        WHERE id = p_id RETURNING id INTO v_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Урок не найден';
        END IF;
    END IF;
    RETURN jsonb_build_object('id', v_id);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_lesson_delete(p_id INTEGER)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('methodist');
BEGIN
    PERFORM fn_pl_perm('methodist', 'plan.edit');
    IF EXISTS (SELECT 1 FROM homework_submissions WHERE lesson_id = p_id) THEN
        RAISE EXCEPTION 'По уроку есть работы учеников — урок можно только отменить';
    END IF;
    DELETE FROM lessons WHERE id = p_id;
    RETURN jsonb_build_object('id', p_id, 'deleted', TRUE);
END;
$$;

-- КОР: настройки курса
CREATE OR REPLACE FUNCTION fn_pl_kor_save(p_course INTEGER, p_title TEXT, p_criteria JSONB, p_questions JSONB,
                                          p_min_avg NUMERIC, p_pass NUMERIC, p_attempts INTEGER)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('methodist');
    q JSONB;
BEGIN
    PERFORM fn_pl_perm('methodist', 'plan.edit');
    IF jsonb_typeof(p_questions) <> 'array' OR jsonb_array_length(p_questions) = 0 THEN
        RAISE EXCEPTION 'Добавьте хотя бы один вопрос';
    END IF;
    FOR q IN SELECT value FROM jsonb_array_elements(p_questions) LOOP
        IF COALESCE(q ->> 'q', '') = '' OR jsonb_typeof(q -> 'options') <> 'array' OR jsonb_array_length(q -> 'options') < 2
           OR (q ->> 'answer') IS NULL OR (q ->> 'answer')::INTEGER NOT BETWEEN 0 AND jsonb_array_length(q -> 'options') - 1 THEN
            RAISE EXCEPTION 'Вопрос заполнен неверно: нужен текст, 2+ варианта и номер правильного ответа';
        END IF;
    END LOOP;
    INSERT INTO kor_tests (course_id, title, criteria_json, questions_json, min_avg, pass_score, max_attempts, updated_by, updated_at)
    VALUES (p_course, COALESCE(NULLIF(btrim(p_title), ''), 'Итоговый контроль'),
            CASE WHEN jsonb_typeof(p_criteria) = 'array' THEN p_criteria ELSE '[]' END, p_questions,
            COALESCE(p_min_avg, 60), COALESCE(p_pass, 60), COALESCE(p_attempts, 3), v_uid, now())
    ON CONFLICT (course_id) DO UPDATE SET title = EXCLUDED.title, criteria_json = EXCLUDED.criteria_json,
        questions_json = EXCLUDED.questions_json, min_avg = EXCLUDED.min_avg, pass_score = EXCLUDED.pass_score,
        max_attempts = EXCLUDED.max_attempts, updated_by = v_uid, updated_at = now();
    RETURN jsonb_build_object('course_id', p_course, 'saved', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_kor_overview(p_course INTEGER)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('methodist');
BEGIN
    RETURN jsonb_build_object(
        'course', fn_pl_course_json(p_course),
        'kor', (SELECT to_jsonb(k) - 'updated_by' FROM kor_tests k WHERE k.course_id = p_course),
        'students', COALESCE((SELECT jsonb_agg(fn_pl_enrollment_summary(e.id) || jsonb_build_object(
                         'student', fn_pl_name(e.student_user_id)) ORDER BY e.group_name, fn_pl_name(e.student_user_id))
                     FROM enrollments e WHERE e.course_id = p_course AND e.status IN ('active', 'completed')), '[]'),
        'courses', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', c.id, 'title', c.title, 'status', c.status) ORDER BY c.title)
                     FROM courses c WHERE c.status <> 'draft'), '[]'));
END;
$$;

-- открыть КОР ученику (p_enrollment) или всем допущенным в группе / на курсе
CREATE OR REPLACE FUNCTION fn_pl_kor_open(p_course INTEGER, p_enrollment INTEGER, p_group TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('methodist');
    v_opened INTEGER := 0;
    v_skipped INTEGER := 0;
    e RECORD;
BEGIN
    PERFORM fn_pl_perm('methodist', 'kor.open');
    IF NOT EXISTS (SELECT 1 FROM kor_tests WHERE course_id = p_course) THEN
        RAISE EXCEPTION 'Сначала настройте итоговый контроль курса';
    END IF;
    FOR e IN SELECT en.id, en.student_user_id FROM enrollments en
             WHERE en.course_id = p_course AND en.status = 'active'
               AND (p_enrollment IS NULL OR en.id = p_enrollment)
               AND (p_group IS NULL OR en.group_name = p_group)
               AND NOT EXISTS (SELECT 1 FROM kor_access a WHERE a.enrollment_id = en.id) LOOP
        IF (fn_pl_enrollment_summary(e.id) -> 'kor' ->> 'admitted')::BOOLEAN THEN
            INSERT INTO kor_access (enrollment_id, opened_by) VALUES (e.id, v_uid);
            PERFORM fn_pl_notify(e.student_user_id, 'kor', 'Открыт итоговый контроль (КОР)',
                'Методист открыл итоговый контроль по курсу «' || (SELECT title FROM courses WHERE id = p_course)
                || '». Пройдите его в разделе «Оценки».');
            v_opened := v_opened + 1;
        ELSE
            v_skipped := v_skipped + 1;
        END IF;
    END LOOP;
    IF p_enrollment IS NOT NULL AND v_opened = 0 THEN
        RAISE EXCEPTION 'Ученик не допущен: нужны все сданные ДЗ и средний балл не ниже порога (или КОР уже открыт)';
    END IF;
    CALL sp_write_audit(v_uid, 'KOR_OPEN', 'courses', p_course);
    RETURN jsonb_build_object('opened', v_opened, 'skipped', v_skipped);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_certification()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('methodist');
BEGIN
    RETURN jsonb_build_object(
        'admitted', COALESCE((SELECT jsonb_agg(s ORDER BY s ->> 'course_title', s ->> 'student') FROM (
                        SELECT fn_pl_enrollment_summary(e.id) || jsonb_build_object('student', fn_pl_name(e.student_user_id),
                               'course_title', c.title) AS s
                        FROM enrollments e JOIN courses c ON c.id = e.course_id
                        WHERE e.status = 'active' AND EXISTS (SELECT 1 FROM kor_tests k WHERE k.course_id = e.course_id)
                          AND NOT EXISTS (SELECT 1 FROM certificates ct WHERE ct.enrollment_id = e.id)) x
                     WHERE (s -> 'kor' ->> 'admitted')::BOOLEAN), '[]'),
        'issued', COALESCE((SELECT jsonb_agg(jsonb_build_object('certificate_no', ct.certificate_no, 'issued_at', ct.issued_at,
                        'student', fn_pl_name(e.student_user_id), 'course_title', c.title, 'status', ct.status,
                        'synced', r.certificate_id IS NOT NULL, 'synced_at', r.synced_at) ORDER BY ct.issued_at DESC)
                     FROM (SELECT * FROM certificates ORDER BY issued_at DESC LIMIT 60) ct
                     JOIN enrollments e ON e.id = ct.enrollment_id JOIN courses c ON c.id = e.course_id
                     LEFT JOIN certificate_registry r ON r.certificate_id = ct.id), '[]'));
END;
$$;

-- «Зафиксировать сертификат»: КОР сдан → sp_issue_certificate → реестр сервиса проверки
CREATE OR REPLACE FUNCTION fn_pl_fix_certificate(p_enrollment INTEGER)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('methodist');
    v_no VARCHAR;
    v_cert INTEGER;
    v_student INTEGER;
    v_title TEXT;
BEGIN
    PERFORM fn_pl_perm('methodist', 'certificate.fix');
    SELECT e.student_user_id, c.title INTO v_student, v_title FROM enrollments e JOIN courses c ON c.id = e.course_id
    WHERE e.id = p_enrollment;
    IF EXISTS (SELECT 1 FROM kor_tests k JOIN enrollments e ON e.course_id = k.course_id WHERE e.id = p_enrollment)
       AND NOT EXISTS (SELECT 1 FROM kor_attempts WHERE enrollment_id = p_enrollment AND passed) THEN
        RAISE EXCEPTION 'Итоговый контроль (КОР) ещё не сдан';
    END IF;
    CALL sp_issue_certificate(p_enrollment, v_uid, v_no);
    SELECT id INTO v_cert FROM certificates WHERE certificate_no = v_no;
    INSERT INTO certificate_registry (certificate_id, public_path) VALUES (v_cert, '/verify/' || v_no)
    ON CONFLICT DO NOTHING;
    PERFORM fn_pl_award(v_student, 'certificate', v_cert);
    PERFORM fn_pl_notify(v_student, 'certificate', 'Сертификат выдан: ' || v_no,
        'Поздравляем! Курс «' || v_title || '» завершён. Сертификат ' || v_no
        || ' зарегистрирован в сервисе проверки: /verify/' || v_no);
    PERFORM fn_pl_notify(l.parent_user_id, 'certificate', 'Ребёнок получил сертификат',
        fn_pl_name(v_student) || ' завершил(а) курс «' || v_title || '», сертификат ' || v_no || '.')
    FROM parent_student_links l WHERE l.student_user_id = v_student AND fn_pl_can_view_child(l.parent_user_id, v_student);
    RETURN jsonb_build_object('certificate_no', v_no, 'public_path', '/verify/' || v_no, 'synced', TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_loyalty_admin()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('methodist');
BEGIN
    RETURN jsonb_build_object(
        'rules', (SELECT jsonb_agg(jsonb_build_object('code', r.code, 'title', r.title, 'points', r.points, 'active', r.active,
                         'awarded', (SELECT count(*) FROM loyalty_events e WHERE e.rule_code = r.code)) ORDER BY r.points) FROM loyalty_rules r),
        'promos', COALESCE((SELECT jsonb_agg(to_jsonb(p) ORDER BY p.starts_on DESC) FROM loyalty_promos p), '[]'),
        'levels', (SELECT jsonb_agg(jsonb_build_object('level', lv, 'students', cnt)) FROM (
                     SELECT fn_pl_level(fn_pl_loyalty_points(u.id)) ->> 'level' AS lv, count(*) AS cnt
                     FROM users u JOIN user_roles ur ON ur.user_id = u.id JOIN roles r ON r.id = ur.role_id AND r.code = 'student'
                     GROUP BY 1) t));
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_loyalty_rule_save(p_code TEXT, p_points INTEGER, p_active BOOLEAN)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('methodist');
BEGIN
    PERFORM fn_pl_perm('methodist', 'loyalty.rules');
    UPDATE loyalty_rules SET points = COALESCE(p_points, points), active = COALESCE(p_active, active) WHERE code = p_code;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Правило не найдено';
    END IF;
    RETURN fn_pl_loyalty_admin();
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_promo_save(p_id INTEGER, p_title TEXT, p_mult NUMERIC, p_from DATE, p_to DATE, p_active BOOLEAN)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('methodist');
BEGIN
    PERFORM fn_pl_perm('methodist', 'loyalty.rules');
    IF p_id IS NULL THEN
        INSERT INTO loyalty_promos (title, multiplier, starts_on, ends_on, active)
        VALUES (btrim(p_title), COALESCE(p_mult, 2), p_from, p_to, COALESCE(p_active, TRUE));
    ELSE
        UPDATE loyalty_promos SET title = COALESCE(NULLIF(btrim(p_title), ''), title), multiplier = COALESCE(p_mult, multiplier),
               starts_on = COALESCE(p_from, starts_on), ends_on = COALESCE(p_to, ends_on), active = COALESCE(p_active, active)
        WHERE id = p_id;
    END IF;
    RETURN fn_pl_loyalty_admin();
END;
$$;

-- загрузка преподавателей: уроки по неделям (8 недель вперёд) — тепловая карта
CREATE OR REPLACE FUNCTION fn_pl_teacher_load()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('methodist');
BEGIN
    RETURN jsonb_build_object(
        'weeks', (SELECT jsonb_agg(to_char(w, 'YYYY-MM-DD') ORDER BY w)
                  FROM generate_series(date_trunc('week', now()), date_trunc('week', now()) + INTERVAL '7 weeks', INTERVAL '1 week') w),
        'teachers', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', t.id, 'name', t.full_name,
                'cells', (SELECT jsonb_agg((SELECT count(*) FROM lessons l WHERE l.teacher_id = t.id AND l.status <> 'cancelled'
                                             AND l.scheduled_at >= w AND l.scheduled_at < w + INTERVAL '1 week') ORDER BY w)
                          FROM generate_series(date_trunc('week', now()), date_trunc('week', now()) + INTERVAL '7 weeks', INTERVAL '1 week') w),
                'upcoming', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', l.id, 'title', l.title, 'scheduled_at', l.scheduled_at,
                                         'course_title', c.title) ORDER BY l.scheduled_at)
                                      FROM lessons l JOIN courses c ON c.id = l.course_id
                                      WHERE l.teacher_id = t.id AND l.status = 'planned' AND l.scheduled_at > now()
                                        AND l.scheduled_at < now() + INTERVAL '8 weeks'), '[]'))
              ORDER BY t.full_name)
            FROM users t JOIN user_roles ur ON ur.user_id = t.id JOIN roles r ON r.id = ur.role_id AND r.code = 'teacher'
            WHERE t.is_active), '[]'));
END;
$$;

-- перераспределение: передать урок другому преподавателю
CREATE OR REPLACE FUNCTION fn_pl_reassign_lesson(p_lesson INTEGER, p_teacher INTEGER)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('methodist');
BEGIN
    PERFORM fn_pl_perm('methodist', 'plan.edit');
    IF NOT fn_has_role(p_teacher, 'teacher') THEN
        RAISE EXCEPTION 'Назначить можно только преподавателя';
    END IF;
    UPDATE lessons SET teacher_id = p_teacher WHERE id = p_lesson AND status = 'planned';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Перераспределить можно только запланированный урок';
    END IF;
    PERFORM fn_pl_notify(p_teacher, 'load', 'Вам передан урок',
        'Методист назначил вам урок «' || (SELECT title FROM lessons WHERE id = p_lesson) || '».');
    RETURN jsonb_build_object('lesson_id', p_lesson, 'teacher_id', p_teacher);
END;
$$;

-- ---------------------------------------------------------------------
-- 13. Администратор: обзор СУБД, матрица прав, аудит, EXPLAIN
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_pl_admin_overview()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('admin');
BEGIN
    RETURN jsonb_build_object(
        'version', split_part(version(), ',', 1),
        'db_size', pg_size_pretty(pg_database_size(current_database())),
        'db_size_bytes', pg_database_size(current_database()),
        'started_at', pg_postmaster_start_time(),
        'connections', (SELECT count(*) FROM pg_stat_activity WHERE datname = current_database()),
        'cache_hit', (SELECT round(100.0 * blks_hit / NULLIF(blks_hit + blks_read, 0), 2) FROM pg_stat_database
                      WHERE datname = current_database()),
        'commits', (SELECT xact_commit FROM pg_stat_database WHERE datname = current_database()),
        'rollbacks', (SELECT xact_rollback FROM pg_stat_database WHERE datname = current_database()),
        'deadlocks', (SELECT deadlocks FROM pg_stat_database WHERE datname = current_database()),
        'last_backup', (SELECT to_jsonb(b) FROM (SELECT file_name, finished_at, file_size AS size_bytes, status FROM backup_history
                         ORDER BY finished_at DESC NULLS LAST LIMIT 1) b),
        'tables', (SELECT jsonb_agg(t ORDER BY t.rows DESC) FROM (
                     SELECT relname AS name, n_live_tup AS rows, pg_size_pretty(pg_total_relation_size(relid)) AS size
                     FROM pg_stat_user_tables WHERE schemaname = 'public' ORDER BY n_live_tup DESC LIMIT 8) t),
        'audit_24h', (SELECT count(*) FROM audit_log WHERE changed_at > now() - INTERVAL '24 hours'),
        'audit_recent', (SELECT jsonb_agg(a ORDER BY a.changed_at DESC) FROM (
                     SELECT a.changed_at, a.action, a.entity_type, a.entity_id, fn_pl_name(a.user_id) AS actor
                     FROM audit_log a WHERE a.action NOT LIKE 'ROW_%' ORDER BY a.changed_at DESC LIMIT 8) a),
        'users', (SELECT jsonb_build_object('total', count(*), 'active', count(*) FILTER (WHERE is_active),
                                            'locked', count(*) FILTER (WHERE locked_until > now())) FROM users));
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_rbac()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('admin');
BEGIN
    RETURN jsonb_build_object(
        'roles', jsonb_build_array('student', 'parent', 'teacher', 'methodist', 'admin'),
        'perms', (SELECT jsonb_agg(DISTINCT jsonb_build_object('perm', perm, 'title', title))),
        'cells', (SELECT jsonb_agg(jsonb_build_object('role', role_code, 'perm', perm, 'title', title, 'allowed', allowed,
                         'condition', condition, 'updated_at', updated_at, 'updated_by', fn_pl_name(updated_by))
                         ORDER BY perm, role_code)))
    FROM rbac_permissions;
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_rbac_set(p_role TEXT, p_perm TEXT, p_allowed BOOLEAN)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('admin');
    v_title TEXT;
BEGIN
    PERFORM fn_pl_perm('admin', 'rbac.manage');
    IF p_role = 'admin' AND p_perm = 'rbac.manage' THEN
        RAISE EXCEPTION 'Право управления матрицей у администратора отозвать нельзя';
    END IF;
    IF p_role NOT IN ('student', 'parent', 'teacher', 'methodist', 'admin') THEN
        RAISE EXCEPTION 'Неизвестная роль' USING ERRCODE = '22023';
    END IF;
    SELECT title INTO v_title FROM rbac_permissions WHERE perm = p_perm LIMIT 1;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Неизвестное право' USING ERRCODE = '22023';
    END IF;
    INSERT INTO rbac_permissions (role_code, perm, title, allowed, updated_by, updated_at)
    VALUES (p_role, p_perm, v_title, p_allowed, v_uid, now())
    ON CONFLICT (role_code, perm) DO UPDATE SET allowed = EXCLUDED.allowed, updated_by = v_uid, updated_at = now();
    CALL sp_write_audit(v_uid, CASE WHEN p_allowed THEN 'RBAC_GRANT' ELSE 'RBAC_REVOKE' END, 'rbac_permissions', NULL);
    RETURN fn_pl_rbac();
END;
$$;

-- лента аудита с фильтрами; для оплат — плательщик, ученик и сумма
CREATE OR REPLACE FUNCTION fn_pl_audit(p_q TEXT, p_action TEXT, p_from DATE, p_to DATE, p_limit INTEGER)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('admin');
BEGIN
    PERFORM fn_pl_perm('admin', 'audit.view');
    RETURN jsonb_build_object(
        'items', COALESCE((SELECT jsonb_agg(x ORDER BY x.changed_at DESC, x.id DESC) FROM (
            SELECT a.id, a.changed_at, a.action, a.entity_type, a.entity_id, a.db_user, host(a.client_addr) AS client,
                   fn_pl_name(a.user_id) AS actor, a.user_id,
                   CASE WHEN a.entity_type = 'payments' THEN (SELECT jsonb_build_object('payer', fn_pl_name(p.paid_by_user_id),
                             'student', fn_pl_name(e.student_user_id), 'amount', p.amount, 'course', c.title)
                             FROM payments p JOIN enrollments e ON e.id = p.enrollment_id JOIN courses c ON c.id = e.course_id
                             WHERE p.id = a.entity_id)
                        WHEN a.entity_type = 'invoices' THEN (SELECT jsonb_build_object('payer', fn_pl_name(i.payer_user_id),
                             'student', fn_pl_name(i.student_user_id), 'amount', i.amount, 'invoice', i.invoice_no)
                             FROM invoices i WHERE i.id = a.entity_id)
                        ELSE NULL END AS details,
                   COALESCE(a.new_data, a.old_data) AS data
            FROM audit_log a
            WHERE (p_action IS NULL OR a.action ILIKE p_action || '%')
              AND (p_from IS NULL OR a.changed_at >= p_from)
              AND (p_to IS NULL OR a.changed_at < p_to + 1)
              AND (p_q IS NULL OR a.entity_type ILIKE '%' || p_q || '%' OR a.action ILIKE '%' || p_q || '%'
                   OR fn_pl_name(a.user_id) ILIKE '%' || p_q || '%')
            ORDER BY a.changed_at DESC, a.id DESC
            LIMIT LEAST(GREATEST(COALESCE(p_limit, 100), 1), 1000)) x), '[]'),
        'actions', (SELECT jsonb_agg(action ORDER BY n DESC) FROM (SELECT action, count(*) n FROM audit_log GROUP BY action
                    ORDER BY n DESC LIMIT 40) t));
END;
$$;

-- EXPLAIN для типовых тяжёлых запросов платформы (только из белого списка)
CREATE OR REPLACE FUNCTION fn_pl_explain(p_key TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('admin');
    v_sql TEXT;
    v_plan TEXT := '';
    r RECORD;
BEGIN
    PERFORM fn_pl_perm('admin', 'monitoring.view');
    v_sql := CASE p_key
        WHEN 'catalog' THEN 'SELECT * FROM v_course_catalog ORDER BY course_title'
        WHEN 'homework_queue' THEN 'SELECT h.* FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id WHERE l.teacher_id = 3 AND h.status IN (''submitted'',''late'',''reviewing'')'
        WHEN 'audit_feed' THEN 'SELECT * FROM audit_log ORDER BY changed_at DESC LIMIT 100'
        WHEN 'payments_month' THEN 'SELECT date_trunc(''month'', paid_at), sum(amount) FROM payments WHERE status = ''paid'' GROUP BY 1'
        WHEN 'student_progress' THEN 'SELECT e.id, count(lv.*) FROM enrollments e JOIN lessons l ON l.course_id = e.course_id LEFT JOIN lesson_views lv ON lv.lesson_id = l.id AND lv.student_user_id = e.student_user_id GROUP BY e.id'
        END;
    IF v_sql IS NULL THEN
        RAISE EXCEPTION 'Неизвестный запрос' USING ERRCODE = '22023';
    END IF;
    FOR r IN EXECUTE 'EXPLAIN (ANALYZE, BUFFERS, COSTS) ' || v_sql LOOP
        v_plan := v_plan || r."QUERY PLAN" || E'\n';
    END LOOP;
    RETURN jsonb_build_object('key', p_key, 'sql', v_sql, 'plan', v_plan);
END;
$$;

-- ---------------------------------------------------------------------
-- 14. Права: EXECUTE только нужным ролям
-- ---------------------------------------------------------------------
DO $$
DECLARE
    f RECORD;
    v_roles TEXT;
BEGIN
    FOR f IN SELECT p.oid::regprocedure AS sig, p.proname
             FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
             WHERE n.nspname = 'public' AND (p.proname LIKE 'fn\_pl\_%' OR p.proname IN ('fn_user_age', 'fn_is_minor',
                   'fn_api_register_v2', 'fn_api_register_v3')) LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f.sig);
        v_roles := CASE
            WHEN f.proname IN ('fn_pl_catalog', 'fn_pl_course_card', 'fn_pl_verify_certificate', 'fn_pl_course_json',
                               'fn_pl_session_role') THEN 'school_guest'
            WHEN f.proname IN ('fn_api_register_v2', 'fn_api_register_v3') THEN 'os_guest'
            WHEN f.proname IN ('fn_pl_notify', 'fn_pl_award', 'fn_pl_issue_invoice', 'fn_pl_contacts_of',
                               'fn_pl_invoice_json', 'fn_pl_default_group', 'fn_pl_new_invite_code',
                               'fn_pl_apply_invite') THEN NULL
            WHEN f.proname IN ('fn_pl_student_dashboard', 'fn_pl_student_schedule', 'fn_pl_lesson_progress', 'fn_pl_hw_submit',
                               'fn_pl_kor_start', 'fn_pl_kor_submit', 'fn_pl_request_course', 'fn_pl_set_progress_access',
                               'fn_pl_parent_invite')
                THEN 'school_student'
            WHEN f.proname IN ('fn_pl_parent_dashboard', 'fn_pl_child_plan', 'fn_pl_period_report', 'fn_pl_parent_request',
                               'fn_pl_request_decide', 'fn_pl_link_by_code') THEN 'school_parent'
            WHEN f.proname IN ('fn_pl_teacher_dashboard', 'fn_pl_teacher_queue', 'fn_pl_hw_take', 'fn_pl_hw_return',
                               'fn_pl_hw_grade', 'fn_pl_teacher_reports', 'fn_pl_teacher_groups', 'fn_pl_publish_review')
                THEN 'school_teacher'
            WHEN f.proname IN ('fn_pl_methodist_dashboard', 'fn_pl_constructor', 'fn_pl_plan_save', 'fn_pl_course_save',
                               'fn_pl_module_save', 'fn_pl_module_delete', 'fn_pl_lesson_save', 'fn_pl_lesson_delete',
                               'fn_pl_kor_save', 'fn_pl_kor_overview', 'fn_pl_kor_open', 'fn_pl_certification',
                               'fn_pl_fix_certificate', 'fn_pl_loyalty_admin', 'fn_pl_loyalty_rule_save', 'fn_pl_promo_save',
                               'fn_pl_teacher_load', 'fn_pl_reassign_lesson', 'fn_pl_teachers') THEN 'school_methodist'
            WHEN f.proname IN ('fn_pl_admin_overview', 'fn_pl_rbac', 'fn_pl_rbac_set', 'fn_pl_audit', 'fn_pl_explain')
                THEN 'school_admin'
            WHEN f.proname IN ('fn_pl_pay_invoice', 'fn_pl_cancel_invoice') THEN 'school_student, school_parent'
            ELSE 'school_student, school_parent, school_teacher, school_methodist, school_admin'
        END;
        IF v_roles IS NOT NULL THEN
            EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO %s', f.sig, v_roles);
        END IF;
    END LOOP;
END $$;

-- запись через счёт: роль родителя и ученика вызывает sp_enroll_and_pay внутри fn_pl_pay_invoice (SECURITY DEFINER)
