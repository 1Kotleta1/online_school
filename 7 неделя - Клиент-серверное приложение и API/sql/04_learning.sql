-- =====================================================================
-- Обучение и сообщество: страницы направлений с рекламным роликом,
-- результаты курса (навыки, итоговый тест, сертификат), профили
-- преподавателей и методистов с фотографией, рейтинг и отзывы,
-- материалы уроков (краткая теория → лёгкий тест → видео → лекция),
-- итоговый тест с пересдачей и автоматической выдачей сертификата,
-- библиотека дополнительных материалов по направлению.
--
-- Скрипт идемпотентный, выполняется после 03_platform.sql. Бизнес-логика —
-- функции SECURITY DEFINER (fn_pl_*), права EXECUTE — в конце файла.
-- =====================================================================
SET client_min_messages = warning;

-- ---------------------------------------------------------------------
-- 1. Таблицы
-- ---------------------------------------------------------------------
-- направление = дисциплина учебных планов (study_plans.discipline)
CREATE TABLE IF NOT EXISTS directions (
    discipline    VARCHAR(100) PRIMARY KEY,
    slug          VARCHAR(40)  NOT NULL UNIQUE CHECK (slug ~ '^[a-z][a-z0-9-]{1,39}$'),
    title         VARCHAR(120) NOT NULL CHECK (btrim(title) <> ''),
    tagline       VARCHAR(300) NOT NULL DEFAULT '',
    about         TEXT         NOT NULL DEFAULT '',
    audience      TEXT         NOT NULL DEFAULT '',
    skills_json   JSONB NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(skills_json) = 'array'),
    careers_json  JSONB NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(careers_json) = 'array'),
    promo_json    JSONB NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(promo_json) = 'array'),
    position      SMALLINT     NOT NULL DEFAULT 100
);

-- что получает ученик по итогам курса
ALTER TABLE courses ADD COLUMN IF NOT EXISTS skills_json JSONB NOT NULL DEFAULT '[]';
ALTER TABLE courses ADD COLUMN IF NOT EXISTS project_text TEXT;
ALTER TABLE courses ADD COLUMN IF NOT EXISTS certificate_title VARCHAR(250);
ALTER TABLE courses ADD COLUMN IF NOT EXISTS hours SMALLINT;
ALTER TABLE kor_tests ADD COLUMN IF NOT EXISTS description TEXT;
ALTER TABLE kor_tests ADD COLUMN IF NOT EXISTS time_limit_min SMALLINT NOT NULL DEFAULT 40;
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_courses_skills') THEN
        ALTER TABLE courses ADD CONSTRAINT chk_courses_skills CHECK (jsonb_typeof(skills_json) = 'array');
        ALTER TABLE courses ADD CONSTRAINT chk_courses_hours CHECK (hours IS NULL OR hours BETWEEN 1 AND 1000);
        ALTER TABLE kor_tests ADD CONSTRAINT chk_kor_time_limit CHECK (time_limit_min BETWEEN 5 AND 240);
    END IF;
END $$;

-- профиль пользователя: о себе, опыт, фото (data:URL, сжимается в браузере)
CREATE TABLE IF NOT EXISTS user_profiles (
    user_id          INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    headline         VARCHAR(120),
    about            TEXT CHECK (about IS NULL OR char_length(about) <= 3000),
    experience_years SMALLINT CHECK (experience_years IS NULL OR experience_years BETWEEN 0 AND 60),
    education        VARCHAR(300),
    city             VARCHAR(80),
    interests        VARCHAR(300),
    avatar           TEXT CHECK (avatar IS NULL OR (char_length(avatar) <= 65000
                         AND avatar ~ '^data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$')),
    updated_at       TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- отзывы о преподавателях: ставят ученики, оплатившие курс этого преподавателя
CREATE TABLE IF NOT EXISTS teacher_reviews (
    id              SERIAL PRIMARY KEY,
    teacher_id      INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    student_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    course_id       INTEGER NOT NULL REFERENCES courses(id) ON DELETE CASCADE,
    rating          SMALLINT NOT NULL CHECK (rating BETWEEN 1 AND 5),
    body            TEXT NOT NULL CHECK (char_length(btrim(body)) BETWEEN 20 AND 1500),
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    reply_text      TEXT CHECK (reply_text IS NULL OR char_length(btrim(reply_text)) BETWEEN 2 AND 1500),
    reply_at        TIMESTAMPTZ,
    hidden_at       TIMESTAMPTZ,
    hidden_by       INTEGER REFERENCES users(id) ON DELETE SET NULL,
    hidden_reason   VARCHAR(300),
    CONSTRAINT uq_teacher_review UNIQUE (teacher_id, student_user_id, course_id),
    CONSTRAINT chk_review_self CHECK (teacher_id <> student_user_id)
);
CREATE INDEX IF NOT EXISTS idx_reviews_teacher ON teacher_reviews(teacher_id) WHERE hidden_at IS NULL;

-- материалы урока: краткая теория (5–10 минут), лёгкий тест, полная лекция
CREATE TABLE IF NOT EXISTS lesson_materials (
    lesson_id   INTEGER PRIMARY KEY REFERENCES lessons(id) ON DELETE CASCADE,
    theory_md   TEXT NOT NULL CHECK (char_length(btrim(theory_md)) >= 50),
    theory_min  SMALLINT NOT NULL DEFAULT 7 CHECK (theory_min BETWEEN 3 AND 15),
    lecture_md  TEXT,
    quiz_json   JSONB NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(quiz_json) = 'array'),
    updated_by  INTEGER REFERENCES users(id) ON DELETE SET NULL,
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS lesson_quiz_attempts (
    id              SERIAL PRIMARY KEY,
    lesson_id       INTEGER NOT NULL REFERENCES lessons(id) ON DELETE CASCADE,
    student_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    correct         SMALLINT NOT NULL,
    total           SMALLINT NOT NULL CHECK (total > 0),
    score           NUMERIC(5,1) NOT NULL CHECK (score BETWEEN 0 AND 100),
    passed          BOOLEAN NOT NULL,
    answers_json    JSONB NOT NULL DEFAULT '{}',
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_quiz_attempts ON lesson_quiz_attempts(student_user_id, lesson_id);

-- библиотека: статьи и видеоразборы по направлению (бесплатно для учеников)
CREATE TABLE IF NOT EXISTS library_items (
    id            SERIAL PRIMARY KEY,
    discipline    VARCHAR(100) NOT NULL REFERENCES directions(discipline) ON UPDATE CASCADE,
    kind          VARCHAR(10)  NOT NULL CHECK (kind IN ('article', 'video')),
    title         VARCHAR(200) NOT NULL CHECK (btrim(title) <> ''),
    summary       VARCHAR(400) NOT NULL DEFAULT '',
    level         VARCHAR(20)  NOT NULL DEFAULT 'Начальный' CHECK (level IN ('Начальный', 'Средний', 'Продвинутый')),
    minutes       SMALLINT     NOT NULL DEFAULT 10 CHECK (minutes BETWEEN 1 AND 180),
    body_md       TEXT,
    chapters_json JSONB NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(chapters_json) = 'array'),
    author_id     INTEGER REFERENCES users(id) ON DELETE SET NULL,
    published     BOOLEAN NOT NULL DEFAULT TRUE,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT chk_library_content CHECK (
        (kind = 'article' AND char_length(COALESCE(body_md, '')) >= 50) OR
        (kind = 'video' AND jsonb_array_length(chapters_json) > 0))
);
CREATE TABLE IF NOT EXISTS library_done (
    user_id  INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    item_id  INTEGER NOT NULL REFERENCES library_items(id) ON DELETE CASCADE,
    done_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, item_id)
);

INSERT INTO loyalty_rules (code, title, points, active)
VALUES ('lesson_quiz', 'Пройден тест после краткой теории', 5, TRUE)
ON CONFLICT (code) DO NOTHING;

INSERT INTO rbac_permissions (role_code, perm, title, allowed, condition) VALUES
    ('student',   'review.write',   'Отзыв о преподавателе',          TRUE,  'только по оплаченному курсу'),
    ('teacher',   'review.reply',   'Ответ на отзыв',                 TRUE,  'только на отзывы о себе'),
    ('methodist', 'review.moderate','Модерация отзывов',              TRUE,  NULL),
    ('admin',     'review.moderate','Модерация отзывов',              TRUE,  NULL),
    ('teacher',   'materials.edit', 'Теория, лекции и тесты уроков',  TRUE,  'только свои уроки'),
    ('methodist', 'materials.edit', 'Теория, лекции и тесты уроков',  TRUE,  NULL)
ON CONFLICT (role_code, perm) DO NOTHING;

-- ---------------------------------------------------------------------
-- 2. Помощники
-- ---------------------------------------------------------------------
-- публичные профили — только у преподавателей и методистов
CREATE OR REPLACE FUNCTION fn_pl_is_public_person(p_user INTEGER)
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM users u WHERE u.id = p_user AND u.is_active)
       AND (fn_has_role(p_user, 'teacher') OR fn_has_role(p_user, 'methodist'));
$$;

CREATE OR REPLACE FUNCTION fn_pl_avatar_url(p_user INTEGER)
RETURNS TEXT
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT '/api/v1/avatars/' || p.user_id || '?v=' || floor(extract(epoch FROM p.updated_at))::BIGINT
    FROM user_profiles p WHERE p.user_id = p_user AND p.avatar IS NOT NULL;
$$;

-- фото для публичного адреса /api/v1/avatars/{id}: только публичные профили
CREATE OR REPLACE FUNCTION fn_pl_avatar(p_user INTEGER)
RETURNS TEXT
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT p.avatar FROM user_profiles p
    WHERE p.user_id = p_user AND (fn_pl_is_public_person(p_user) OR p_user = fn_app_user_id());
$$;

CREATE OR REPLACE FUNCTION fn_pl_teacher_brief(p_user INTEGER)
RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT jsonb_build_object(
        'id', u.id, 'name', u.full_name, 'headline', p.headline, 'experience_years', p.experience_years,
        'avatar_url', fn_pl_avatar_url(u.id),
        'rating', (SELECT round(avg(r.rating), 1) FROM teacher_reviews r WHERE r.teacher_id = u.id AND r.hidden_at IS NULL),
        'reviews', (SELECT count(*) FROM teacher_reviews r WHERE r.teacher_id = u.id AND r.hidden_at IS NULL))
    FROM users u LEFT JOIN user_profiles p ON p.user_id = u.id WHERE u.id = p_user;
$$;

-- материалы урока открываются за сутки до занятия (у прошедших — всегда)
CREATE OR REPLACE FUNCTION fn_pl_materials_open(p_lesson INTEGER)
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT l.status = 'completed' OR l.scheduled_at IS NULL OR l.scheduled_at <= now() + INTERVAL '1 day'
    FROM lessons l WHERE l.id = p_lesson;
$$;

CREATE OR REPLACE FUNCTION fn_pl_quiz_public(p_quiz JSONB)
RETURNS JSONB
LANGUAGE sql IMMUTABLE AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('n', n - 1, 'q', q -> 'q', 'options', q -> 'options') ORDER BY n), '[]')
    FROM jsonb_array_elements(COALESCE(p_quiz, '[]')) WITH ORDINALITY AS t(q, n);
$$;

-- проверка ответов: {"0": "1", ...} → правильные, разбор по вопросам
CREATE OR REPLACE FUNCTION fn_pl_quiz_check(p_quiz JSONB, p_answers JSONB)
RETURNS JSONB
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    q JSONB; n INTEGER; v_ok INTEGER := 0; v_total INTEGER := 0; v_review JSONB := '[]';
    v_your TEXT; v_hit BOOLEAN;
BEGIN
    FOR q, n IN SELECT value, ordinality - 1 FROM jsonb_array_elements(COALESCE(p_quiz, '[]')) WITH ORDINALITY LOOP
        v_total := v_total + 1;
        v_your := p_answers ->> n::TEXT;
        v_hit := v_your IS NOT NULL AND v_your = (q ->> 'answer');
        IF v_hit THEN v_ok := v_ok + 1; END IF;
        v_review := v_review || jsonb_build_object('n', n, 'ok', v_hit, 'your', v_your::INTEGER,
                                                   'answer', (q ->> 'answer')::INTEGER, 'explain', q -> 'explain');
    END LOOP;
    RETURN jsonb_build_object('correct', v_ok, 'total', v_total, 'review', v_review,
                              'score', CASE WHEN v_total > 0 THEN round(100.0 * v_ok / v_total, 1) ELSE 0 END);
END;
$$;

-- проверка теста при сохранении: вопрос, ≥ 2 вариантов, номер верного
CREATE OR REPLACE FUNCTION fn_pl_quiz_validate(p_quiz JSONB, p_what TEXT)
RETURNS VOID
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE q JSONB;
BEGIN
    IF p_quiz IS NULL OR jsonb_typeof(p_quiz) <> 'array' THEN
        RAISE EXCEPTION '%: ожидается список вопросов', p_what USING ERRCODE = 'check_violation';
    END IF;
    FOR q IN SELECT value FROM jsonb_array_elements(p_quiz) LOOP
        IF btrim(COALESCE(q ->> 'q', '')) = '' OR jsonb_typeof(q -> 'options') <> 'array'
           OR jsonb_array_length(q -> 'options') < 2 OR (q ->> 'answer') !~ '^\d+$'
           OR (q ->> 'answer')::INTEGER >= jsonb_array_length(q -> 'options') THEN
            RAISE EXCEPTION '%: у каждого вопроса нужны текст, не меньше двух вариантов и номер верного ответа', p_what
                USING ERRCODE = 'check_violation';
        END IF;
    END LOOP;
END;
$$;

-- ---------------------------------------------------------------------
-- 3. Витрина: карточки курсов с результатами обучения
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
        'starts_at', (SELECT min(l.scheduled_at) FROM lessons l WHERE l.course_id = c.id AND l.status <> 'cancelled'),
        'teachers', COALESCE((SELECT jsonb_agg(DISTINCT u.full_name) FROM lessons l JOIN users u ON u.id = l.teacher_id
                              WHERE l.course_id = c.id), '[]'),
        'teacher_list', COALESCE((SELECT jsonb_agg(fn_pl_teacher_brief(t.teacher_id) ORDER BY t.n DESC, t.teacher_id)
                                  FROM (SELECT teacher_id, count(*) AS n FROM lessons WHERE course_id = c.id
                                        GROUP BY teacher_id) t), '[]'),
        'has_kor', EXISTS (SELECT 1 FROM kor_tests k WHERE k.course_id = c.id),
        'direction_slug', d.slug, 'direction_title', COALESCE(d.title, sp.discipline),
        'skills', c.skills_json, 'hours', c.hours, 'project_text', c.project_text,
        'certificate_title', COALESCE(c.certificate_title, 'Сертификат «Вектор» о прохождении курса «' || c.title || '»'),
        'final_test', (SELECT jsonb_build_object('title', k.title, 'description', k.description,
                              'questions', jsonb_array_length(k.questions_json), 'pass_score', k.pass_score,
                              'time_limit_min', k.time_limit_min, 'criteria', k.criteria_json, 'min_avg', k.min_avg)
                       FROM kor_tests k WHERE k.course_id = c.id),
        'quizzes', (SELECT count(*) FROM lesson_materials lm JOIN lessons l ON l.id = lm.lesson_id
                    WHERE l.course_id = c.id AND jsonb_array_length(lm.quiz_json) > 0),
        'preview_lesson_id', (SELECT l.id FROM lessons l JOIN lesson_materials lm ON lm.lesson_id = l.id
                              WHERE l.course_id = c.id AND l.status <> 'cancelled'
                              ORDER BY l.scheduled_at NULLS LAST, l.id LIMIT 1))
    FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id
    LEFT JOIN directions d ON d.discipline = sp.discipline
    WHERE c.id = p_course_id;
$$;

-- ---------------------------------------------------------------------
-- 4. Направления (публично)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_pl_direction_teachers(p_discipline TEXT)
RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT COALESCE(jsonb_agg(fn_pl_teacher_brief(t.teacher_id) || jsonb_build_object('courses', t.courses)
                              ORDER BY t.teacher_id), '[]')
    FROM (SELECT l.teacher_id, jsonb_agg(DISTINCT c.title) AS courses
          FROM lessons l JOIN courses c ON c.id = l.course_id JOIN study_plans sp ON sp.id = c.study_plan_id
          WHERE sp.discipline = p_discipline AND c.status IN ('published', 'archived')
          GROUP BY l.teacher_id) t;
$$;

CREATE OR REPLACE FUNCTION fn_pl_directions()
RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'slug', d.slug, 'title', d.title, 'discipline', d.discipline, 'tagline', d.tagline,
               'courses_count', s.n, 'min_price', s.min_price, 'ages', s.ages,
               'teachers', fn_pl_direction_teachers(d.discipline)) ORDER BY d.position, d.title), '[]')
    FROM directions d
    JOIN LATERAL (SELECT count(*) AS n, min(c.price) AS min_price,
                         jsonb_agg(DISTINCT c.age_group) AS ages
                  FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id
                  WHERE sp.discipline = d.discipline AND c.status = 'published' AND sp.archived_at IS NULL) s ON s.n > 0;
$$;

CREATE OR REPLACE FUNCTION fn_pl_direction(p_slug TEXT)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    d directions%ROWTYPE;
BEGIN
    SELECT * INTO d FROM directions WHERE slug = lower(btrim(p_slug));
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Направление не найдено' USING ERRCODE = 'no_data_found';
    END IF;
    RETURN jsonb_build_object(
        'slug', d.slug, 'title', d.title, 'discipline', d.discipline, 'tagline', d.tagline, 'about', d.about,
        'audience', d.audience, 'skills', d.skills_json, 'careers', d.careers_json, 'promo', d.promo_json,
        'courses', COALESCE((SELECT jsonb_agg(fn_pl_course_json(c.id) ORDER BY c.age_group, c.title)
                             FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id
                             WHERE sp.discipline = d.discipline AND c.status = 'published' AND sp.archived_at IS NULL), '[]'),
        'teachers', fn_pl_direction_teachers(d.discipline),
        'reviews', COALESCE((SELECT jsonb_agg(x ORDER BY x ->> 'created_at' DESC) FROM (
                        SELECT jsonb_build_object('id', r.id, 'rating', r.rating, 'body', r.body, 'created_at', r.created_at,
                               'student', u.full_name, 'teacher_id', r.teacher_id, 'teacher', fn_pl_name(r.teacher_id),
                               'course_title', c.title) AS x
                        FROM teacher_reviews r JOIN courses c ON c.id = r.course_id
                        JOIN study_plans sp ON sp.id = c.study_plan_id JOIN users u ON u.id = r.student_user_id
                        WHERE sp.discipline = d.discipline AND r.hidden_at IS NULL
                        ORDER BY r.created_at DESC LIMIT 6) s), '[]'),
        'library_count', (SELECT count(*) FROM library_items i WHERE i.discipline = d.discipline AND i.published));
END;
$$;

-- ---------------------------------------------------------------------
-- 5. Публичный профиль преподавателя / методиста и отзывы
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_pl_review_json(r teacher_reviews, p_staff BOOLEAN DEFAULT FALSE)
RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT jsonb_build_object('id', r.id, 'rating', r.rating, 'body', r.body, 'created_at', r.created_at,
               'updated_at', r.updated_at, 'student', fn_pl_name(r.student_user_id), 'course_id', r.course_id,
               'course_title', (SELECT title FROM courses WHERE id = r.course_id),
               'teacher_id', r.teacher_id, 'teacher', fn_pl_name(r.teacher_id),
               'reply_text', r.reply_text, 'reply_at', r.reply_at)
           || CASE WHEN p_staff THEN jsonb_build_object('hidden', r.hidden_at IS NOT NULL, 'hidden_at', r.hidden_at,
                        'hidden_reason', r.hidden_reason, 'hidden_by', fn_pl_name(r.hidden_by)) ELSE '{}' END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_person(p_user INTEGER)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v JSONB;
    v_teacher BOOLEAN := fn_has_role(p_user, 'teacher');
    v_meth BOOLEAN := fn_has_role(p_user, 'methodist');
BEGIN
    IF NOT fn_pl_is_public_person(p_user) THEN
        RAISE EXCEPTION 'Профиль не найден' USING ERRCODE = 'no_data_found';
    END IF;
    SELECT fn_pl_teacher_brief(u.id) || jsonb_build_object(
        'role', CASE WHEN v_teacher THEN 'teacher' ELSE 'methodist' END,
        'is_teacher', v_teacher, 'is_methodist', v_meth,
        'about', p.about, 'education', p.education, 'city', p.city, 'since', u.created_at,
        'distribution', (SELECT jsonb_object_agg(g, (SELECT count(*) FROM teacher_reviews r
                                 WHERE r.teacher_id = u.id AND r.hidden_at IS NULL AND r.rating = g))
                         FROM generate_series(1, 5) g),
        'reviews_list', COALESCE((SELECT jsonb_agg(fn_pl_review_json(r) ORDER BY r.created_at DESC)
                                  FROM teacher_reviews r WHERE r.teacher_id = u.id AND r.hidden_at IS NULL), '[]'),
        'courses', COALESCE((SELECT jsonb_agg(fn_pl_course_json(c.id) ORDER BY c.title)
                             FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id
                             WHERE c.status = 'published' AND sp.archived_at IS NULL
                               AND (EXISTS (SELECT 1 FROM lessons l WHERE l.course_id = c.id AND l.teacher_id = u.id)
                                    OR (v_meth AND sp.methodist_id = u.id))), '[]'),
        'directions', COALESCE((SELECT jsonb_agg(DISTINCT jsonb_build_object('slug', d.slug, 'title', d.title))
                                FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id
                                JOIN directions d ON d.discipline = sp.discipline
                                WHERE EXISTS (SELECT 1 FROM lessons l WHERE l.course_id = c.id AND l.teacher_id = u.id)
                                   OR (v_meth AND sp.methodist_id = u.id)), '[]'),
        'students_taught', (SELECT count(DISTINCT e.student_user_id) FROM enrollments e
                            WHERE EXISTS (SELECT 1 FROM lessons l WHERE l.course_id = e.course_id AND l.teacher_id = u.id)),
        'lessons_given', (SELECT count(*) FROM lessons l WHERE l.teacher_id = u.id AND l.status = 'completed'))
    INTO v
    FROM users u LEFT JOIN user_profiles p ON p.user_id = u.id WHERE u.id = p_user;
    RETURN v;
END;
$$;

-- курсы ученика, по которым можно оценить преподавателя: оплачено и прошло хотя бы одно занятие
CREATE OR REPLACE FUNCTION fn_pl_reviewable(p_student INTEGER)
RETURNS TABLE (teacher_id INTEGER, course_id INTEGER)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT DISTINCT l.teacher_id, e.course_id
    FROM enrollments e
    JOIN lessons l ON l.course_id = e.course_id
    WHERE e.student_user_id = p_student AND e.status IN ('active', 'completed')
      AND EXISTS (SELECT 1 FROM payments p WHERE p.enrollment_id = e.id AND p.status = 'paid')
      AND l.status <> 'cancelled' AND (l.status = 'completed' OR l.scheduled_at < now())
      AND l.teacher_id <> p_student;
$$;

CREATE OR REPLACE FUNCTION fn_pl_review_save(p_teacher INTEGER, p_course INTEGER, p_rating INTEGER, p_body TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('student');
    v_id INTEGER;
    v_new BOOLEAN;
BEGIN
    PERFORM fn_pl_perm('student', 'review.write');
    IF NOT EXISTS (SELECT 1 FROM fn_pl_reviewable(v_uid) x WHERE x.teacher_id = p_teacher AND x.course_id = p_course) THEN
        RAISE EXCEPTION 'Оценить преподавателя можно после оплаты его курса и первого занятия'
            USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF p_rating IS NULL OR p_rating NOT BETWEEN 1 AND 5 THEN
        RAISE EXCEPTION 'Оценка — от 1 до 5 звёзд' USING ERRCODE = 'check_violation';
    END IF;
    IF char_length(btrim(COALESCE(p_body, ''))) < 20 THEN
        RAISE EXCEPTION 'Напишите хотя бы пару предложений — не меньше 20 символов' USING ERRCODE = 'check_violation';
    END IF;
    INSERT INTO teacher_reviews (teacher_id, student_user_id, course_id, rating, body)
    VALUES (p_teacher, v_uid, p_course, p_rating, btrim(p_body))
    ON CONFLICT (teacher_id, student_user_id, course_id) DO UPDATE
        SET rating = EXCLUDED.rating, body = EXCLUDED.body, updated_at = now(),
            hidden_at = NULL, hidden_by = NULL, hidden_reason = NULL
    RETURNING id, (xmax = 0) INTO v_id, v_new;
    CALL sp_write_audit(v_uid, CASE WHEN v_new THEN 'REVIEW_CREATE' ELSE 'REVIEW_UPDATE' END, 'teacher_reviews', v_id);
    IF v_new THEN
        PERFORM fn_pl_notify(p_teacher, 'review', 'Новый отзыв: ' || p_rating || ' из 5',
            fn_pl_name(v_uid) || ' оставил(а) отзыв по курсу «' || (SELECT title FROM courses WHERE id = p_course)
            || '». Ответить можно в разделе «Отзывы».');
    END IF;
    RETURN fn_pl_review_json((SELECT r FROM teacher_reviews r WHERE r.id = v_id)) || jsonb_build_object('created', v_new);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_review_delete(p_id INTEGER)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_uid INTEGER := fn_pl_me('student');
BEGIN
    DELETE FROM teacher_reviews WHERE id = p_id AND student_user_id = v_uid;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Отзыв не найден' USING ERRCODE = 'no_data_found';
    END IF;
    CALL sp_write_audit(v_uid, 'REVIEW_DELETE', 'teacher_reviews', p_id);
    RETURN jsonb_build_object('deleted', p_id);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_review_reply(p_id INTEGER, p_text TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('teacher');
    r teacher_reviews%ROWTYPE;
BEGIN
    PERFORM fn_pl_perm('teacher', 'review.reply');
    UPDATE teacher_reviews SET reply_text = NULLIF(btrim(COALESCE(p_text, '')), ''),
                               reply_at = CASE WHEN NULLIF(btrim(COALESCE(p_text, '')), '') IS NULL THEN NULL ELSE now() END
    WHERE id = p_id AND teacher_id = v_uid RETURNING * INTO r;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Отзыв не найден' USING ERRCODE = 'no_data_found';
    END IF;
    CALL sp_write_audit(v_uid, 'REVIEW_REPLY', 'teacher_reviews', p_id);
    IF r.reply_text IS NOT NULL THEN
        PERFORM fn_pl_notify(r.student_user_id, 'review', 'Преподаватель ответил на ваш отзыв',
                             fn_pl_name(v_uid) || ': «' || left(r.reply_text, 300) || '»');
    END IF;
    RETURN fn_pl_review_json(r, TRUE);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_review_moderate(p_id INTEGER, p_hide BOOLEAN, p_reason TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v_role TEXT := fn_pl_session_role();
    r teacher_reviews%ROWTYPE;
BEGIN
    IF v_role NOT IN ('methodist', 'admin') OR NOT fn_has_role(v_uid, v_role) THEN
        RAISE EXCEPTION 'Модерация отзывов доступна методисту и администратору' USING ERRCODE = 'insufficient_privilege';
    END IF;
    PERFORM fn_pl_perm(v_role, 'review.moderate');
    IF p_hide AND char_length(btrim(COALESCE(p_reason, ''))) < 5 THEN
        RAISE EXCEPTION 'Укажите причину скрытия (не меньше 5 символов)' USING ERRCODE = 'check_violation';
    END IF;
    UPDATE teacher_reviews SET hidden_at = CASE WHEN p_hide THEN now() END,
                               hidden_by = CASE WHEN p_hide THEN v_uid END,
                               hidden_reason = CASE WHEN p_hide THEN btrim(p_reason) END
    WHERE id = p_id RETURNING * INTO r;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Отзыв не найден' USING ERRCODE = 'no_data_found';
    END IF;
    CALL sp_write_audit(v_uid, CASE WHEN p_hide THEN 'REVIEW_HIDE' ELSE 'REVIEW_RESTORE' END, 'teacher_reviews', p_id);
    IF p_hide THEN
        PERFORM fn_pl_notify(r.student_user_id, 'review', 'Отзыв скрыт модератором',
                             'Причина: ' || btrim(p_reason) || '. Вы можете отредактировать отзыв — он снова станет виден.');
    END IF;
    RETURN fn_pl_review_json(r, TRUE);
END;
$$;

-- раздел «Отзывы»: ученик — что можно оценить и свои отзывы; преподаватель — отзывы о себе;
-- методист и администратор — все отзывы для модерации
CREATE OR REPLACE FUNCTION fn_pl_reviews_mine()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v_role TEXT := fn_pl_session_role();
BEGIN
    IF v_role = 'student' THEN
        RETURN jsonb_build_object('role', v_role,
            'can_review', COALESCE((SELECT jsonb_agg(fn_pl_teacher_brief(x.teacher_id) || jsonb_build_object(
                    'course_id', x.course_id, 'course_title', c.title,
                    'review', (SELECT fn_pl_review_json(r, TRUE) FROM teacher_reviews r
                               WHERE r.teacher_id = x.teacher_id AND r.course_id = x.course_id AND r.student_user_id = v_uid))
                    ORDER BY c.title, x.teacher_id)
                FROM fn_pl_reviewable(v_uid) x JOIN courses c ON c.id = x.course_id), '[]'));
    ELSIF v_role = 'teacher' THEN
        RETURN fn_pl_teacher_brief(v_uid) || jsonb_build_object('role', v_role,
            'distribution', (SELECT jsonb_object_agg(g, (SELECT count(*) FROM teacher_reviews r
                                     WHERE r.teacher_id = v_uid AND r.hidden_at IS NULL AND r.rating = g))
                             FROM generate_series(1, 5) g),
            'items', COALESCE((SELECT jsonb_agg(fn_pl_review_json(r, TRUE) ORDER BY r.created_at DESC)
                               FROM teacher_reviews r WHERE r.teacher_id = v_uid), '[]'));
    ELSIF v_role IN ('methodist', 'admin') THEN
        RETURN jsonb_build_object('role', v_role,
            'teachers', COALESCE((SELECT jsonb_agg(fn_pl_teacher_brief(t.teacher_id) ORDER BY t.teacher_id)
                                  FROM (SELECT DISTINCT teacher_id FROM teacher_reviews) t), '[]'),
            'items', COALESCE((SELECT jsonb_agg(fn_pl_review_json(r, TRUE) ORDER BY r.created_at DESC)
                               FROM (SELECT * FROM teacher_reviews ORDER BY created_at DESC LIMIT 300) r), '[]'));
    END IF;
    RAISE EXCEPTION 'Раздел недоступен роли' USING ERRCODE = 'insufficient_privilege';
END;
$$;

-- ---------------------------------------------------------------------
-- 6. Свой профиль: о себе и фотография
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_pl_profile_card()
RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT jsonb_build_object('user_id', u.id, 'headline', p.headline, 'about', p.about,
               'experience_years', p.experience_years, 'education', p.education, 'city', p.city,
               'interests', p.interests, 'avatar', p.avatar, 'updated_at', p.updated_at,
               'public', fn_pl_is_public_person(u.id))
    FROM users u LEFT JOIN user_profiles p ON p.user_id = u.id WHERE u.id = fn_pl_me();
$$;

CREATE OR REPLACE FUNCTION fn_pl_profile_card_save(p JSONB)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v_exp INTEGER;
BEGIN
    IF COALESCE(p ->> 'experience_years', '') !~ '^\d{0,2}$' THEN
        RAISE EXCEPTION 'Стаж — целое число лет' USING ERRCODE = 'check_violation';
    END IF;
    v_exp := NULLIF(p ->> 'experience_years', '')::INTEGER;
    INSERT INTO user_profiles (user_id, headline, about, experience_years, education, city, interests, updated_at)
    VALUES (v_uid, NULLIF(btrim(p ->> 'headline'), ''), NULLIF(btrim(p ->> 'about'), ''), v_exp,
            NULLIF(btrim(p ->> 'education'), ''), NULLIF(btrim(p ->> 'city'), ''), NULLIF(btrim(p ->> 'interests'), ''), now())
    ON CONFLICT (user_id) DO UPDATE SET headline = EXCLUDED.headline, about = EXCLUDED.about,
        experience_years = EXCLUDED.experience_years, education = EXCLUDED.education, city = EXCLUDED.city,
        interests = EXCLUDED.interests, updated_at = now();
    CALL sp_write_audit(v_uid, 'PROFILE_UPDATE', 'user_profiles', v_uid);
    RETURN fn_pl_profile_card();
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_avatar_save(p_data TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_uid INTEGER := fn_pl_me();
BEGIN
    IF p_data IS NOT NULL AND (char_length(p_data) > 65000
                               OR p_data !~ '^data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$') THEN
        RAISE EXCEPTION 'Фото должно быть картинкой JPG, PNG или WebP до 48 КБ после сжатия'
            USING ERRCODE = 'check_violation';
    END IF;
    INSERT INTO user_profiles (user_id, avatar, updated_at) VALUES (v_uid, p_data, now())
    ON CONFLICT (user_id) DO UPDATE SET avatar = EXCLUDED.avatar, updated_at = now();
    CALL sp_write_audit(v_uid, CASE WHEN p_data IS NULL THEN 'AVATAR_DELETE' ELSE 'AVATAR_UPDATE' END, 'user_profiles', v_uid);
    RETURN jsonb_build_object('avatar_url', fn_pl_avatar_url(v_uid), 'has_avatar', p_data IS NOT NULL);
END;
$$;

-- ---------------------------------------------------------------------
-- 7. Урок: краткая теория → лёгкий тест → видео → лекция
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_pl_lesson_access(p_lesson INTEGER, p_uid INTEGER)
RETURNS TEXT
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT CASE
        WHEN EXISTS (SELECT 1 FROM lessons l JOIN enrollments e ON e.course_id = l.course_id
                     WHERE l.id = p_lesson AND e.student_user_id = p_uid
                       AND e.status IN ('active', 'completed', 'suspended')) THEN 'student'
        WHEN EXISTS (SELECT 1 FROM lessons l JOIN lessons mine ON mine.course_id = l.course_id
                     WHERE l.id = p_lesson AND mine.teacher_id = p_uid) THEN 'teacher'
        WHEN fn_has_role(p_uid, 'methodist') OR fn_has_role(p_uid, 'admin') THEN 'staff'
        WHEN EXISTS (SELECT 1 FROM lessons l JOIN enrollments e ON e.course_id = l.course_id
                     WHERE l.id = p_lesson AND e.status IN ('active', 'completed')
                       AND fn_pl_can_view_child(p_uid, e.student_user_id)) THEN 'parent'
    END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_lesson_study(p_lesson INTEGER)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v_access TEXT := fn_pl_lesson_access(p_lesson, v_uid);
    v_open BOOLEAN;
    v_staff BOOLEAN;
    l lessons%ROWTYPE;
    m lesson_materials%ROWTYPE;
    v_order INTEGER[];
    v_pos INTEGER;
BEGIN
    IF v_access IS NULL THEN
        RAISE EXCEPTION 'Урок доступен ученикам курса, преподавателю и методисту' USING ERRCODE = 'insufficient_privilege';
    END IF;
    SELECT * INTO l FROM lessons WHERE id = p_lesson;
    SELECT * INTO m FROM lesson_materials WHERE lesson_id = p_lesson;
    v_staff := v_access IN ('teacher', 'staff');
    v_open := v_staff OR fn_pl_materials_open(p_lesson);
    SELECT array_agg(id ORDER BY scheduled_at NULLS LAST, id) INTO v_order
    FROM lessons WHERE course_id = l.course_id AND status <> 'cancelled';
    v_pos := array_position(v_order, p_lesson);
    RETURN jsonb_build_object(
        'lesson_id', l.id, 'title', l.title, 'course_id', l.course_id,
        'course_title', (SELECT title FROM courses WHERE id = l.course_id),
        'module_title', (SELECT title FROM course_modules WHERE id = l.module_id),
        'teacher', fn_pl_teacher_brief(l.teacher_id), 'scheduled_at', l.scheduled_at, 'status', l.status,
        'duration_min', l.duration_min, 'access', v_access, 'can_edit', v_access = 'staff'
            OR (v_access = 'teacher' AND l.teacher_id = v_uid),
        'number', v_pos, 'lessons_total', array_length(v_order, 1),
        'prev_id', CASE WHEN v_pos > 1 THEN v_order[v_pos - 1] END,
        'next_id', CASE WHEN v_pos < array_length(v_order, 1) THEN v_order[v_pos + 1] END,
        'has_materials', m.lesson_id IS NOT NULL, 'open', v_open,
        'opens_at', CASE WHEN NOT v_open THEN l.scheduled_at - INTERVAL '1 day' END,
        'theory_md', CASE WHEN v_open THEN m.theory_md END, 'theory_min', m.theory_min,
        'lecture_md', CASE WHEN v_open THEN m.lecture_md END,
        'quiz', CASE WHEN v_open THEN fn_pl_quiz_public(m.quiz_json) ELSE '[]' END,
        'quiz_edit', CASE WHEN v_staff THEN m.quiz_json END,
        'quiz_result', (SELECT jsonb_build_object('attempts', count(*), 'best_score', max(score),
                                'passed', bool_or(passed), 'last_at', max(created_at))
                        FROM lesson_quiz_attempts WHERE lesson_id = p_lesson AND student_user_id = v_uid),
        'video', jsonb_build_object('url', '/ext/video/' || l.id, 'has_video', TRUE,
                                    'viewed', (SELECT completed FROM lesson_views WHERE lesson_id = l.id AND student_user_id = v_uid),
                                    'progress_pct', (SELECT progress_pct FROM lesson_views WHERE lesson_id = l.id AND student_user_id = v_uid)),
        'homework_task', l.homework_task);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_lesson_quiz(p_lesson INTEGER, p_answers JSONB)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('student');
    v_quiz JSONB;
    v_res JSONB;
    v_passed BOOLEAN;
    v_first BOOLEAN;
    v_pts INTEGER := 0;
BEGIN
    IF fn_pl_lesson_access(p_lesson, v_uid) IS DISTINCT FROM 'student' THEN
        RAISE EXCEPTION 'Тест доступен ученикам курса' USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF NOT fn_pl_materials_open(p_lesson) THEN
        RAISE EXCEPTION 'Материалы урока ещё не открыты';
    END IF;
    SELECT quiz_json INTO v_quiz FROM lesson_materials WHERE lesson_id = p_lesson;
    IF v_quiz IS NULL OR jsonb_array_length(v_quiz) = 0 THEN
        RAISE EXCEPTION 'У этого урока нет теста';
    END IF;
    v_res := fn_pl_quiz_check(v_quiz, COALESCE(p_answers, '{}'));
    v_passed := (v_res ->> 'score')::NUMERIC >= 60;
    v_first := NOT EXISTS (SELECT 1 FROM lesson_quiz_attempts WHERE lesson_id = p_lesson AND student_user_id = v_uid AND passed);
    INSERT INTO lesson_quiz_attempts (lesson_id, student_user_id, correct, total, score, passed, answers_json)
    VALUES (p_lesson, v_uid, (v_res ->> 'correct')::INTEGER, (v_res ->> 'total')::INTEGER,
            (v_res ->> 'score')::NUMERIC, v_passed, COALESCE(p_answers, '{}'));
    IF v_passed AND v_first THEN
        v_pts := fn_pl_award(v_uid, 'lesson_quiz', p_lesson);
    END IF;
    RETURN v_res || jsonb_build_object('passed', v_passed, 'pass_score', 60, 'points_awarded', v_pts);
END;
$$;

-- пробный урок для гостя: теория и тест первого урока опубликованного курса (результат не сохраняется)
CREATE OR REPLACE FUNCTION fn_pl_lesson_preview(p_course INTEGER)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_lesson INTEGER;
BEGIN
    SELECT (fn_pl_course_json(c.id) ->> 'preview_lesson_id')::INTEGER INTO v_lesson
    FROM courses c WHERE c.id = p_course AND c.status = 'published';
    IF v_lesson IS NULL THEN
        RAISE EXCEPTION 'Для этого курса пробный урок не подготовлен' USING ERRCODE = 'no_data_found';
    END IF;
    RETURN (SELECT jsonb_build_object('course_id', p_course, 'course_title', c.title, 'lesson_id', l.id,
                       'title', l.title, 'theory_md', m.theory_md, 'theory_min', m.theory_min,
                       'quiz', fn_pl_quiz_public(m.quiz_json), 'teacher', fn_pl_teacher_brief(l.teacher_id))
            FROM lessons l JOIN lesson_materials m ON m.lesson_id = l.id JOIN courses c ON c.id = l.course_id
            WHERE l.id = v_lesson);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_preview_check(p_course INTEGER, p_answers JSONB)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_lesson INTEGER := (fn_pl_lesson_preview(p_course) ->> 'lesson_id')::INTEGER;
    v_res JSONB;
BEGIN
    v_res := fn_pl_quiz_check((SELECT quiz_json FROM lesson_materials WHERE lesson_id = v_lesson), COALESCE(p_answers, '{}'));
    RETURN v_res || jsonb_build_object('passed', (v_res ->> 'score')::NUMERIC >= 60, 'pass_score', 60);
END;
$$;

-- преподаватель урока или методист: теория, лекция, тест
CREATE OR REPLACE FUNCTION fn_pl_materials_save(p_lesson INTEGER, p JSONB)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v_role TEXT := fn_pl_session_role();
    v_min INTEGER;
BEGIN
    IF v_role = 'teacher' AND EXISTS (SELECT 1 FROM lessons WHERE id = p_lesson AND teacher_id = v_uid) THEN
        PERFORM fn_pl_perm('teacher', 'materials.edit');
    ELSIF v_role = 'methodist' AND fn_has_role(v_uid, 'methodist') THEN
        PERFORM fn_pl_perm('methodist', 'materials.edit');
    ELSE
        RAISE EXCEPTION 'Материалы урока редактируют его преподаватель и методист' USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF char_length(btrim(COALESCE(p ->> 'theory_md', ''))) < 50 THEN
        RAISE EXCEPTION 'Краткая теория — не меньше 50 символов' USING ERRCODE = 'check_violation';
    END IF;
    IF COALESCE(p ->> 'theory_min', '7') !~ '^\d{1,2}$' THEN
        RAISE EXCEPTION 'Время чтения — число минут' USING ERRCODE = 'check_violation';
    END IF;
    v_min := COALESCE(NULLIF(p ->> 'theory_min', '')::INTEGER, 7);
    PERFORM fn_pl_quiz_validate(COALESCE(p -> 'quiz', '[]'), 'Тест после теории');
    INSERT INTO lesson_materials (lesson_id, theory_md, theory_min, lecture_md, quiz_json, updated_by, updated_at)
    VALUES (p_lesson, btrim(p ->> 'theory_md'), v_min, NULLIF(btrim(COALESCE(p ->> 'lecture_md', '')), ''),
            COALESCE(p -> 'quiz', '[]'), v_uid, now())
    ON CONFLICT (lesson_id) DO UPDATE SET theory_md = EXCLUDED.theory_md, theory_min = EXCLUDED.theory_min,
        lecture_md = EXCLUDED.lecture_md, quiz_json = EXCLUDED.quiz_json, updated_by = v_uid, updated_at = now();
    CALL sp_write_audit(v_uid, 'MATERIALS_SAVE', 'lessons', p_lesson);
    RETURN fn_pl_lesson_study(p_lesson);
END;
$$;

-- ---------------------------------------------------------------------
-- 8. Библиотека по направлению
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_pl_my_disciplines(p_uid INTEGER)
RETURNS TABLE (discipline TEXT)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT DISTINCT sp.discipline::TEXT FROM enrollments e JOIN courses c ON c.id = e.course_id
    JOIN study_plans sp ON sp.id = c.study_plan_id
    WHERE e.student_user_id = p_uid AND e.status IN ('active', 'completed', 'suspended')
    UNION
    SELECT DISTINCT sp.discipline::TEXT FROM lessons l JOIN courses c ON c.id = l.course_id
    JOIN study_plans sp ON sp.id = c.study_plan_id WHERE l.teacher_id = p_uid
    UNION
    SELECT d.discipline::TEXT FROM directions d WHERE fn_has_role(p_uid, 'methodist') OR fn_has_role(p_uid, 'admin');
$$;

CREATE OR REPLACE FUNCTION fn_pl_library_item_json(i library_items, p_uid INTEGER, p_full BOOLEAN)
RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT jsonb_build_object('id', i.id, 'discipline', i.discipline, 'kind', i.kind, 'title', i.title,
               'summary', i.summary, 'level', i.level, 'minutes', i.minutes, 'author', fn_pl_name(i.author_id),
               'author_id', i.author_id, 'published', i.published, 'created_at', i.created_at,
               'done', EXISTS (SELECT 1 FROM library_done d WHERE d.item_id = i.id AND d.user_id = p_uid))
           || CASE WHEN p_full THEN jsonb_build_object('body_md', i.body_md, 'chapters', i.chapters_json) ELSE '{}' END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_library(p_discipline TEXT)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v_role TEXT := fn_pl_session_role();
    v_mine TEXT[];
    v_cur TEXT;
BEGIN
    SELECT array_agg(m.discipline ORDER BY d.position NULLS LAST, m.discipline) INTO v_mine
    FROM fn_pl_my_disciplines(v_uid) m LEFT JOIN directions d ON d.discipline = m.discipline;
    IF v_role = 'parent' THEN
        SELECT array_agg(DISTINCT m.discipline) INTO v_mine FROM parent_student_links ps
        CROSS JOIN LATERAL fn_pl_my_disciplines(ps.student_user_id) m
        WHERE ps.parent_user_id = v_uid AND fn_pl_can_view_child(v_uid, ps.student_user_id);
    END IF;
    v_cur := COALESCE(NULLIF(btrim(COALESCE(p_discipline, '')), ''), v_mine[1],
                      (SELECT discipline FROM directions ORDER BY position LIMIT 1));
    RETURN jsonb_build_object(
        'current', v_cur, 'mine', COALESCE(to_jsonb(v_mine), '[]'),
        'directions', COALESCE((SELECT jsonb_agg(jsonb_build_object('discipline', d.discipline, 'title', d.title,
                                    'slug', d.slug, 'mine', d.discipline = ANY (COALESCE(v_mine, '{}')),
                                    'items', (SELECT count(*) FROM library_items i WHERE i.discipline = d.discipline AND i.published))
                                ORDER BY d.discipline = ANY (COALESCE(v_mine, '{}')) DESC, d.position) FROM directions d), '[]'),
        'direction', (SELECT jsonb_build_object('title', d.title, 'slug', d.slug, 'tagline', d.tagline)
                      FROM directions d WHERE d.discipline = v_cur),
        'items', COALESCE((SELECT jsonb_agg(fn_pl_library_item_json(i, v_uid, FALSE) ORDER BY i.kind, i.level, i.id)
                           FROM library_items i WHERE i.discipline = v_cur
                             AND (i.published OR v_role IN ('teacher', 'methodist', 'admin'))), '[]'),
        'lectures', COALESCE((SELECT jsonb_agg(jsonb_build_object('lesson_id', l.id, 'title', l.title,
                                  'course_id', c.id, 'course_title', c.title, 'theory_min', lm.theory_min,
                                  'has_lecture', lm.lecture_md IS NOT NULL,
                                  'quiz_passed', EXISTS (SELECT 1 FROM lesson_quiz_attempts a WHERE a.lesson_id = l.id
                                                          AND a.student_user_id = v_uid AND a.passed))
                                  ORDER BY c.title, l.scheduled_at, l.id)
                              FROM lessons l JOIN lesson_materials lm ON lm.lesson_id = l.id
                              JOIN courses c ON c.id = l.course_id JOIN study_plans sp ON sp.id = c.study_plan_id
                              WHERE sp.discipline = v_cur AND fn_pl_lesson_access(l.id, v_uid) IS NOT NULL
                                AND (fn_pl_materials_open(l.id) OR fn_pl_lesson_access(l.id, v_uid) IN ('teacher', 'staff'))), '[]'),
        'other_courses', COALESCE((SELECT jsonb_agg(fn_pl_course_json(c.id) ORDER BY c.title)
                                   FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id
                                   WHERE sp.discipline = v_cur AND c.status = 'published' AND sp.archived_at IS NULL
                                     AND NOT EXISTS (SELECT 1 FROM enrollments e WHERE e.course_id = c.id
                                                     AND e.student_user_id = v_uid)), '[]'),
        'can_edit', v_role IN ('teacher', 'methodist'));
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_library_item(p_id INTEGER)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    i library_items%ROWTYPE;
BEGIN
    SELECT * INTO i FROM library_items WHERE id = p_id
      AND (published OR fn_pl_session_role() IN ('teacher', 'methodist', 'admin'));
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Материал не найден' USING ERRCODE = 'no_data_found';
    END IF;
    RETURN fn_pl_library_item_json(i, v_uid, TRUE) || jsonb_build_object(
        'direction_title', (SELECT title FROM directions WHERE discipline = i.discipline),
        'can_edit', fn_pl_session_role() = 'methodist' OR (fn_pl_session_role() = 'teacher' AND i.author_id = v_uid));
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_library_done(p_id INTEGER, p_done BOOLEAN)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_uid INTEGER := fn_pl_me();
BEGIN
    IF NOT EXISTS (SELECT 1 FROM library_items WHERE id = p_id AND published) THEN
        RAISE EXCEPTION 'Материал не найден' USING ERRCODE = 'no_data_found';
    END IF;
    IF p_done THEN
        INSERT INTO library_done (user_id, item_id) VALUES (v_uid, p_id) ON CONFLICT DO NOTHING;
    ELSE
        DELETE FROM library_done WHERE user_id = v_uid AND item_id = p_id;
    END IF;
    RETURN jsonb_build_object('id', p_id, 'done', p_done);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_library_save(p JSONB)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v_role TEXT := fn_pl_session_role();
    v_id INTEGER := NULLIF(p ->> 'id', '')::INTEGER;
    v_kind TEXT := COALESCE(p ->> 'kind', 'article');
    v_min INTEGER;
BEGIN
    IF v_role NOT IN ('teacher', 'methodist') OR NOT fn_has_role(v_uid, v_role) THEN
        RAISE EXCEPTION 'Материалы библиотеки добавляют преподаватели и методисты' USING ERRCODE = 'insufficient_privilege';
    END IF;
    PERFORM fn_pl_perm(v_role, 'materials.edit');
    IF v_role = 'teacher' AND v_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM library_items WHERE id = v_id AND author_id = v_uid) THEN
        RAISE EXCEPTION 'Преподаватель редактирует только свои материалы' USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM directions WHERE discipline = p ->> 'discipline') THEN
        RAISE EXCEPTION 'Выберите направление' USING ERRCODE = 'check_violation';
    END IF;
    IF COALESCE(p ->> 'minutes', '10') !~ '^\d{1,3}$' THEN
        RAISE EXCEPTION 'Длительность — число минут' USING ERRCODE = 'check_violation';
    END IF;
    v_min := COALESCE(NULLIF(p ->> 'minutes', '')::INTEGER, 10);
    IF v_id IS NULL THEN
        INSERT INTO library_items (discipline, kind, title, summary, level, minutes, body_md, chapters_json, author_id, published)
        VALUES (p ->> 'discipline', v_kind, btrim(p ->> 'title'), COALESCE(btrim(p ->> 'summary'), ''),
                COALESCE(p ->> 'level', 'Начальный'), v_min, NULLIF(btrim(COALESCE(p ->> 'body_md', '')), ''),
                COALESCE(p -> 'chapters', '[]'), v_uid, COALESCE((p ->> 'published')::BOOLEAN, TRUE))
        RETURNING id INTO v_id;
    ELSE
        UPDATE library_items SET discipline = p ->> 'discipline', kind = v_kind, title = btrim(p ->> 'title'),
               summary = COALESCE(btrim(p ->> 'summary'), ''), level = COALESCE(p ->> 'level', 'Начальный'),
               minutes = v_min, body_md = NULLIF(btrim(COALESCE(p ->> 'body_md', '')), ''),
               chapters_json = COALESCE(p -> 'chapters', '[]'), published = COALESCE((p ->> 'published')::BOOLEAN, TRUE)
        WHERE id = v_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Материал не найден' USING ERRCODE = 'no_data_found';
        END IF;
    END IF;
    CALL sp_write_audit(v_uid, 'LIBRARY_SAVE', 'library_items', v_id);
    RETURN fn_pl_library_item(v_id);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_library_delete(p_id INTEGER)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v_role TEXT := fn_pl_session_role();
BEGIN
    DELETE FROM library_items WHERE id = p_id
      AND ((v_role = 'methodist' AND fn_has_role(v_uid, 'methodist')) OR (v_role = 'teacher' AND author_id = v_uid));
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Материал не найден или его нельзя удалить' USING ERRCODE = 'insufficient_privilege';
    END IF;
    CALL sp_write_audit(v_uid, 'LIBRARY_DELETE', 'library_items', p_id);
    RETURN jsonb_build_object('deleted', p_id);
END;
$$;

-- ---------------------------------------------------------------------
-- 9. Итоговый тест: открывается сам при допуске, пересдача без ограничений,
--    при успешной сдаче сертификат выдаётся автоматически
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_pl_enrollment_summary(p_enrollment_id INTEGER)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    e enrollments%ROWTYPE;
    v_k kor_tests%ROWTYPE;
    v_total INT; v_viewed INT; v_hw INT; v_sub INT; v_open INT; v_avg NUMERIC; v_min NUMERIC;
    v_lessons_done INT; v_lessons INT; v_passed BOOLEAN; v_attempts INT; v_best NUMERIC;
    v_cert TEXT; v_quiz_total INT; v_quiz_passed INT; v_admitted BOOLEAN;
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
    SELECT count(*), count(*) FILTER (WHERE EXISTS (SELECT 1 FROM lesson_quiz_attempts a WHERE a.lesson_id = l.id
                                                     AND a.student_user_id = e.student_user_id AND a.passed))
    INTO v_quiz_total, v_quiz_passed
    FROM lessons l JOIN lesson_materials lm ON lm.lesson_id = l.id
    WHERE l.course_id = e.course_id AND l.status <> 'cancelled' AND jsonb_array_length(lm.quiz_json) > 0;
    v_min := COALESCE(v_k.min_avg, (SELECT (sp.criteria_json ->> 'min_score')::NUMERIC FROM courses c
                                     JOIN study_plans sp ON sp.id = c.study_plan_id WHERE c.id = e.course_id), 0);
    SELECT bool_or(passed), count(*), max(score) INTO v_passed, v_attempts, v_best
    FROM kor_attempts WHERE enrollment_id = e.id AND finished_at IS NOT NULL;
    SELECT certificate_no INTO v_cert FROM certificates WHERE enrollment_id = e.id;
    v_total := v_lessons;
    v_admitted := v_hw > 0 AND v_open = 0 AND v_avg IS NOT NULL AND v_avg >= v_min;
    RETURN jsonb_build_object(
        'enrollment_id', e.id, 'course_id', e.course_id, 'student_id', e.student_user_id, 'status', e.status,
        'group_name', e.group_name, 'enrolled_at', e.enrolled_at,
        'lessons_total', v_total, 'lessons_completed', v_lessons_done, 'lessons_viewed', v_viewed,
        'progress', CASE WHEN v_total > 0 THEN round(100.0 * v_viewed / v_total) ELSE 0 END,
        'quizzes_total', v_quiz_total, 'quizzes_passed', v_quiz_passed,
        'hw_total', v_hw, 'hw_submitted', v_sub, 'hw_open', v_open, 'avg_score', round(v_avg, 1),
        'kor', jsonb_build_object(
            'exists', v_k.course_id IS NOT NULL, 'title', v_k.title, 'description', v_k.description,
            'min_avg', v_min, 'pass_score', v_k.pass_score, 'time_limit_min', v_k.time_limit_min,
            'questions', COALESCE(jsonb_array_length(v_k.questions_json), 0),
            'all_submitted', v_hw > 0 AND v_open = 0, 'avg_ok', v_avg IS NOT NULL AND v_avg >= v_min,
            'admitted', v_admitted,
            'opened', v_admitted OR EXISTS (SELECT 1 FROM kor_access a WHERE a.enrollment_id = e.id),
            'attempts', v_attempts, 'max_attempts', NULL, 'retakes', 'без ограничений',
            'best_score', v_best, 'passed', COALESCE(v_passed, FALSE)),
        'certificate_no', v_cert);
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_kor_start(p_enrollment_id INTEGER)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('student');
    v_sum JSONB;
    v_k kor_tests%ROWTYPE;
    v_att INTEGER;
    v_started TIMESTAMPTZ;
BEGIN
    PERFORM fn_pl_perm('student', 'kor.take');
    IF NOT EXISTS (SELECT 1 FROM enrollments WHERE id = p_enrollment_id AND student_user_id = v_uid) THEN
        RAISE EXCEPTION 'Зачисление не найдено' USING ERRCODE = 'insufficient_privilege';
    END IF;
    v_sum := fn_pl_enrollment_summary(p_enrollment_id) -> 'kor';
    SELECT k.* INTO v_k FROM kor_tests k JOIN enrollments e ON e.course_id = k.course_id WHERE e.id = p_enrollment_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Для курса не настроен итоговый тест';
    ELSIF NOT (v_sum ->> 'opened')::BOOLEAN THEN
        RAISE EXCEPTION 'Итоговый тест откроется, когда будут сданы все домашние задания и средний балл достигнет %',
            v_sum ->> 'min_avg';
    ELSIF (v_sum ->> 'passed')::BOOLEAN THEN
        RAISE EXCEPTION 'Итоговый тест уже сдан';
    END IF;
    SELECT id, started_at INTO v_att, v_started FROM kor_attempts WHERE enrollment_id = p_enrollment_id AND finished_at IS NULL;
    IF NOT FOUND THEN
        INSERT INTO kor_attempts (enrollment_id) VALUES (p_enrollment_id) RETURNING id, started_at INTO v_att, v_started;
    END IF;
    RETURN jsonb_build_object('attempt_id', v_att, 'title', v_k.title, 'pass_score', v_k.pass_score,
        'criteria', v_k.criteria_json, 'description', v_k.description, 'time_limit_min', v_k.time_limit_min,
        'started_at', v_started, 'attempt_no', (v_sum ->> 'attempts')::INTEGER + 1,
        'questions', fn_pl_quiz_public(v_k.questions_json));
END;
$$;

CREATE OR REPLACE FUNCTION fn_pl_kor_submit(p_enrollment_id INTEGER, p_answers JSONB)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me('student');
    v_k kor_tests%ROWTYPE;
    v_att INTEGER;
    v_res JSONB;
    v_score NUMERIC;
    v_passed BOOLEAN;
    v_methodist INTEGER;
    v_no VARCHAR;
    v_cert INTEGER;
    v_title TEXT;
    v_cert_note TEXT;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM enrollments WHERE id = p_enrollment_id AND student_user_id = v_uid) THEN
        RAISE EXCEPTION 'Зачисление не найдено' USING ERRCODE = 'insufficient_privilege';
    END IF;
    SELECT id INTO v_att FROM kor_attempts WHERE enrollment_id = p_enrollment_id AND finished_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Нет начатой попытки итогового теста';
    END IF;
    SELECT k.* INTO v_k FROM kor_tests k JOIN enrollments e ON e.course_id = k.course_id WHERE e.id = p_enrollment_id;
    v_res := fn_pl_quiz_check(v_k.questions_json, COALESCE(p_answers, '{}'));
    v_score := (v_res ->> 'score')::NUMERIC;
    v_passed := v_score >= v_k.pass_score;
    UPDATE kor_attempts SET finished_at = now(), score = v_score, passed = v_passed, answers_json = p_answers
    WHERE id = v_att;
    CALL sp_write_audit(v_uid, CASE WHEN v_passed THEN 'KOR_PASSED' ELSE 'KOR_FAILED' END, 'kor_attempts', v_att);
    SELECT c.title, sp.methodist_id INTO v_title, v_methodist
    FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id WHERE c.id = v_k.course_id;
    IF v_passed THEN
        PERFORM fn_pl_award(v_uid, 'kor_passed', p_enrollment_id);
        -- сертификат выдаётся сразу; если есть непроверенные работы — его выдаст методист после проверки
        BEGIN
            CALL sp_issue_certificate(p_enrollment_id, v_methodist, v_no);
            SELECT id INTO v_cert FROM certificates WHERE certificate_no = v_no;
            INSERT INTO certificate_registry (certificate_id, public_path) VALUES (v_cert, '/verify/' || v_no)
            ON CONFLICT DO NOTHING;
            PERFORM fn_pl_award(v_uid, 'certificate', v_cert);
            PERFORM fn_pl_notify(v_uid, 'certificate', 'Сертификат выдан: ' || v_no,
                'Поздравляем! Итоговый тест по курсу «' || v_title || '» сдан на ' || v_score
                || ' %. Сертификат ' || v_no || ' можно скачать в профиле, подлинность проверяется по адресу /verify/' || v_no);
            PERFORM fn_pl_notify(l.parent_user_id, 'certificate', 'Ребёнок получил сертификат',
                fn_pl_name(v_uid) || ' сдал(а) итоговый тест и получил(а) сертификат ' || v_no || ' по курсу «' || v_title || '».')
            FROM parent_student_links l WHERE l.student_user_id = v_uid AND fn_pl_can_view_child(l.parent_user_id, v_uid);
            v_cert_note := 'Сертификат выдан';
        EXCEPTION WHEN OTHERS THEN
            v_no := NULL;
            v_cert_note := 'Сертификат будет выдан после проверки всех домашних заданий: ' || SQLERRM;
            PERFORM fn_pl_notify(v_methodist, 'kor', 'Итоговый тест сдан — нужен сертификат',
                fn_pl_name(v_uid) || ' сдал(а) итоговый тест «' || v_k.title || '» на ' || v_score
                || ' %, но сертификат не выдан автоматически: ' || SQLERRM);
        END;
    END IF;
    RETURN v_res || jsonb_build_object('passed', v_passed, 'pass_score', v_k.pass_score,
                                       'certificate_no', v_no, 'certificate_note', v_cert_note);
END;
$$;

-- данные для бланка сертификата: владелец, его родитель, персонал
CREATE OR REPLACE FUNCTION fn_pl_certificate_doc(p_no TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, security, pg_temp AS $$
DECLARE
    v_uid INTEGER := fn_pl_me();
    v JSONB;
    v_student INTEGER;
    v_enr INTEGER;
    v_cert INTEGER;
    v_name TEXT;
BEGIN
    SELECT e.student_user_id, e.id, ct.id INTO v_student, v_enr, v_cert FROM certificates ct JOIN enrollments e ON e.id = ct.enrollment_id
    WHERE ct.certificate_no = upper(btrim(p_no));
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Сертификат не найден' USING ERRCODE = 'no_data_found';
    END IF;
    IF NOT (v_student = v_uid OR fn_pl_can_view_child(v_uid, v_student)
            OR fn_has_role(v_uid, 'methodist') OR fn_has_role(v_uid, 'admin')) THEN
        RAISE EXCEPTION 'Сертификат доступен ученику, его родителю и методисту' USING ERRCODE = 'insufficient_privilege';
    END IF;
    SELECT pgp_sym_decrypt(u.full_name_enc, k.key_value) INTO v_name
    FROM users u JOIN security.encryption_keys k ON k.id = u.full_name_key_id WHERE u.id = v_student;
    SELECT jsonb_build_object('certificate_no', ct.certificate_no, 'issued_at', ct.issued_at, 'status', ct.status,
               'student_name', COALESCE(v_name, u.full_name), 'course_title', c.title,
               'direction_title', COALESCE(d.title, sp.discipline), 'hours', c.hours, 'skills', c.skills_json,
               'certificate_title', COALESCE(c.certificate_title, 'Сертификат о прохождении курса'),
               'kor_score', (SELECT max(score) FROM kor_attempts a WHERE a.enrollment_id = e.id AND a.passed),
               'avg_score', (SELECT round(avg(h.score), 1) FROM homework_submissions h JOIN lessons l ON l.id = h.lesson_id
                             WHERE l.course_id = e.course_id AND h.student_user_id = e.student_user_id),
               'teachers', COALESCE((SELECT jsonb_agg(DISTINCT fn_pl_name(l.teacher_id)) FROM lessons l
                                     WHERE l.course_id = c.id), '[]'),
               'issued_by', fn_pl_name(ct.issued_by), 'verify_path', '/verify/' || ct.certificate_no)
    INTO v
    FROM certificates ct JOIN enrollments e ON e.id = ct.enrollment_id JOIN users u ON u.id = e.student_user_id
    JOIN courses c ON c.id = e.course_id JOIN study_plans sp ON sp.id = c.study_plan_id
    LEFT JOIN directions d ON d.discipline = sp.discipline
    WHERE ct.certificate_no = upper(btrim(p_no));
    CALL sp_write_audit(v_uid, 'CERTIFICATE_DOC', 'certificates', v_cert);
    RETURN v;
END;
$$;

-- ---------------------------------------------------------------------
-- 10. Права EXECUTE на функции этого файла
-- ---------------------------------------------------------------------
DO $$
DECLARE
    f RECORD;
    v_roles TEXT;
    v_all CONSTANT TEXT := 'school_student, school_parent, school_teacher, school_methodist, school_admin';
BEGIN
    FOR f IN SELECT p.oid::regprocedure AS sig, p.proname
             FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
             WHERE n.nspname = 'public' AND p.proname IN (
                 'fn_pl_is_public_person', 'fn_pl_avatar_url', 'fn_pl_avatar', 'fn_pl_teacher_brief',
                 'fn_pl_materials_open', 'fn_pl_quiz_public', 'fn_pl_quiz_check', 'fn_pl_quiz_validate',
                 'fn_pl_course_json', 'fn_pl_direction_teachers', 'fn_pl_directions', 'fn_pl_direction',
                 'fn_pl_review_json', 'fn_pl_person', 'fn_pl_reviewable', 'fn_pl_review_save', 'fn_pl_review_delete',
                 'fn_pl_review_reply', 'fn_pl_review_moderate', 'fn_pl_reviews_mine', 'fn_pl_profile_card',
                 'fn_pl_profile_card_save', 'fn_pl_avatar_save', 'fn_pl_lesson_access', 'fn_pl_lesson_study',
                 'fn_pl_lesson_quiz', 'fn_pl_lesson_preview', 'fn_pl_preview_check', 'fn_pl_materials_save',
                 'fn_pl_my_disciplines', 'fn_pl_library_item_json', 'fn_pl_library', 'fn_pl_library_item',
                 'fn_pl_library_done', 'fn_pl_library_save', 'fn_pl_library_delete', 'fn_pl_enrollment_summary',
                 'fn_pl_kor_start', 'fn_pl_kor_submit', 'fn_pl_certificate_doc') LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f.sig);
        v_roles := CASE
            -- публичные страницы (гость) и те же данные в кабинете
            WHEN f.proname IN ('fn_pl_directions', 'fn_pl_direction', 'fn_pl_person', 'fn_pl_avatar',
                               'fn_pl_lesson_preview', 'fn_pl_preview_check', 'fn_pl_course_json')
                THEN 'school_guest, ' || v_all
            -- внутренние помощники вызываются только из функций SECURITY DEFINER
            WHEN f.proname IN ('fn_pl_is_public_person', 'fn_pl_avatar_url', 'fn_pl_teacher_brief', 'fn_pl_materials_open',
                               'fn_pl_quiz_public', 'fn_pl_quiz_check', 'fn_pl_quiz_validate', 'fn_pl_direction_teachers',
                               'fn_pl_review_json', 'fn_pl_reviewable', 'fn_pl_lesson_access', 'fn_pl_my_disciplines',
                               'fn_pl_library_item_json', 'fn_pl_enrollment_summary') THEN NULL
            WHEN f.proname IN ('fn_pl_review_save', 'fn_pl_review_delete', 'fn_pl_lesson_quiz', 'fn_pl_kor_start',
                               'fn_pl_kor_submit') THEN 'school_student'
            WHEN f.proname = 'fn_pl_review_reply' THEN 'school_teacher'
            WHEN f.proname = 'fn_pl_review_moderate' THEN 'school_methodist, school_admin'
            WHEN f.proname IN ('fn_pl_materials_save', 'fn_pl_library_save', 'fn_pl_library_delete')
                THEN 'school_teacher, school_methodist'
            ELSE v_all
        END;
        IF v_roles IS NOT NULL THEN
            EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO %s', f.sig, v_roles);
        END IF;
    END LOOP;
END $$;
