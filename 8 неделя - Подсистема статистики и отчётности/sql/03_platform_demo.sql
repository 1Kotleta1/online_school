-- =====================================================================
-- Демонстрационные данные платформы (после 02_demo_data.sql):
-- даты рождения и возрастные группы, модули и темы уроков, задания,
-- видео, КОР, просмотры, лояльность, заявки и счета, чаты и письма.
-- Выполняется один раз: при повторном запуске ничего не меняет.
-- Ученик 5 (student1) — младше 18 лет, ученица 6 (student2) — совершеннолетняя.
-- =====================================================================
SET client_min_messages = warning;

DO $demo$
DECLARE
    rc RECORD;
    v_mod_titles TEXT[];
    v_topics TEXT[];
    v_n INTEGER;
    v_per INTEGER;
    v_mod INTEGER;
    v_i INTEGER;
    rl RECORD;
    v_req INTEGER;
    v_inv INTEGER;
    v_q JSONB;
BEGIN
    IF EXISTS (SELECT 1 FROM kor_tests) THEN
        RAISE NOTICE 'Демонстрационные данные платформы уже загружены';
        RETURN;
    END IF;

    -- 1. Даты рождения: кто платил за себя — совершеннолетний, за кого платил родитель — младше 18
    UPDATE users SET birth_date = DATE '2012-03-14' WHERE id = 5;
    UPDATE users SET birth_date = DATE '2006-05-20' WHERE id = 6;
    UPDATE users u SET birth_date = CASE
            WHEN EXISTS (SELECT 1 FROM payments p JOIN enrollments e ON e.id = p.enrollment_id
                         WHERE e.student_user_id = u.id AND p.paid_by_user_id = u.id)
                 AND NOT EXISTS (SELECT 1 FROM parent_student_links ps WHERE ps.student_user_id = u.id)
                THEN DATE '1990-01-01' + (u.id * 37 % 4700)
            ELSE DATE '2009-01-01' + (u.id * 53 % 2900) END
    WHERE u.birth_date IS NULL AND u.id NOT IN (5, 6) AND fn_has_role(u.id, 'student');
    UPDATE users u SET birth_date = DATE '1972-01-01' + (u.id * 41 % 6000)
    WHERE u.birth_date IS NULL AND NOT fn_has_role(u.id, 'student');

    -- один совершеннолетний ребёнок у демонстрационного родителя: прогресс виден только с согласия
    UPDATE users SET birth_date = DATE '2005-10-02'
    WHERE id = (SELECT min(student_user_id) FROM parent_student_links WHERE parent_user_id >= 152);
    UPDATE parent_student_links SET progress_access = (fn_is_minor(student_user_id) IS NOT FALSE);
    UPDATE parent_student_links SET progress_access = TRUE
    WHERE student_user_id = (SELECT min(student_user_id) FROM parent_student_links WHERE parent_user_id >= 152);

    UPDATE users SET preferences_json = preferences_json || jsonb_build_object('topics', jsonb_build_array('Информатика'),
                     'notify', jsonb_build_object('email', TRUE)) WHERE id IN (5, 7);
    UPDATE users SET preferences_json = preferences_json || jsonb_build_object('topics', jsonb_build_array('Языки', 'Информатика'),
                     'notify', jsonb_build_object('email', TRUE)) WHERE id = 6;

    -- 2. Возрастные группы и описания курсов
    UPDATE courses SET age_group = CASE id WHEN 1 THEN '11-14' WHEN 2 THEN '15-17' WHEN 3 THEN '11-14' WHEN 4 THEN '15-17'
                                           WHEN 5 THEN '18+' WHEN 6 THEN '11-14' WHEN 7 THEN '15-17' WHEN 8 THEN '15-17'
                                           WHEN 9 THEN '15-17' WHEN 10 THEN '11-14' WHEN 11 THEN '18+' ELSE age_group END;
    UPDATE courses cc SET description = CASE sp.discipline
            WHEN 'Информатика' THEN CASE WHEN cc.study_plan_id = 6
                THEN 'Свёрстаете адаптивный сайт с нуля: HTML, CSS Grid и Flexbox, JavaScript и работа с API. В конце — собственный проект в портфолио.'
                ELSE 'Первый язык программирования без страха: переменные, циклы, функции и мини-проекты. Каждое занятие — видео, практика и разбор от преподавателя.' END
            WHEN 'Языки' THEN 'Живой английский: грамматика в контексте, разговорные клубы и проверка письменных работ. Итог — устный и письменный контроль.'
            WHEN 'Математика' THEN 'Системная подготовка к ОГЭ: все темы экзамена, еженедельные тренировочные варианты и разбор типичных ошибок.'
            WHEN 'Инженерия' THEN 'Собираем электронные схемы и программируем Arduino: датчики, моторы и собственный робот к концу курса.'
            ELSE cc.description END
    FROM study_plans sp WHERE sp.id = cc.study_plan_id AND cc.description IS NULL;

    -- 3. Темы уроков и модули курсов
    FOR rc IN SELECT co.id, co.study_plan_id, (SELECT count(*) FROM lessons WHERE course_id = co.id) AS n
             FROM courses co ORDER BY co.id LOOP
        CONTINUE WHEN rc.n = 0;
        v_topics := CASE rc.study_plan_id
            WHEN 1 THEN ARRAY['Знакомство с Python и средой разработки', 'Переменные и типы данных', 'Ввод, вывод и f-строки',
                              'Условия if / elif / else', 'Циклы while и for', 'Списки и кортежи', 'Строки и их методы',
                              'Словари и множества', 'Функции', 'Модули и пакеты', 'Файлы и исключения', 'Итоговый мини-проект']
            WHEN 6 THEN ARRAY['HTML: структура документа', 'Текст, ссылки и изображения', 'Таблицы и формы', 'CSS: селекторы и каскад',
                              'Блочная модель', 'Flexbox', 'CSS Grid', 'Адаптивная вёрстка', 'JavaScript: переменные и типы',
                              'Функции и области видимости', 'DOM и события', 'Массивы и объекты', 'Fetch и JSON',
                              'Модули и сборка проекта', 'Доступность и SEO', 'Защита проекта']
            WHEN 3 THEN ARRAY['Числа и вычисления', 'Алгебраические выражения', 'Линейные уравнения', 'Квадратные уравнения',
                              'Системы уравнений', 'Неравенства', 'Функции и графики', 'Арифметическая прогрессия',
                              'Геометрическая прогрессия', 'Треугольники', 'Четырёхугольники', 'Окружность', 'Площади фигур',
                              'Вероятность и статистика', 'Практико-ориентированные задачи', 'Пробный ОГЭ']
            WHEN 4 THEN ARRAY['Present tenses review', 'Past Simple & Past Continuous', 'Present Perfect', 'Future forms',
                              'Modal verbs', 'Conditionals 0–1', 'Conditionals 2–3', 'Passive voice', 'Reported speech',
                              'Phrasal verbs', 'Speaking club: debates', 'Final speaking test']
            WHEN 5 THEN ARRAY['Знакомство с Arduino', 'Электрические цепи и закон Ома', 'Светодиоды и ШИМ', 'Кнопки и цифровой ввод',
                              'Датчик освещённости', 'Ультразвуковой дальномер', 'Сервоприводы', 'Моторы и драйверы',
                              'Serial-монитор и отладка', 'Робот на колёсах', 'Движение по линии', 'Защита проекта']
            ELSE ARRAY['Grammar basics'] END;
        v_mod_titles := CASE rc.study_plan_id
            WHEN 1 THEN ARRAY['Основы синтаксиса', 'Управляющие конструкции', 'Структуры данных', 'Функции и проект']
            WHEN 6 THEN ARRAY['HTML', 'CSS и раскладка', 'JavaScript', 'Проект и публикация']
            WHEN 3 THEN ARRAY['Числа и выражения', 'Уравнения и неравенства', 'Функции и прогрессии', 'Геометрия']
            WHEN 4 THEN ARRAY['Grammar: tenses', 'Grammar: modals & conditionals', 'Speaking & vocabulary']
            WHEN 5 THEN ARRAY['Электроника', 'Датчики', 'Движение и проект']
            ELSE ARRAY['Grammar basics'] END;
        v_n := LEAST(array_length(v_mod_titles, 1), GREATEST(1, ceil(rc.n / 3.0)::INTEGER));
        v_per := ceil(rc.n::NUMERIC / v_n)::INTEGER;
        FOR v_i IN 1 .. v_n LOOP
            INSERT INTO course_modules (course_id, position, title, teacher_id, goals)
            VALUES (rc.id, v_i, v_mod_titles[v_i],
                    (SELECT teacher_id FROM lessons WHERE course_id = rc.id GROUP BY teacher_id ORDER BY count(*) DESC LIMIT 1), NULL);
        END LOOP;
        v_i := 0;
        FOR rl IN SELECT id, title FROM lessons WHERE course_id = rc.id ORDER BY scheduled_at, id LOOP
            v_i := v_i + 1;
            SELECT id INTO v_mod FROM course_modules WHERE course_id = rc.id AND position = LEAST(v_n, (v_i - 1) / v_per + 1);
            UPDATE lessons SET module_id = v_mod,
                   title = CASE WHEN title ~ '^Занятие [0-9]+$' AND v_i <= array_length(v_topics, 1) THEN v_topics[v_i] ELSE title END
            WHERE id = rl.id;
        END LOOP;
        UPDATE course_modules m SET goals = 'Темы модуля: ' || (SELECT string_agg(title, '; ' ORDER BY scheduled_at, id)
                                                               FROM lessons WHERE module_id = m.id) || '.'
        WHERE m.course_id = rc.id;
    END LOOP;

    -- 4. Видео на видеохостинге и тексты заданий
    UPDATE lessons SET video_url = 'https://video.vector.school/watch/' || id
    WHERE video_url IS NULL OR video_url ~ '^https://vid/';
    UPDATE lessons l SET homework_task = CASE sp.discipline
            WHEN 'Информатика' THEN 'Практика «' || l.title || '»: решите 3 задачи из конспекта урока, приложите код (файл .py/.html или ссылку) и коротко опишите, как проверяли решение.'
            WHEN 'Математика'  THEN 'Тема «' || l.title || '»: решите задания 1–8 тренировочного листа, оформите решение задач 6–8 подробно.'
            WHEN 'Языки'       THEN 'Topic «' || l.title || '»: complete exercises 1–5 and write a short text (80–120 words) using the new grammar.'
            ELSE 'Проект урока «' || l.title || '»: соберите схему, снимите короткое видео работы и опишите, что получилось.' END
    FROM courses cc JOIN study_plans sp ON sp.id = cc.study_plan_id
    WHERE cc.id = l.course_id AND l.homework_task IS NULL
      AND (EXISTS (SELECT 1 FROM homework_submissions h WHERE h.lesson_id = l.id) OR l.status = 'planned');
    UPDATE lessons SET duration_min = 60 WHERE course_id IN (SELECT id FROM courses WHERE study_plan_id IN (3, 6));
    UPDATE lessons SET review_text = 'Типичные ошибки: забытое приведение input() к int и лишние пробелы в выводе. '
                                     || 'Эталонное решение разобрано на видео с 12:40.',
                       review_published_at = scheduled_at + INTERVAL '3 days'
    WHERE id IN (1, 2);

    -- 5. Ответы и время проверки у существующих работ
    UPDATE homework_submissions h SET
        answer_text = CASE WHEN h.id % 3 = 0 THEN 'Решение приложено файлом, вывод программы совпал с примером.'
                           WHEN h.id % 3 = 1 THEN 'Выполнил(а) все пункты задания. Не уверен(а) в последней задаче — проверьте, пожалуйста.'
                           ELSE 'Готово: решение и пояснения ниже. Использовал(а) материал из видеоурока.' END,
        attachment_name = CASE WHEN h.id % 2 = 0 THEN 'hw_' || h.lesson_id || '_' || h.student_user_id || '.zip' END,
        reviewed_at = CASE WHEN h.status = 'graded' AND h.submitted_at IS NOT NULL
                           THEN h.submitted_at + make_interval(hours => 2 + h.id % 70) END
    WHERE h.submitted_at IS NOT NULL AND h.answer_text IS NULL AND h.student_user_id NOT IN (5, 6);

    -- 6. Итоговый контроль (КОР) по опубликованным курсам
    FOR rc IN SELECT co.id, co.study_plan_id, (sp.criteria_json ->> 'min_score')::NUMERIC AS min_score, sp.discipline
             FROM courses co JOIN study_plans sp ON sp.id = co.study_plan_id WHERE co.status IN ('published', 'archived') LOOP
        v_q := CASE
            WHEN rc.study_plan_id = 1 THEN '[
                {"q": "Что выведет print(2 ** 3)?", "options": ["6", "8", "9", "23"], "answer": 1},
                {"q": "Какой тип у значения 3.0?", "options": ["int", "str", "float", "bool"], "answer": 2},
                {"q": "Как получить длину списка a?", "options": ["a.length", "len(a)", "size(a)", "a.count()"], "answer": 1},
                {"q": "Что вернёт range(3)?", "options": ["0, 1, 2", "1, 2, 3", "0, 1, 2, 3", "3"], "answer": 0},
                {"q": "Каким словом объявляют функцию?", "options": ["func", "function", "def", "lambda"], "answer": 2}]'
            WHEN rc.study_plan_id = 6 THEN '[
                {"q": "Какой тег задаёт гиперссылку?", "options": ["<link>", "<a>", "<href>", "<url>"], "answer": 1},
                {"q": "Свойство для основной оси flex-контейнера", "options": ["align-items", "justify-content", "flex-wrap", "gap"], "answer": 1},
                {"q": "Как объявить неизменяемую переменную в JS?", "options": ["var", "let", "const", "static"], "answer": 2},
                {"q": "Метод для поиска элемента по CSS-селектору", "options": ["getElement()", "querySelector()", "find()", "select()"], "answer": 1},
                {"q": "Формат данных, который обычно возвращает fetch API", "options": ["CSV", "XML", "JSON", "YAML"], "answer": 2}]'
            WHEN rc.study_plan_id = 3 THEN '[
                {"q": "Корни уравнения x² − 5x + 6 = 0", "options": ["1 и 6", "2 и 3", "−2 и −3", "нет корней"], "answer": 1},
                {"q": "Разность прогрессии 3, 7, 11, …", "options": ["3", "4", "7", "11"], "answer": 1},
                {"q": "Сумма углов треугольника", "options": ["90°", "180°", "270°", "360°"], "answer": 1},
                {"q": "Площадь круга радиуса 2", "options": ["2π", "4π", "8π", "π"], "answer": 1},
                {"q": "Вероятность выпадения чётного числа на кубике", "options": ["1/6", "1/3", "1/2", "2/3"], "answer": 2}]'
            WHEN rc.discipline = 'Языки' THEN '[
                {"q": "She ___ to school every day.", "options": ["go", "goes", "is go", "going"], "answer": 1},
                {"q": "I have lived here ___ 2020.", "options": ["for", "since", "from", "at"], "answer": 1},
                {"q": "If I ___ rich, I would travel.", "options": ["am", "was / were", "will be", "be"], "answer": 1},
                {"q": "The letter ___ yesterday.", "options": ["was sent", "sent", "is sending", "has send"], "answer": 0},
                {"q": "You ___ wear a helmet — it is the rule.", "options": ["can", "might", "must", "would"], "answer": 2}]'
            ELSE '[
                {"q": "Единица измерения сопротивления", "options": ["Вольт", "Ампер", "Ом", "Ватт"], "answer": 2},
                {"q": "Функция Arduino, которая выполняется в цикле", "options": ["setup()", "loop()", "main()", "run()"], "answer": 1},
                {"q": "ШИМ позволяет менять", "options": ["цвет провода", "среднюю мощность", "частоту сети", "сопротивление"], "answer": 1},
                {"q": "Датчик для измерения расстояния", "options": ["фоторезистор", "HC-SR04", "термистор", "кнопка"], "answer": 1},
                {"q": "Команда вывода в Serial-монитор", "options": ["Serial.print()", "print()", "echo()", "console.log()"], "answer": 0}]' END;
        INSERT INTO kor_tests (course_id, title, criteria_json, questions_json, min_avg, pass_score, max_attempts)
        VALUES (rc.id, 'Итоговый контроль: ' || (SELECT title FROM courses WHERE id = rc.id),
                jsonb_build_array('Сданы все домашние задания курса',
                                  'Средний балл за ДЗ не ниже ' || rc.min_score,
                                  'Итоговый тест — не менее 60 % верных ответов',
                                  'Работы оцениваются по критериям: правильность, полнота, оформление'),
                v_q, rc.min_score, 60, 3);
    END LOOP;

    -- 7. Допуск и сдача КОР: веб-разработка (курс 8) — двое сдали, одному открыт, остальные ждут
    v_i := 0;
    FOR rl IN SELECT e.id, e.student_user_id FROM enrollments e
             WHERE e.course_id = 8 AND e.status = 'active'
               AND (fn_pl_enrollment_summary(e.id) -> 'kor' ->> 'admitted')::BOOLEAN
             ORDER BY e.id LIMIT 3 LOOP
        v_i := v_i + 1;
        INSERT INTO kor_access (enrollment_id, opened_by, opened_at) VALUES (rl.id, 2, now() - INTERVAL '3 days');
        IF v_i <= 2 THEN
            INSERT INTO kor_attempts (enrollment_id, started_at, finished_at, score, passed, answers_json)
            VALUES (rl.id, now() - INTERVAL '2 days', now() - INTERVAL '2 days' + INTERVAL '18 minutes',
                    CASE v_i WHEN 1 THEN 100 ELSE 80 END, TRUE, '{"0":"1","1":"1","2":"2","3":"1","4":"2"}');
            INSERT INTO loyalty_events (student_user_id, rule_code, ref_id, points, created_at)
            VALUES (rl.student_user_id, 'kor_passed', rl.id, 50, now() - INTERVAL '2 days') ON CONFLICT DO NOTHING;
        END IF;
    END LOOP;

    -- 8. Просмотры видеоуроков (проведённые уроки) и баллы лояльности
    INSERT INTO lesson_views (student_user_id, lesson_id, progress_pct, completed, first_viewed_at, updated_at)
    SELECT e.student_user_id, l.id,
           CASE WHEN (e.student_user_id + l.id) % 9 = 0 THEN 35 + (l.id % 40) ELSE 100 END,
           (e.student_user_id + l.id) % 9 <> 0,
           l.scheduled_at + INTERVAL '2 hours', l.scheduled_at + INTERVAL '1 day'
    FROM enrollments e JOIN lessons l ON l.course_id = e.course_id
    WHERE e.status IN ('active', 'completed') AND l.status = 'completed' AND l.scheduled_at < now()
      AND (e.student_user_id + l.id) % 13 <> 0
    ON CONFLICT DO NOTHING;
    INSERT INTO lesson_views (student_user_id, lesson_id, progress_pct, completed, first_viewed_at, updated_at)
    VALUES (5, 3, 40, FALSE, now() - INTERVAL '1 day', now() - INTERVAL '1 day')
    ON CONFLICT DO NOTHING;
    INSERT INTO loyalty_events (student_user_id, rule_code, ref_id, points, created_at)
    SELECT student_user_id, 'lesson_viewed', lesson_id, 5, updated_at FROM lesson_views WHERE completed
    ON CONFLICT DO NOTHING;
    INSERT INTO loyalty_events (student_user_id, rule_code, ref_id, points, created_at)
    SELECT student_user_id, 'hw_submitted', id, 10, submitted_at FROM homework_submissions WHERE submitted_at IS NOT NULL
    ON CONFLICT DO NOTHING;
    INSERT INTO loyalty_events (student_user_id, rule_code, ref_id, points, created_at)
    SELECT student_user_id, 'hw_excellent', id, 15, COALESCE(reviewed_at, submitted_at) FROM homework_submissions WHERE score >= 90
    ON CONFLICT DO NOTHING;
    INSERT INTO loyalty_promos (title, multiplier, starts_on, ends_on, active) VALUES
        ('Неделя практики: двойные баллы за ДЗ', 2, DATE '2026-11-20', DATE '2026-11-30', TRUE),
        ('Зимний марафон ×1.5', 1.5, DATE '2026-12-15', DATE '2027-01-15', TRUE);

    -- 9. Реестр сервиса проверки сертификатов: выданные ранее сертификаты синхронизированы
    INSERT INTO certificate_registry (certificate_id, synced_at, public_path)
    SELECT id, issued_at + INTERVAL '5 minutes', '/verify/' || certificate_no FROM certificates WHERE status = 'issued'
    ON CONFLICT DO NOTHING;

    -- 10. Счета и чеки по прежним оплатам ученика 5 (платил родитель) и ученицы 6 (платила сама)
    INSERT INTO invoices (invoice_no, payer_user_id, student_user_id, course_id, group_name, amount, status, created_at,
                          paid_at, gateway_tx, receipt_no, payment_id, enrollment_id)
    SELECT 'INV-' || to_char(p.paid_at, 'YYYY') || '-9' || lpad(p.id::TEXT, 5, '0'), p.paid_by_user_id, e.student_user_id,
           e.course_id, e.group_name, p.amount, 'paid', p.paid_at - INTERVAL '10 minutes', p.paid_at,
           'VP-' || upper(substr(md5('tx' || p.id), 1, 12)), 'R-' || to_char(p.paid_at, 'YYYY') || '-9' || lpad(p.id::TEXT, 5, '0'),
           p.id, e.id
    FROM payments p JOIN enrollments e ON e.id = p.enrollment_id
    WHERE e.student_user_id IN (5, 6) AND p.status = 'paid';

    -- 11. Сценарий А: ученик 5 (13 лет) просит родителя записать его на осенний Python
    INSERT INTO enrollment_requests (student_user_id, course_id, parent_user_id, created_by, group_name, status,
                                     student_comment, created_at)
    VALUES (5, 10, 7, 5, 'PY-2026-O', 'pending', 'Хочу продолжить Python осенью — там будут функции и проект!',
            now() - INTERVAL '6 hours')
    RETURNING id INTO v_req;
    INSERT INTO notifications (user_id, kind, subject, body, email, created_at)
    VALUES (7, 'request', 'Заявка на курс от ребёнка',
            'Волков Н. А. просит записать его на курс «Python для начинающих (осень 2026)» (15 000 ₽). '
            || 'Подтвердите и оплатите заявку в разделе «Заявки».', 'parent1@school.ru', now() - INTERVAL '6 hours');

    -- Сценарий Б: ученица 6 (20 лет) записалась на курс 18+ сама — счёт ждёт оплаты через шлюз
    INSERT INTO enrollment_requests (student_user_id, course_id, parent_user_id, created_by, group_name, status,
                                     student_comment, created_at, decided_at)
    VALUES (6, 11, NULL, 6, 'ENG-B1-W', 'approved', NULL, now() - INTERVAL '1 day', now() - INTERVAL '1 day')
    RETURNING id INTO v_req;
    INSERT INTO invoices (invoice_no, request_id, payer_user_id, student_user_id, course_id, group_name, amount, created_at)
    SELECT 'INV-2026-' || lpad(nextval('invoices_id_seq')::TEXT, 6, '0'), v_req, 6, 6, 11, 'ENG-B1-W', price,
           now() - INTERVAL '1 day'
    FROM courses WHERE id = 11;

    -- 12. Переписка и письма
    INSERT INTO messages (sender_id, recipient_id, kind, lesson_id, body, created_at, read_at) VALUES
        (5, 3, 'chat', 2, 'Здравствуйте! В задании про типы данных не понял, зачем нужен int(input()).', now() - INTERVAL '3 days', now() - INTERVAL '3 days'),
        (3, 5, 'chat', 2, 'Добрый день! input() всегда возвращает строку, а складывать нужно числа. Посмотрите видео с 12:40 — там разбор.', now() - INTERVAL '3 days' + INTERVAL '40 minutes', now() - INTERVAL '2 days'),
        (5, 3, 'chat', NULL, 'Спасибо, разобрался!', now() - INTERVAL '2 days', now() - INTERVAL '2 days'),
        (7, 3, 'review_request', 2, 'Добрый вечер. Посмотрите, пожалуйста, работу сына по уроку «Переменные и типы данных» — он переживает за оценку.', now() - INTERVAL '1 day', NULL),
        (6, 3, 'chat', 1, 'Можно ли пересдать работу по введению после разбора?', now() - INTERVAL '5 hours', NULL),
        (3, 7, 'chat', NULL, 'Здравствуйте! Николай хорошо работает на занятиях, рекомендую продолжить на осеннем потоке.', now() - INTERVAL '20 hours', NULL);
    INSERT INTO notifications (user_id, kind, subject, body, email, created_at, read_at)
    SELECT u.id, 'welcome', 'Добро пожаловать в «Вектор»',
           'Ваш личный кабинет готов. Расписание, видеоуроки и задания — в одном месте.', u.email,
           u.created_at, u.created_at + INTERVAL '1 hour'
    FROM users u WHERE u.id BETWEEN 1 AND 7;
    INSERT INTO notifications (user_id, kind, subject, body, email, created_at) VALUES
        (5, 'grades', 'Работа оценена', 'Урок «Введение. Установка окружения»: работа проверена, смотрите комментарий преподавателя.', 'student1@school.ru', now() - INTERVAL '4 days'),
        (5, 'review', 'Опубликован разбор задания', 'Преподаватель опубликовал разбор задания по уроку «Переменные и типы данных».', 'student1@school.ru', now() - INTERVAL '2 days'),
        (6, 'invoice', 'Счёт на оплату курса', 'Выставлен счёт на курс «English B1 — зимний поток». Оплатите его в личном кабинете через платёжный шлюз.', 'student2@school.ru', now() - INTERVAL '1 day'),
        (3, 'chat', 'Запрос разбора задания', 'Волкова Е. Ю. просит посмотреть работу по уроку «Переменные и типы данных».', 'teacher1@school.ru', now() - INTERVAL '1 day'),
        (2, 'kor', 'КОР сдан — можно фиксировать сертификат', 'Двое учеников курса «Веб-разработка» сдали итоговый контроль.', 'method@school.ru', now() - INTERVAL '2 days');
END
$demo$;
