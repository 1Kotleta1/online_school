-- =====================================================================
-- Платформа онлайн-школы — реализация БД (PostgreSQL)
-- Таблицы, связи, ограничения целостности
-- =====================================================================

DROP TABLE IF EXISTS audit_log CASCADE;
DROP TABLE IF EXISTS payments CASCADE;
DROP TABLE IF EXISTS certificates CASCADE;
DROP TABLE IF EXISTS homework_submissions CASCADE;
DROP TABLE IF EXISTS enrollments CASCADE;
DROP TABLE IF EXISTS lessons CASCADE;
DROP TABLE IF EXISTS courses CASCADE;
DROP TABLE IF EXISTS study_plans CASCADE;
DROP TABLE IF EXISTS parent_student_links CASCADE;
DROP TABLE IF EXISTS user_roles CASCADE;
DROP TABLE IF EXISTS users CASCADE;
DROP TABLE IF EXISTS roles CASCADE;

-- ---------------------------------------------------------------------
-- roles
-- ---------------------------------------------------------------------
CREATE TABLE roles (
    id          SERIAL PRIMARY KEY,
    code        VARCHAR(32)  NOT NULL UNIQUE,
    name        VARCHAR(100) NOT NULL,
    description TEXT,
    CONSTRAINT chk_roles_code CHECK (code = LOWER(code))
);

-- ---------------------------------------------------------------------
-- users
-- ---------------------------------------------------------------------
CREATE TABLE users (
    id               SERIAL PRIMARY KEY,
    email            VARCHAR(255) NOT NULL UNIQUE,
    password_hash    VARCHAR(255) NOT NULL,
    full_name        VARCHAR(200) NOT NULL,
    phone            VARCHAR(20),
    preferences_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    is_active        BOOLEAN NOT NULL DEFAULT TRUE,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT chk_users_email CHECK (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
    CONSTRAINT chk_users_phone CHECK (phone IS NULL OR phone ~ '^\+?[0-9]{7,15}$')
);

-- ---------------------------------------------------------------------
-- user_roles (M:M users <-> roles)
-- ---------------------------------------------------------------------
CREATE TABLE user_roles (
    id          SERIAL PRIMARY KEY,
    user_id     INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    role_id     INTEGER NOT NULL REFERENCES roles(id) ON DELETE RESTRICT,
    assigned_by INTEGER REFERENCES users(id) ON DELETE SET NULL,
    assigned_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT uq_user_role UNIQUE (user_id, role_id)
);

-- ---------------------------------------------------------------------
-- parent_student_links (M:M users <-> users)
-- ---------------------------------------------------------------------
CREATE TABLE parent_student_links (
    id              SERIAL PRIMARY KEY,
    parent_user_id  INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    student_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    relation_type   VARCHAR(32) NOT NULL DEFAULT 'parent',
    confirmed_at    TIMESTAMPTZ,
    CONSTRAINT uq_parent_student UNIQUE (parent_user_id, student_user_id),
    CONSTRAINT chk_parent_not_self CHECK (parent_user_id <> student_user_id)
);

-- ---------------------------------------------------------------------
-- study_plans
-- ---------------------------------------------------------------------
CREATE TABLE study_plans (
    id            SERIAL PRIMARY KEY,
    title         VARCHAR(200) NOT NULL,
    discipline    VARCHAR(100) NOT NULL,
    methodist_id  INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    criteria_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    archived_at   TIMESTAMPTZ
);

-- ---------------------------------------------------------------------
-- courses
-- ---------------------------------------------------------------------
CREATE TABLE courses (
    id             SERIAL PRIMARY KEY,
    study_plan_id  INTEGER NOT NULL REFERENCES study_plans(id) ON DELETE RESTRICT,
    title          VARCHAR(200) NOT NULL,
    price          NUMERIC(10,2) NOT NULL DEFAULT 0,
    loyalty_points INTEGER NOT NULL DEFAULT 0,
    status         VARCHAR(20) NOT NULL DEFAULT 'draft',
    CONSTRAINT chk_courses_price CHECK (price >= 0),
    CONSTRAINT chk_courses_loyalty CHECK (loyalty_points >= 0),
    CONSTRAINT chk_courses_status CHECK (status IN ('draft','published','archived'))
);

-- ---------------------------------------------------------------------
-- lessons
-- ---------------------------------------------------------------------
CREATE TABLE lessons (
    id           SERIAL PRIMARY KEY,
    course_id    INTEGER NOT NULL REFERENCES courses(id) ON DELETE CASCADE,
    teacher_id   INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    title        VARCHAR(200) NOT NULL,
    video_url    VARCHAR(500),
    scheduled_at TIMESTAMPTZ,
    status       VARCHAR(20) NOT NULL DEFAULT 'planned',
    CONSTRAINT chk_lessons_status CHECK (status IN ('planned','live','completed','cancelled'))
);

-- ---------------------------------------------------------------------
-- enrollments
-- ---------------------------------------------------------------------
CREATE TABLE enrollments (
    id              SERIAL PRIMARY KEY,
    student_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    course_id       INTEGER NOT NULL REFERENCES courses(id) ON DELETE RESTRICT,
    enrolled_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    status          VARCHAR(20) NOT NULL DEFAULT 'active',
    group_name      VARCHAR(100),
    CONSTRAINT uq_enrollment UNIQUE (student_user_id, course_id),
    CONSTRAINT chk_enrollment_status CHECK (status IN ('active','completed','dropped','suspended'))
);

-- ---------------------------------------------------------------------
-- homework_submissions
-- ---------------------------------------------------------------------
CREATE TABLE homework_submissions (
    id              SERIAL PRIMARY KEY,
    lesson_id       INTEGER NOT NULL REFERENCES lessons(id) ON DELETE CASCADE,
    student_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    deadline_at     TIMESTAMPTZ,
    submitted_at    TIMESTAMPTZ,
    score           NUMERIC(5,2),
    feedback        TEXT,
    status          VARCHAR(20) NOT NULL DEFAULT 'pending',
    CONSTRAINT uq_homework UNIQUE (lesson_id, student_user_id),
    CONSTRAINT chk_hw_score CHECK (score IS NULL OR (score >= 0 AND score <= 100)),
    CONSTRAINT chk_hw_status CHECK (status IN ('pending','submitted','graded','late'))
);

-- ---------------------------------------------------------------------
-- certificates
-- ---------------------------------------------------------------------
CREATE TABLE certificates (
    id              SERIAL PRIMARY KEY,
    enrollment_id   INTEGER NOT NULL UNIQUE REFERENCES enrollments(id) ON DELETE CASCADE,
    certificate_no  VARCHAR(64) NOT NULL UNIQUE,
    issued_by       INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    issued_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    loyalty_balance INTEGER NOT NULL DEFAULT 0,
    status          VARCHAR(20) NOT NULL DEFAULT 'issued',
    CONSTRAINT chk_cert_loyalty CHECK (loyalty_balance >= 0),
    CONSTRAINT chk_cert_status CHECK (status IN ('issued','revoked'))
);

-- ---------------------------------------------------------------------
-- payments
-- ---------------------------------------------------------------------
CREATE TABLE payments (
    id               SERIAL PRIMARY KEY,
    enrollment_id    INTEGER NOT NULL REFERENCES enrollments(id) ON DELETE RESTRICT,
    paid_by_user_id  INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    amount           NUMERIC(10,2) NOT NULL,
    status           VARCHAR(20) NOT NULL DEFAULT 'pending',
    paid_at          TIMESTAMPTZ,
    CONSTRAINT chk_pay_amount CHECK (amount >= 0),
    CONSTRAINT chk_pay_status CHECK (status IN ('pending','paid','failed','refunded'))
);

-- ---------------------------------------------------------------------
-- audit_log
-- ---------------------------------------------------------------------
CREATE TABLE audit_log (
    id          SERIAL PRIMARY KEY,
    user_id     INTEGER REFERENCES users(id) ON DELETE SET NULL,
    action      VARCHAR(100) NOT NULL,
    changed_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    entity_type VARCHAR(50) NOT NULL,
    entity_id   INTEGER
);

-- ---------------------------------------------------------------------
-- Индексы по внешним ключам
-- ---------------------------------------------------------------------
CREATE INDEX idx_user_roles_user       ON user_roles(user_id);
CREATE INDEX idx_user_roles_role       ON user_roles(role_id);
CREATE INDEX idx_psl_parent            ON parent_student_links(parent_user_id);
CREATE INDEX idx_psl_student           ON parent_student_links(student_user_id);
CREATE INDEX idx_study_plans_methodist ON study_plans(methodist_id);
CREATE INDEX idx_courses_plan          ON courses(study_plan_id);
CREATE INDEX idx_lessons_course        ON lessons(course_id);
CREATE INDEX idx_lessons_teacher       ON lessons(teacher_id);
CREATE INDEX idx_enrollments_student   ON enrollments(student_user_id);
CREATE INDEX idx_enrollments_course    ON enrollments(course_id);
CREATE INDEX idx_hw_lesson             ON homework_submissions(lesson_id);
CREATE INDEX idx_hw_student            ON homework_submissions(student_user_id);
CREATE INDEX idx_cert_issued_by        ON certificates(issued_by);
CREATE INDEX idx_payments_enrollment   ON payments(enrollment_id);
CREATE INDEX idx_payments_payer        ON payments(paid_by_user_id);
CREATE INDEX idx_audit_user            ON audit_log(user_id);
CREATE INDEX idx_audit_entity          ON audit_log(entity_type, entity_id);
