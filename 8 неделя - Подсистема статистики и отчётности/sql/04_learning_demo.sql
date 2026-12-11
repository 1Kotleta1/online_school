-- =====================================================================
-- Демонстрационные данные обучения и сообщества (после 03_platform_demo.sql).
-- СГЕНЕРИРОВАНО gen_learning_demo.py из пакета demo_content — правьте контент там.
--
-- * 4 направления с рекламным роликом, навыками и профессиями;
-- * результаты курсов: навыки, проект, сертификат, объём часов;
-- * 2 новых преподавателя и 3 новых курса (вечерняя группа ОГЭ, две группы робототехники);
-- * профили и фото преподавателей и методиста;
-- * отзывы: на каждое направление один преподаватель с хорошими и один с плохими отзывами;
-- * материалы уроков опубликованных курсов: краткая теория, лёгкий тест, полная лекция;
-- * итоговые тесты из 10 вопросов (проходной балл 70 %, пересдача без ограничений);
-- * библиотека статей и видеоразборов по каждому направлению;
-- Выполняется один раз: при повторном запуске ничего не меняет.
-- =====================================================================
SET client_min_messages = warning;

DO $$
DECLARE t TEXT;
BEGIN
    FOREACH t IN ARRAY ARRAY['users', 'user_roles', 'courses', 'lessons', 'enrollments', 'homework_submissions',
                             'certificates', 'payments', 'kor_tests']
    LOOP
        EXECUTE format('ALTER TABLE %I DISABLE TRIGGER trg_audit_row', t);
    END LOOP;
END $$;

DO $demo$
DECLARE
    v_hash TEXT;
    v_uid INTEGER;
    v_course INTEGER;
    v_mod INTEGER;
    v_lesson INTEGER;
    v_enr INTEGER;
    v_n INTEGER;
    v_i INTEGER;
    v_ts TIMESTAMPTZ;
    rc RECORD;
    rl RECORD;
BEGIN
    IF EXISTS (SELECT 1 FROM directions) THEN
        RAISE NOTICE 'Демонстрационные данные обучения уже загружены';
        RETURN;
    END IF;
    PERFORM setseed(0.42);
    v_hash := crypt('Demo#2026', gen_salt('bf', 10));

    -- 1. Направления
    INSERT INTO directions (discipline, slug, title, tagline, about, audience, skills_json, careers_json, promo_json, position)
    VALUES ('Информатика', 'it', 'Программирование и IT', 'От первой строки кода до собственного сайта и проекта в портфолио', 'Учим программировать с нуля: Python как первый язык и веб-разработка для тех, кто хочет делать сайты. Каждое занятие — живой урок с преподавателем, краткая теория, мини-тест и практика. Домашние задания проверяет преподаватель и пишет комментарий, а в конце курса вы защищаете собственный проект.', 'Школьники 11–17 лет без опыта программирования. Нужен компьютер с Windows, macOS или Linux и 3–4 часа в неделю.',
            '["Пишете программы на Python: условия, циклы, функции, работа с файлами", "Верстаете адаптивные сайты на HTML и CSS (Flexbox, Grid)", "Оживляете страницы JavaScript и загружаете данные с сервера", "Работаете с Git и публикуете проекты на GitHub", "Разбиваете задачу на шаги и ищете ошибки в коде"]'::jsonb, '[{"title": "Junior Python-разработчик", "salary": "от 70 000 ₽", "text": "Бэкенд сайтов, боты, автоматизация. Нужен ещё курс по фреймворкам (Django, FastAPI)."}, {"title": "Frontend-разработчик", "salary": "от 80 000 ₽", "text": "Интерфейсы сайтов и веб-приложений. После курса — React или Vue и 2–3 проекта в портфолио."}, {"title": "Тестировщик (QA)", "salary": "от 60 000 ₽", "text": "Проверка программ и автотесты на Python — частый первый шаг в IT."}, {"title": "Аналитик данных", "salary": "от 75 000 ₽", "text": "Python + таблицы + статистика: отчёты и графики для бизнеса."}, {"title": "Олимпиады и профильные вузы", "salary": "", "text": "База для олимпиад по информатике и поступления на IT-направления."}]'::jsonb, '[{"icon": "rocket", "seconds": 6, "title": "Программирование и IT в «Векторе»", "text": "Курс для тех, кто никогда не писал код, — и через 4 месяца сделает свой проект.", "points": ["Python для 11–14 лет", "Веб-разработка для 15–17 лет"]}, {"icon": "code", "seconds": 7, "title": "Чему научим", "text": "Переменные, условия, циклы, функции, списки и словари — на задачах из жизни.", "points": ["игры и викторины", "калькуляторы и боты", "работа с файлами"]}, {"icon": "layout", "seconds": 7, "title": "Сайты своими руками", "text": "HTML, CSS Grid и Flexbox, JavaScript и загрузка данных с сервера.", "points": ["адаптивная вёрстка", "DOM и события", "fetch и JSON"]}, {"icon": "people", "seconds": 6, "title": "Как проходит обучение", "text": "Живые уроки, краткая теория перед занятием, мини-тест и практика с проверкой преподавателя.", "points": ["группы до 20 человек", "ответ на ДЗ — за 48 часов"]}, {"icon": "briefcase", "seconds": 7, "title": "Куда можно пойти дальше", "text": "Junior-разработчик, тестировщик, аналитик данных — или олимпиады и профильный вуз.", "points": ["Python-разработка", "Frontend", "QA и аналитика"]}, {"icon": "cert", "seconds": 6, "title": "В конце — итоговый тест и сертификат", "text": "Сдаёте итоговый тест и получаете сертификат с QR-проверкой подлинности.", "points": ["проект в портфолио", "сертификат «Вектор»"]}]'::jsonb, 1);
    INSERT INTO directions (discipline, slug, title, tagline, about, audience, skills_json, careers_json, promo_json, position)
    VALUES ('Языки', 'languages', 'Иностранные языки', 'Английский, на котором вы действительно говорите — на работе, в поездках и на экзаменах', 'Разговорный английский по коммуникативной методике: 70 % урока вы говорите сами. Грамматику объясняем коротко и сразу отрабатываем в диалогах, а между занятиями — краткая теория, мини-тесты и видеоразборы. Курсы выстроены по уровням CEFR: A2 для школьников и B1 для взрослых.', 'Школьники 11–14 лет (A2) и взрослые 18+ (B1). Перед записью — бесплатный тест уровня в личном кабинете.',
            '["Поддерживаете разговор на повседневные и рабочие темы", "Уверенно используете времена, условные предложения и пассив", "Пишете письма и сообщения коллегам и друзьям", "Понимаете на слух сериалы и подкасты с субтитрами", "Готовы к международным экзаменам уровня B1 (PET, IELTS 4.5–5.0)"]'::jsonb, '[{"title": "Работа в международной компании", "salary": "+20–40 % к зарплате", "text": "Переписка, созвоны и документация на английском — требование большинства IT- и производственных компаний."}, {"title": "Менеджер по работе с зарубежными клиентами", "salary": "от 70 000 ₽", "text": "Продажи, закупки, логистика с иностранными партнёрами."}, {"title": "Гид и сфера туризма", "salary": "от 50 000 ₽", "text": "Экскурсии и сервис для иностранных гостей."}, {"title": "Учёба за рубежом и экзамены", "salary": "", "text": "Подготовка к IELTS и Cambridge English, обмен и стажировки."}]'::jsonb, '[{"icon": "globe", "seconds": 6, "title": "Английский, на котором говорят", "text": "70 % урока вы говорите сами — с преподавателем и группой.", "points": ["A2 для школьников", "B1 для взрослых"]}, {"icon": "chat", "seconds": 7, "title": "Чему научим", "text": "Рассказывать о себе, обсуждать работу и новости, спорить и договариваться.", "points": ["разговорные клубы", "дебаты", "ролевые игры"]}, {"icon": "book", "seconds": 6, "title": "Грамматика без зубрёжки", "text": "Короткое объяснение — и сразу практика в диалоге. Мини-тест закрепляет тему.", "points": ["времена", "conditionals", "passive voice"]}, {"icon": "people", "seconds": 6, "title": "Как проходит обучение", "text": "Живые уроки, краткая теория к каждой теме, видеоразборы и разговорный клуб.", "points": ["группы до 12 человек", "обратная связь по речи"]}, {"icon": "briefcase", "seconds": 7, "title": "Куда это ведёт", "text": "Международные компании, работа с зарубежными клиентами, туризм, учёба за рубежом.", "points": ["+20–40 % к зарплате", "экзамены B1"]}, {"icon": "cert", "seconds": 6, "title": "Итоговый тест и устный экзамен", "text": "Сертификат с указанием уровня CEFR и проверкой подлинности.", "points": ["тест уровня", "сертификат «Вектор»"]}]'::jsonb, 2);
    INSERT INTO directions (discipline, slug, title, tagline, about, audience, skills_json, careers_json, promo_json, position)
    VALUES ('Математика', 'math', 'Математика и подготовка к экзаменам', 'Спокойно и системно готовимся к ОГЭ: от лёгких баллов первой части до задач с развёрнутым решением', 'Курс построен по кодификатору ОГЭ: каждое занятие — одна тема, краткая теория, лёгкий тест и разбор заданий экзамена. Раз в модуль — контрольная в формате ОГЭ, в конце — пробный экзамен с разбором ошибок. Родители видят прогресс и средний балл в своём кабинете.', 'Ученики 8–9 классов (15–17 лет), которые готовятся к ОГЭ, и все, кто хочет закрыть пробелы в алгебре и геометрии.',
            '["Решаете все типы заданий первой части ОГЭ", "Решаете уравнения, неравенства и их системы", "Строите и читаете графики функций", "Решаете геометрические задачи и оформляете доказательства", "Распределяете время на экзамене и проверяете ответы"]'::jsonb, '[{"title": "Профильные классы и колледжи", "salary": "", "text": "Высокий балл ОГЭ открывает физмат-классы и сильные колледжи."}, {"title": "Инженерные и IT-специальности", "salary": "от 80 000 ₽", "text": "Математика — фундамент программирования, инженерии и анализа данных."}, {"title": "Финансы и экономика", "salary": "от 70 000 ₽", "text": "Аналитик, экономист, актуарий — профессии, где ценится математическое мышление."}, {"title": "Олимпиады", "salary": "", "text": "Систематическая подготовка помогает в олимпиадах и льготах при поступлении."}]'::jsonb, '[{"icon": "formula", "seconds": 6, "title": "Математика без паники", "text": "Готовимся к ОГЭ по темам: от вычислений до геометрии и вероятности.", "points": ["16 тем кодификатора", "пробный экзамен"]}, {"icon": "chart", "seconds": 7, "title": "Чему научим", "text": "Уравнения и неравенства, функции и графики, прогрессии, треугольники и окружности.", "points": ["первая часть — уверенно", "вторая часть — с оформлением"]}, {"icon": "exam", "seconds": 6, "title": "Формат ОГЭ на каждом занятии", "text": "Краткая теория → лёгкий тест → разбор заданий экзамена → домашняя работа.", "points": ["контрольная раз в модуль", "разбор ошибок"]}, {"icon": "people", "seconds": 6, "title": "Родители в курсе", "text": "Средний балл, посещаемость и комментарии преподавателя — в кабинете родителя.", "points": ["прогресс по темам", "уведомления о ДЗ"]}, {"icon": "briefcase", "seconds": 7, "title": "Что это даёт", "text": "Профильные классы, инженерные и IT-специальности, финансы, олимпиады.", "points": ["высокий балл ОГЭ", "база для ЕГЭ"]}, {"icon": "cert", "seconds": 6, "title": "Итоговый тест и сертификат", "text": "Сертификат о прохождении подготовки с баллом итогового теста.", "points": ["проверка по QR", "сертификат «Вектор»"]}]'::jsonb, 3);
    INSERT INTO directions (discipline, slug, title, tagline, about, audience, skills_json, careers_json, promo_json, position)
    VALUES ('Инженерия', 'robotics', 'Робототехника и инженерия', 'Собираем электронику и роботов на Arduino — руками, а не по картинкам', 'Инженерный курс для школьников: электрические цепи, программирование микроконтроллеров, датчики и моторы. Набор Arduino приезжает домой, каждое занятие заканчивается работающим устройством, а финал — собственный робот или «умное» устройство на защите проекта.', 'Школьники 11–14 лет. Опыт не нужен; набор Arduino Uno с датчиками входит в стоимость.',
            '["Собираете электрические схемы и рассчитываете резисторы", "Программируете Arduino на C++: входы, выходы, ШИМ, библиотеки", "Подключаете датчики света, расстояния и линии", "Управляете сервоприводами и моторами через драйвер", "Проектируете и защищаете собственное устройство"]'::jsonb, '[{"title": "Инженер-электроник", "salary": "от 80 000 ₽", "text": "Разработка электроники для бытовой техники, транспорта и промышленности."}, {"title": "Разработчик встраиваемых систем", "salary": "от 100 000 ₽", "text": "Программирование микроконтроллеров: умный дом, IoT, медтехника."}, {"title": "Инженер-робототехник", "salary": "от 90 000 ₽", "text": "Промышленные роботы, автоматизация складов и производств."}, {"title": "Соревнования и технопарки", "salary": "", "text": "РобоФест, WRO, Кванториум — и сильное портфолио для поступления."}]'::jsonb, '[{"icon": "robot", "seconds": 6, "title": "Робототехника в «Векторе»", "text": "Собираем роботов на Arduino — набор приезжает домой.", "points": ["11–14 лет", "без опыта"]}, {"icon": "chip", "seconds": 7, "title": "Чему научим", "text": "Цепи и закон Ома, программирование Arduino, датчики, ШИМ и моторы.", "points": ["светофор и ночник", "парктроник", "робот по линии"]}, {"icon": "code", "seconds": 6, "title": "Код + железо", "text": "Каждое занятие — теория, мини-тест и работающее устройство в конце урока.", "points": ["C++ для Arduino", "отладка через монитор порта"]}, {"icon": "people", "seconds": 6, "title": "Как проходит обучение", "text": "Живые уроки с камерой на столе преподавателя, разбор схем и помощь в чате.", "points": ["группы до 14 человек", "фото и видео ДЗ"]}, {"icon": "briefcase", "seconds": 7, "title": "Куда это ведёт", "text": "Электроника, встраиваемые системы, робототехника на производстве, соревнования.", "points": ["инженер-электроник", "embedded-разработчик"]}, {"icon": "cert", "seconds": 6, "title": "Защита проекта и сертификат", "text": "Итоговый тест, защита своего устройства и сертификат с проверкой подлинности.", "points": ["робот в портфолио", "сертификат «Вектор»"]}]'::jsonb, 4);

    -- 2. Новые преподаватели (группы с плохими отзывами в математике и робототехнике)
    INSERT INTO users (email, password_hash, full_name, phone, created_at, birth_date)
    VALUES ('zaytsev@school.ru', v_hash, 'Зайцев Андрей Николаевич', '+79101230005', TIMESTAMPTZ '2026-08-01 10:00+03', DATE '1993-04-12')
    RETURNING id INTO v_uid;
    INSERT INTO user_roles (user_id, role_id, assigned_by, assigned_at)
    VALUES (v_uid, (SELECT id FROM roles WHERE code = 'teacher'), 1, TIMESTAMPTZ '2026-08-01 10:05+03');
    INSERT INTO users (email, password_hash, full_name, phone, created_at, birth_date)
    VALUES ('lebedev@school.ru', v_hash, 'Лебедев Роман Олегович', '+79101230006', TIMESTAMPTZ '2026-08-01 10:00+03', DATE '1993-04-12')
    RETURNING id INTO v_uid;
    INSERT INTO user_roles (user_id, role_id, assigned_by, assigned_at)
    VALUES (v_uid, (SELECT id FROM roles WHERE code = 'teacher'), 1, TIMESTAMPTZ '2026-08-01 10:05+03');

    -- 3. Новые курсы: модули, уроки, зачисления, оплаты, домашние задания, просмотры
    INSERT INTO courses (study_plan_id, title, price, loyalty_points, status, max_students, age_group, description)
    VALUES ((SELECT id FROM study_plans WHERE title = 'Математика: подготовка к ОГЭ'), 'Математика: подготовка к ОГЭ — вечерняя группа (2026/27)', 17000, 170,
            'published', 30, '15-17', 'Вечерняя группа подготовки к ОГЭ для тех, кто учится во вторую смену: те же темы кодификатора, занятия по вторникам в 18:30, контрольные в формате экзамена.')
    RETURNING id INTO v_course;
    v_uid := (SELECT id FROM users WHERE email = 'zaytsev@school.ru');
    v_i := 0;
    INSERT INTO course_modules (course_id, position, title, goals, teacher_id)
    VALUES (v_course, 1, 'Алгебра: выражения и уравнения', 'Темы модуля: Числа и вычисления; Алгебраические выражения; Линейные уравнения; Квадратные уравнения; Системы уравнений.', v_uid) RETURNING id INTO v_mod;
    v_ts := TIMESTAMPTZ '2026-09-08 18:30:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Числа и вычисления', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Числа и вычисления»: Решите задания 1–8 тренировочного листа без калькулятора, затем проверьте себя по ответам.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-08 18:30:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Алгебраические выражения', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Алгебраические выражения»: Упростите 10 выражений из листа, каждое проверьте подстановкой x = 2.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-08 18:30:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Линейные уравнения', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Линейные уравнения»: Решите 8 уравнений и 2 текстовые задачи, оформите проверку для каждого ответа.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-08 18:30:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Квадратные уравнения', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Квадратные уравнения»: Решите 6 полных и 4 неполных уравнения, для приведённых сделайте проверку по теореме Виета.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-08 18:30:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Системы уравнений', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Системы уравнений»: Решите 4 системы подстановкой и 4 — сложением, одну задачу на движение сведите к системе.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    INSERT INTO course_modules (course_id, position, title, goals, teacher_id)
    VALUES (v_course, 2, 'Функции и прогрессии', 'Темы модуля: Неравенства; Функции и графики; Арифметическая прогрессия; Геометрическая прогрессия.', v_uid) RETURNING id INTO v_mod;
    v_ts := TIMESTAMPTZ '2026-09-08 18:30:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Неравенства', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Неравенства»: Решите 6 линейных и 4 квадратных неравенства, ответы изобразите на числовой прямой.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-08 18:30:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Функции и графики', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Функции и графики»: Сопоставьте 9 графиков с формулами и постройте параболу y = x² − 4x + 3 по вершине и нулям.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-08 18:30:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Арифметическая прогрессия', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Арифметическая прогрессия»: Решите 8 задач на прогрессию, включая 2 текстовые (ряды в амфитеатре, тренировочный план).', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-08 18:30:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Геометрическая прогрессия', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Геометрическая прогрессия»: Решите 6 задач на прогрессию и 2 задачи на сложные проценты.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    INSERT INTO course_modules (course_id, position, title, goals, teacher_id)
    VALUES (v_course, 3, 'Геометрия и вероятность', 'Темы модуля: Треугольники; Четырёхугольники; Окружность; Площади фигур; Вероятность и статистика.', v_uid) RETURNING id INTO v_mod;
    v_ts := TIMESTAMPTZ '2026-09-08 18:30:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Треугольники', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Треугольники»: Решите 10 задач: 4 на углы, 4 на теорему Пифагора, 2 на тригонометрию в прямоугольном треугольнике.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-08 18:30:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Четырёхугольники', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Четырёхугольники»: Решите 8 задач на свойства четырёхугольников и 2 задачи на среднюю линию трапеции.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-08 18:30:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Окружность', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Окружность»: Решите 8 задач на углы в окружности и 2 — на касательные.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-08 18:30:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Площади фигур', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Площади фигур»: Решите 6 задач на клетчатой бумаге и 4 практические задачи на площадь.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-08 18:30:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Вероятность и статистика', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Вероятность и статистика»: Решите 6 задач на вероятность и 4 — на среднее, медиану и моду.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    -- зачисления: ученики подходящего возраста, ещё не учащиеся по этой программе
    FOR rc IN SELECT u.id AS sid,
                     COALESCE((SELECT ps.parent_user_id FROM parent_student_links ps WHERE ps.student_user_id = u.id
                               ORDER BY ps.id LIMIT 1), u.id) AS payer
              FROM users u
              WHERE u.id >= 12 AND fn_has_role(u.id, 'student') AND u.is_active
                AND u.birth_date BETWEEN DATE '2008-06-01' AND DATE '2011-12-31'
                AND NOT EXISTS (SELECT 1 FROM enrollments e JOIN courses cc ON cc.id = e.course_id
                                WHERE e.student_user_id = u.id AND cc.study_plan_id = (SELECT study_plan_id FROM courses WHERE id = v_course)
                                  AND e.status IN ('active', 'suspended'))
              ORDER BY md5(u.id::TEXT || 'MATH26-E') LIMIT 16
    LOOP
        INSERT INTO enrollments (student_user_id, course_id, enrolled_at, status, group_name)
        VALUES (rc.sid, v_course, TIMESTAMPTZ '2026-09-08 18:30:00+03' - INTERVAL '12 days' + (rc.sid % 7) * INTERVAL '1 day',
                'active', 'MATH26-E')
        RETURNING id INTO v_enr;
        INSERT INTO payments (enrollment_id, paid_by_user_id, amount, status, paid_at)
        VALUES (v_enr, rc.payer, 17000, 'paid', TIMESTAMPTZ '2026-09-08 18:30:00+03' - INTERVAL '11 days' + (rc.sid % 7) * INTERVAL '1 day');
        FOR rl IN SELECT id, scheduled_at FROM lessons WHERE course_id = v_course AND status = 'completed' ORDER BY scheduled_at LOOP
            IF random() < 0.9 THEN
                v_ts := rl.scheduled_at + INTERVAL '1 day' + random() * INTERVAL '3 days';
                IF v_ts > now() THEN v_ts := now() - INTERVAL '1 hour'; END IF;
                INSERT INTO homework_submissions (lesson_id, student_user_id, deadline_at, submitted_at, score, feedback, reviewed_at,
                                                  answer_text)
                VALUES (rl.id, rc.sid, rl.scheduled_at + INTERVAL '4 days', v_ts,
                        CASE WHEN v_ts < now() - INTERVAL '3 days' THEN round((42 + random() * 50)::NUMERIC) END,
                        CASE WHEN v_ts < now() - INTERVAL '3 days' THEN 'Проверено.' END,
                        CASE WHEN v_ts < now() - INTERVAL '3 days' THEN v_ts + INTERVAL '2 days' END,
                        'Решение задания приложено, проверял(а) по примерам из урока.');
            ELSE
                INSERT INTO homework_submissions (lesson_id, student_user_id, deadline_at)
                VALUES (rl.id, rc.sid, rl.scheduled_at + INTERVAL '4 days');
            END IF;
            IF random() < 0.88 THEN
                INSERT INTO lesson_views (student_user_id, lesson_id, progress_pct, completed, first_viewed_at, updated_at)
                VALUES (rc.sid, rl.id, 100, TRUE, rl.scheduled_at + INTERVAL '2 hours', rl.scheduled_at + INTERVAL '1 day')
                ON CONFLICT DO NOTHING;
            END IF;
        END LOOP;
    END LOOP;

    INSERT INTO courses (study_plan_id, title, price, loyalty_points, status, max_students, age_group, description)
    VALUES ((SELECT id FROM study_plans WHERE title = 'Робототехника и Arduino'), 'Робототехника и Arduino: первый робот (2026/27)', 22000, 220,
            'published', 14, '11-14', 'Собираем электронику и первого робота на Arduino: набор с датчиками и моторами приезжает домой, каждое занятие заканчивается работающим устройством.')
    RETURNING id INTO v_course;
    v_uid := (SELECT id FROM users WHERE email = 'gavrilov@school.ru');
    v_i := 0;
    INSERT INTO course_modules (course_id, position, title, goals, teacher_id)
    VALUES (v_course, 1, 'Электричество и Arduino', 'Темы модуля: Знакомство с Arduino и средой разработки; Электрическая цепь: ток, напряжение, резистор; Светодиоды и цифровые выходы.', v_uid) RETURNING id INTO v_mod;
    v_ts := TIMESTAMPTZ '2026-09-26 11:00:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Знакомство с Arduino и средой разработки', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Знакомство с Arduino и средой разработки»: Измените скетч Blink так, чтобы светодиод мигал сигналом SOS (три коротких, три длинных, три коротких).', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-26 11:00:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Электрическая цепь: ток, напряжение, резистор', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Электрическая цепь: ток, напряжение, резистор»: Соберите на макетной плате цепь «питание 5 В → резистор 220 Ом → светодиод → GND» и измерьте мультиметром напряжение на резисторе.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-26 11:00:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Светодиоды и цифровые выходы', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Светодиоды и цифровые выходы»: Соберите светофор из трёх светодиодов и добавьте мигание зелёного перед переключением на жёлтый.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    INSERT INTO course_modules (course_id, position, title, goals, teacher_id)
    VALUES (v_course, 2, 'Датчики и управление', 'Темы модуля: Кнопки и цифровые входы; Аналоговые датчики; ШИМ: яркость и скорость.', v_uid) RETURNING id INTO v_mod;
    v_ts := TIMESTAMPTZ '2026-09-26 11:00:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Кнопки и цифровые входы', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Кнопки и цифровые входы»: Сделайте игру «Реакция»: светодиод загорается через случайное время, игрок жмёт кнопку, в монитор порта выводится время реакции в миллисекундах.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-26 11:00:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Аналоговые датчики', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Аналоговые датчики»: Сделайте ночник: при уменьшении освещённости ниже порога включается светодиод. Добавьте гистерезис.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-26 11:00:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'ШИМ: яркость и скорость', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «ШИМ: яркость и скорость»: Сделайте RGB-ночник: три потенциометра управляют каждым цветом, а кнопка запускает режим плавной радуги.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    INSERT INTO course_modules (course_id, position, title, goals, teacher_id)
    VALUES (v_course, 3, 'Приводы и робот', 'Темы модуля: Сервопривод и моторы; Ультразвуковой дальномер; Робот-машинка: езда по линии; Защита проекта.', v_uid) RETURNING id INTO v_mod;
    v_ts := TIMESTAMPTZ '2026-09-26 11:00:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Сервопривод и моторы', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Сервопривод и моторы»: Соберите «шлагбаум»: при нажатии кнопки сервопривод плавно поднимает стрелу, через 3 секунды опускает.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-26 11:00:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Ультразвуковой дальномер', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Ультразвуковой дальномер»: Сделайте парктроник: зуммер пищит тем чаще, чем ближе препятствие, а при расстоянии меньше 10 см звучит непрерывно.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-26 11:00:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Робот-машинка: езда по линии', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Робот-машинка: езда по линии»: Проведите робота по трассе с двумя поворотами и замерьте лучшее время из трёх попыток.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-26 11:00:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Защита проекта', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Защита проекта»: Подготовьте схему, список компонентов и 5-минутное выступление о своём проекте.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    -- зачисления: ученики подходящего возраста, ещё не учащиеся по этой программе
    FOR rc IN SELECT u.id AS sid,
                     COALESCE((SELECT ps.parent_user_id FROM parent_student_links ps WHERE ps.student_user_id = u.id
                               ORDER BY ps.id LIMIT 1), u.id) AS payer
              FROM users u
              WHERE u.id >= 12 AND fn_has_role(u.id, 'student') AND u.is_active
                AND u.birth_date BETWEEN DATE '2011-01-01' AND DATE '2016-12-31'
                AND NOT EXISTS (SELECT 1 FROM enrollments e JOIN courses cc ON cc.id = e.course_id
                                WHERE e.student_user_id = u.id AND cc.study_plan_id = (SELECT study_plan_id FROM courses WHERE id = v_course)
                                  AND e.status IN ('active', 'suspended'))
              ORDER BY md5(u.id::TEXT || 'ROBO26-A') LIMIT 12
    LOOP
        INSERT INTO enrollments (student_user_id, course_id, enrolled_at, status, group_name)
        VALUES (rc.sid, v_course, TIMESTAMPTZ '2026-09-26 11:00:00+03' - INTERVAL '12 days' + (rc.sid % 7) * INTERVAL '1 day',
                'active', 'ROBO26-A')
        RETURNING id INTO v_enr;
        INSERT INTO payments (enrollment_id, paid_by_user_id, amount, status, paid_at)
        VALUES (v_enr, rc.payer, 22000, 'paid', TIMESTAMPTZ '2026-09-26 11:00:00+03' - INTERVAL '11 days' + (rc.sid % 7) * INTERVAL '1 day');
        FOR rl IN SELECT id, scheduled_at FROM lessons WHERE course_id = v_course AND status = 'completed' ORDER BY scheduled_at LOOP
            IF random() < 0.9 THEN
                v_ts := rl.scheduled_at + INTERVAL '1 day' + random() * INTERVAL '3 days';
                IF v_ts > now() THEN v_ts := now() - INTERVAL '1 hour'; END IF;
                INSERT INTO homework_submissions (lesson_id, student_user_id, deadline_at, submitted_at, score, feedback, reviewed_at,
                                                  answer_text)
                VALUES (rl.id, rc.sid, rl.scheduled_at + INTERVAL '4 days', v_ts,
                        CASE WHEN v_ts < now() - INTERVAL '3 days' THEN round((68 + random() * 32)::NUMERIC) END,
                        CASE WHEN v_ts < now() - INTERVAL '3 days' THEN 'Хорошая работа! Обратите внимание на оформление — комментарии в коде/решении.' END,
                        CASE WHEN v_ts < now() - INTERVAL '3 days' THEN v_ts + INTERVAL '2 days' END,
                        'Решение задания приложено, проверял(а) по примерам из урока.');
            ELSE
                INSERT INTO homework_submissions (lesson_id, student_user_id, deadline_at)
                VALUES (rl.id, rc.sid, rl.scheduled_at + INTERVAL '4 days');
            END IF;
            IF random() < 0.88 THEN
                INSERT INTO lesson_views (student_user_id, lesson_id, progress_pct, completed, first_viewed_at, updated_at)
                VALUES (rc.sid, rl.id, 100, TRUE, rl.scheduled_at + INTERVAL '2 hours', rl.scheduled_at + INTERVAL '1 day')
                ON CONFLICT DO NOTHING;
            END IF;
        END LOOP;
    END LOOP;

    INSERT INTO courses (study_plan_id, title, price, loyalty_points, status, max_students, age_group, description)
    VALUES ((SELECT id FROM study_plans WHERE title = 'Робототехника и Arduino'), 'Робототехника и Arduino — группа выходного дня (2026/27)', 19000, 190,
            'published', 14, '11-14', 'Робототехника по воскресеньям: та же программа, что и в основной группе, в спокойном темпе.')
    RETURNING id INTO v_course;
    v_uid := (SELECT id FROM users WHERE email = 'lebedev@school.ru');
    v_i := 0;
    INSERT INTO course_modules (course_id, position, title, goals, teacher_id)
    VALUES (v_course, 1, 'Электричество и Arduino', 'Темы модуля: Знакомство с Arduino и средой разработки; Электрическая цепь: ток, напряжение, резистор; Светодиоды и цифровые выходы.', v_uid) RETURNING id INTO v_mod;
    v_ts := TIMESTAMPTZ '2026-09-27 12:00:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Знакомство с Arduino и средой разработки', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Знакомство с Arduino и средой разработки»: Измените скетч Blink так, чтобы светодиод мигал сигналом SOS (три коротких, три длинных, три коротких).', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-27 12:00:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Электрическая цепь: ток, напряжение, резистор', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Электрическая цепь: ток, напряжение, резистор»: Соберите на макетной плате цепь «питание 5 В → резистор 220 Ом → светодиод → GND» и измерьте мультиметром напряжение на резисторе.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-27 12:00:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Светодиоды и цифровые выходы', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Светодиоды и цифровые выходы»: Соберите светофор из трёх светодиодов и добавьте мигание зелёного перед переключением на жёлтый.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    INSERT INTO course_modules (course_id, position, title, goals, teacher_id)
    VALUES (v_course, 2, 'Датчики и управление', 'Темы модуля: Кнопки и цифровые входы; Аналоговые датчики; ШИМ: яркость и скорость.', v_uid) RETURNING id INTO v_mod;
    v_ts := TIMESTAMPTZ '2026-09-27 12:00:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Кнопки и цифровые входы', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Кнопки и цифровые входы»: Сделайте игру «Реакция»: светодиод загорается через случайное время, игрок жмёт кнопку, в монитор порта выводится время реакции в миллисекундах.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-27 12:00:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Аналоговые датчики', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Аналоговые датчики»: Сделайте ночник: при уменьшении освещённости ниже порога включается светодиод. Добавьте гистерезис.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-27 12:00:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'ШИМ: яркость и скорость', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «ШИМ: яркость и скорость»: Сделайте RGB-ночник: три потенциометра управляют каждым цветом, а кнопка запускает режим плавной радуги.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    INSERT INTO course_modules (course_id, position, title, goals, teacher_id)
    VALUES (v_course, 3, 'Приводы и робот', 'Темы модуля: Сервопривод и моторы; Ультразвуковой дальномер; Робот-машинка: езда по линии; Защита проекта.', v_uid) RETURNING id INTO v_mod;
    v_ts := TIMESTAMPTZ '2026-09-27 12:00:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Сервопривод и моторы', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Сервопривод и моторы»: Соберите «шлагбаум»: при нажатии кнопки сервопривод плавно поднимает стрелу, через 3 секунды опускает.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-27 12:00:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Ультразвуковой дальномер', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Ультразвуковой дальномер»: Сделайте парктроник: зуммер пищит тем чаще, чем ближе препятствие, а при расстоянии меньше 10 см звучит непрерывно.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-27 12:00:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Робот-машинка: езда по линии', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Робот-машинка: езда по линии»: Проведите робота по трассе с двумя поворотами и замерьте лучшее время из трёх попыток.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    v_ts := TIMESTAMPTZ '2026-09-27 12:00:00+03' + v_i * INTERVAL '7 days';
    INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status, module_id, homework_task, duration_min)
    VALUES (v_course, v_uid, 'Защита проекта', 'https://video.school.ru/pending', v_ts,
            CASE WHEN v_ts < now() THEN 'completed' ELSE 'planned' END, v_mod, 'Практика «Защита проекта»: Подготовьте схему, список компонентов и 5-минутное выступление о своём проекте.', 90)
    RETURNING id INTO v_lesson;
    UPDATE lessons SET video_url = 'https://video.school.ru/c' || v_course || '/' || v_lesson WHERE id = v_lesson;
    v_i := v_i + 1;
    -- зачисления: ученики подходящего возраста, ещё не учащиеся по этой программе
    FOR rc IN SELECT u.id AS sid,
                     COALESCE((SELECT ps.parent_user_id FROM parent_student_links ps WHERE ps.student_user_id = u.id
                               ORDER BY ps.id LIMIT 1), u.id) AS payer
              FROM users u
              WHERE u.id >= 12 AND fn_has_role(u.id, 'student') AND u.is_active
                AND u.birth_date BETWEEN DATE '2011-01-01' AND DATE '2016-12-31'
                AND NOT EXISTS (SELECT 1 FROM enrollments e JOIN courses cc ON cc.id = e.course_id
                                WHERE e.student_user_id = u.id AND cc.study_plan_id = (SELECT study_plan_id FROM courses WHERE id = v_course)
                                  AND e.status IN ('active', 'suspended'))
              ORDER BY md5(u.id::TEXT || 'ROBO26-W') LIMIT 11
    LOOP
        INSERT INTO enrollments (student_user_id, course_id, enrolled_at, status, group_name)
        VALUES (rc.sid, v_course, TIMESTAMPTZ '2026-09-27 12:00:00+03' - INTERVAL '12 days' + (rc.sid % 7) * INTERVAL '1 day',
                'active', 'ROBO26-W')
        RETURNING id INTO v_enr;
        INSERT INTO payments (enrollment_id, paid_by_user_id, amount, status, paid_at)
        VALUES (v_enr, rc.payer, 19000, 'paid', TIMESTAMPTZ '2026-09-27 12:00:00+03' - INTERVAL '11 days' + (rc.sid % 7) * INTERVAL '1 day');
        FOR rl IN SELECT id, scheduled_at FROM lessons WHERE course_id = v_course AND status = 'completed' ORDER BY scheduled_at LOOP
            IF random() < 0.9 THEN
                v_ts := rl.scheduled_at + INTERVAL '1 day' + random() * INTERVAL '3 days';
                IF v_ts > now() THEN v_ts := now() - INTERVAL '1 hour'; END IF;
                INSERT INTO homework_submissions (lesson_id, student_user_id, deadline_at, submitted_at, score, feedback, reviewed_at,
                                                  answer_text)
                VALUES (rl.id, rc.sid, rl.scheduled_at + INTERVAL '4 days', v_ts,
                        CASE WHEN v_ts < now() - INTERVAL '3 days' THEN round((42 + random() * 50)::NUMERIC) END,
                        CASE WHEN v_ts < now() - INTERVAL '3 days' THEN 'Проверено.' END,
                        CASE WHEN v_ts < now() - INTERVAL '3 days' THEN v_ts + INTERVAL '2 days' END,
                        'Решение задания приложено, проверял(а) по примерам из урока.');
            ELSE
                INSERT INTO homework_submissions (lesson_id, student_user_id, deadline_at)
                VALUES (rl.id, rc.sid, rl.scheduled_at + INTERVAL '4 days');
            END IF;
            IF random() < 0.88 THEN
                INSERT INTO lesson_views (student_user_id, lesson_id, progress_pct, completed, first_viewed_at, updated_at)
                VALUES (rc.sid, rl.id, 100, TRUE, rl.scheduled_at + INTERVAL '2 hours', rl.scheduled_at + INTERVAL '1 day')
                ON CONFLICT DO NOTHING;
            END IF;
        END LOOP;
    END LOOP;

    -- 4. Дополнительные ученики весенних курсов Python и English A2
    FOR rc IN SELECT c.id AS cid, c.price, g.grp, g.n
              FROM (VALUES ('Python для начинающих (весна 2026)', 'PY-2026-A', 7),
                           ('English A2 — интенсив', 'ENG-A2-1', 6)) AS g(title, grp, n)
              JOIN courses c ON c.title = g.title
    LOOP
        FOR rl IN SELECT u.id AS sid,
                         COALESCE((SELECT ps.parent_user_id FROM parent_student_links ps WHERE ps.student_user_id = u.id
                                   ORDER BY ps.id LIMIT 1), u.id) AS payer
                  FROM users u
                  WHERE u.id >= 12 AND fn_has_role(u.id, 'student') AND u.birth_date >= DATE '2010-01-01'
                    AND NOT EXISTS (SELECT 1 FROM enrollments e WHERE e.student_user_id = u.id AND e.course_id = rc.cid)
                  ORDER BY md5(u.id::TEXT || rc.grp) LIMIT rc.n
        LOOP
            INSERT INTO enrollments (student_user_id, course_id, enrolled_at, status, group_name)
            VALUES (rl.sid, rc.cid, TIMESTAMPTZ '2026-02-20 12:00+03' + (rl.sid % 5) * INTERVAL '1 day', 'active', rc.grp)
            RETURNING id INTO v_enr;
            INSERT INTO payments (enrollment_id, paid_by_user_id, amount, status, paid_at)
            VALUES (v_enr, rl.payer, rc.price, 'paid', TIMESTAMPTZ '2026-02-21 12:00+03' + (rl.sid % 5) * INTERVAL '1 day');
            INSERT INTO lesson_views (student_user_id, lesson_id, progress_pct, completed, first_viewed_at, updated_at)
            SELECT rl.sid, l.id, 100, TRUE, l.scheduled_at + INTERVAL '2 hours', l.scheduled_at + INTERVAL '1 day'
            FROM lessons l WHERE l.course_id = rc.cid AND l.scheduled_at < now()
            ON CONFLICT DO NOTHING;
        END LOOP;
    END LOOP;

    -- 5. Результаты курсов: навыки, проект, сертификат, объём
    UPDATE courses SET skills_json = '["Пишет программы на Python 3 с вводом, выводом и проверкой данных", "Использует условия и циклы для решения задач", "Работает со списками, строками и словарями", "Оформляет код функциями и проверяет их через assert", "Читает сообщения об ошибках и исправляет их"]'::jsonb, project_text = 'Мини-проект: консольная игра или полезная утилита (викторина, менеджер задач, генератор паролей) с сохранением данных в файл.',
           certificate_title = 'Сертификат «Вектор» «Основы программирования на Python» (36 ак. ч)', hours = 36 WHERE title = 'Python для начинающих (весна 2026)';
    UPDATE courses SET skills_json = '["Пишет программы на Python 3 с вводом, выводом и проверкой данных", "Использует условия и циклы для решения задач", "Работает со списками, строками, словарями и множествами", "Оформляет код функциями и модулями", "Сохраняет данные в файлы и обрабатывает исключения", "Делает законченный мини-проект и рассказывает о нём"]'::jsonb, project_text = 'Мини-проект: консольная игра или полезная утилита (викторина с рекордами, дневник, конвертер) с сохранением в JSON.',
           certificate_title = 'Сертификат «Вектор» «Основы программирования на Python» (36 ак. ч)', hours = 36 WHERE title = 'Python для начинающих (осень 2026)';
    UPDATE courses SET skills_json = '["Верстает семантичные страницы на HTML5", "Оформляет страницы CSS: каскад, блочная модель, Flexbox, Grid", "Делает адаптивную вёрстку под телефон, планшет и компьютер", "Пишет интерактивность на JavaScript: DOM, события, массивы и объекты", "Загружает данные с сервера через fetch и обрабатывает ошибки", "Проверяет доступность и SEO через Lighthouse, публикует проект на GitHub Pages"]'::jsonb, project_text = 'Собственный адаптивный сайт или одностраничное приложение с загрузкой данных из открытого API, опубликованное на GitHub Pages.',
           certificate_title = 'Сертификат «Вектор» «Веб-разработка: HTML, CSS, JavaScript» (64 ак. ч)', hours = 64 WHERE title = 'Веб-разработка: HTML, CSS, JavaScript';
    UPDATE courses SET skills_json = '["Решает все типы заданий первой части ОГЭ", "Преобразует алгебраические выражения и решает уравнения, неравенства, системы", "Строит и читает графики линейной, квадратичной функции и гиперболы", "Решает задачи на прогрессии и проценты", "Решает планиметрические задачи и оформляет решения второй части", "Решает задачи на вероятность и статистику"]'::jsonb, project_text = 'Пробный ОГЭ в формате экзамена с подробным разбором ошибок и индивидуальным планом повторения.',
           certificate_title = 'Сертификат «Вектор» о подготовке к ОГЭ по математике (64 ак. ч)', hours = 64 WHERE title = 'Математика: подготовка к ОГЭ (2026/27)';
    UPDATE courses SET skills_json = '["Решает задания первой части ОГЭ по алгебре и геометрии", "Решает уравнения, неравенства и системы", "Строит графики функций", "Решает задачи на прогрессии", "Решает задачи на треугольники, четырёхугольники и окружность"]'::jsonb, project_text = 'Контрольная работа в формате ОГЭ по пройденным темам с разбором.',
           certificate_title = 'Сертификат «Вектор» о подготовке к ОГЭ по математике (48 ак. ч)', hours = 48 WHERE title = 'Математика: подготовка к ОГЭ — вечерняя группа (2026/27)';
    UPDATE courses SET skills_json = '["Рассказывает о себе, семье, школе и увлечениях", "Использует Present Simple, Present Continuous и Past Simple", "Понимает короткие тексты и диалоги на повседневные темы", "Пишет короткие сообщения и письма другу"]'::jsonb, project_text = 'Устный рассказ «My perfect weekend» и письмо зарубежному другу.',
           certificate_title = 'Сертификат «Вектор» «Английский язык, уровень A2» (24 ак. ч)', hours = 24 WHERE title = 'English A2 — интенсив';
    UPDATE courses SET skills_json = '["Поддерживает разговор на повседневные и рабочие темы", "Использует все основные времена и условные предложения 0–3", "Строит пассивные конструкции и пересказывает чужую речь", "Использует модальные и распространённые фразовые глаголы", "Аргументирует мнение в дискуссии", "Сдаёт устный экзамен формата B1"]'::jsonb, project_text = 'Участие в дебатах и итоговый устный экзамен: монолог по карточке и диалог с преподавателем.',
           certificate_title = 'Сертификат «Вектор» «Английский язык, уровень B1» (36 ак. ч)', hours = 36 WHERE title = 'English B1 — зимний поток';
    UPDATE courses SET skills_json = '["Собирает электрические схемы на макетной плате и рассчитывает резисторы", "Программирует Arduino: цифровые и аналоговые входы и выходы, ШИМ", "Подключает датчики света, кнопки и ультразвуковой дальномер", "Управляет сервоприводами и моторами через драйвер", "Собирает и программирует робота, движущегося по линии", "Документирует и защищает собственное устройство"]'::jsonb, project_text = 'Робот-машинка, проходящая трассу по линии с объездом препятствия, или собственное «умное» устройство.',
           certificate_title = 'Сертификат «Вектор» «Робототехника и программирование Arduino» (40 ак. ч)', hours = 40 WHERE title = 'Робототехника и Arduino: первый робот (2026/27)';
    UPDATE courses SET skills_json = '["Собирает электрические схемы и рассчитывает резисторы", "Программирует Arduino на C++", "Подключает датчики и обрабатывает их показания", "Управляет сервоприводами и моторами", "Собирает робота-машинку", "Защищает собственный проект"]'::jsonb, project_text = 'Робот-машинка или собственное устройство на Arduino с защитой проекта.',
           certificate_title = 'Сертификат «Вектор» «Робототехника и программирование Arduino» (40 ак. ч)', hours = 40 WHERE title = 'Робототехника и Arduino — группа выходного дня (2026/27)';

    -- 6. Итоговые тесты: 10 вопросов, проходной балл 70 %, пересдача без ограничений
    SELECT c.id, COALESCE((sp.criteria_json ->> 'min_score')::NUMERIC, 60) AS min_score INTO rc
    FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id WHERE c.title = 'Python для начинающих (весна 2026)';
    INSERT INTO kor_tests (course_id, title, criteria_json, questions_json, min_avg, pass_score, max_attempts, updated_by,
                           description, time_limit_min)
    VALUES (rc.id, 'Итоговый тест: основы Python',
            jsonb_build_array('Сданы и проверены все домашние задания курса', 'Средний балл за ДЗ не ниже ' || rc.min_score)
                || '["Итоговый тест — не менее 70 % верных ответов", "Пересдавать тест можно без ограничений", "Сертификат выдаётся автоматически после успешной попытки"]'::jsonb,
            '[{"q": "Что выведет print(type(7 / 7))?", "options": ["<class ''int''>", "<class ''float''>", "1", "Ошибка"], "answer": 1, "explain": "Оператор / всегда возвращает float, даже при делении нацело."}, {"q": "Что выведет код: s = ''abcdef''; print(s[1:4][::-1])?", "options": ["bcd", "dcb", "cba", "edc"], "answer": 1, "explain": "s[1:4] = ''bcd'', разворот даёт ''dcb''."}, {"q": "Сколько раз выполнится тело цикла for i in range(2, 11, 3)?", "options": ["3", "4", "9", "10"], "answer": 0, "explain": "Значения 2, 5, 8 — три итерации."}, {"q": "Что будет в a после: a = [1, 2]; b = a; b.append(3)?", "options": ["[1, 2]", "[1, 2, 3]", "[3]", "Ошибка"], "answer": 1, "explain": "a и b ссылаются на один и тот же список."}, {"q": "Что вернёт {''x'': 1}.get(''y'', 0) + len({1, 1, 2})?", "options": ["1", "2", "3", "Ошибка KeyError"], "answer": 1, "explain": "get вернёт 0, множество {1, 2} имеет длину 2."}, {"q": "Что выведет: def f(n): return n if n < 2 else f(n-1) + f(n-2); print(f(6))?", "options": ["6", "8", "13", "5"], "answer": 1, "explain": "Это числа Фибоначчи: f(6) = 8."}, {"q": "Какое исключение вызовет int(''3.5'')?", "options": ["TypeError", "ValueError", "SyntaxError", "Никакое, вернёт 3"], "answer": 1, "explain": "Строка ''3.5'' не является записью целого числа."}, {"q": "Что выведет: print([x * x for x in range(5) if x % 2])?", "options": ["[0, 4, 16]", "[1, 9]", "[1, 4, 9, 16]", "[0, 1, 4, 9, 16]"], "answer": 1, "explain": "Остаются нечётные 1 и 3, их квадраты — 1 и 9."}, {"q": "Какой режим open() создаст файл, если его нет, и не удалит существующее содержимое?", "options": ["''r''", "''w''", "''a''", "''x''"], "answer": 2, "explain": "Режим ''a'' дописывает в конец и создаёт файл при отсутствии."}, {"q": "Что выведет: x = 5; def g(): x = 10; g(); print(x)?", "options": ["10", "5", "None", "Ошибка"], "answer": 1, "explain": "Внутри функции создаётся локальная x, глобальная не меняется."}]'::jsonb, rc.min_score, 70, 10, 2, '10 задач на чтение и анализ кода: типы данных, условия, циклы, коллекции, функции, файлы и исключения. На тест даётся 40 минут, проходной балл — 70 %. Пересдавать можно сколько угодно раз; сертификат выдаётся сразу после успешной попытки, если все домашние задания проверены.', 40)
    ON CONFLICT (course_id) DO UPDATE SET title = EXCLUDED.title, criteria_json = EXCLUDED.criteria_json,
        questions_json = EXCLUDED.questions_json, pass_score = 70, max_attempts = 10, description = EXCLUDED.description,
        time_limit_min = EXCLUDED.time_limit_min, updated_at = now();
    SELECT c.id, COALESCE((sp.criteria_json ->> 'min_score')::NUMERIC, 60) AS min_score INTO rc
    FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id WHERE c.title = 'Python для начинающих (осень 2026)';
    INSERT INTO kor_tests (course_id, title, criteria_json, questions_json, min_avg, pass_score, max_attempts, updated_by,
                           description, time_limit_min)
    VALUES (rc.id, 'Итоговый тест: основы Python',
            jsonb_build_array('Сданы и проверены все домашние задания курса', 'Средний балл за ДЗ не ниже ' || rc.min_score)
                || '["Итоговый тест — не менее 70 % верных ответов", "Пересдавать тест можно без ограничений", "Сертификат выдаётся автоматически после успешной попытки"]'::jsonb,
            '[{"q": "Что выведет print(type(7 / 7))?", "options": ["<class ''int''>", "<class ''float''>", "1", "Ошибка"], "answer": 1, "explain": "Оператор / всегда возвращает float, даже при делении нацело."}, {"q": "Что выведет код: s = ''abcdef''; print(s[1:4][::-1])?", "options": ["bcd", "dcb", "cba", "edc"], "answer": 1, "explain": "s[1:4] = ''bcd'', разворот даёт ''dcb''."}, {"q": "Сколько раз выполнится тело цикла for i in range(2, 11, 3)?", "options": ["3", "4", "9", "10"], "answer": 0, "explain": "Значения 2, 5, 8 — три итерации."}, {"q": "Что будет в a после: a = [1, 2]; b = a; b.append(3)?", "options": ["[1, 2]", "[1, 2, 3]", "[3]", "Ошибка"], "answer": 1, "explain": "a и b ссылаются на один и тот же список."}, {"q": "Что вернёт {''x'': 1}.get(''y'', 0) + len({1, 1, 2})?", "options": ["1", "2", "3", "Ошибка KeyError"], "answer": 1, "explain": "get вернёт 0, множество {1, 2} имеет длину 2."}, {"q": "Что выведет: def f(n): return n if n < 2 else f(n-1) + f(n-2); print(f(6))?", "options": ["6", "8", "13", "5"], "answer": 1, "explain": "Это числа Фибоначчи: f(6) = 8."}, {"q": "Какое исключение вызовет int(''3.5'')?", "options": ["TypeError", "ValueError", "SyntaxError", "Никакое, вернёт 3"], "answer": 1, "explain": "Строка ''3.5'' не является записью целого числа."}, {"q": "Что выведет: print([x * x for x in range(5) if x % 2])?", "options": ["[0, 4, 16]", "[1, 9]", "[1, 4, 9, 16]", "[0, 1, 4, 9, 16]"], "answer": 1, "explain": "Остаются нечётные 1 и 3, их квадраты — 1 и 9."}, {"q": "Какой режим open() создаст файл, если его нет, и не удалит существующее содержимое?", "options": ["''r''", "''w''", "''a''", "''x''"], "answer": 2, "explain": "Режим ''a'' дописывает в конец и создаёт файл при отсутствии."}, {"q": "Что выведет: x = 5; def g(): x = 10; g(); print(x)?", "options": ["10", "5", "None", "Ошибка"], "answer": 1, "explain": "Внутри функции создаётся локальная x, глобальная не меняется."}]'::jsonb, rc.min_score, 70, 10, 2, '10 задач на чтение и анализ кода: типы данных, условия, циклы, коллекции, функции, файлы и исключения. На тест даётся 40 минут, проходной балл — 70 %. Пересдавать можно сколько угодно раз; сертификат выдаётся сразу после успешной попытки, если все домашние задания проверены.', 40)
    ON CONFLICT (course_id) DO UPDATE SET title = EXCLUDED.title, criteria_json = EXCLUDED.criteria_json,
        questions_json = EXCLUDED.questions_json, pass_score = 70, max_attempts = 10, description = EXCLUDED.description,
        time_limit_min = EXCLUDED.time_limit_min, updated_at = now();
    SELECT c.id, COALESCE((sp.criteria_json ->> 'min_score')::NUMERIC, 60) AS min_score INTO rc
    FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id WHERE c.title = 'Веб-разработка: HTML, CSS, JavaScript';
    INSERT INTO kor_tests (course_id, title, criteria_json, questions_json, min_avg, pass_score, max_attempts, updated_by,
                           description, time_limit_min)
    VALUES (rc.id, 'Итоговый тест: веб-разработка',
            jsonb_build_array('Сданы и проверены все домашние задания курса', 'Средний балл за ДЗ не ниже ' || rc.min_score)
                || '["Итоговый тест — не менее 70 % верных ответов", "Пересдавать тест можно без ограничений", "Сертификат выдаётся автоматически после успешной попытки"]'::jsonb,
            '[{"q": "Какой селектор сильнее: #nav a или .menu .item a.active?", "options": ["#nav a", ".menu .item a.active", "Одинаковы — победит последний", "Зависит от браузера"], "answer": 0, "explain": "Специфичность (1,0,1) больше, чем (0,3,1): один id сильнее любого числа классов."}, {"q": "Ширина блока: width 200px, padding 20px, border 5px, box-sizing: content-box. Итоговая ширина?", "options": ["200px", "225px", "250px", "245px"], "answer": 2, "explain": "200 + 2·20 + 2·5 = 250px."}, {"q": "Что сделает grid-template-columns: repeat(auto-fill, minmax(200px, 1fr)) в контейнере шириной 650px?", "options": ["2 колонки", "3 колонки", "4 колонки", "1 колонка"], "answer": 1, "explain": "Помещается 3 колонки по 200px, они растягиваются до 1fr."}, {"q": "У flex-контейнера flex-direction: column. Какое свойство выровняет элементы по горизонтали?", "options": ["justify-content", "align-items", "text-align", "flex-wrap"], "answer": 1, "explain": "В колонке поперечная ось горизонтальна — её выравнивает align-items."}, {"q": "Что выведет console.log(typeof null, [] == false)?", "options": ["null true", "object true", "object false", "undefined false"], "answer": 1, "explain": "typeof null — историческая особенность ''object''; [] при сравнении приводится к 0."}, {"q": "В каком порядке выведется: console.log(1); setTimeout(() => console.log(2), 0); Promise.resolve().then(() => console.log(3)); console.log(4)?", "options": ["1 2 3 4", "1 4 3 2", "1 4 2 3", "1 3 4 2"], "answer": 1, "explain": "Сначала синхронный код, затем микрозадачи (Promise), затем таймеры."}, {"q": "Почему textContent безопаснее innerHTML для пользовательского ввода?", "options": ["Быстрее работает", "Не интерпретирует HTML и не выполнит внедрённый код", "Поддерживает больше символов", "Работает без DOM"], "answer": 1, "explain": "innerHTML открывает путь к XSS-атакам."}, {"q": "fetch вернул ответ со статусом 404. Что произойдёт в коде без проверки res.ok?", "options": ["Promise будет отклонён", "Выполнится catch", "Promise выполнится успешно, ошибку нужно проверить вручную", "Страница перезагрузится"], "answer": 2, "explain": "fetch отклоняется только при сетевой ошибке; HTTP-ошибки проверяют через res.ok."}, {"q": "Какой медиазапрос соответствует подходу mobile first?", "options": ["@media (max-width: 768px)", "@media (min-width: 768px)", "@media print", "@media (orientation: portrait)"], "answer": 1, "explain": "Базовые стили — для телефона, min-width добавляет стили для широких экранов."}, {"q": "Какое решение доступно для пользователей клавиатуры?", "options": ["<div onclick=\"save()\">Сохранить</div>", "<span class=\"btn\">Сохранить</span>", "<button type=\"button\">Сохранить</button>", "<a>Сохранить</a>"], "answer": 2, "explain": "button фокусируется и нажимается с клавиатуры без дополнительного кода."}]'::jsonb, rc.min_score, 70, 10, 2, '10 вопросов по HTML-семантике, каскаду CSS, Flexbox и Grid, адаптивности, DOM, асинхронному JavaScript и доступности. Время — 40 минут, проходной балл — 70 %. Тест можно пересдавать; сертификат выдаётся сразу после успешной попытки при проверенных домашних заданиях и защищённом проекте.', 40)
    ON CONFLICT (course_id) DO UPDATE SET title = EXCLUDED.title, criteria_json = EXCLUDED.criteria_json,
        questions_json = EXCLUDED.questions_json, pass_score = 70, max_attempts = 10, description = EXCLUDED.description,
        time_limit_min = EXCLUDED.time_limit_min, updated_at = now();
    SELECT c.id, COALESCE((sp.criteria_json ->> 'min_score')::NUMERIC, 60) AS min_score INTO rc
    FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id WHERE c.title = 'Математика: подготовка к ОГЭ (2026/27)';
    INSERT INTO kor_tests (course_id, title, criteria_json, questions_json, min_avg, pass_score, max_attempts, updated_by,
                           description, time_limit_min)
    VALUES (rc.id, 'Итоговый тест: подготовка к ОГЭ',
            jsonb_build_array('Сданы и проверены все домашние задания курса', 'Средний балл за ДЗ не ниже ' || rc.min_score)
                || '["Итоговый тест — не менее 70 % верных ответов", "Пересдавать тест можно без ограничений", "Сертификат выдаётся автоматически после успешной попытки"]'::jsonb,
            '[{"q": "Упростите (a² − 9)/(a² + 3a) при a = −0,5.", "options": ["7", "−7", "5", "3,5"], "answer": 0, "explain": "(a − 3)(a + 3)/(a(a + 3)) = (a − 3)/a = (−3,5)/(−0,5) = 7."}, {"q": "Найдите сумму корней уравнения x² − 3x − 10 = 0, умноженную на их произведение.", "options": ["−30", "30", "−7", "13"], "answer": 0, "explain": "По Виета сумма 3, произведение −10, итог −30."}, {"q": "Решите неравенство (x − 2)(x + 5) < 0.", "options": ["(−5; 2)", "(−∞; −5) ∪ (2; +∞)", "(−2; 5)", "[−5; 2]"], "answer": 0, "explain": "Ветви параболы вверх — отрицательна между корнями."}, {"q": "Система: x + y = 5, xy = 6. Чему равно x² + y²?", "options": ["13", "25", "12", "19"], "answer": 0, "explain": "x² + y² = (x + y)² − 2xy = 25 − 12 = 13."}, {"q": "В арифметической прогрессии a₃ = 7, a₇ = 19. Найдите S₁₀.", "options": ["145", "155", "160", "135"], "answer": 0, "explain": "d = 3, a₁ = 1, a₁₀ = 28, S₁₀ = (1 + 28)·5 = 145."}, {"q": "Парабола y = x² − 6x + 5. Найдите координаты вершины.", "options": ["(3; −4)", "(−3; 32)", "(3; 4)", "(6; 5)"], "answer": 0, "explain": "x₀ = 3, y₀ = 9 − 18 + 5 = −4."}, {"q": "В прямоугольном треугольнике катет 12, гипотенуза 13. Найдите тангенс угла, противолежащего меньшему катету.", "options": ["5/12", "12/5", "5/13", "12/13"], "answer": 0, "explain": "Второй катет 5; tg = 5/12."}, {"q": "Вписанный угол опирается на дугу, равную 2/9 окружности. Найдите угол.", "options": ["40°", "80°", "20°", "45°"], "answer": 0, "explain": "Дуга 80°, вписанный угол — половина: 40°."}, {"q": "Бросают два кубика. Какова вероятность, что сумма равна 8?", "options": ["5/36", "1/6", "1/9", "7/36"], "answer": 0, "explain": "Пары (2,6),(3,5),(4,4),(5,3),(6,2) — 5 из 36."}, {"q": "Основания трапеции 7 и 15, боковая сторона 10 образует с основанием угол 30°. Найдите площадь.", "options": ["55", "110", "44", "60"], "answer": 0, "explain": "Высота = 10·sin30° = 5, S = (7 + 15)/2 · 5 = 55."}]'::jsonb, rc.min_score, 70, 10, 2, '10 заданий формата ОГЭ повышенной сложности: алгебраические преобразования, уравнения и неравенства, прогрессии, функции, геометрия и вероятность. Время — 45 минут, проходной балл — 70 %. Пересдача без ограничений; после успешной попытки сертификат выдаётся автоматически.', 45)
    ON CONFLICT (course_id) DO UPDATE SET title = EXCLUDED.title, criteria_json = EXCLUDED.criteria_json,
        questions_json = EXCLUDED.questions_json, pass_score = 70, max_attempts = 10, description = EXCLUDED.description,
        time_limit_min = EXCLUDED.time_limit_min, updated_at = now();
    SELECT c.id, COALESCE((sp.criteria_json ->> 'min_score')::NUMERIC, 60) AS min_score INTO rc
    FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id WHERE c.title = 'Математика: подготовка к ОГЭ — вечерняя группа (2026/27)';
    INSERT INTO kor_tests (course_id, title, criteria_json, questions_json, min_avg, pass_score, max_attempts, updated_by,
                           description, time_limit_min)
    VALUES (rc.id, 'Итоговый тест: подготовка к ОГЭ',
            jsonb_build_array('Сданы и проверены все домашние задания курса', 'Средний балл за ДЗ не ниже ' || rc.min_score)
                || '["Итоговый тест — не менее 70 % верных ответов", "Пересдавать тест можно без ограничений", "Сертификат выдаётся автоматически после успешной попытки"]'::jsonb,
            '[{"q": "Упростите (a² − 9)/(a² + 3a) при a = −0,5.", "options": ["7", "−7", "5", "3,5"], "answer": 0, "explain": "(a − 3)(a + 3)/(a(a + 3)) = (a − 3)/a = (−3,5)/(−0,5) = 7."}, {"q": "Найдите сумму корней уравнения x² − 3x − 10 = 0, умноженную на их произведение.", "options": ["−30", "30", "−7", "13"], "answer": 0, "explain": "По Виета сумма 3, произведение −10, итог −30."}, {"q": "Решите неравенство (x − 2)(x + 5) < 0.", "options": ["(−5; 2)", "(−∞; −5) ∪ (2; +∞)", "(−2; 5)", "[−5; 2]"], "answer": 0, "explain": "Ветви параболы вверх — отрицательна между корнями."}, {"q": "Система: x + y = 5, xy = 6. Чему равно x² + y²?", "options": ["13", "25", "12", "19"], "answer": 0, "explain": "x² + y² = (x + y)² − 2xy = 25 − 12 = 13."}, {"q": "В арифметической прогрессии a₃ = 7, a₇ = 19. Найдите S₁₀.", "options": ["145", "155", "160", "135"], "answer": 0, "explain": "d = 3, a₁ = 1, a₁₀ = 28, S₁₀ = (1 + 28)·5 = 145."}, {"q": "Парабола y = x² − 6x + 5. Найдите координаты вершины.", "options": ["(3; −4)", "(−3; 32)", "(3; 4)", "(6; 5)"], "answer": 0, "explain": "x₀ = 3, y₀ = 9 − 18 + 5 = −4."}, {"q": "В прямоугольном треугольнике катет 12, гипотенуза 13. Найдите тангенс угла, противолежащего меньшему катету.", "options": ["5/12", "12/5", "5/13", "12/13"], "answer": 0, "explain": "Второй катет 5; tg = 5/12."}, {"q": "Вписанный угол опирается на дугу, равную 2/9 окружности. Найдите угол.", "options": ["40°", "80°", "20°", "45°"], "answer": 0, "explain": "Дуга 80°, вписанный угол — половина: 40°."}, {"q": "Бросают два кубика. Какова вероятность, что сумма равна 8?", "options": ["5/36", "1/6", "1/9", "7/36"], "answer": 0, "explain": "Пары (2,6),(3,5),(4,4),(5,3),(6,2) — 5 из 36."}, {"q": "Основания трапеции 7 и 15, боковая сторона 10 образует с основанием угол 30°. Найдите площадь.", "options": ["55", "110", "44", "60"], "answer": 0, "explain": "Высота = 10·sin30° = 5, S = (7 + 15)/2 · 5 = 55."}]'::jsonb, rc.min_score, 70, 10, 2, '10 заданий формата ОГЭ повышенной сложности: алгебраические преобразования, уравнения и неравенства, прогрессии, функции, геометрия и вероятность. Время — 45 минут, проходной балл — 70 %. Пересдача без ограничений; после успешной попытки сертификат выдаётся автоматически.', 45)
    ON CONFLICT (course_id) DO UPDATE SET title = EXCLUDED.title, criteria_json = EXCLUDED.criteria_json,
        questions_json = EXCLUDED.questions_json, pass_score = 70, max_attempts = 10, description = EXCLUDED.description,
        time_limit_min = EXCLUDED.time_limit_min, updated_at = now();
    SELECT c.id, COALESCE((sp.criteria_json ->> 'min_score')::NUMERIC, 60) AS min_score INTO rc
    FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id WHERE c.title = 'English A2 — интенсив';
    INSERT INTO kor_tests (course_id, title, criteria_json, questions_json, min_avg, pass_score, max_attempts, updated_by,
                           description, time_limit_min)
    VALUES (rc.id, 'Final test: English A2',
            jsonb_build_array('Сданы и проверены все домашние задания курса', 'Средний балл за ДЗ не ниже ' || rc.min_score)
                || '["Итоговый тест — не менее 70 % верных ответов", "Пересдавать тест можно без ограничений", "Сертификат выдаётся автоматически после успешной попытки"]'::jsonb,
            '[{"q": "She ___ to school by bus every day.", "options": ["go", "goes", "is going", "went"], "answer": 1, "explain": "Привычка, третье лицо — goes."}, {"q": "Listen! The baby ___.", "options": ["cries", "is crying", "cried", "cry"], "answer": 1, "explain": "Действие в момент речи."}, {"q": "We ___ a great film last night.", "options": ["see", "seen", "saw", "have saw"], "answer": 2, "explain": "Past Simple от see — saw."}, {"q": "This book is ___ than that one.", "options": ["interesting", "more interesting", "most interesting", "interestinger"], "answer": 1, "explain": "Сравнительная степень длинного прилагательного."}, {"q": "___ you like some tea?", "options": ["Do", "Would", "Are", "Will"], "answer": 1, "explain": "Вежливое предложение — Would you like…?"}, {"q": "I was born ___ 2012.", "options": ["on", "at", "in", "by"], "answer": 2, "explain": "С годами используется in."}, {"q": "There ___ any milk in the fridge.", "options": ["isn''t", "aren''t", "not is", "don''t"], "answer": 0, "explain": "Milk — неисчисляемое, there isn''t any."}, {"q": "What ___ you doing at 8 pm yesterday?", "options": ["did", "were", "was", "are"], "answer": 1, "explain": "Past Continuous с you — were."}, {"q": "He can ___ three languages.", "options": ["speaks", "speak", "to speak", "speaking"], "answer": 1, "explain": "После can — инфинитив без to."}, {"q": "It''s the ___ day of the year.", "options": ["hot", "hotter", "hottest", "most hot"], "answer": 2, "explain": "Превосходная степень: hot → hottest."}]'::jsonb, rc.min_score, 70, 10, 2, '10 вопросов уровня A2: настоящие и прошедшие времена, сравнение прилагательных, предлоги и базовая лексика. Время — 30 минут, проходной балл — 70 %. Пересдача без ограничений.', 30)
    ON CONFLICT (course_id) DO UPDATE SET title = EXCLUDED.title, criteria_json = EXCLUDED.criteria_json,
        questions_json = EXCLUDED.questions_json, pass_score = 70, max_attempts = 10, description = EXCLUDED.description,
        time_limit_min = EXCLUDED.time_limit_min, updated_at = now();
    SELECT c.id, COALESCE((sp.criteria_json ->> 'min_score')::NUMERIC, 60) AS min_score INTO rc
    FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id WHERE c.title = 'English B1 — зимний поток';
    INSERT INTO kor_tests (course_id, title, criteria_json, questions_json, min_avg, pass_score, max_attempts, updated_by,
                           description, time_limit_min)
    VALUES (rc.id, 'Final test: English B1',
            jsonb_build_array('Сданы и проверены все домашние задания курса', 'Средний балл за ДЗ не ниже ' || rc.min_score)
                || '["Итоговый тест — не менее 70 % верных ответов", "Пересдавать тест можно без ограничений", "Сертификат выдаётся автоматически после успешной попытки"]'::jsonb,
            '[{"q": "By the time we arrived, the film ___.", "options": ["already started", "has already started", "had already started", "was already start"], "answer": 2, "explain": "Действие до момента в прошлом — Past Perfect."}, {"q": "I ___ here for five years, and I still love this city.", "options": ["live", "am living", "have lived", "lived"], "answer": 2, "explain": "Период до настоящего момента с for — Present Perfect."}, {"q": "If I ___ about the meeting, I would have come.", "options": ["knew", "had known", "would know", "have known"], "answer": 1, "explain": "Third Conditional: if + Past Perfect."}, {"q": "The new bridge ___ by the end of next year.", "options": ["will build", "will be built", "is building", "builds"], "answer": 1, "explain": "Future Simple Passive."}, {"q": "She said, \"I''m leaving tomorrow.\" → She said she ___ the next day.", "options": ["is leaving", "was leaving", "left", "will leave"], "answer": 1, "explain": "Сдвиг времён: Present Continuous → Past Continuous."}, {"q": "You ___ wear a suit — the dress code is casual.", "options": ["mustn''t", "don''t have to", "can''t", "shouldn''t to"], "answer": 1, "explain": "Отсутствие необходимости — don''t have to."}, {"q": "Can you ___ my cat while I''m on holiday?", "options": ["look for", "look after", "look up", "look into"], "answer": 1, "explain": "Look after — присматривать, заботиться."}, {"q": "He asked me where ___.", "options": ["do I work", "I worked", "did I work", "I do work"], "answer": 1, "explain": "Косвенный вопрос: прямой порядок слов и сдвиг времени."}, {"q": "I wish I ___ more time to travel.", "options": ["have", "had", "would have", "will have"], "answer": 1, "explain": "I wish + Past Simple для нереального настоящего."}, {"q": "Unless you ___ now, you''ll miss the bus.", "options": ["leave", "don''t leave", "will leave", "left"], "answer": 0, "explain": "Unless = if not; глагол в утвердительной форме Present Simple."}]'::jsonb, rc.min_score, 70, 10, 2, '10 вопросов уровня B1+: времена, условные предложения, пассив, косвенная речь, модальные и фразовые глаголы. Время — 35 минут, проходной балл — 70 %. Можно пересдавать; сертификат с указанием уровня выдаётся автоматически после успешной попытки.', 35)
    ON CONFLICT (course_id) DO UPDATE SET title = EXCLUDED.title, criteria_json = EXCLUDED.criteria_json,
        questions_json = EXCLUDED.questions_json, pass_score = 70, max_attempts = 10, description = EXCLUDED.description,
        time_limit_min = EXCLUDED.time_limit_min, updated_at = now();
    SELECT c.id, COALESCE((sp.criteria_json ->> 'min_score')::NUMERIC, 60) AS min_score INTO rc
    FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id WHERE c.title = 'Робототехника и Arduino: первый робот (2026/27)';
    INSERT INTO kor_tests (course_id, title, criteria_json, questions_json, min_avg, pass_score, max_attempts, updated_by,
                           description, time_limit_min)
    VALUES (rc.id, 'Итоговый тест: робототехника и Arduino',
            jsonb_build_array('Сданы и проверены все домашние задания курса', 'Средний балл за ДЗ не ниже ' || rc.min_score)
                || '["Итоговый тест — не менее 70 % верных ответов", "Пересдавать тест можно без ограничений", "Сертификат выдаётся автоматически после успешной попытки"]'::jsonb,
            '[{"q": "Светодиод: питание 5 В, падение 2 В, ток 15 мА. Какой резистор нужен?", "options": ["100 Ом", "200 Ом", "330 Ом", "1 кОм"], "answer": 1, "explain": "R = (5 − 2) / 0,015 = 200 Ом."}, {"q": "Что вернёт analogRead при напряжении на входе 2,5 В (питание 5 В)?", "options": ["≈ 127", "≈ 255", "≈ 512", "≈ 1023"], "answer": 2, "explain": "0–5 В отображаются в 0–1023, половина — около 512."}, {"q": "Кнопка подключена с INPUT_PULLUP. Какое условие означает «нажата»?", "options": ["digitalRead(pin) == HIGH", "digitalRead(pin) == LOW", "analogRead(pin) > 512", "pin == 1"], "answer": 1, "explain": "Подтяжка к плюсу, нажатие соединяет вход с GND."}, {"q": "analogWrite(9, 64) — какая примерно скважность ШИМ?", "options": ["25 %", "64 %", "50 %", "6,4 %"], "answer": 0, "explain": "64 / 255 ≈ 25 %."}, {"q": "Ультразвуковой датчик вернул 1166 мкс. Каково расстояние?", "options": ["≈ 10 см", "≈ 20 см", "≈ 40 см", "≈ 5 см"], "answer": 1, "explain": "1166 · 0,0343 / 2 ≈ 20 см."}, {"q": "Почему мотор нельзя питать от пина Arduino напрямую?", "options": ["Пин даёт слишком маленький ток", "Мотор слишком лёгкий", "Пин даёт переменный ток", "Arduino не умеет ШИМ"], "answer": 0, "explain": "Пин выдаёт десятки мА, мотору нужны сотни."}, {"q": "При старте моторов Arduino перезагружается. Вероятная причина?", "options": ["Ошибка в коде setup", "Просадка питания — моторы питаются от той же линии", "Неисправный датчик линии", "Слишком маленький delay"], "answer": 1, "explain": "Моторы нужно питать от отдельного источника с общим GND."}, {"q": "Что делает map(300, 0, 1023, 0, 100)?", "options": ["Возвращает ≈ 29", "Возвращает 300", "Возвращает 3", "Рисует график"], "answer": 0, "explain": "300 из 1023 ≈ 29 %."}, {"q": "Зачем вместо delay() используют millis() в роботах?", "options": ["delay точнее", "millis не блокирует программу и позволяет делать несколько дел одновременно", "millis экономит батарею", "delay не работает с моторами"], "answer": 1, "explain": "delay останавливает весь цикл, millis позволяет проверять время без остановки."}, {"q": "Робот с двумя датчиками линии: оба над чёрной линией. Что это обычно означает?", "options": ["Робот сошёл с трассы", "Перекрёсток или стоп-линия", "Датчики сломаны", "Нужно ехать назад"], "answer": 1, "explain": "Обе стороны видят чёрное — пересечение линий."}]'::jsonb, rc.min_score, 70, 10, 2, '10 вопросов по электрическим цепям, программированию Arduino, датчикам, ШИМ и управлению моторами. Время — 40 минут, проходной балл — 70 %. Тест можно пересдавать; сертификат выдаётся после успешной попытки и защиты собственного устройства.', 40)
    ON CONFLICT (course_id) DO UPDATE SET title = EXCLUDED.title, criteria_json = EXCLUDED.criteria_json,
        questions_json = EXCLUDED.questions_json, pass_score = 70, max_attempts = 10, description = EXCLUDED.description,
        time_limit_min = EXCLUDED.time_limit_min, updated_at = now();
    SELECT c.id, COALESCE((sp.criteria_json ->> 'min_score')::NUMERIC, 60) AS min_score INTO rc
    FROM courses c JOIN study_plans sp ON sp.id = c.study_plan_id WHERE c.title = 'Робототехника и Arduino — группа выходного дня (2026/27)';
    INSERT INTO kor_tests (course_id, title, criteria_json, questions_json, min_avg, pass_score, max_attempts, updated_by,
                           description, time_limit_min)
    VALUES (rc.id, 'Итоговый тест: робототехника и Arduino',
            jsonb_build_array('Сданы и проверены все домашние задания курса', 'Средний балл за ДЗ не ниже ' || rc.min_score)
                || '["Итоговый тест — не менее 70 % верных ответов", "Пересдавать тест можно без ограничений", "Сертификат выдаётся автоматически после успешной попытки"]'::jsonb,
            '[{"q": "Светодиод: питание 5 В, падение 2 В, ток 15 мА. Какой резистор нужен?", "options": ["100 Ом", "200 Ом", "330 Ом", "1 кОм"], "answer": 1, "explain": "R = (5 − 2) / 0,015 = 200 Ом."}, {"q": "Что вернёт analogRead при напряжении на входе 2,5 В (питание 5 В)?", "options": ["≈ 127", "≈ 255", "≈ 512", "≈ 1023"], "answer": 2, "explain": "0–5 В отображаются в 0–1023, половина — около 512."}, {"q": "Кнопка подключена с INPUT_PULLUP. Какое условие означает «нажата»?", "options": ["digitalRead(pin) == HIGH", "digitalRead(pin) == LOW", "analogRead(pin) > 512", "pin == 1"], "answer": 1, "explain": "Подтяжка к плюсу, нажатие соединяет вход с GND."}, {"q": "analogWrite(9, 64) — какая примерно скважность ШИМ?", "options": ["25 %", "64 %", "50 %", "6,4 %"], "answer": 0, "explain": "64 / 255 ≈ 25 %."}, {"q": "Ультразвуковой датчик вернул 1166 мкс. Каково расстояние?", "options": ["≈ 10 см", "≈ 20 см", "≈ 40 см", "≈ 5 см"], "answer": 1, "explain": "1166 · 0,0343 / 2 ≈ 20 см."}, {"q": "Почему мотор нельзя питать от пина Arduino напрямую?", "options": ["Пин даёт слишком маленький ток", "Мотор слишком лёгкий", "Пин даёт переменный ток", "Arduino не умеет ШИМ"], "answer": 0, "explain": "Пин выдаёт десятки мА, мотору нужны сотни."}, {"q": "При старте моторов Arduino перезагружается. Вероятная причина?", "options": ["Ошибка в коде setup", "Просадка питания — моторы питаются от той же линии", "Неисправный датчик линии", "Слишком маленький delay"], "answer": 1, "explain": "Моторы нужно питать от отдельного источника с общим GND."}, {"q": "Что делает map(300, 0, 1023, 0, 100)?", "options": ["Возвращает ≈ 29", "Возвращает 300", "Возвращает 3", "Рисует график"], "answer": 0, "explain": "300 из 1023 ≈ 29 %."}, {"q": "Зачем вместо delay() используют millis() в роботах?", "options": ["delay точнее", "millis не блокирует программу и позволяет делать несколько дел одновременно", "millis экономит батарею", "delay не работает с моторами"], "answer": 1, "explain": "delay останавливает весь цикл, millis позволяет проверять время без остановки."}, {"q": "Робот с двумя датчиками линии: оба над чёрной линией. Что это обычно означает?", "options": ["Робот сошёл с трассы", "Перекрёсток или стоп-линия", "Датчики сломаны", "Нужно ехать назад"], "answer": 1, "explain": "Обе стороны видят чёрное — пересечение линий."}]'::jsonb, rc.min_score, 70, 10, 2, '10 вопросов по электрическим цепям, программированию Arduino, датчикам, ШИМ и управлению моторами. Время — 40 минут, проходной балл — 70 %. Тест можно пересдавать; сертификат выдаётся после успешной попытки и защиты собственного устройства.', 40)
    ON CONFLICT (course_id) DO UPDATE SET title = EXCLUDED.title, criteria_json = EXCLUDED.criteria_json,
        questions_json = EXCLUDED.questions_json, pass_score = 70, max_attempts = 10, description = EXCLUDED.description,
        time_limit_min = EXCLUDED.time_limit_min, updated_at = now();

    -- 7. Материалы уроков: краткая теория → лёгкий тест → полная лекция
    CREATE TEMP TABLE tmp_materials (scope TEXT, title TEXT, theory TEXT, mins INTEGER, lecture TEXT, quiz JSONB) ON COMMIT DROP;
    INSERT INTO tmp_materials VALUES
        ('py', 'Знакомство с Python и средой разработки', 'Python — один из самых популярных языков: на нём пишут сайты, анализируют данные, обучают нейросети и автоматизируют рутину. Начнём с установки и первой программы.

## Установка
Python скачивают с python.org (галочка «Add Python to PATH» обязательна). Код пишем в Thonny, VS Code или PyCharm.

## Первая программа
`print(''Привет, мир!'')` выводит текст на экран. Файл программы имеет расширение `.py`.

## Интерактивный режим
В консоли Python (REPL) можно вводить команды по одной и сразу видеть результат — удобно для экспериментов.

## Пример
```python
print(''Привет, мир!'')
print(2 + 3 * 4)        # 14 — Python соблюдает порядок действий
print(''Мне'', 13, ''лет'')  # несколько значений через пробел
```', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Установка
- Первая программа
- Интерактивный режим

## Теория
### Установка
Python скачивают с python.org (галочка «Add Python to PATH» обязательна). Код пишем в Thonny, VS Code или PyCharm.

### Первая программа
`print(''Привет, мир!'')` выводит текст на экран. Файл программы имеет расширение `.py`.

### Интерактивный режим
В консоли Python (REPL) можно вводить команды по одной и сразу видеть результат — удобно для экспериментов.

## Подробнее
Python — интерпретируемый язык: программа выполняется построчно, и ошибка в 10-й строке не помешает выполнить первые девять. Текст ошибки (traceback) читаем снизу вверх: последняя строка говорит, что случилось, выше — где.

Отступы в Python — часть синтаксиса: блоки кода выделяются четырьмя пробелами, а не фигурными скобками. Хороший редактор ставит их сам.

Комментарии начинаются с `#` и не выполняются. Пишите их, чтобы объяснить «почему», а не пересказывать «что» делает код.

## Разбор примера
```python
print(''Привет, мир!'')
print(2 + 3 * 4)        # 14 — Python соблюдает порядок действий
print(''Мне'', 13, ''лет'')  # несколько значений через пробел
```

## Типичные ошибки
- Забыть кавычки вокруг текста: `print(Привет)`.
- Не поставить галочку PATH при установке.

## Практика
Установите Python и редактор, напишите программу, которая выводит ваше имя, возраст и любимый предмет тремя строками.

## Итоги
- **Установка.** Python скачивают с python.org (галочка «Add Python to PATH» обязательна).
- **Первая программа.** `print(''Привет, мир!'')` выводит текст на экран.
- **Интерактивный режим.** В консоли Python (REPL) можно вводить команды по одной и сразу видеть результат — удобно для экспериментов.

## Вопросы для самопроверки
1. Какая функция выводит текст на экран?
2. Какое расширение у файлов Python?
3. С какого символа начинается комментарий?', '[{"q": "Какая функция выводит текст на экран?", "options": ["input()", "print()", "show()"], "answer": 1, "explain": "print выводит значения в консоль."}, {"q": "Какое расширение у файлов Python?", "options": [".py", ".pt", ".pyt"], "answer": 0, "explain": "Программы на Python сохраняют в файлах .py."}, {"q": "С какого символа начинается комментарий?", "options": ["//", "#", "--"], "answer": 1, "explain": "В Python комментарий начинается с #."}]'::jsonb),
        ('py', 'Переменные и типы данных', 'Переменная — это имя, к которому привязано значение. Через переменные программа запоминает данные и работает с ними.

## Присваивание
`age = 13` — создаём переменную age со значением 13. Тип указывать не нужно, Python определит его сам.

## Основные типы
`int` — целые, `float` — дробные (`3.5`), `str` — строки (`''текст''`), `bool` — `True`/`False`.

## Преобразование
`int(''42'')` превращает строку в число, `str(42)` — число в строку, `float(''3.5'')` — в дробное.

## Пример
```python
name = ''Маша''
age = 13
height = 1.58
is_student = True
print(type(age), type(height), type(name))
age = age + 1          # переменную можно перезаписать
print(name, ''через год будет'', age)
```', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Присваивание
- Основные типы
- Преобразование

## Теория
### Присваивание
`age = 13` — создаём переменную age со значением 13. Тип указывать не нужно, Python определит его сам.

### Основные типы
`int` — целые, `float` — дробные (`3.5`), `str` — строки (`''текст''`), `bool` — `True`/`False`.

### Преобразование
`int(''42'')` превращает строку в число, `str(42)` — число в строку, `float(''3.5'')` — в дробное.

## Подробнее
Имена переменных пишут строчными буквами через подчёркивание: `total_price`, `user_name`. Имя должно объяснять смысл: `price` лучше, чем `p` или `x1`.

Деление `/` всегда даёт float (`7 / 2 = 3.5`), целочисленное деление `//` отбрасывает дробную часть (`7 // 2 = 3`), а `%` — остаток (`7 % 2 = 1`). Остаток удобен для проверки чётности.

Дробные числа хранятся приближённо: `0.1 + 0.2` даёт `0.30000000000000004`. Для денег используют модуль decimal или считают в копейках.

## Разбор примера
```python
name = ''Маша''
age = 13
height = 1.58
is_student = True
print(type(age), type(height), type(name))
age = age + 1          # переменную можно перезаписать
print(name, ''через год будет'', age)
```

## Типичные ошибки
- Складывать строку с числом: `''Возраст: '' + 13` — ошибка TypeError.
- Называть переменные встроенными именами: `list`, `str`, `print`.

## Практика
Заведите переменные с ценой товара и количеством, посчитайте стоимость покупки и выведите её. Затем посчитайте, сколько полных десятков рублей в сумме.

## Итоги
- **Присваивание.** `age = 13` — создаём переменную age со значением 13.
- **Основные типы.** `int` — целые, `float` — дробные (`3.5`), `str` — строки (`''текст''`), `bool` — `True`/`False`.
- **Преобразование.** `int(''42'')` превращает строку в число, `str(42)` — число в строку, `float(''3.5'')` — в дробное.

## Вопросы для самопроверки
1. Какой тип у значения 3.5?
2. Что вернёт 7 // 2?
3. Как превратить строку ''42'' в число?', '[{"q": "Какой тип у значения 3.5?", "options": ["int", "float", "str"], "answer": 1, "explain": "Числа с точкой — float."}, {"q": "Что вернёт 7 // 2?", "options": ["3.5", "3", "1"], "answer": 1, "explain": "// — целочисленное деление."}, {"q": "Как превратить строку ''42'' в число?", "options": ["int(''42'')", "str(42)", "num(''42'')"], "answer": 0, "explain": "int() преобразует строку в целое число."}]'::jsonb),
        ('py', 'Ввод, вывод и f-строки', 'Программа становится интереснее, когда общается с пользователем: спрашивает данные и красиво выводит результат.

## Ввод
`input(''Как тебя зовут? '')` ждёт ввода и возвращает строку — всегда строку, даже если ввели число.

## f-строки
`f''Привет, {name}!''` подставляет значения переменных прямо в текст. Внутри скобок можно писать выражения.

## Форматирование чисел
`f''{price:.2f}''` — два знака после запятой, `f''{n:>5}''` — выравнивание по правому краю.

## Пример
```python
name = input(''Как тебя зовут? '')
year = int(input(''В каком году ты родился? ''))
age = 2026 - year
print(f''{name}, тебе примерно {age} лет'')
print(f''Средний балл: {4.666:.1f}'')   # 4.7
```', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Ввод
- f-строки
- Форматирование чисел

## Теория
### Ввод
`input(''Как тебя зовут? '')` ждёт ввода и возвращает строку — всегда строку, даже если ввели число.

### f-строки
`f''Привет, {name}!''` подставляет значения переменных прямо в текст. Внутри скобок можно писать выражения.

### Форматирование чисел
`f''{price:.2f}''` — два знака после запятой, `f''{n:>5}''` — выравнивание по правому краю.

## Подробнее
Если пользователь введёт не число, `int()` вызовет ошибку ValueError. Как её обработать, разберём в уроке про исключения, а пока проверяйте строку методом `.isdigit()`.

У print есть полезные параметры: `sep` — разделитель между значениями, `end` — что напечатать в конце (по умолчанию перенос строки). `print(1, 2, 3, sep='', '')` выведет «1, 2, 3».

f-строки появились в Python 3.6 и считаются самым читаемым способом форматирования. Старые способы — `%` и `.format()` — встречаются в чужом коде.

## Разбор примера
```python
name = input(''Как тебя зовут? '')
year = int(input(''В каком году ты родился? ''))
age = 2026 - year
print(f''{name}, тебе примерно {age} лет'')
print(f''Средний балл: {4.666:.1f}'')   # 4.7
```

## Типичные ошибки
- Забыть `int()` и сравнивать строку с числом.
- Забыть букву f перед кавычками — фигурные скобки выведутся как есть.

## Практика
Напишите калькулятор стоимости поездки: программа спрашивает расстояние, расход топлива на 100 км и цену литра и выводит стоимость с двумя знаками после запятой.

## Итоги
- **Ввод.** `input(''Как тебя зовут? '')` ждёт ввода и возвращает строку — всегда строку, даже если ввели число.
- **f-строки.** `f''Привет, {name}!''` подставляет значения переменных прямо в текст.
- **Форматирование чисел.** `f''{price:.2f}''` — два знака после запятой, `f''{n:>5}''` — выравнивание по правому краю.

## Вопросы для самопроверки
1. Какой тип возвращает input()?
2. Что выведет print(f''{2 + 3}'')?
3. Как вывести число с двумя знаками после запятой?', '[{"q": "Какой тип возвращает input()?", "options": ["int", "str", "зависит от ввода"], "answer": 1, "explain": "input всегда возвращает строку."}, {"q": "Что выведет print(f''{2 + 3}'')?", "options": ["{2 + 3}", "5", "2 + 3"], "answer": 1, "explain": "В f-строке выражение в скобках вычисляется."}, {"q": "Как вывести число с двумя знаками после запятой?", "options": ["f''{x:.2f}''", "f''{x:2}''", "f''{x.2}''"], "answer": 0, "explain": "Формат .2f задаёт два знака после точки."}]'::jsonb),
        ('py', 'Условия if / elif / else', 'Условия позволяют программе принимать решения: выполнять разный код в зависимости от данных.

## Синтаксис
`if условие:` — блок с отступом выполняется, если условие истинно; `elif` — следующая проверка; `else` — во всех остальных случаях.

## Сравнения
`==`, `!=`, `<`, `>`, `<=`, `>=`. Python поддерживает цепочки: `7 <= age <= 10`.

## Логические операторы
`and` — оба условия, `or` — хотя бы одно, `not` — отрицание.

## Пример
```python
score = int(input(''Баллы за тест: ''))
if score >= 90:
    grade = ''отлично''
elif score >= 75:
    grade = ''хорошо''
elif score >= 60:
    grade = ''зачёт''
else:
    grade = ''пересдача''
print(f''Результат: {grade}'')
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Синтаксис
- Сравнения
- Логические операторы

## Теория
### Синтаксис
`if условие:` — блок с отступом выполняется, если условие истинно; `elif` — следующая проверка; `else` — во всех остальных случаях.

### Сравнения
`==`, `!=`, `<`, `>`, `<=`, `>=`. Python поддерживает цепочки: `7 <= age <= 10`.

### Логические операторы
`and` — оба условия, `or` — хотя бы одно, `not` — отрицание.

## Подробнее
Проверки идут сверху вниз, и срабатывает первая истинная — остальные пропускаются. Поэтому порядок важен: если поставить `score >= 60` первым, отличники получат «зачёт».

Пустая строка, ноль, пустой список и None считаются ложными. Поэтому `if name:` — короткий способ проверить, что строка не пустая.

Тернарный оператор записывает простое условие в одну строку: `status = ''взрослый'' if age >= 18 else ''ребёнок''`.

## Разбор примера
```python
score = int(input(''Баллы за тест: ''))
if score >= 90:
    grade = ''отлично''
elif score >= 75:
    grade = ''хорошо''
elif score >= 60:
    grade = ''зачёт''
else:
    grade = ''пересдача''
print(f''Результат: {grade}'')
```

## Типичные ошибки
- Путать `=` (присваивание) и `==` (сравнение).
- Забыть двоеточие или отступ после if.

## Практика
Напишите программу, которая по возрасту определяет группу курса «Вектор»: 7-10, 11-14, 15-17 или 18+, а для возраста меньше 7 сообщает, что курсов пока нет.

## Итоги
- **Синтаксис.** `if условие:` — блок с отступом выполняется, если условие истинно; `elif` — следующая проверка; `else` — во всех остальных случаях.
- **Сравнения.** `==`, `!=`, `<`, `>`, `<=`, `>=`.
- **Логические операторы.** `and` — оба условия, `or` — хотя бы одно, `not` — отрицание.

## Вопросы для самопроверки
1. Какой оператор проверяет равенство?
2. Сколько веток if/elif/else выполнится?
3. Что означает and?', '[{"q": "Какой оператор проверяет равенство?", "options": ["=", "==", "==="], "answer": 1, "explain": "Одно = — присваивание, == — сравнение."}, {"q": "Сколько веток if/elif/else выполнится?", "options": ["Все истинные", "Только первая истинная", "Последняя"], "answer": 1, "explain": "После первой истинной проверки остальные пропускаются."}, {"q": "Что означает and?", "options": ["Хотя бы одно условие", "Оба условия", "Отрицание"], "answer": 1, "explain": "and истинно, только если истинны обе части."}]'::jsonb),
        ('py', 'Циклы while и for', 'Циклы повторяют действия: обработать каждый элемент списка, спрашивать пароль до правильного, посчитать сумму.

## for
`for i in range(5):` — повторить 5 раз (i = 0…4). `range(1, 11)` — числа от 1 до 10.

## while
`while условие:` — повторять, пока условие истинно. Удобно, когда число повторений заранее неизвестно.

## break и continue
`break` — выйти из цикла досрочно, `continue` — перейти к следующей итерации.

## Пример
```python
total = 0
for n in range(1, 101):
    if n % 3 == 0:
        total += n
print(''Сумма чисел, кратных 3:'', total)

password = ''''
while password != ''python'':
    password = input(''Пароль: '')
print(''Доступ открыт'')
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- for
- while
- break и continue

## Теория
### for
`for i in range(5):` — повторить 5 раз (i = 0…4). `range(1, 11)` — числа от 1 до 10.

### while
`while условие:` — повторять, пока условие истинно. Удобно, когда число повторений заранее неизвестно.

### break и continue
`break` — выйти из цикла досрочно, `continue` — перейти к следующей итерации.

## Подробнее
`range(start, stop, step)` не включает stop: `range(0, 10, 2)` даёт 0, 2, 4, 6, 8. Шаг может быть отрицательным: `range(10, 0, -1)`.

Бесконечный цикл `while True:` с `break` внутри — распространённый приём для меню и игр. Главное — убедиться, что выход действительно достижим.

Цикл-накопитель: переменную (сумму, счётчик, максимум) заводят до цикла и обновляют на каждой итерации.

## Разбор примера
```python
total = 0
for n in range(1, 101):
    if n % 3 == 0:
        total += n
print(''Сумма чисел, кратных 3:'', total)

password = ''''
while password != ''python'':
    password = input(''Пароль: '')
print(''Доступ открыт'')
```

## Типичные ошибки
- Бесконечный цикл: в while забыли изменить переменную условия.
- Ожидать, что range(1, 10) включает 10.

## Практика
Напишите игру «Угадай число»: компьютер загадывает число от 1 до 100 (модуль random), пользователь угадывает, программа подсказывает «больше/меньше» и считает попытки.

## Итоги
- **for.** `for i in range(5):` — повторить 5 раз (i = 0…4).
- **while.** `while условие:` — повторять, пока условие истинно.
- **break и continue.** `break` — выйти из цикла досрочно, `continue` — перейти к следующей итерации.

## Вопросы для самопроверки
1. Какие числа даст range(3)?
2. Что делает break?
3. Какой цикл подходит, когда число повторений неизвестно?', '[{"q": "Какие числа даст range(3)?", "options": ["1, 2, 3", "0, 1, 2", "0, 1, 2, 3"], "answer": 1, "explain": "range(3) — от 0 до 2."}, {"q": "Что делает break?", "options": ["Пропускает итерацию", "Завершает цикл", "Перезапускает цикл"], "answer": 1, "explain": "break немедленно выходит из цикла."}, {"q": "Какой цикл подходит, когда число повторений неизвестно?", "options": ["for", "while", "никакой"], "answer": 1, "explain": "while повторяет, пока выполняется условие."}]'::jsonb),
        ('py', 'Списки и кортежи', 'Список хранит много значений под одним именем: оценки, имена, покупки. Это самая используемая структура данных в Python.

## Создание и доступ
`marks = [5, 4, 5, 3]`; `marks[0]` — первый элемент, `marks[-1]` — последний, `len(marks)` — длина.

## Изменение
`append(x)` — добавить в конец, `insert(i, x)` — вставить, `remove(x)` — удалить значение, `pop()` — удалить последний.

## Срезы
`marks[1:3]` — элементы с 1 по 2, `marks[::-1]` — список задом наперёд.

## Пример
```python
marks = [5, 4, 5, 3, 4]
marks.append(5)
print(''Средний балл:'', round(sum(marks) / len(marks), 2))
print(''Лучшая оценка:'', max(marks))
print(''Отсортировано:'', sorted(marks, reverse=True))
point = (3, 7)        # кортеж — неизменяемый
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Создание и доступ
- Изменение
- Срезы

## Теория
### Создание и доступ
`marks = [5, 4, 5, 3]`; `marks[0]` — первый элемент, `marks[-1]` — последний, `len(marks)` — длина.

### Изменение
`append(x)` — добавить в конец, `insert(i, x)` — вставить, `remove(x)` — удалить значение, `pop()` — удалить последний.

### Срезы
`marks[1:3]` — элементы с 1 по 2, `marks[::-1]` — список задом наперёд.

## Подробнее
Кортеж `(3, 7)` похож на список, но его нельзя изменить. Используйте кортежи для данных, которые не должны меняться: координаты, дата, RGB-цвет.

Генератор списка создаёт список в одну строку: `squares = [n * n for n in range(10) if n % 2 == 0]`.

`sorted(a)` возвращает новый отсортированный список, а `a.sort()` сортирует сам список и возвращает None — частая ловушка: `a = a.sort()` превращает список в None.

## Разбор примера
```python
marks = [5, 4, 5, 3, 4]
marks.append(5)
print(''Средний балл:'', round(sum(marks) / len(marks), 2))
print(''Лучшая оценка:'', max(marks))
print(''Отсортировано:'', sorted(marks, reverse=True))
point = (3, 7)        # кортеж — неизменяемый
```

## Типичные ошибки
- Выход за границы: `marks[10]` при пяти элементах — IndexError.
- `a = a.sort()` теряет список.

## Практика
Пользователь вводит оценки через пробел. Выведите средний балл, количество пятёрок и оценки без двоек в порядке убывания.

## Итоги
- **Создание и доступ.** `marks = [5, 4, 5, 3]`; `marks[0]` — первый элемент, `marks[-1]` — последний, `len(marks)` — длина.
- **Изменение.** `append(x)` — добавить в конец, `insert(i, x)` — вставить, `remove(x)` — удалить значение, `pop()` — удалить последний.
- **Срезы.** `marks[1:3]` — элементы с 1 по 2, `marks[::-1]` — список задом наперёд.

## Вопросы для самопроверки
1. Как получить последний элемент списка a?
2. Какой метод добавляет элемент в конец?
3. Чем кортеж отличается от списка?', '[{"q": "Как получить последний элемент списка a?", "options": ["a[-1]", "a[last]", "a[len(a)]"], "answer": 0, "explain": "Отрицательные индексы считаются с конца."}, {"q": "Какой метод добавляет элемент в конец?", "options": ["add()", "append()", "push()"], "answer": 1, "explain": "append добавляет в конец списка."}, {"q": "Чем кортеж отличается от списка?", "options": ["Его нельзя изменить", "Он быстрее печатается", "Он хранит только числа"], "answer": 0, "explain": "Кортеж неизменяем."}]'::jsonb),
        ('py', 'Строки и их методы', 'Работа с текстом — повседневная задача программиста: проверить ввод, найти слово, разобрать строку на части.

## Индексы и срезы
Строка — последовательность символов: `s[0]`, `s[-1]`, `s[2:5]`, `len(s)`. Строки неизменяемы.

## Методы
`lower()`/`upper()`, `strip()` — убрать пробелы по краям, `replace(a, b)`, `find(x)`, `count(x)`, `startswith(x)`.

## split и join
`''a b c''.split()` → `[''a'', ''b'', ''c'']`; `'', ''.join([''a'', ''b''])` → `''a, b''`.

## Пример
```python
text = ''  Python — это просто!  ''
clean = text.strip().lower()
print(clean)                       # python — это просто!
words = clean.split()
print(len(words), ''слова'')         # 4 слова
print(''-''.join(words))
print(''python'' in clean)           # True
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Индексы и срезы
- Методы
- split и join

## Теория
### Индексы и срезы
Строка — последовательность символов: `s[0]`, `s[-1]`, `s[2:5]`, `len(s)`. Строки неизменяемы.

### Методы
`lower()`/`upper()`, `strip()` — убрать пробелы по краям, `replace(a, b)`, `find(x)`, `count(x)`, `startswith(x)`.

### split и join
`''a b c''.split()` → `[''a'', ''b'', ''c'']`; `'', ''.join([''a'', ''b''])` → `''a, b''`.

## Подробнее
Методы строк не меняют исходную строку, а возвращают новую. Поэтому результат нужно сохранить: `s = s.strip()`.

Проверки содержимого: `isdigit()` — только цифры, `isalpha()` — только буквы, `isspace()` — только пробелы. Пригодятся для проверки ввода пользователя.

Перебор строки циклом `for ch in s:` даёт символы по одному — так считают гласные, ищут палиндромы и шифруют сообщения.

## Разбор примера
```python
text = ''  Python — это просто!  ''
clean = text.strip().lower()
print(clean)                       # python — это просто!
words = clean.split()
print(len(words), ''слова'')         # 4 слова
print(''-''.join(words))
print(''python'' in clean)           # True
```

## Типичные ошибки
- Ожидать, что `s.upper()` изменит s.
- Искать подстроку с учётом регистра, забыв про lower().

## Практика
Напишите проверку палиндрома: программа принимает фразу, убирает пробелы и знаки препинания, приводит к нижнему регистру и сообщает, читается ли она одинаково в обе стороны.

## Итоги
- **Индексы и срезы.** Строка — последовательность символов: `s[0]`, `s[-1]`, `s[2:5]`, `len(s)`.
- **Методы.** `lower()`/`upper()`, `strip()` — убрать пробелы по краям, `replace(a, b)`, `find(x)`, `count(x)`, `startswith(x)`.
- **split и join.** `''a b c''.split()` → `[''a'', ''b'', ''c'']`; `'', ''.join([''a'', ''b''])` → `''a, b''`.

## Вопросы для самопроверки
1. Что вернёт ''Hello''.lower()?
2. Что делает split() без аргументов?
3. Изменяет ли s.strip() саму строку s?', '[{"q": "Что вернёт ''Hello''.lower()?", "options": ["HELLO", "hello", "Hello"], "answer": 1, "explain": "lower переводит в нижний регистр."}, {"q": "Что делает split() без аргументов?", "options": ["Делит строку по пробелам", "Удаляет пробелы", "Склеивает слова"], "answer": 0, "explain": "split разбивает строку на список слов."}, {"q": "Изменяет ли s.strip() саму строку s?", "options": ["Да", "Нет, возвращает новую", "Только если есть пробелы"], "answer": 1, "explain": "Строки неизменяемы, методы возвращают новые строки."}]'::jsonb),
        ('py', 'Словари и множества', 'Словарь хранит пары «ключ → значение» — как телефонная книга. Множество хранит уникальные элементы без повторов.

## Словарь
`ages = {''Аня'': 13, ''Петя'': 14}`; `ages[''Аня'']` — значение по ключу, `ages[''Оля''] = 12` — добавить.

## Безопасный доступ и перебор
`ages.get(''Вася'', 0)` не упадёт при отсутствии ключа. Перебор: `for name, age in ages.items():`.

## Множество
`{1, 2, 2, 3}` → `{1, 2, 3}`. Операции: `|` объединение, `&` пересечение, `-` разность.

## Пример
```python
text = ''мама мыла раму мама''
counts = {}
for word in text.split():
    counts[word] = counts.get(word, 0) + 1
print(counts)                  # {''мама'': 2, ''мыла'': 1, ''раму'': 1}

python = {''Аня'', ''Петя'', ''Оля''}
web = {''Петя'', ''Ира''}
print(python & web)            # {''Петя''} — ходят на оба курса
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Словарь
- Безопасный доступ и перебор
- Множество

## Теория
### Словарь
`ages = {''Аня'': 13, ''Петя'': 14}`; `ages[''Аня'']` — значение по ключу, `ages[''Оля''] = 12` — добавить.

### Безопасный доступ и перебор
`ages.get(''Вася'', 0)` не упадёт при отсутствии ключа. Перебор: `for name, age in ages.items():`.

### Множество
`{1, 2, 2, 3}` → `{1, 2, 3}`. Операции: `|` объединение, `&` пересечение, `-` разность.

## Подробнее
Ключами словаря могут быть только неизменяемые значения: строки, числа, кортежи. Список ключом быть не может.

Проверка `x in set` и `key in dict` работает мгновенно даже для миллионов элементов, а `x in list` перебирает список целиком. Поэтому для частых проверок используют множества.

Словари часто вкладывают: `student = {''name'': ''Аня'', ''marks'': [5, 4, 5]}` — это ровно та структура, которую сервер присылает в JSON.

## Разбор примера
```python
text = ''мама мыла раму мама''
counts = {}
for word in text.split():
    counts[word] = counts.get(word, 0) + 1
print(counts)                  # {''мама'': 2, ''мыла'': 1, ''раму'': 1}

python = {''Аня'', ''Петя'', ''Оля''}
web = {''Петя'', ''Ира''}
print(python & web)            # {''Петя''} — ходят на оба курса
```

## Типичные ошибки
- Обращаться к несуществующему ключу через `d[key]` — KeyError.
- Пытаться получить элемент множества по индексу.

## Практика
Посчитайте, сколько раз встречается каждая буква в введённом тексте, и выведите пять самых частых.

## Итоги
- **Словарь.** `ages = {''Аня'': 13, ''Петя'': 14}`; `ages[''Аня'']` — значение по ключу, `ages[''Оля''] = 12` — добавить.
- **Безопасный доступ и перебор.** `ages.get(''Вася'', 0)` не упадёт при отсутствии ключа.
- **Множество.** `{1, 2, 2, 3}` → `{1, 2, 3}`.

## Вопросы для самопроверки
1. Как получить значение без ошибки, если ключа нет?
2. Что получится из {1, 2, 2, 3}?
3. Что делает оператор & для множеств?', '[{"q": "Как получить значение без ошибки, если ключа нет?", "options": ["d[key]", "d.get(key)", "d.find(key)"], "answer": 1, "explain": "get возвращает None или значение по умолчанию."}, {"q": "Что получится из {1, 2, 2, 3}?", "options": ["{1, 2, 2, 3}", "{1, 2, 3}", "ошибка"], "answer": 1, "explain": "Множество хранит только уникальные элементы."}, {"q": "Что делает оператор & для множеств?", "options": ["Объединение", "Пересечение", "Разность"], "answer": 1, "explain": "& — общие элементы двух множеств."}]'::jsonb),
        ('py', 'Функции', 'Функция — именованный блок кода, который можно вызывать много раз. Функции делают программу короче, понятнее и проще в проверке.

## Объявление
`def greet(name):` — заголовок, тело с отступом. Вызов — `greet(''Аня'')`.

## return
`return` возвращает результат вызывающему коду. Без него функция вернёт None.

## Параметры по умолчанию
`def price(base, discount=0):` — второй аргумент можно не передавать.

## Пример
```python
def average(marks):
    if not marks:
        return 0
    return round(sum(marks) / len(marks), 1)

def grade(avg, passing=60):
    return ''зачёт'' if avg >= passing else ''незачёт''

avg = average([72, 85, 64])
print(avg, grade(avg))        # 73.7 зачёт
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Объявление
- return
- Параметры по умолчанию

## Теория
### Объявление
`def greet(name):` — заголовок, тело с отступом. Вызов — `greet(''Аня'')`.

### return
`return` возвращает результат вызывающему коду. Без него функция вернёт None.

### Параметры по умолчанию
`def price(base, discount=0):` — второй аргумент можно не передавать.

## Подробнее
Переменные внутри функции локальные: они не видны снаружи и не портят переменные программы. Изменять глобальные переменные из функции — плохая практика, лучше передавать данные параметрами и возвращать результат.

Именованные аргументы делают вызов понятным: `grade(avg, passing=70)`. Строка документации (docstring) сразу под заголовком объясняет, что делает функция.

Хорошая функция короткая (до 20–30 строк) и делает одну вещь. Её легко протестировать: `assert average([4, 5]) == 4.5`.

## Разбор примера
```python
def average(marks):
    if not marks:
        return 0
    return round(sum(marks) / len(marks), 1)

def grade(avg, passing=60):
    return ''зачёт'' if avg >= passing else ''незачёт''

avg = average([72, 85, 64])
print(avg, grade(avg))        # 73.7 зачёт
```

## Типичные ошибки
- Печатать результат через print вместо return — его нельзя использовать дальше.
- Изменять список-аргумент по умолчанию `def f(a=[])`.

## Практика
Напишите функции is_even(n), factorial(n) и count_vowels(text) и проверьте каждую тремя вызовами через assert.

## Итоги
- **Объявление.** `def greet(name):` — заголовок, тело с отступом.
- **return.** `return` возвращает результат вызывающему коду.
- **Параметры по умолчанию.** `def price(base, discount=0):` — второй аргумент можно не передавать.

## Вопросы для самопроверки
1. Каким словом объявляют функцию?
2. Что вернёт функция без return?
3. Видна ли локальная переменная функции снаружи?', '[{"q": "Каким словом объявляют функцию?", "options": ["function", "def", "func"], "answer": 1, "explain": "В Python функции объявляют через def."}, {"q": "Что вернёт функция без return?", "options": ["0", "None", "пустую строку"], "answer": 1, "explain": "По умолчанию функция возвращает None."}, {"q": "Видна ли локальная переменная функции снаружи?", "options": ["Да", "Нет", "Только после вызова"], "answer": 1, "explain": "Локальные переменные существуют только внутри функции."}]'::jsonb),
        ('py', 'Модули и пакеты', 'Python славится огромной стандартной библиотекой и сотнями тысяч пакетов. Не нужно писать всё самому — достаточно подключить модуль.

## import
`import math` — подключить модуль, `math.sqrt(16)` — вызвать функцию. `from random import randint` — импортировать конкретное имя.

## Стандартная библиотека
`math`, `random`, `datetime`, `os`, `json`, `csv` доступны сразу после установки Python.

## pip
`pip install requests` скачивает сторонний пакет из PyPI. Список зависимостей проекта хранят в requirements.txt.

## Пример
```python
import random
from datetime import date

dice = random.randint(1, 6)
today = date.today()
print(f''Сегодня {today:%d.%m.%Y}, выпало {dice}'')

# свой модуль: файл helpers.py с функцией average
# from helpers import average
```', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- import
- Стандартная библиотека
- pip

## Теория
### import
`import math` — подключить модуль, `math.sqrt(16)` — вызвать функцию. `from random import randint` — импортировать конкретное имя.

### Стандартная библиотека
`math`, `random`, `datetime`, `os`, `json`, `csv` доступны сразу после установки Python.

### pip
`pip install requests` скачивает сторонний пакет из PyPI. Список зависимостей проекта хранят в requirements.txt.

## Подробнее
Любой ваш .py-файл — тоже модуль. Код, который должен выполняться только при прямом запуске файла, помещают под `if __name__ == ''__main__'':` — тогда при импорте он не запустится.

Виртуальное окружение (`python -m venv .venv`) изолирует пакеты проекта, чтобы разные проекты не конфликтовали версиями.

Документация модулей — docs.python.org. В консоли удобно смотреть справку: `help(math)` или `dir(random)`.

## Разбор примера
```python
import random
from datetime import date

dice = random.randint(1, 6)
today = date.today()
print(f''Сегодня {today:%d.%m.%Y}, выпало {dice}'')

# свой модуль: файл helpers.py с функцией average
# from helpers import average
```

## Типичные ошибки
- Назвать свой файл random.py — он перекроет стандартный модуль.
- Устанавливать пакеты глобально для каждого проекта.

## Практика
Сделайте генератор паролей: модуль random и string, пользователь указывает длину, программа выводит три варианта пароля из букв, цифр и символов.

## Итоги
- **import.** `import math` — подключить модуль, `math.sqrt(16)` — вызвать функцию.
- **Стандартная библиотека.** `math`, `random`, `datetime`, `os`, `json`, `csv` доступны сразу после установки Python.
- **pip.** `pip install requests` скачивает сторонний пакет из PyPI.

## Вопросы для самопроверки
1. Как подключить функцию randint из модуля random?
2. Чем устанавливают сторонние пакеты?
3. Что будет, если назвать свой файл random.py?', '[{"q": "Как подключить функцию randint из модуля random?", "options": ["import randint", "from random import randint", "include random.randint"], "answer": 1, "explain": "from модуль import имя."}, {"q": "Чем устанавливают сторонние пакеты?", "options": ["pip", "npm", "apt"], "answer": 0, "explain": "pip — менеджер пакетов Python."}, {"q": "Что будет, если назвать свой файл random.py?", "options": ["Ничего", "Он перекроет стандартный модуль", "Python не запустится"], "answer": 1, "explain": "Python найдёт ваш файл раньше стандартного."}]'::jsonb),
        ('py', 'Файлы и исключения', 'Программы сохраняют данные в файлы и должны устойчиво переживать ошибки: отсутствующий файл, неверный ввод, обрыв сети.

## Чтение и запись
`with open(''notes.txt'', encoding=''utf-8'') as f:` — файл закроется автоматически. Режимы: ''r'' чтение, ''w'' запись, ''a'' дописывание.

## try/except
Код, который может упасть, помещают в `try`, обработку ошибки — в `except ValueError:`.

## finally и else
`else` выполняется, если ошибки не было, `finally` — всегда, например, для освобождения ресурсов.

## Пример
```python
try:
    age = int(input(''Возраст: ''))
except ValueError:
    print(''Нужно ввести число'')
else:
    with open(''ages.txt'', ''a'', encoding=''utf-8'') as f:
        f.write(f''{age}\n'')
    print(''Сохранено'')
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Чтение и запись
- try/except
- finally и else

## Теория
### Чтение и запись
`with open(''notes.txt'', encoding=''utf-8'') as f:` — файл закроется автоматически. Режимы: ''r'' чтение, ''w'' запись, ''a'' дописывание.

### try/except
Код, который может упасть, помещают в `try`, обработку ошибки — в `except ValueError:`.

### finally и else
`else` выполняется, если ошибки не было, `finally` — всегда, например, для освобождения ресурсов.

## Подробнее
Всегда указывайте `encoding=''utf-8''`: в Windows по умолчанию используется другая кодировка, и русский текст превратится в нечитаемые символы.

Ловите конкретные исключения (ValueError, FileNotFoundError), а не все подряд через голый `except:` — иначе спрячете настоящие ошибки в коде.

Для структурированных данных удобны модули json и csv: `json.dump(data, f, ensure_ascii=False)` сохраняет словари и списки, `json.load(f)` читает обратно.

## Разбор примера
```python
try:
    age = int(input(''Возраст: ''))
except ValueError:
    print(''Нужно ввести число'')
else:
    with open(''ages.txt'', ''a'', encoding=''utf-8'') as f:
        f.write(f''{age}\n'')
    print(''Сохранено'')
```

## Типичные ошибки
- Открыть файл без with и забыть закрыть.
- Голый `except:` скрывает опечатки в коде.

## Практика
Сделайте дневник: программа добавляет запись с датой в файл diary.txt и умеет показывать все записи. Если файла ещё нет — выводит «Записей пока нет».

## Итоги
- **Чтение и запись.** `with open(''notes.txt'', encoding=''utf-8'') as f:` — файл закроется автоматически.
- **try/except.** Код, который может упасть, помещают в `try`, обработку ошибки — в `except ValueError:`.
- **finally и else.** `else` выполняется, если ошибки не было, `finally` — всегда, например, для освобождения ресурсов.

## Вопросы для самопроверки
1. Зачем открывать файл через with?
2. Какой режим дописывает в конец файла?
3. Какое исключение возникает при int(''abc'')?', '[{"q": "Зачем открывать файл через with?", "options": ["Файл закроется автоматически", "Так быстрее", "Иначе нельзя писать"], "answer": 0, "explain": "Менеджер контекста закрывает файл даже при ошибке."}, {"q": "Какой режим дописывает в конец файла?", "options": ["''w''", "''a''", "''r''"], "answer": 1, "explain": "''a'' — append, дописывание."}, {"q": "Какое исключение возникает при int(''abc'')?", "options": ["TypeError", "ValueError", "KeyError"], "answer": 1, "explain": "Неверное значение для преобразования — ValueError."}]'::jsonb),
        ('py', 'Итоговый мини-проект', 'Время собрать всё вместе. Мини-проект показывает, что вы умеете не только решать отдельные задачи, но и делать законченную программу.

## Выбор темы
Примеры: викторина с сохранением рекордов, менеджер задач, конвертер валют, текстовая игра-квест.

## Требования
Функции, списки или словари, ввод с проверкой, сохранение в файл, обработка ошибок.

## План
Опишите, что делает программа → разбейте на функции → пишите по одной, сразу проверяя.

## Пример
```python
def load_scores(path=''scores.json''):
    try:
        with open(path, encoding=''utf-8'') as f:
            return json.load(f)
    except FileNotFoundError:
        return {}

def main():
    scores = load_scores()
    name = input(''Имя игрока: '').strip() or ''Гость''
    ...
if __name__ == ''__main__'':
    main()
```', 5, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Выбор темы
- Требования
- План

## Теория
### Выбор темы
Примеры: викторина с сохранением рекордов, менеджер задач, конвертер валют, текстовая игра-квест.

### Требования
Функции, списки или словари, ввод с проверкой, сохранение в файл, обработка ошибок.

### План
Опишите, что делает программа → разбейте на функции → пишите по одной, сразу проверяя.

## Подробнее
Начните с минимальной работающей версии и улучшайте её по шагам: сначала игра без рекордов, потом сохранение, потом меню.

Проверьте программу «глазами врага»: пустой ввод, буквы вместо чисел, удалённый файл рекордов. Программа не должна падать.

На защите расскажите, какие конструкции использовали и почему, покажите самую интересную функцию и то, что было сложнее всего.

## Разбор примера
```python
def load_scores(path=''scores.json''):
    try:
        with open(path, encoding=''utf-8'') as f:
            return json.load(f)
    except FileNotFoundError:
        return {}

def main():
    scores = load_scores()
    name = input(''Имя игрока: '').strip() or ''Гость''
    ...
if __name__ == ''__main__'':
    main()
```

## Типичные ошибки
- Писать весь код в одной функции на 200 строк.
- Не проверять неверный ввод.

## Практика
Сделайте мини-проект по выбранной теме и подготовьте рассказ о нём на 3–5 минут.

## Итоги
- **Выбор темы.** Примеры: викторина с сохранением рекордов, менеджер задач, конвертер валют, текстовая игра-квест.
- **Требования.** Функции, списки или словари, ввод с проверкой, сохранение в файл, обработка ошибок.
- **План.** Опишите, что делает программа → разбейте на функции → пишите по одной, сразу проверяя.

## Вопросы для самопроверки
1. С чего лучше начинать проект?
2. Зачем if __name__ == ''__main__''?
3. Что должна делать программа при неверном вводе?', '[{"q": "С чего лучше начинать проект?", "options": ["С минимальной работающей версии", "С идеального дизайна", "С самой сложной функции"], "answer": 0, "explain": "Минимальная версия, затем улучшения."}, {"q": "Зачем if __name__ == ''__main__''?", "options": ["Чтобы код не запускался при импорте модуля", "Для ускорения", "Это обязательно в каждом файле"], "answer": 0, "explain": "Блок выполняется только при прямом запуске файла."}, {"q": "Что должна делать программа при неверном вводе?", "options": ["Падать с ошибкой", "Сообщить пользователю и продолжить", "Удалить файлы"], "answer": 1, "explain": "Ошибки ввода обрабатываются понятным сообщением."}]'::jsonb),
        ('py', 'Введение. Установка окружения', 'Python — один из самых популярных языков: на нём пишут сайты, анализируют данные, обучают нейросети и автоматизируют рутину. Начнём с установки и первой программы.

## Установка
Python скачивают с python.org (галочка «Add Python to PATH» обязательна). Код пишем в Thonny, VS Code или PyCharm.

## Первая программа
`print(''Привет, мир!'')` выводит текст на экран. Файл программы имеет расширение `.py`.

## Интерактивный режим
В консоли Python (REPL) можно вводить команды по одной и сразу видеть результат — удобно для экспериментов.

## Пример
```python
print(''Привет, мир!'')
print(2 + 3 * 4)        # 14 — Python соблюдает порядок действий
print(''Мне'', 13, ''лет'')  # несколько значений через пробел
```', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Установка
- Первая программа
- Интерактивный режим

## Теория
### Установка
Python скачивают с python.org (галочка «Add Python to PATH» обязательна). Код пишем в Thonny, VS Code или PyCharm.

### Первая программа
`print(''Привет, мир!'')` выводит текст на экран. Файл программы имеет расширение `.py`.

### Интерактивный режим
В консоли Python (REPL) можно вводить команды по одной и сразу видеть результат — удобно для экспериментов.

## Подробнее
Python — интерпретируемый язык: программа выполняется построчно, и ошибка в 10-й строке не помешает выполнить первые девять. Текст ошибки (traceback) читаем снизу вверх: последняя строка говорит, что случилось, выше — где.

Отступы в Python — часть синтаксиса: блоки кода выделяются четырьмя пробелами, а не фигурными скобками. Хороший редактор ставит их сам.

Комментарии начинаются с `#` и не выполняются. Пишите их, чтобы объяснить «почему», а не пересказывать «что» делает код.

## Разбор примера
```python
print(''Привет, мир!'')
print(2 + 3 * 4)        # 14 — Python соблюдает порядок действий
print(''Мне'', 13, ''лет'')  # несколько значений через пробел
```

## Типичные ошибки
- Забыть кавычки вокруг текста: `print(Привет)`.
- Не поставить галочку PATH при установке.

## Практика
Установите Python и редактор, напишите программу, которая выводит ваше имя, возраст и любимый предмет тремя строками.

## Итоги
- **Установка.** Python скачивают с python.org (галочка «Add Python to PATH» обязательна).
- **Первая программа.** `print(''Привет, мир!'')` выводит текст на экран.
- **Интерактивный режим.** В консоли Python (REPL) можно вводить команды по одной и сразу видеть результат — удобно для экспериментов.

## Вопросы для самопроверки
1. Какая функция выводит текст на экран?
2. Какое расширение у файлов Python?
3. С какого символа начинается комментарий?', '[{"q": "Какая функция выводит текст на экран?", "options": ["input()", "print()", "show()"], "answer": 1, "explain": "print выводит значения в консоль."}, {"q": "Какое расширение у файлов Python?", "options": [".py", ".pt", ".pyt"], "answer": 0, "explain": "Программы на Python сохраняют в файлах .py."}, {"q": "С какого символа начинается комментарий?", "options": ["//", "#", "--"], "answer": 1, "explain": "В Python комментарий начинается с #."}]'::jsonb),
        ('py', 'Условия и циклы', 'Условия позволяют программе принимать решения: выполнять разный код в зависимости от данных.

## Синтаксис
`if условие:` — блок с отступом выполняется, если условие истинно; `elif` — следующая проверка; `else` — во всех остальных случаях.

## Сравнения
`==`, `!=`, `<`, `>`, `<=`, `>=`. Python поддерживает цепочки: `7 <= age <= 10`.

## Логические операторы
`and` — оба условия, `or` — хотя бы одно, `not` — отрицание.

## Пример
```python
score = int(input(''Баллы за тест: ''))
if score >= 90:
    grade = ''отлично''
elif score >= 75:
    grade = ''хорошо''
elif score >= 60:
    grade = ''зачёт''
else:
    grade = ''пересдача''
print(f''Результат: {grade}'')
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Синтаксис
- Сравнения
- Логические операторы

## Теория
### Синтаксис
`if условие:` — блок с отступом выполняется, если условие истинно; `elif` — следующая проверка; `else` — во всех остальных случаях.

### Сравнения
`==`, `!=`, `<`, `>`, `<=`, `>=`. Python поддерживает цепочки: `7 <= age <= 10`.

### Логические операторы
`and` — оба условия, `or` — хотя бы одно, `not` — отрицание.

## Подробнее
Проверки идут сверху вниз, и срабатывает первая истинная — остальные пропускаются. Поэтому порядок важен: если поставить `score >= 60` первым, отличники получат «зачёт».

Пустая строка, ноль, пустой список и None считаются ложными. Поэтому `if name:` — короткий способ проверить, что строка не пустая.

Тернарный оператор записывает простое условие в одну строку: `status = ''взрослый'' if age >= 18 else ''ребёнок''`.

## Разбор примера
```python
score = int(input(''Баллы за тест: ''))
if score >= 90:
    grade = ''отлично''
elif score >= 75:
    grade = ''хорошо''
elif score >= 60:
    grade = ''зачёт''
else:
    grade = ''пересдача''
print(f''Результат: {grade}'')
```

## Типичные ошибки
- Путать `=` (присваивание) и `==` (сравнение).
- Забыть двоеточие или отступ после if.

## Практика
Напишите программу, которая по возрасту определяет группу курса «Вектор»: 7-10, 11-14, 15-17 или 18+, а для возраста меньше 7 сообщает, что курсов пока нет.

## Итоги
- **Синтаксис.** `if условие:` — блок с отступом выполняется, если условие истинно; `elif` — следующая проверка; `else` — во всех остальных случаях.
- **Сравнения.** `==`, `!=`, `<`, `>`, `<=`, `>=`.
- **Логические операторы.** `and` — оба условия, `or` — хотя бы одно, `not` — отрицание.

## Вопросы для самопроверки
1. Какой оператор проверяет равенство?
2. Сколько веток if/elif/else выполнится?
3. Что означает and?', '[{"q": "Какой оператор проверяет равенство?", "options": ["=", "==", "==="], "answer": 1, "explain": "Одно = — присваивание, == — сравнение."}, {"q": "Сколько веток if/elif/else выполнится?", "options": ["Все истинные", "Только первая истинная", "Последняя"], "answer": 1, "explain": "После первой истинной проверки остальные пропускаются."}, {"q": "Что означает and?", "options": ["Хотя бы одно условие", "Оба условия", "Отрицание"], "answer": 1, "explain": "and истинно, только если истинны обе части."}]'::jsonb),
        ('web', 'HTML: структура документа', 'Любая веб-страница — это текстовый файл с разметкой HTML. Браузер читает теги и строит из них дерево элементов, которое потом оформляет CSS и оживляет JavaScript.

## Теги и элементы
Тег — это команда в угловых скобках: `<p>` открывает абзац, `</p>` закрывает. Открывающий тег, содержимое и закрывающий тег вместе называются элементом.

## Каркас страницы
Каждый документ начинается с `<!doctype html>`, затем `<html>`, внутри — `<head>` (служебная информация: кодировка, заголовок вкладки) и `<body>` (всё, что видит пользователь).

## Вложенность
Элементы вкладываются друг в друга как матрёшки. Закрывать их нужно в обратном порядке: сначала внутренний, потом внешний.

## Пример
```html
<!doctype html>
<html lang="ru">
  <head>
    <meta charset="utf-8">
    <title>Моя первая страница</title>
  </head>
  <body>
    <h1>Привет!</h1>
    <p>Это абзац текста.</p>
  </body>
</html>
```', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Теги и элементы
- Каркас страницы
- Вложенность

## Теория
### Теги и элементы
Тег — это команда в угловых скобках: `<p>` открывает абзац, `</p>` закрывает. Открывающий тег, содержимое и закрывающий тег вместе называются элементом.

### Каркас страницы
Каждый документ начинается с `<!doctype html>`, затем `<html>`, внутри — `<head>` (служебная информация: кодировка, заголовок вкладки) и `<body>` (всё, что видит пользователь).

### Вложенность
Элементы вкладываются друг в друга как матрёшки. Закрывать их нужно в обратном порядке: сначала внутренний, потом внешний.

## Подробнее
Атрибуты уточняют поведение элемента: `lang="ru"` подсказывает браузеру и программам чтения с экрана язык страницы, `charset="utf-8"` гарантирует, что русские буквы не превратятся в «кракозябры».

Семантические теги `<header>`, `<main>`, `<nav>`, `<footer>`, `<article>` не меняют внешний вид, но объясняют смысл блоков поисковикам и людям с ограничениями зрения. Хорошая привычка — использовать их с первого проекта.

Проверить разметку можно валидатором W3C: он покажет незакрытые теги и устаревшие атрибуты. В браузере код страницы открывается через «Просмотр кода» (Ctrl+U), а дерево элементов — в инструментах разработчика (F12).

## Разбор примера
```html
<!doctype html>
<html lang="ru">
  <head>
    <meta charset="utf-8">
    <title>Моя первая страница</title>
  </head>
  <body>
    <h1>Привет!</h1>
    <p>Это абзац текста.</p>
  </body>
</html>
```

## Типичные ошибки
- Забыть `<meta charset="utf-8">` — кириллица отображается неправильно.
- Закрывать теги не в том порядке: `<p><b>текст</p></b>`.

## Практика
Создайте файл index.html с каркасом страницы, заголовком первого уровня и двумя абзацами о себе. Откройте его в браузере и посмотрите дерево элементов в инструментах разработчика.

## Итоги
- **Теги и элементы.** Тег — это команда в угловых скобках: `<p>` открывает абзац, `</p>` закрывает.
- **Каркас страницы.** Каждый документ начинается с `<!doctype html>`, затем `<html>`, внутри — `<head>` (служебная информация: кодировка, заголовок вкладки) и `<body>` (всё, что видит пользователь).
- **Вложенность.** Элементы вкладываются друг в друга как матрёшки.

## Вопросы для самопроверки
1. Где находится содержимое, которое видит пользователь?
2. Что делает <meta charset="utf-8">?
3. Как правильно закрыть вложенные теги?', '[{"q": "Где находится содержимое, которое видит пользователь?", "options": ["В <head>", "В <body>", "В <meta>"], "answer": 1, "explain": "В <head> — служебные данные, всё видимое размещается в <body>."}, {"q": "Что делает <meta charset=\"utf-8\">?", "options": ["Задаёт кодировку страницы", "Подключает стили", "Добавляет заголовок вкладки"], "answer": 0, "explain": "Кодировка UTF-8 нужна, чтобы корректно показывались любые символы, включая кириллицу."}, {"q": "Как правильно закрыть вложенные теги?", "options": ["<p><b>текст</p></b>", "<p><b>текст</b></p>", "<p><b>текст</b>"], "answer": 1, "explain": "Сначала закрывается внутренний элемент, затем внешний."}]'::jsonb),
        ('web', 'Текст, ссылки и изображения', 'Большая часть веба — это текст, связанный ссылками, и картинки. На этом уроке разберём, как правильно размечать заголовки, списки, ссылки и изображения.

## Заголовки и абзацы
Заголовки `<h1>`–`<h6>` образуют структуру страницы: один `<h1>` на страницу, дальше по уровням без пропусков. Абзацы — `<p>`.

## Списки
`<ul>` — маркированный список, `<ol>` — нумерованный, пункты внутри — `<li>`.

## Ссылки и картинки
Ссылка: `<a href="адрес">текст</a>`. Картинка: `<img src="файл.jpg" alt="описание">` — тег одиночный, без закрывающей пары.

## Пример
```html
<h2>Что я умею</h2>
<ul>
  <li>Верстать страницы</li>
  <li>Работать с <a href="https://developer.mozilla.org/ru/">MDN</a></li>
</ul>
<img src="photo.jpg" alt="Я на хакатоне" width="320">
```', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Заголовки и абзацы
- Списки
- Ссылки и картинки

## Теория
### Заголовки и абзацы
Заголовки `<h1>`–`<h6>` образуют структуру страницы: один `<h1>` на страницу, дальше по уровням без пропусков. Абзацы — `<p>`.

### Списки
`<ul>` — маркированный список, `<ol>` — нумерованный, пункты внутри — `<li>`.

### Ссылки и картинки
Ссылка: `<a href="адрес">текст</a>`. Картинка: `<img src="файл.jpg" alt="описание">` — тег одиночный, без закрывающей пары.

## Подробнее
Пути бывают абсолютными (`https://site.ru/img/a.png`) и относительными (`img/a.png` — относительно текущего файла). В учебных проектах удобнее относительные: проект можно перенести в любую папку.

Атрибут `alt` обязателен: его зачитывают программы экранного доступа, а если картинка не загрузилась — пользователь увидит текст. Для декоративных изображений пишут `alt=""`.

Чтобы ссылка открылась в новой вкладке, добавляют `target="_blank"` вместе с `rel="noopener"` — это защищает исходную страницу от доступа со стороны открытой.

## Разбор примера
```html
<h2>Что я умею</h2>
<ul>
  <li>Верстать страницы</li>
  <li>Работать с <a href="https://developer.mozilla.org/ru/">MDN</a></li>
</ul>
<img src="photo.jpg" alt="Я на хакатоне" width="320">
```

## Типичные ошибки
- Использовать заголовки ради размера шрифта, а не структуры.
- Оставлять `alt` пустым у информативной картинки.

## Практика
Добавьте на страницу о себе раздел «Мои увлечения» со списком из трёх пунктов, ссылку на любимый сайт и фотографию с понятным alt.

## Итоги
- **Заголовки и абзацы.** Заголовки `<h1>`–`<h6>` образуют структуру страницы: один `<h1>` на страницу, дальше по уровням без пропусков.
- **Списки.** `<ul>` — маркированный список, `<ol>` — нумерованный, пункты внутри — `<li>`.
- **Ссылки и картинки.** Ссылка: `<a href="адрес">текст</a>`.

## Вопросы для самопроверки
1. Какой тег делает нумерованный список?
2. Зачем нужен атрибут alt у картинки?
3. Сколько заголовков <h1> рекомендуют на странице?', '[{"q": "Какой тег делает нумерованный список?", "options": ["<ul>", "<ol>", "<li>"], "answer": 1, "explain": "<ol> — ordered list, нумерованный список."}, {"q": "Зачем нужен атрибут alt у картинки?", "options": ["Задаёт размер", "Описывает изображение текстом", "Делает картинку ссылкой"], "answer": 1, "explain": "alt зачитывается экранными дикторами и показывается, если картинка не загрузилась."}, {"q": "Сколько заголовков <h1> рекомендуют на странице?", "options": ["Один", "Сколько угодно", "Ни одного"], "answer": 0, "explain": "Один <h1> — главный заголовок страницы."}]'::jsonb),
        ('web', 'Таблицы и формы', 'Таблицы нужны для табличных данных — расписаний, прайсов, результатов. Формы — для ввода: регистрация, поиск, обратная связь.

## Строение таблицы
`<table>` содержит строки `<tr>`, в строках — ячейки `<td>` или заголовки `<th>`. Шапку удобно выделять в `<thead>`, данные — в `<tbody>`.

## Поля формы
`<form>` объединяет поля: `<input type="text|email|password|number|checkbox">`, `<select>`, `<textarea>` и кнопку `<button>`.

## Подписи
Каждому полю нужна `<label for="id">` — клик по подписи ставит курсор в поле, а экранный диктор понимает, что вводить.

## Пример
```html
<form action="/signup" method="post">
  <label for="email">Почта</label>
  <input id="email" name="email" type="email" required>
  <label for="age">Возраст</label>
  <input id="age" name="age" type="number" min="7" max="99">
  <button type="submit">Записаться</button>
</form>
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Строение таблицы
- Поля формы
- Подписи

## Теория
### Строение таблицы
`<table>` содержит строки `<tr>`, в строках — ячейки `<td>` или заголовки `<th>`. Шапку удобно выделять в `<thead>`, данные — в `<tbody>`.

### Поля формы
`<form>` объединяет поля: `<input type="text|email|password|number|checkbox">`, `<select>`, `<textarea>` и кнопку `<button>`.

### Подписи
Каждому полю нужна `<label for="id">` — клик по подписи ставит курсор в поле, а экранный диктор понимает, что вводить.

## Подробнее
Атрибут `name` определяет, под каким именем значение уйдёт на сервер. Без него поле вообще не отправится.

Браузер умеет проверять данные сам: `required` — обязательное поле, `type="email"` проверяет наличие @, `min`/`max` ограничивают числа, `pattern` задаёт регулярное выражение. Но серверная проверка всё равно нужна — клиентскую легко обойти.

Таблицы не используют для раскладки страницы: это ломает адаптивность и доступность. Для раскладки есть Flexbox и Grid — их разберём дальше.

## Разбор примера
```html
<form action="/signup" method="post">
  <label for="email">Почта</label>
  <input id="email" name="email" type="email" required>
  <label for="age">Возраст</label>
  <input id="age" name="age" type="number" min="7" max="99">
  <button type="submit">Записаться</button>
</form>
```

## Типичные ошибки
- Поле без `name` — данные не уходят на сервер.
- Верстать таблицами всю страницу вместо табличных данных.

## Практика
Сверстайте форму записи на пробный урок: имя, почта, возраст, выбор направления из списка и согласие с правилами (чекбокс).

## Итоги
- **Строение таблицы.** `<table>` содержит строки `<tr>`, в строках — ячейки `<td>` или заголовки `<th>`.
- **Поля формы.** `<form>` объединяет поля: `<input type="text|email|password|number|checkbox">`, `<select>`, `<textarea>` и кнопку `<button>`.
- **Подписи.** Каждому полю нужна `<label for="id">` — клик по подписи ставит курсор в поле, а экранный диктор понимает, что вводить.

## Вопросы для самопроверки
1. Какой тег задаёт строку таблицы?
2. Что будет с полем без атрибута name при отправке формы?
3. Для чего нужен <label for>?', '[{"q": "Какой тег задаёт строку таблицы?", "options": ["<td>", "<tr>", "<th>"], "answer": 1, "explain": "tr — table row, строка."}, {"q": "Что будет с полем без атрибута name при отправке формы?", "options": ["Отправится с пустым именем", "Не отправится", "Форма не отправится"], "answer": 1, "explain": "Сервер получает только поля с name."}, {"q": "Для чего нужен <label for>?", "options": ["Связывает подпись с полем", "Делает поле обязательным", "Меняет цвет поля"], "answer": 0, "explain": "label связывает текст с полем по id."}]'::jsonb),
        ('web', 'CSS: селекторы и каскад', 'CSS отвечает за внешний вид: цвета, шрифты, отступы, раскладку. Чтобы стили работали предсказуемо, нужно понимать селекторы и правила каскада.

## Подключение стилей
Стили выносят в отдельный файл и подключают в `<head>`: `<link rel="stylesheet" href="style.css">`.

## Селекторы
`p` — по тегу, `.card` — по классу, `#menu` — по id, `nav a` — потомки, `a:hover` — состояние при наведении.

## Каскад и специфичность
Если к элементу применимы несколько правил, побеждает более специфичное (id > класс > тег), а при равенстве — то, что объявлено позже.

## Пример
```css
body { font-family: system-ui, sans-serif; color: #222; }
.card { padding: 16px; border-radius: 12px; background: #f6f7fb; }
.card h3 { margin-top: 0; }
a:hover { text-decoration: underline; }
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Подключение стилей
- Селекторы
- Каскад и специфичность

## Теория
### Подключение стилей
Стили выносят в отдельный файл и подключают в `<head>`: `<link rel="stylesheet" href="style.css">`.

### Селекторы
`p` — по тегу, `.card` — по классу, `#menu` — по id, `nav a` — потомки, `a:hover` — состояние при наведении.

### Каскад и специфичность
Если к элементу применимы несколько правил, побеждает более специфичное (id > класс > тег), а при равенстве — то, что объявлено позже.

## Подробнее
Наследование: часть свойств (цвет, шрифт) переходит от родителя к детям автоматически, поэтому шрифт достаточно задать для `body`. Отступы, рамки и фон не наследуются.

Специфичность считается тройкой чисел: количество id, классов/псевдоклассов и тегов. `#menu a` (1,0,1) сильнее `.nav a.active` (0,2,1). `!important` перебивает всё, но превращает стили в хаос — используйте его только в крайнем случае.

В инструментах разработчика на вкладке Styles видно, какие правила применились, а какие зачёркнуты и почему. Это главный инструмент отладки CSS.

## Разбор примера
```css
body { font-family: system-ui, sans-serif; color: #222; }
.card { padding: 16px; border-radius: 12px; background: #f6f7fb; }
.card h3 { margin-top: 0; }
a:hover { text-decoration: underline; }
```

## Типичные ошибки
- Стилизовать по id — потом сложно переопределить.
- Злоупотреблять `!important`.

## Практика
Оформите страницу о себе: задайте шрифт и цвет текста для body, сделайте карточку раздела с фоном и скруглением, измените цвет ссылок при наведении.

## Итоги
- **Подключение стилей.** Стили выносят в отдельный файл и подключают в `<head>`: `<link rel="stylesheet" href="style.css">`.
- **Селекторы.** `p` — по тегу, `.card` — по классу, `#menu` — по id, `nav a` — потомки, `a:hover` — состояние при наведении.
- **Каскад и специфичность.** Если к элементу применимы несколько правил, побеждает более специфичное (id > класс > тег), а при равенстве — то, что объявлено позже.

## Вопросы для самопроверки
1. Какой селектор выбирает элементы с классом card?
2. Какое правило победит при равной специфичности?
3. Какое свойство наследуется дочерними элементами?', '[{"q": "Какой селектор выбирает элементы с классом card?", "options": ["#card", ".card", "card"], "answer": 1, "explain": "Точка — селектор класса, решётка — id."}, {"q": "Какое правило победит при равной специфичности?", "options": ["Объявленное раньше", "Объявленное позже", "Случайное"], "answer": 1, "explain": "При равенстве применяется последнее правило."}, {"q": "Какое свойство наследуется дочерними элементами?", "options": ["color", "padding", "border"], "answer": 0, "explain": "Цвет текста и шрифт наследуются, отступы и рамки — нет."}]'::jsonb),
        ('web', 'Блочная модель', 'Каждый элемент на странице — прямоугольник. Блочная модель описывает, из чего складывается его размер и как он отталкивает соседей.

## Четыре слоя
Содержимое → внутренний отступ `padding` → рамка `border` → внешний отступ `margin`.

## box-sizing
По умолчанию `width` задаёт ширину только содержимого. С `box-sizing: border-box` ширина включает padding и border — считать проще.

## Блочные и строчные
Блочные элементы (`div`, `p`) занимают всю ширину и начинаются с новой строки, строчные (`span`, `a`) — идут в потоке текста.

## Пример
```css
*, *::before, *::after { box-sizing: border-box; }
.card {
  width: 300px;
  padding: 20px;          /* внутри */
  border: 2px solid #ccd;
  margin: 0 auto 24px;    /* сверху 0, по бокам авто, снизу 24px */
}
```', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Четыре слоя
- box-sizing
- Блочные и строчные

## Теория
### Четыре слоя
Содержимое → внутренний отступ `padding` → рамка `border` → внешний отступ `margin`.

### box-sizing
По умолчанию `width` задаёт ширину только содержимого. С `box-sizing: border-box` ширина включает padding и border — считать проще.

### Блочные и строчные
Блочные элементы (`div`, `p`) занимают всю ширину и начинаются с новой строки, строчные (`span`, `a`) — идут в потоке текста.

## Подробнее
Вертикальные margin соседних блоков схлопываются: из 20px и 30px получится 30px, а не 50px. Это частая причина «непонятных» отступов.

`margin: 0 auto` центрирует блок с заданной шириной по горизонтали. Для вертикального центрирования удобнее Flexbox.

Во вкладке Computed инструментов разработчика блочная модель нарисована схемой: можно навести на каждый слой и увидеть его размер.

## Разбор примера
```css
*, *::before, *::after { box-sizing: border-box; }
.card {
  width: 300px;
  padding: 20px;          /* внутри */
  border: 2px solid #ccd;
  margin: 0 auto 24px;    /* сверху 0, по бокам авто, снизу 24px */
}
```

## Типичные ошибки
- Забыть про border-box и получить ширину больше ожидаемой.
- Удивляться схлопыванию вертикальных отступов.

## Практика
Сделайте три карточки одинаковой ширины 280px с отступами 16px внутри и 24px между ними. Проверьте размеры во вкладке Computed.

## Итоги
- **Четыре слоя.** Содержимое → внутренний отступ `padding` → рамка `border` → внешний отступ `margin`.
- **box-sizing.** По умолчанию `width` задаёт ширину только содержимого.
- **Блочные и строчные.** Блочные элементы (`div`, `p`) занимают всю ширину и начинаются с новой строки, строчные (`span`, `a`) — идут в потоке текста.

## Вопросы для самопроверки
1. Что находится между содержимым и рамкой?
2. Что даёт box-sizing: border-box?
3. Чему равен отступ между блоками с margin-bottom 20px и margin-top 30px?', '[{"q": "Что находится между содержимым и рамкой?", "options": ["margin", "padding", "outline"], "answer": 1, "explain": "padding — внутренний отступ."}, {"q": "Что даёт box-sizing: border-box?", "options": ["Ширина включает padding и border", "Убирает рамку", "Делает элемент строчным"], "answer": 0, "explain": "Так проще рассчитывать размеры."}, {"q": "Чему равен отступ между блоками с margin-bottom 20px и margin-top 30px?", "options": ["50px", "30px", "20px"], "answer": 1, "explain": "Вертикальные отступы схлопываются до большего."}]'::jsonb),
        ('web', 'Flexbox', 'Flexbox — способ раскладывать элементы в строку или столбец, выравнивать их и распределять свободное место. Это основной инструмент для меню, карточек и шапок.

## Контейнер и элементы
`display: flex` у родителя делает его детей flex-элементами. Направление задаёт `flex-direction: row | column`.

## Выравнивание
`justify-content` — вдоль главной оси (start, center, space-between), `align-items` — поперёк (stretch, center).

## Гибкость
`gap` задаёт расстояние между элементами, `flex: 1` позволяет элементу занять свободное место, `flex-wrap: wrap` переносит элементы на новую строку.

## Пример
```css
.header { display: flex; justify-content: space-between; align-items: center; gap: 16px; }
.cards  { display: flex; flex-wrap: wrap; gap: 24px; }
.cards > .card { flex: 1 1 260px; }   /* растёт, сжимается, базовая ширина 260px */
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Контейнер и элементы
- Выравнивание
- Гибкость

## Теория
### Контейнер и элементы
`display: flex` у родителя делает его детей flex-элементами. Направление задаёт `flex-direction: row | column`.

### Выравнивание
`justify-content` — вдоль главной оси (start, center, space-between), `align-items` — поперёк (stretch, center).

### Гибкость
`gap` задаёт расстояние между элементами, `flex: 1` позволяет элементу занять свободное место, `flex-wrap: wrap` переносит элементы на новую строку.

## Подробнее
Главная ось зависит от направления: в `row` — горизонтальная, в `column` — вертикальная. Поэтому `justify-content` в колонке выравнивает по вертикали.

Свойство `flex` — сокращение трёх: `flex-grow` (доля свободного места), `flex-shrink` (насколько можно сжиматься) и `flex-basis` (исходный размер).

Идеальное центрирование: `display:flex; justify-content:center; align-items:center` у родителя — и элемент окажется ровно посередине.

## Разбор примера
```css
.header { display: flex; justify-content: space-between; align-items: center; gap: 16px; }
.cards  { display: flex; flex-wrap: wrap; gap: 24px; }
.cards > .card { flex: 1 1 260px; }   /* растёт, сжимается, базовая ширина 260px */
```

## Типичные ошибки
- Писать `justify-content` у дочернего элемента, а не у контейнера.
- Забыть `flex-wrap` — карточки сжимаются вместо переноса.

## Практика
Сверстайте шапку сайта: логотип слева, меню справа, всё выровнено по центру по вертикали. Ниже — ряд карточек, которые переносятся на узком экране.

## Итоги
- **Контейнер и элементы.** `display: flex` у родителя делает его детей flex-элементами.
- **Выравнивание.** `justify-content` — вдоль главной оси (start, center, space-between), `align-items` — поперёк (stretch, center).
- **Гибкость.** `gap` задаёт расстояние между элементами, `flex: 1` позволяет элементу занять свободное место, `flex-wrap: wrap` переносит элементы на новую строку.

## Вопросы для самопроверки
1. Какое свойство включает Flexbox?
2. Что делает justify-content: space-between?
3. Как разрешить перенос элементов на новую строку?', '[{"q": "Какое свойство включает Flexbox?", "options": ["display: flex", "position: flex", "float: flex"], "answer": 0, "explain": "Flex включается у контейнера через display."}, {"q": "Что делает justify-content: space-between?", "options": ["Сжимает элементы", "Распределяет элементы с равными промежутками до краёв", "Центрирует по вертикали"], "answer": 1, "explain": "Первый у начала, последний у конца, промежутки равные."}, {"q": "Как разрешить перенос элементов на новую строку?", "options": ["flex-wrap: wrap", "flex-direction: wrap", "gap: wrap"], "answer": 0, "explain": "flex-wrap управляет переносом."}]'::jsonb);
    INSERT INTO tmp_materials VALUES
        ('web', 'CSS Grid', 'Grid — двумерная раскладка: строки и колонки сразу. Им удобно строить сетку страницы, галереи и сложные карточки.

## Сетка
`display: grid` и `grid-template-columns` задают колонки: `repeat(3, 1fr)` — три равные колонки.

## Единица fr
`fr` — доля свободного места. `2fr 1fr` — левая колонка вдвое шире правой.

## Адаптивная сетка без медиазапросов
`repeat(auto-fill, minmax(220px, 1fr))` сама подбирает количество колонок под ширину экрана.

## Пример
```css
.gallery {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(220px, 1fr));
  gap: 20px;
}
.page {
  display: grid;
  grid-template-columns: 240px 1fr;
  grid-template-areas: "aside main";
}
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Сетка
- Единица fr
- Адаптивная сетка без медиазапросов

## Теория
### Сетка
`display: grid` и `grid-template-columns` задают колонки: `repeat(3, 1fr)` — три равные колонки.

### Единица fr
`fr` — доля свободного места. `2fr 1fr` — левая колонка вдвое шире правой.

### Адаптивная сетка без медиазапросов
`repeat(auto-fill, minmax(220px, 1fr))` сама подбирает количество колонок под ширину экрана.

## Подробнее
Элемент можно растянуть на несколько ячеек: `grid-column: span 2` или `grid-column: 1 / -1` (от первой до последней линии).

Именованные области `grid-template-areas` делают раскладку наглядной: строки шаблона буквально рисуют страницу словами.

Grid и Flexbox не конкуренты: Grid — для каркаса и двумерных сеток, Flexbox — для выравнивания внутри блоков.

## Разбор примера
```css
.gallery {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(220px, 1fr));
  gap: 20px;
}
.page {
  display: grid;
  grid-template-columns: 240px 1fr;
  grid-template-areas: "aside main";
}
```

## Типичные ошибки
- Путать `auto-fill` и `auto-fit` при малом числе элементов.
- Задавать ширину колонок в пикселях там, где нужна гибкость.

## Практика
Сделайте галерею проектов: карточки автоматически выстраиваются в 1–4 колонки в зависимости от ширины окна.

## Итоги
- **Сетка.** `display: grid` и `grid-template-columns` задают колонки: `repeat(3, 1fr)` — три равные колонки.
- **Единица fr.** `fr` — доля свободного места.
- **Адаптивная сетка без медиазапросов.** `repeat(auto-fill, minmax(220px, 1fr))` сама подбирает количество колонок под ширину экрана.

## Вопросы для самопроверки
1. Что означает 1fr?
2. Как растянуть элемент на две колонки?
3. Чем Grid отличается от Flexbox?', '[{"q": "Что означает 1fr?", "options": ["Один пиксель", "Одна доля свободного места", "Один процент"], "answer": 1, "explain": "fr — fraction, доля."}, {"q": "Как растянуть элемент на две колонки?", "options": ["grid-column: span 2", "colspan: 2", "width: 2fr"], "answer": 0, "explain": "span указывает число ячеек."}, {"q": "Чем Grid отличается от Flexbox?", "options": ["Grid двумерный", "Grid только для текста", "Ничем"], "answer": 0, "explain": "Grid управляет строками и колонками одновременно."}]'::jsonb),
        ('web', 'Адаптивная вёрстка', 'Сайт открывают с телефонов чаще, чем с компьютеров. Адаптивная вёрстка подстраивает страницу под любую ширину экрана.

## Viewport
`<meta name="viewport" content="width=device-width, initial-scale=1">` — без этой строки телефон покажет уменьшенную «настольную» версию.

## Медиазапросы
`@media (max-width: 700px) { ... }` применяет стили только на узких экранах.

## Mobile first
Сначала пишут стили для телефона, а для широких экранов добавляют `@media (min-width: ...)`. Так CSS получается проще.

## Пример
```css
.cards { display: grid; gap: 16px; }
@media (min-width: 700px)  { .cards { grid-template-columns: 1fr 1fr; } }
@media (min-width: 1100px) { .cards { grid-template-columns: repeat(3, 1fr); } }
img { max-width: 100%; height: auto; }
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Viewport
- Медиазапросы
- Mobile first

## Теория
### Viewport
`<meta name="viewport" content="width=device-width, initial-scale=1">` — без этой строки телефон покажет уменьшенную «настольную» версию.

### Медиазапросы
`@media (max-width: 700px) { ... }` применяет стили только на узких экранах.

### Mobile first
Сначала пишут стили для телефона, а для широких экранов добавляют `@media (min-width: ...)`. Так CSS получается проще.

## Подробнее
Относительные единицы помогают адаптивности: `%` — от родителя, `rem` — от размера шрифта страницы, `vw` — от ширины окна. Функция `clamp(1rem, 2.5vw, 2rem)` задаёт размер с нижней и верхней границей.

Картинки с `max-width: 100%` никогда не вылезут за контейнер. Для тяжёлых фото используют `srcset`, чтобы телефон скачивал версию поменьше.

В инструментах разработчика есть режим устройства (Ctrl+Shift+M): можно проверить страницу на ширине iPhone, планшета и т. д.

## Разбор примера
```css
.cards { display: grid; gap: 16px; }
@media (min-width: 700px)  { .cards { grid-template-columns: 1fr 1fr; } }
@media (min-width: 1100px) { .cards { grid-template-columns: repeat(3, 1fr); } }
img { max-width: 100%; height: auto; }
```

## Типичные ошибки
- Забыть meta viewport.
- Фиксированные ширины в пикселях у крупных блоков — горизонтальная прокрутка на телефоне.

## Практика
Сделайте страницу о себе адаптивной: одна колонка на телефоне, две на планшете, три на компьютере. Проверьте в режиме устройства.

## Итоги
- **Viewport.** `<meta name="viewport" content="width=device-width, initial-scale=1">` — без этой строки телефон покажет уменьшенную «настольную» версию.
- **Медиазапросы.** `@media (max-width: 700px) { .
- **Mobile first.** Сначала пишут стили для телефона, а для широких экранов добавляют `@media (min-width: ...)`.

## Вопросы для самопроверки
1. Зачем нужен meta viewport?
2. Что делает @media (min-width: 700px)?
3. Как не дать картинке вылезти за контейнер?', '[{"q": "Зачем нужен meta viewport?", "options": ["Чтобы телефон не масштабировал страницу как настольную", "Для SEO", "Для подключения шрифтов"], "answer": 0, "explain": "Без viewport мобильный браузер покажет уменьшенную версию."}, {"q": "Что делает @media (min-width: 700px)?", "options": ["Применяет стили на экранах от 700px", "Ограничивает ширину страницы", "Скрывает элементы"], "answer": 0, "explain": "Медиазапрос срабатывает при выполнении условия."}, {"q": "Как не дать картинке вылезти за контейнер?", "options": ["max-width: 100%", "width: 100vw", "overflow: none"], "answer": 0, "explain": "max-width ограничивает ширину шириной родителя."}]'::jsonb),
        ('web', 'JavaScript: переменные и типы', 'JavaScript делает страницу интерактивной. Начинаем с основ: как хранить данные и какие они бывают.

## Объявление переменных
`let` — значение можно менять, `const` — нельзя переприсвоить. Устаревший `var` в новом коде не используют.

## Типы данных
Строки `''текст''`, числа `42`, логические `true/false`, `null`, `undefined`, а также объекты и массивы.

## Проверка типа
`typeof x` возвращает тип в виде строки: `''number''`, `''string''`, `''boolean''`, `''object''`.

## Пример
```js
const name = ''Аня'';
let age = 14;
age = age + 1;
console.log(`${name}, тебе ${age} лет`);   // шаблонная строка
console.log(typeof age);                   // "number"
console.log(''5'' + 3, ''5'' * 3);             // "53" и 15
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Объявление переменных
- Типы данных
- Проверка типа

## Теория
### Объявление переменных
`let` — значение можно менять, `const` — нельзя переприсвоить. Устаревший `var` в новом коде не используют.

### Типы данных
Строки `''текст''`, числа `42`, логические `true/false`, `null`, `undefined`, а также объекты и массивы.

### Проверка типа
`typeof x` возвращает тип в виде строки: `''number''`, `''string''`, `''boolean''`, `''object''`.

## Подробнее
JavaScript автоматически приводит типы, и это источник сюрпризов: `''5'' + 3` склеивает строки, а `''5'' * 3` умножает числа. Явное приведение — `Number(''5'')`, `String(5)`.

Сравнивайте через `===` (строгое равенство без приведения типов). `0 == ''''` даёт true, а `0 === ''''` — false.

Код удобно пробовать прямо в консоли браузера (F12 → Console): можно вводить выражения и сразу видеть результат.

## Разбор примера
```js
const name = ''Аня'';
let age = 14;
age = age + 1;
console.log(`${name}, тебе ${age} лет`);   // шаблонная строка
console.log(typeof age);                   // "number"
console.log(''5'' + 3, ''5'' * 3);             // "53" и 15
```

## Типичные ошибки
- Использовать `==` вместо `===`.
- Пытаться переприсвоить `const`.

## Практика
В консоли браузера заведите переменные с вашим именем, возрастом и городом и выведите одну фразу шаблонной строкой.

## Итоги
- **Объявление переменных.** `let` — значение можно менять, `const` — нельзя переприсвоить.
- **Типы данных.** Строки `''текст''`, числа `42`, логические `true/false`, `null`, `undefined`, а также объекты и массивы.
- **Проверка типа.** `typeof x` возвращает тип в виде строки: `''number''`, `''string''`, `''boolean''`, `''object''`.

## Вопросы для самопроверки
1. Какое ключевое слово для переменной, которую нельзя переприсвоить?
2. Что вернёт ''5'' + 3?
3. Какой оператор сравнивает без приведения типов?', '[{"q": "Какое ключевое слово для переменной, которую нельзя переприсвоить?", "options": ["let", "const", "var"], "answer": 1, "explain": "const защищает от переприсвоения."}, {"q": "Что вернёт ''5'' + 3?", "options": ["8", "\"53\"", "Ошибку"], "answer": 1, "explain": "Плюс со строкой склеивает значения."}, {"q": "Какой оператор сравнивает без приведения типов?", "options": ["==", "===", "="], "answer": 1, "explain": "Строгое равенство === сравнивает и тип, и значение."}]'::jsonb),
        ('web', 'Функции и области видимости', 'Функция — именованный кусок кода, который можно вызвать много раз с разными данными. Это главный способ не повторяться.

## Объявление
`function sum(a, b) { return a + b; }` или стрелочная `const sum = (a, b) => a + b;`.

## Параметры и возврат
Параметры — входные данные, `return` — результат. Без return функция возвращает `undefined`.

## Область видимости
Переменные, объявленные внутри функции или блока `{}` через let/const, снаружи не видны.

## Пример
```js
function price(base, discount = 0) {
  const total = base * (1 - discount / 100);
  return Math.round(total);
}
console.log(price(24000, 10));   // 21600
// console.log(total);           // ошибка: total не виден снаружи
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Объявление
- Параметры и возврат
- Область видимости

## Теория
### Объявление
`function sum(a, b) { return a + b; }` или стрелочная `const sum = (a, b) => a + b;`.

### Параметры и возврат
Параметры — входные данные, `return` — результат. Без return функция возвращает `undefined`.

### Область видимости
Переменные, объявленные внутри функции или блока `{}` через let/const, снаружи не видны.

## Подробнее
Параметры по умолчанию (`discount = 0`) избавляют от проверок на undefined.

Замыкание — функция «помнит» переменные места, где была создана. Например, счётчик: `function counter(){ let n = 0; return () => ++n; }` — каждый вызов возвращённой функции увеличивает свой n.

Хорошая функция делает одну вещь и называется глаголом: `formatPrice`, `validateEmail`, `renderCard`.

## Разбор примера
```js
function price(base, discount = 0) {
  const total = base * (1 - discount / 100);
  return Math.round(total);
}
console.log(price(24000, 10));   // 21600
// console.log(total);           // ошибка: total не виден снаружи
```

## Типичные ошибки
- Забыть `return` и получить undefined.
- Пытаться использовать переменную вне её блока.

## Практика
Напишите функцию, которая принимает возраст и возвращает подходящую группу курса: «7-10», «11-14», «15-17» или «18+».

## Итоги
- **Объявление.** `function sum(a, b) { return a + b; }` или стрелочная `const sum = (a, b) => a + b;`.
- **Параметры и возврат.** Параметры — входные данные, `return` — результат.
- **Область видимости.** Переменные, объявленные внутри функции или блока `{}` через let/const, снаружи не видны.

## Вопросы для самопроверки
1. Что вернёт функция без return?
2. Где видна переменная, объявленная через let внутри функции?
3. Как записать стрелочную функцию удвоения?', '[{"q": "Что вернёт функция без return?", "options": ["0", "undefined", "null"], "answer": 1, "explain": "Без return результат — undefined."}, {"q": "Где видна переменная, объявленная через let внутри функции?", "options": ["Везде", "Только внутри функции", "Только в следующей функции"], "answer": 1, "explain": "let/const имеют блочную область видимости."}, {"q": "Как записать стрелочную функцию удвоения?", "options": ["x => x * 2", "function => x * 2", "x -> x * 2"], "answer": 0, "explain": "Стрелочная функция: параметры => выражение."}]'::jsonb),
        ('web', 'DOM и события', 'DOM — это дерево элементов страницы, доступное из JavaScript. Через него можно находить элементы, менять их и реагировать на действия пользователя.

## Поиск элементов
`document.querySelector(''.card'')` — первый подходящий элемент, `querySelectorAll` — все.

## Изменение
`el.textContent = ''Текст''`, `el.classList.add(''active'')`, `el.setAttribute(''href'', ''/'')`, создание — `document.createElement(''li'')`.

## События
`btn.addEventListener(''click'', handler)` — функция вызывается при клике. Популярные события: click, input, submit, keydown.

## Пример
```js
const btn = document.querySelector(''#like'');
const counter = document.querySelector(''#count'');
let likes = 0;
btn.addEventListener(''click'', () => {
  likes += 1;
  counter.textContent = likes;
  btn.classList.toggle(''liked'', likes > 0);
});
```', 8, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Поиск элементов
- Изменение
- События

## Теория
### Поиск элементов
`document.querySelector(''.card'')` — первый подходящий элемент, `querySelectorAll` — все.

### Изменение
`el.textContent = ''Текст''`, `el.classList.add(''active'')`, `el.setAttribute(''href'', ''/'')`, создание — `document.createElement(''li'')`.

### События
`btn.addEventListener(''click'', handler)` — функция вызывается при клике. Популярные события: click, input, submit, keydown.

## Подробнее
Скрипт, обращающийся к элементам, подключают в конце `<body>` или с атрибутом `defer` — иначе элементы ещё не созданы.

Для пользовательского текста используйте `textContent`, а не `innerHTML`: innerHTML выполнит разметку, и злоумышленник может внедрить свой код (XSS).

Делегирование событий: вместо обработчика на каждой кнопке вешают один на общий контейнер и проверяют `event.target.closest(''button'')`. Это работает и для элементов, добавленных позже.

## Разбор примера
```js
const btn = document.querySelector(''#like'');
const counter = document.querySelector(''#count'');
let likes = 0;
btn.addEventListener(''click'', () => {
  likes += 1;
  counter.textContent = likes;
  btn.classList.toggle(''liked'', likes > 0);
});
```

## Типичные ошибки
- Искать элементы до их появления в DOM.
- Вставлять пользовательский ввод через innerHTML.

## Практика
Сделайте список дел: поле ввода, кнопка «Добавить» и список. Новые пункты добавляются через createElement, клик по пункту отмечает его выполненным.

## Итоги
- **Поиск элементов.** `document.querySelector(''.card'')` — первый подходящий элемент, `querySelectorAll` — все.
- **Изменение.** `el.textContent = ''Текст''`, `el.classList.add(''active'')`, `el.setAttribute(''href'', ''/'')`, создание — `document.createElement(''li'')`.
- **События.** `btn.addEventListener(''click'', handler)` — функция вызывается при клике.

## Вопросы для самопроверки
1. Что вернёт document.querySelector(''.card'')?
2. Как безопасно вставить текст от пользователя?
3. Каким методом подписаться на событие?', '[{"q": "Что вернёт document.querySelector(''.card'')?", "options": ["Все элементы с классом card", "Первый элемент с классом card", "Количество элементов"], "answer": 1, "explain": "querySelector возвращает первый найденный элемент."}, {"q": "Как безопасно вставить текст от пользователя?", "options": ["innerHTML", "textContent", "outerHTML"], "answer": 1, "explain": "textContent не интерпретирует HTML."}, {"q": "Каким методом подписаться на событие?", "options": ["addEventListener", "onEvent", "listen"], "answer": 0, "explain": "addEventListener(тип, обработчик)."}]'::jsonb),
        ('web', 'Массивы и объекты', 'Почти любые данные в программе — это списки (массивы) и записи с полями (объекты). Научимся их создавать и обрабатывать.

## Массивы
`const marks = [5, 4, 5]`; доступ по индексу `marks[0]`, длина `marks.length`, добавление `marks.push(3)`.

## Объекты
`const user = { name: ''Аня'', age: 14 }`; доступ `user.name` или `user[''name'']`.

## Перебор и преобразование
`map` — преобразовать каждый элемент, `filter` — отобрать, `reduce` — свернуть в одно значение, `find` — найти первый.

## Пример
```js
const courses = [
  { title: ''Python'', price: 15000 },
  { title: ''Веб-разработка'', price: 24000 },
];
const cheap = courses.filter(c => c.price < 20000).map(c => c.title);
const total = courses.reduce((sum, c) => sum + c.price, 0);
console.log(cheap, total);   // ["Python"] 39000
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Массивы
- Объекты
- Перебор и преобразование

## Теория
### Массивы
`const marks = [5, 4, 5]`; доступ по индексу `marks[0]`, длина `marks.length`, добавление `marks.push(3)`.

### Объекты
`const user = { name: ''Аня'', age: 14 }`; доступ `user.name` или `user[''name'']`.

### Перебор и преобразование
`map` — преобразовать каждый элемент, `filter` — отобрать, `reduce` — свернуть в одно значение, `find` — найти первый.

## Подробнее
Массивы и объекты передаются по ссылке: `const b = a` не копирует массив, а даёт второе имя тому же. Копия — `[...a]` или `{...obj}`.

Деструктуризация сокращает код: `const { title, price } = course;`, `const [first, second] = marks;`.

JSON — текстовый формат тех же массивов и объектов. `JSON.stringify(obj)` превращает объект в строку, `JSON.parse(str)` — обратно.

## Разбор примера
```js
const courses = [
  { title: ''Python'', price: 15000 },
  { title: ''Веб-разработка'', price: 24000 },
];
const cheap = courses.filter(c => c.price < 20000).map(c => c.title);
const total = courses.reduce((sum, c) => sum + c.price, 0);
console.log(cheap, total);   // ["Python"] 39000
```

## Типичные ошибки
- Думать, что `const b = a` создаёт копию.
- Путать индекс и номер: первый элемент — `[0]`.

## Практика
Есть массив учеников с оценками. Найдите средний балл, список отличников (≥ 4.5) и ученика с максимальным баллом.

## Итоги
- **Массивы.** `const marks = [5, 4, 5]`; доступ по индексу `marks[0]`, длина `marks.length`, добавление `marks.push(3)`.
- **Объекты.** `const user = { name: ''Аня'', age: 14 }`; доступ `user.name` или `user[''name'']`.
- **Перебор и преобразование.** `map` — преобразовать каждый элемент, `filter` — отобрать, `reduce` — свернуть в одно значение, `find` — найти первый.

## Вопросы для самопроверки
1. Какой индекс у первого элемента массива?
2. Какой метод отбирает элементы по условию?
3. Как обратиться к полю name объекта user?', '[{"q": "Какой индекс у первого элемента массива?", "options": ["0", "1", "-1"], "answer": 0, "explain": "Индексация начинается с нуля."}, {"q": "Какой метод отбирает элементы по условию?", "options": ["map", "filter", "push"], "answer": 1, "explain": "filter возвращает элементы, для которых условие истинно."}, {"q": "Как обратиться к полю name объекта user?", "options": ["user.name", "user->name", "user(name)"], "answer": 0, "explain": "Через точку или квадратные скобки."}]'::jsonb),
        ('web', 'Fetch и JSON', 'Современные сайты получают данные с сервера без перезагрузки страницы. Для этого есть функция fetch и формат JSON.

## Запрос
`fetch(url)` отправляет HTTP-запрос и возвращает Promise — обещание результата в будущем.

## async/await
`const res = await fetch(url); const data = await res.json();` — читается как обычный последовательный код.

## Ошибки
Проверяйте `res.ok` и оборачивайте запрос в `try/catch`: сеть может пропасть, сервер — вернуть 404 или 500.

## Пример
```js
async function loadCourses() {
  try {
    const res = await fetch(''/api/v1/catalog'');
    if (!res.ok) throw new Error(''Сервер ответил '' + res.status);
    const courses = await res.json();
    render(courses);
  } catch (e) {
    showError(''Не удалось загрузить курсы: '' + e.message);
  }
}
```', 8, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Запрос
- async/await
- Ошибки

## Теория
### Запрос
`fetch(url)` отправляет HTTP-запрос и возвращает Promise — обещание результата в будущем.

### async/await
`const res = await fetch(url); const data = await res.json();` — читается как обычный последовательный код.

### Ошибки
Проверяйте `res.ok` и оборачивайте запрос в `try/catch`: сеть может пропасть, сервер — вернуть 404 или 500.

## Подробнее
HTTP-методы: GET — получить, POST — создать, PUT/PATCH — изменить, DELETE — удалить. Для POST тело передают так: `fetch(url, { method: ''POST'', headers: {''Content-Type'': ''application/json''}, body: JSON.stringify(data) })`.

Пока данные грузятся, показывайте пользователю состояние загрузки, а при ошибке — понятное сообщение и кнопку «Повторить».

Браузер не даст запросить чужой домен без разрешения сервера (политика CORS). Во вкладке Network инструментов разработчика видно каждый запрос, его статус и ответ.

## Разбор примера
```js
async function loadCourses() {
  try {
    const res = await fetch(''/api/v1/catalog'');
    if (!res.ok) throw new Error(''Сервер ответил '' + res.status);
    const courses = await res.json();
    render(courses);
  } catch (e) {
    showError(''Не удалось загрузить курсы: '' + e.message);
  }
}
```

## Типичные ошибки
- Забыть `await` перед `res.json()`.
- Не обрабатывать ошибки сети.

## Практика
Загрузите список курсов из открытого API школы и выведите карточки с названием и ценой. Покажите сообщение, если запрос не удался.

## Итоги
- **Запрос.** `fetch(url)` отправляет HTTP-запрос и возвращает Promise — обещание результата в будущем.
- **async/await.** `const res = await fetch(url); const data = await res.json();` — читается как обычный последовательный код.
- **Ошибки.** Проверяйте `res.ok` и оборачивайте запрос в `try/catch`: сеть может пропасть, сервер — вернуть 404 или 500.

## Вопросы для самопроверки
1. Что возвращает fetch?
2. Как превратить ответ сервера в объект?
3. Что проверяет res.ok?', '[{"q": "Что возвращает fetch?", "options": ["Готовые данные", "Promise", "Строку JSON"], "answer": 1, "explain": "fetch асинхронный и возвращает Promise."}, {"q": "Как превратить ответ сервера в объект?", "options": ["await res.json()", "JSON.stringify(res)", "res.text"], "answer": 0, "explain": "Метод json() разбирает тело ответа."}, {"q": "Что проверяет res.ok?", "options": ["Что статус ответа 200–299", "Что есть интернет", "Что JSON корректен"], "answer": 0, "explain": "ok = успешный HTTP-статус."}]'::jsonb),
        ('web', 'Модули и сборка проекта', 'Когда кода становится много, его делят на модули: каждый файл отвечает за свою часть. Это упрощает поддержку и совместную работу.

## ES-модули
`export function render(){}` в одном файле и `import { render } from ''./render.js''` в другом. Подключение: `<script type="module" src="main.js">`.

## npm
Менеджер пакетов: `npm init` создаёт package.json, `npm install имя` скачивает библиотеку в node_modules.

## Сборщик
Vite или webpack собирают модули в оптимизированные файлы, запускают dev-сервер с автообновлением.

## Пример
```js
// api.js
export async function getCourses() {
  const res = await fetch(''/api/v1/catalog'');
  return res.json();
}
// main.js
import { getCourses } from ''./api.js'';
getCourses().then(list => console.log(list.length));
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- ES-модули
- npm
- Сборщик

## Теория
### ES-модули
`export function render(){}` в одном файле и `import { render } from ''./render.js''` в другом. Подключение: `<script type="module" src="main.js">`.

### npm
Менеджер пакетов: `npm init` создаёт package.json, `npm install имя` скачивает библиотеку в node_modules.

### Сборщик
Vite или webpack собирают модули в оптимизированные файлы, запускают dev-сервер с автообновлением.

## Подробнее
Экспорт по умолчанию: `export default function App(){}` и импорт без фигурных скобок `import App from ''./App.js''`. В одном файле — один default.

Папку node_modules никогда не коммитят в git: её восстанавливает `npm install` по package.json и package-lock.json.

Команды проекта описывают в разделе scripts файла package.json: `npm run dev` — разработка, `npm run build` — сборка для публикации.

## Разбор примера
```js
// api.js
export async function getCourses() {
  const res = await fetch(''/api/v1/catalog'');
  return res.json();
}
// main.js
import { getCourses } from ''./api.js'';
getCourses().then(list => console.log(list.length));
```

## Типичные ошибки
- Открывать модульный проект двойным кликом по файлу — модули работают только через сервер.
- Коммитить node_modules.

## Практика
Разделите список дел на модули: storage.js (сохранение в localStorage), view.js (отрисовка) и main.js. Запустите проект через Vite.

## Итоги
- **ES-модули.** `export function render(){}` в одном файле и `import { render } from ''./render.js''` в другом.
- **npm.** Менеджер пакетов: `npm init` создаёт package.json, `npm install имя` скачивает библиотеку в node_modules.
- **Сборщик.** Vite или webpack собирают модули в оптимизированные файлы, запускают dev-сервер с автообновлением.

## Вопросы для самопроверки
1. Как подключить скрипт-модуль?
2. Где описываются зависимости проекта?
3. Нужно ли коммитить node_modules?', '[{"q": "Как подключить скрипт-модуль?", "options": ["<script type=\"module\">", "<script module>", "<module>"], "answer": 0, "explain": "Атрибут type=\"module\" включает ES-модули."}, {"q": "Где описываются зависимости проекта?", "options": ["package.json", "index.html", "node_modules/list"], "answer": 0, "explain": "package.json хранит список зависимостей и скрипты."}, {"q": "Нужно ли коммитить node_modules?", "options": ["Да", "Нет", "Только при деплое"], "answer": 1, "explain": "Папка восстанавливается командой npm install."}]'::jsonb),
        ('web', 'Доступность и SEO', 'Хороший сайт удобен всем — в том числе людям с нарушениями зрения и тем, кто пользуется только клавиатурой. И его должны находить поисковики.

## Семантика
Правильные теги (`button`, `nav`, `main`, заголовки по порядку) — основа и доступности, и SEO.

## Клавиатура и контраст
Всё должно работать с клавиатуры (Tab, Enter), фокус — быть видимым, контраст текста — не ниже 4.5:1.

## Мета-данные
`<title>` и `<meta name="description">` — то, что человек видит в выдаче поисковика.

## Пример
```html
<title>Курсы веб-разработки для подростков — «Вектор»</title>
<meta name="description" content="Онлайн-курс HTML, CSS и JavaScript для 15–17 лет с проектом в портфолио.">
<button type="button" aria-expanded="false" aria-controls="menu">Меню</button>
```', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Семантика
- Клавиатура и контраст
- Мета-данные

## Теория
### Семантика
Правильные теги (`button`, `nav`, `main`, заголовки по порядку) — основа и доступности, и SEO.

### Клавиатура и контраст
Всё должно работать с клавиатуры (Tab, Enter), фокус — быть видимым, контраст текста — не ниже 4.5:1.

### Мета-данные
`<title>` и `<meta name="description">` — то, что человек видит в выдаче поисковика.

## Подробнее
Кнопки делайте тегом `button`, а не `div` с обработчиком клика: кнопка сама получает фокус, реагирует на Enter и объявляется экранным диктором.

Атрибуты ARIA (`aria-label`, `aria-expanded`) дополняют семантику там, где тегов не хватает, но не заменяют её.

Lighthouse в Chrome проверяет доступность, производительность и SEO и выдаёт список конкретных исправлений с приоритетами.

## Разбор примера
```html
<title>Курсы веб-разработки для подростков — «Вектор»</title>
<meta name="description" content="Онлайн-курс HTML, CSS и JavaScript для 15–17 лет с проектом в портфолио.">
<button type="button" aria-expanded="false" aria-controls="menu">Меню</button>
```

## Типичные ошибки
- Кнопка из `div` без поддержки клавиатуры.
- Светло-серый текст на белом фоне.

## Практика
Прогоните свой проект через Lighthouse и исправьте минимум три замечания по доступности.

## Итоги
- **Семантика.** Правильные теги (`button`, `nav`, `main`, заголовки по порядку) — основа и доступности, и SEO.
- **Клавиатура и контраст.** Всё должно работать с клавиатуры (Tab, Enter), фокус — быть видимым, контраст текста — не ниже 4.5:1.
- **Мета-данные.** `<title>` и `<meta name="description">` — то, что человек видит в выдаче поисковика.

## Вопросы для самопроверки
1. Какой минимальный контраст текста рекомендуют?
2. Что показывает поисковик под заголовком сайта?
3. Почему кнопку лучше делать тегом button?', '[{"q": "Какой минимальный контраст текста рекомендуют?", "options": ["2:1", "4.5:1", "10:1"], "answer": 1, "explain": "4.5:1 — требование WCAG для обычного текста."}, {"q": "Что показывает поисковик под заголовком сайта?", "options": ["meta description", "alt картинки", "h6"], "answer": 0, "explain": "Описание страницы берётся из meta description."}, {"q": "Почему кнопку лучше делать тегом button?", "options": ["Она доступна с клавиатуры и для экранных дикторов", "Она красивее", "Так быстрее грузится"], "answer": 0, "explain": "Семантический элемент даёт доступность из коробки."}]'::jsonb),
        ('web', 'Защита проекта', 'Финальный урок: вы показываете собственный сайт. Важно не только сделать проект, но и понятно рассказать о нём.

## Структура выступления
Задача → решение → демонстрация → что было сложно → что улучшить. 5–7 минут.

## Портфолио
Код на GitHub с README: описание, скриншот, как запустить. Сайт — опубликован на GitHub Pages или Netlify.

## Критерии оценки
Адаптивность, чистота кода, доступность, работа с API, оформление репозитория.

## Пример
```text
README.md
# Трекер привычек
Одностраничное приложение на HTML, CSS и JavaScript.
- Адаптивная вёрстка (Grid + Flexbox)
- Данные сохраняются в localStorage
- Погода подгружается из открытого API
Демо: https://username.github.io/habits
```', 5, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Структура выступления
- Портфолио
- Критерии оценки

## Теория
### Структура выступления
Задача → решение → демонстрация → что было сложно → что улучшить. 5–7 минут.

### Портфолио
Код на GitHub с README: описание, скриншот, как запустить. Сайт — опубликован на GitHub Pages или Netlify.

### Критерии оценки
Адаптивность, чистота кода, доступность, работа с API, оформление репозитория.

## Подробнее
Перед защитой проверьте сайт на телефоне, в другом браузере и с выключенным интернетом (если есть загрузка данных — что увидит пользователь?).

Отвечая на вопросы, честно говорите, что не успели или чего не знаете, и как бы это решали. Это ценится выше, чем попытка выкрутиться.

После курса продолжайте: добавьте проект в резюме, попробуйте фреймворк (React, Vue) или бэкенд (Node.js, Python).

## Разбор примера
```text
README.md
# Трекер привычек
Одностраничное приложение на HTML, CSS и JavaScript.
- Адаптивная вёрстка (Grid + Flexbox)
- Данные сохраняются в localStorage
- Погода подгружается из открытого API
Демо: https://username.github.io/habits
```

## Типичные ошибки
- Показывать проект без подготовки — долго ищете нужный экран.
- Пустой README в репозитории.

## Практика
Подготовьте README и 5-минутное выступление о проекте по структуре «задача → решение → демо → сложности → планы».

## Итоги
- **Структура выступления.** Задача → решение → демонстрация → что было сложно → что улучшить.
- **Портфолио.** Код на GitHub с README: описание, скриншот, как запустить.
- **Критерии оценки.** Адаптивность, чистота кода, доступность, работа с API, оформление репозитория.

## Вопросы для самопроверки
1. Что обязательно должно быть в README проекта?
2. Где можно бесплатно опубликовать статичный сайт?
3. Сколько длится выступление на защите?', '[{"q": "Что обязательно должно быть в README проекта?", "options": ["Описание и как запустить", "Список одноклассников", "Пароли"], "answer": 0, "explain": "README объясняет, что это за проект и как его запустить."}, {"q": "Где можно бесплатно опубликовать статичный сайт?", "options": ["GitHub Pages", "В package.json", "В node_modules"], "answer": 0, "explain": "GitHub Pages и Netlify бесплатно публикуют статичные сайты."}, {"q": "Сколько длится выступление на защите?", "options": ["1 минуту", "5–7 минут", "45 минут"], "answer": 1, "explain": "Короткое структурированное выступление 5–7 минут."}]'::jsonb),
        ('math', 'Числа и вычисления', 'Задания на вычисления открывают ОГЭ и дают лёгкие баллы — если не ошибаться в порядке действий и дробях.

## Порядок действий
Скобки → степени → умножение и деление слева направо → сложение и вычитание.

## Дроби
Сложение — через общий знаменатель, умножение — числитель на числитель, знаменатель на знаменатель, деление — умножение на перевёрнутую дробь.

## Десятичные и проценты
1 % = 0,01. Найти 15 % от 240: 240 · 0,15 = 36.

## Пример
**Пример.** Вычислите `(3/4 − 1/6) · 12/7`.

1. Общий знаменатель 12: `9/12 − 2/12 = 7/12`.
2. `7/12 · 12/7 = 1`.

**Ответ:** 1.', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Порядок действий
- Дроби
- Десятичные и проценты

## Теория
### Порядок действий
Скобки → степени → умножение и деление слева направо → сложение и вычитание.

### Дроби
Сложение — через общий знаменатель, умножение — числитель на числитель, знаменатель на знаменатель, деление — умножение на перевёрнутую дробь.

### Десятичные и проценты
1 % = 0,01. Найти 15 % от 240: 240 · 0,15 = 36.

## Подробнее
Перед вычислением полезно прикинуть порядок ответа: если в задании дроби около единицы, а получилось 340 — где-то ошибка.

Смешанные числа перед умножением и делением переводят в неправильные дроби: `2 1/3 = 7/3`. Сокращайте до умножения — числа останутся маленькими.

Признаки делимости ускоряют сокращение: на 3 — сумма цифр делится на 3, на 4 — две последние цифры образуют число, делящееся на 4, на 9 — сумма цифр делится на 9.

## Разбор примера
**Пример.** Вычислите `(3/4 − 1/6) · 12/7`.

1. Общий знаменатель 12: `9/12 − 2/12 = 7/12`.
2. `7/12 · 12/7 = 1`.

**Ответ:** 1.

## Типичные ошибки
- Складывать числители и знаменатели: 1/2 + 1/3 ≠ 2/5.
- Нарушать порядок действий при отрицательных числах.

## Практика
Решите задания 1–8 тренировочного листа без калькулятора, затем проверьте себя по ответам.

## Итоги
- **Порядок действий.** Скобки → степени → умножение и деление слева направо → сложение и вычитание.
- **Дроби.** Сложение — через общий знаменатель, умножение — числитель на числитель, знаменатель на знаменатель, деление — умножение на перевёрнутую дробь.
- **Десятичные и проценты.** 1 % = 0,01.

## Вопросы для самопроверки
1. Чему равно 1/2 + 1/3?
2. Сколько будет 20 % от 150?
3. Что выполняется раньше: умножение или сложение?', '[{"q": "Чему равно 1/2 + 1/3?", "options": ["2/5", "5/6", "1/6"], "answer": 1, "explain": "Общий знаменатель 6: 3/6 + 2/6 = 5/6."}, {"q": "Сколько будет 20 % от 150?", "options": ["30", "20", "75"], "answer": 0, "explain": "150 · 0,2 = 30."}, {"q": "Что выполняется раньше: умножение или сложение?", "options": ["Сложение", "Умножение", "Слева направо"], "answer": 1, "explain": "Умножение и деление выполняются раньше сложения."}]'::jsonb),
        ('math', 'Алгебраические выражения', 'Упрощение выражений — фундамент всей алгебры: без него не решить ни уравнение, ни задачу на функции.

## Раскрытие скобок
`a(b + c) = ab + ac`. Минус перед скобкой меняет знаки всех слагаемых внутри.

## Формулы сокращённого умножения
`(a ± b)² = a² ± 2ab + b²`, `a² − b² = (a − b)(a + b)`.

## Степени
`aᵐ · aⁿ = aᵐ⁺ⁿ`, `aᵐ : aⁿ = aᵐ⁻ⁿ`, `(aᵐ)ⁿ = aᵐⁿ`, `a⁰ = 1`.

## Пример
**Пример.** Упростите `(x + 3)² − (x − 3)²`.

`(x² + 6x + 9) − (x² − 6x + 9) = 12x`.

Или быстрее как разность квадратов: `((x+3) − (x−3))((x+3) + (x−3)) = 6 · 2x = 12x`.', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Раскрытие скобок
- Формулы сокращённого умножения
- Степени

## Теория
### Раскрытие скобок
`a(b + c) = ab + ac`. Минус перед скобкой меняет знаки всех слагаемых внутри.

### Формулы сокращённого умножения
`(a ± b)² = a² ± 2ab + b²`, `a² − b² = (a − b)(a + b)`.

### Степени
`aᵐ · aⁿ = aᵐ⁺ⁿ`, `aᵐ : aⁿ = aᵐ⁻ⁿ`, `(aᵐ)ⁿ = aᵐⁿ`, `a⁰ = 1`.

## Подробнее
Вынесение общего множителя — обратная операция к раскрытию скобок: `6x² − 9x = 3x(2x − 3)`. С него всегда начинают разложение на множители.

Сокращение алгебраических дробей возможно только для множителей: в `(x² − 9)/(x − 3)` сначала раскладываем числитель `(x − 3)(x + 3)`, затем сокращаем — получаем `x + 3` при `x ≠ 3`.

Проверить упрощение просто: подставьте любое число (например, x = 2) в исходное и полученное выражения — значения должны совпасть.

## Разбор примера
**Пример.** Упростите `(x + 3)² − (x − 3)²`.

`(x² + 6x + 9) − (x² − 6x + 9) = 12x`.

Или быстрее как разность квадратов: `((x+3) − (x−3))((x+3) + (x−3)) = 6 · 2x = 12x`.

## Типичные ошибки
- Забыть удвоенное произведение: (a + b)² ≠ a² + b².
- Сокращать слагаемые, а не множители.

## Практика
Упростите 10 выражений из листа, каждое проверьте подстановкой x = 2.

## Итоги
- **Раскрытие скобок.** `a(b + c) = ab + ac`.
- **Формулы сокращённого умножения.** `(a ± b)² = a² ± 2ab + b²`, `a² − b² = (a − b)(a + b)`.
- **Степени.** `aᵐ · aⁿ = aᵐ⁺ⁿ`, `aᵐ : aⁿ = aᵐ⁻ⁿ`, `(aᵐ)ⁿ = aᵐⁿ`, `a⁰ = 1`.

## Вопросы для самопроверки
1. Чему равно (a + b)²?
2. Чему равно a³ · a⁴?
3. Как разложить x² − 16?', '[{"q": "Чему равно (a + b)²?", "options": ["a² + b²", "a² + 2ab + b²", "2a + 2b"], "answer": 1, "explain": "Квадрат суммы содержит удвоенное произведение."}, {"q": "Чему равно a³ · a⁴?", "options": ["a⁷", "a¹²", "2a⁷"], "answer": 0, "explain": "При умножении степени с одинаковым основанием складываются."}, {"q": "Как разложить x² − 16?", "options": ["(x − 4)²", "(x − 4)(x + 4)", "(x − 8)(x + 2)"], "answer": 1, "explain": "Разность квадратов."}]'::jsonb),
        ('math', 'Линейные уравнения', 'Линейное уравнение `ax + b = 0` — самое простое, но встречается почти в каждой задаче ОГЭ.

## Алгоритм
Раскрыть скобки → перенести слагаемые с x влево, числа вправо (меняя знак) → привести подобные → разделить на коэффициент.

## Особые случаи
`0 · x = 5` — нет корней, `0 · x = 0` — любое число.

## Дроби
Если есть знаменатели — умножьте обе части на их общий знаменатель.

## Пример
**Пример.** `3(x − 2) = x + 4`

`3x − 6 = x + 4` → `3x − x = 4 + 6` → `2x = 10` → `x = 5`.

Проверка: `3 · 3 = 9`, `5 + 4 = 9`. ✓', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Алгоритм
- Особые случаи
- Дроби

## Теория
### Алгоритм
Раскрыть скобки → перенести слагаемые с x влево, числа вправо (меняя знак) → привести подобные → разделить на коэффициент.

### Особые случаи
`0 · x = 5` — нет корней, `0 · x = 0` — любое число.

### Дроби
Если есть знаменатели — умножьте обе части на их общий знаменатель.

## Подробнее
Каждое преобразование должно сохранять равенство: что делаем с левой частью, то и с правой. Перенос слагаемого — это прибавление противоположного числа к обеим частям.

Текстовые задачи сводятся к линейным уравнениям: обозначьте неизвестное за x, запишите условие равенством, решите и обязательно ответьте на вопрос задачи (иногда спрашивают не x, а 2x или x + 5).

Проверка подстановкой занимает 30 секунд и спасает от потери балла.

## Разбор примера
**Пример.** `3(x − 2) = x + 4`

`3x − 6 = x + 4` → `3x − x = 4 + 6` → `2x = 10` → `x = 5`.

Проверка: `3 · 3 = 9`, `5 + 4 = 9`. ✓

## Типичные ошибки
- Не менять знак при переносе.
- Умножить на знаменатель только одно слагаемое.

## Практика
Решите 8 уравнений и 2 текстовые задачи, оформите проверку для каждого ответа.

## Итоги
- **Алгоритм.** Раскрыть скобки → перенести слагаемые с x влево, числа вправо (меняя знак) → привести подобные → разделить на коэффициент.
- **Особые случаи.** `0 · x = 5` — нет корней, `0 · x = 0` — любое число.
- **Дроби.** Если есть знаменатели — умножьте обе части на их общий знаменатель.

## Вопросы для самопроверки
1. Решите 2x + 3 = 11.
2. Сколько корней у уравнения 0 · x = 7?
3. Что происходит со знаком при переносе слагаемого?', '[{"q": "Решите 2x + 3 = 11.", "options": ["4", "7", "5,5"], "answer": 0, "explain": "2x = 8, x = 4."}, {"q": "Сколько корней у уравнения 0 · x = 7?", "options": ["Один", "Нет корней", "Бесконечно много"], "answer": 1, "explain": "Ни при каком x ноль не равен семи."}, {"q": "Что происходит со знаком при переносе слагаемого?", "options": ["Сохраняется", "Меняется на противоположный", "Зависит от числа"], "answer": 1, "explain": "Перенос через знак равенства меняет знак."}]'::jsonb),
        ('math', 'Квадратные уравнения', 'Квадратное уравнение `ax² + bx + c = 0` — ключевая тема ОГЭ: встречается и в первой, и во второй части.

## Дискриминант
`D = b² − 4ac`. Если D > 0 — два корня, D = 0 — один, D < 0 — корней нет.

## Формула корней
`x = (−b ± √D) / 2a`.

## Теорема Виета
Для `x² + px + q = 0`: `x₁ + x₂ = −p`, `x₁ · x₂ = q`. Удобно для подбора корней и проверки.

## Пример
**Пример.** `x² − 5x + 6 = 0`

`D = 25 − 24 = 1`, `x = (5 ± 1)/2` → `x₁ = 3`, `x₂ = 2`.

По Виета: `3 + 2 = 5`, `3 · 2 = 6`. ✓', 8, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Дискриминант
- Формула корней
- Теорема Виета

## Теория
### Дискриминант
`D = b² − 4ac`. Если D > 0 — два корня, D = 0 — один, D < 0 — корней нет.

### Формула корней
`x = (−b ± √D) / 2a`.

### Теорема Виета
Для `x² + px + q = 0`: `x₁ + x₂ = −p`, `x₁ · x₂ = q`. Удобно для подбора корней и проверки.

## Подробнее
Неполные уравнения решаются без дискриминанта: `x² − 9x = 0` → `x(x − 9) = 0` → `x = 0` или `x = 9`; `x² − 16 = 0` → `x = ±4`.

Если a отрицательное, удобно умножить уравнение на −1. Если все коэффициенты делятся на общее число — сократите, вычисления станут проще.

В ответе ОГЭ часто просят указать больший или меньший корень, либо их сумму — внимательно читайте вопрос.

## Разбор примера
**Пример.** `x² − 5x + 6 = 0`

`D = 25 − 24 = 1`, `x = (5 ± 1)/2` → `x₁ = 3`, `x₂ = 2`.

По Виета: `3 + 2 = 5`, `3 · 2 = 6`. ✓

## Типичные ошибки
- Потерять минус в −b.
- Делить на 2, а не на 2a.

## Практика
Решите 6 полных и 4 неполных уравнения, для приведённых сделайте проверку по теореме Виета.

## Итоги
- **Дискриминант.** `D = b² − 4ac`.
- **Формула корней.** `x = (−b ± √D) / 2a`.
- **Теорема Виета.** Для `x² + px + q = 0`: `x₁ + x₂ = −p`, `x₁ · x₂ = q`.

## Вопросы для самопроверки
1. Чему равен дискриминант уравнения x² − 4x + 4 = 0?
2. Сколько корней при D < 0?
3. Сумма корней x² − 7x + 10 = 0 равна:', '[{"q": "Чему равен дискриминант уравнения x² − 4x + 4 = 0?", "options": ["0", "8", "−8"], "answer": 0, "explain": "16 − 16 = 0, один корень x = 2."}, {"q": "Сколько корней при D < 0?", "options": ["Два", "Один", "Нет действительных корней"], "answer": 2, "explain": "Корень из отрицательного числа не извлекается."}, {"q": "Сумма корней x² − 7x + 10 = 0 равна:", "options": ["7", "−7", "10"], "answer": 0, "explain": "По Виета сумма равна −p = 7."}]'::jsonb),
        ('math', 'Системы уравнений', 'Система — несколько уравнений, которые должны выполняться одновременно. Решение — пара чисел (x; y).

## Подстановка
Выразите одну переменную из простого уравнения и подставьте в другое.

## Сложение
Умножьте уравнения на числа так, чтобы коэффициенты при одной переменной стали противоположными, и сложите.

## Графический смысл
Решение — точка пересечения графиков. Параллельные прямые — решений нет.

## Пример
**Пример.**
```
x + y = 7
x − y = 1
```
Сложим: `2x = 8`, `x = 4`, тогда `y = 3`.

**Ответ:** (4; 3).', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Подстановка
- Сложение
- Графический смысл

## Теория
### Подстановка
Выразите одну переменную из простого уравнения и подставьте в другое.

### Сложение
Умножьте уравнения на числа так, чтобы коэффициенты при одной переменной стали противоположными, и сложите.

### Графический смысл
Решение — точка пересечения графиков. Параллельные прямые — решений нет.

## Подробнее
Метод подстановки универсален и годится для нелинейных систем: например, `x + y = 5`, `xy = 6` → `y = 5 − x`, `x(5 − x) = 6` → квадратное уравнение.

Метод сложения быстрее, когда коэффициенты «удобные». Выбирайте метод, взглянув на систему, — это экономит время на экзамене.

Ответ записывают парой в скобках и обязательно проверяют подстановкой в оба уравнения.

## Разбор примера
**Пример.**
```
x + y = 7
x − y = 1
```
Сложим: `2x = 8`, `x = 4`, тогда `y = 3`.

**Ответ:** (4; 3).

## Типичные ошибки
- Найти только x и забыть y.
- Проверить ответ только в одном уравнении.

## Практика
Решите 4 системы подстановкой и 4 — сложением, одну задачу на движение сведите к системе.

## Итоги
- **Подстановка.** Выразите одну переменную из простого уравнения и подставьте в другое.
- **Сложение.** Умножьте уравнения на числа так, чтобы коэффициенты при одной переменной стали противоположными, и сложите.
- **Графический смысл.** Решение — точка пересечения графиков.

## Вопросы для самопроверки
1. Что является решением системы двух уравнений с двумя неизвестными?
2. Решите: x + y = 10, x − y = 2. Чему равен x?
3. Сколько решений у системы, графики которой параллельны?', '[{"q": "Что является решением системы двух уравнений с двумя неизвестными?", "options": ["Число", "Пара чисел", "Уравнение"], "answer": 1, "explain": "Решение — пара (x; y)."}, {"q": "Решите: x + y = 10, x − y = 2. Чему равен x?", "options": ["6", "4", "8"], "answer": 0, "explain": "Сложим: 2x = 12, x = 6."}, {"q": "Сколько решений у системы, графики которой параллельны?", "options": ["Одно", "Нет решений", "Бесконечно много"], "answer": 1, "explain": "Параллельные прямые не пересекаются."}]'::jsonb),
        ('math', 'Неравенства', 'Неравенства решаются почти как уравнения, но с одним важным правилом про знак — и ответ записывается промежутком.

## Главное правило
При умножении или делении на отрицательное число знак неравенства меняется на противоположный.

## Запись ответа
`x > 3` → `(3; +∞)`, `x ≤ 2` → `(−∞; 2]`. Круглая скобка — граница не входит, квадратная — входит.

## Квадратные неравенства
Найдите корни, отметьте на прямой и определите знаки (метод интервалов) или используйте параболу.

## Пример
**Пример.** `−2x + 6 > 0` → `−2x > −6` → `x < 3` (знак сменился!).

**Пример.** `x² − 4 ≤ 0`: корни ±2, ветви параболы вверх, значит между корнями — `[−2; 2]`.', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Главное правило
- Запись ответа
- Квадратные неравенства

## Теория
### Главное правило
При умножении или делении на отрицательное число знак неравенства меняется на противоположный.

### Запись ответа
`x > 3` → `(3; +∞)`, `x ≤ 2` → `(−∞; 2]`. Круглая скобка — граница не входит, квадратная — входит.

### Квадратные неравенства
Найдите корни, отметьте на прямой и определите знаки (метод интервалов) или используйте параболу.

## Подробнее
Системы неравенств решают пересечением: ответ — общая часть промежутков. Удобно рисовать штриховку на одной числовой прямой.

В квадратных неравенствах при D < 0 парабола целиком над или под осью: ответ — либо все числа, либо нет решений.

Задания ОГЭ часто дают варианты ответа в виде рисунков на числовой прямой — сверяйте закрашенные и выколотые точки.

## Разбор примера
**Пример.** `−2x + 6 > 0` → `−2x > −6` → `x < 3` (знак сменился!).

**Пример.** `x² − 4 ≤ 0`: корни ±2, ветви параболы вверх, значит между корнями — `[−2; 2]`.

## Типичные ошибки
- Не менять знак при делении на отрицательное.
- Путать скобки: включается граница или нет.

## Практика
Решите 6 линейных и 4 квадратных неравенства, ответы изобразите на числовой прямой.

## Итоги
- **Главное правило.** При умножении или делении на отрицательное число знак неравенства меняется на противоположный.
- **Запись ответа.** `x > 3` → `(3; +∞)`, `x ≤ 2` → `(−∞; 2]`.
- **Квадратные неравенства.** Найдите корни, отметьте на прямой и определите знаки (метод интервалов) или используйте параболу.

## Вопросы для самопроверки
1. Как изменится знак неравенства при делении на −3?
2. Как записать x ≥ 5 промежутком?
3. Решите x² < 9.', '[{"q": "Как изменится знак неравенства при делении на −3?", "options": ["Не изменится", "Сменится на противоположный", "Станет равенством"], "answer": 1, "explain": "Деление на отрицательное меняет знак."}, {"q": "Как записать x ≥ 5 промежутком?", "options": ["(5; +∞)", "[5; +∞)", "(−∞; 5]"], "answer": 1, "explain": "Квадратная скобка — 5 входит."}, {"q": "Решите x² < 9.", "options": ["(−3; 3)", "x < 3", "(−∞; −3) ∪ (3; +∞)"], "answer": 0, "explain": "Между корнями −3 и 3."}]'::jsonb),
        ('math', 'Функции и графики', 'Задание на соответствие графиков и формул — один из самых узнаваемых в ОГЭ. Нужно узнавать функции «в лицо».

## Линейная y = kx + b
Прямая; k — наклон (k > 0 — возрастает), b — точка пересечения с осью y.

## Квадратичная y = ax² + bx + c
Парабола; a > 0 — ветви вверх. Вершина: `x₀ = −b/2a`.

## Обратная пропорциональность y = k/x
Гипербола; k > 0 — ветви в I и III четвертях, k < 0 — во II и IV.

## Пример
**Как читать график:** найдите точку пересечения с осью y (это b или c), определите направление (возрастает/убывает, ветви вверх/вниз) и сопоставьте с формулами.

Для `y = −2x + 3`: убывает (k < 0), пересекает ось y в точке 3.', 8, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Линейная y = kx + b
- Квадратичная y = ax² + bx + c
- Обратная пропорциональность y = k/x

## Теория
### Линейная y = kx + b
Прямая; k — наклон (k > 0 — возрастает), b — точка пересечения с осью y.

### Квадратичная y = ax² + bx + c
Парабола; a > 0 — ветви вверх. Вершина: `x₀ = −b/2a`.

### Обратная пропорциональность y = k/x
Гипербола; k > 0 — ветви в I и III четвертях, k < 0 — во II и IV.

## Подробнее
Нули функции — точки пересечения с осью x, их находят из уравнения `f(x) = 0`. Промежутки знакопостоянства — где график выше или ниже оси.

Сдвиги графиков: `y = (x − 2)²` — парабола сдвинута вправо на 2, `y = x² + 3` — вверх на 3. Понимание сдвигов ускоряет построение.

Во второй части встречаются кусочные функции и графики с модулем: стройте каждый кусок на своём промежутке и аккуратно отмечайте выколотые точки.

## Разбор примера
**Как читать график:** найдите точку пересечения с осью y (это b или c), определите направление (возрастает/убывает, ветви вверх/вниз) и сопоставьте с формулами.

Для `y = −2x + 3`: убывает (k < 0), пересекает ось y в точке 3.

## Типичные ошибки
- Путать знак k и b при чтении графика.
- Считать вершину параболы по формуле b/2a без минуса.

## Практика
Сопоставьте 9 графиков с формулами и постройте параболу y = x² − 4x + 3 по вершине и нулям.

## Итоги
- **Линейная y = kx + b.** Прямая; k — наклон (k > 0 — возрастает), b — точка пересечения с осью y.
- **Квадратичная y = ax² + bx + c.** Парабола; a > 0 — ветви вверх.
- **Обратная пропорциональность y = k/x.** Гипербола; k > 0 — ветви в I и III четвертях, k < 0 — во II и IV.

## Вопросы для самопроверки
1. Что задаёт коэффициент b в y = kx + b?
2. Куда направлены ветви параболы y = −x² + 1?
3. В каких четвертях гипербола y = 3/x?', '[{"q": "Что задаёт коэффициент b в y = kx + b?", "options": ["Наклон", "Пересечение с осью y", "Вершину"], "answer": 1, "explain": "При x = 0 значение y равно b."}, {"q": "Куда направлены ветви параболы y = −x² + 1?", "options": ["Вверх", "Вниз", "Вправо"], "answer": 1, "explain": "a = −1 < 0, ветви вниз."}, {"q": "В каких четвертях гипербола y = 3/x?", "options": ["I и III", "II и IV", "I и II"], "answer": 0, "explain": "При k > 0 ветви в I и III четвертях."}]'::jsonb),
        ('math', 'Арифметическая прогрессия', 'Прогрессии — это последовательности с понятным правилом. Арифметическая — каждый следующий член больше предыдущего на одно и то же число.

## Разность
`d = a₂ − a₁`; каждый член: `aₙ₊₁ = aₙ + d`.

## Формула n-го члена
`aₙ = a₁ + (n − 1)d`.

## Сумма n членов
`Sₙ = (a₁ + aₙ) · n / 2` или `Sₙ = (2a₁ + (n − 1)d) · n / 2`.

## Пример
**Пример.** 3, 7, 11, … Найдите 20-й член и сумму первых 20.

`d = 4`, `a₂₀ = 3 + 19 · 4 = 79`, `S₂₀ = (3 + 79) · 20 / 2 = 820`.', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Разность
- Формула n-го члена
- Сумма n членов

## Теория
### Разность
`d = a₂ − a₁`; каждый член: `aₙ₊₁ = aₙ + d`.

### Формула n-го члена
`aₙ = a₁ + (n − 1)d`.

### Сумма n членов
`Sₙ = (a₁ + aₙ) · n / 2` или `Sₙ = (2a₁ + (n − 1)d) · n / 2`.

## Подробнее
Характеристическое свойство: каждый член (кроме первого) — среднее арифметическое соседей: `aₙ = (aₙ₋₁ + aₙ₊₁)/2`. Это помогает найти пропущенный член.

Формулу суммы легко вывести, как маленький Гаусс: сложите 1 + 100, 2 + 99… — пар 50, каждая даёт 101, сумма 5050.

Практические задачи: ряды кресел в зале, ежедневная прибавка в тренировках, накопления с одинаковым взносом.

## Разбор примера
**Пример.** 3, 7, 11, … Найдите 20-й член и сумму первых 20.

`d = 4`, `a₂₀ = 3 + 19 · 4 = 79`, `S₂₀ = (3 + 79) · 20 / 2 = 820`.

## Типичные ошибки
- Писать n·d вместо (n − 1)·d.
- Путать номер члена и его значение.

## Практика
Решите 8 задач на прогрессию, включая 2 текстовые (ряды в амфитеатре, тренировочный план).

## Итоги
- **Разность.** `d = a₂ − a₁`; каждый член: `aₙ₊₁ = aₙ + d`.
- **Формула n-го члена.** `aₙ = a₁ + (n − 1)d`.
- **Сумма n членов.** `Sₙ = (a₁ + aₙ) · n / 2` или `Sₙ = (2a₁ + (n − 1)d) · n / 2`.

## Вопросы для самопроверки
1. Чему равна разность прогрессии 5, 8, 11, …?
2. Найдите a₁₀, если a₁ = 2, d = 3.
3. Сумма 1 + 2 + … + 10 равна:', '[{"q": "Чему равна разность прогрессии 5, 8, 11, …?", "options": ["3", "5", "8"], "answer": 0, "explain": "8 − 5 = 3."}, {"q": "Найдите a₁₀, если a₁ = 2, d = 3.", "options": ["32", "29", "30"], "answer": 1, "explain": "2 + 9 · 3 = 29."}, {"q": "Сумма 1 + 2 + … + 10 равна:", "options": ["55", "50", "100"], "answer": 0, "explain": "(1 + 10) · 10 / 2 = 55."}]'::jsonb),
        ('math', 'Геометрическая прогрессия', 'В геометрической прогрессии каждый следующий член получается умножением на одно и то же число. Так растут вклады, вирусы и лайки.

## Знаменатель
`q = b₂ / b₁`; `bₙ₊₁ = bₙ · q`, q ≠ 0.

## Формула n-го члена
`bₙ = b₁ · qⁿ⁻¹`.

## Сумма n членов
`Sₙ = b₁(qⁿ − 1)/(q − 1)` при q ≠ 1.

## Пример
**Пример.** 2, 6, 18, … Найдите 6-й член и сумму первых пяти.

`q = 3`, `b₆ = 2 · 3⁵ = 486`, `S₅ = 2(3⁵ − 1)/(3 − 1) = 242`.', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Знаменатель
- Формула n-го члена
- Сумма n членов

## Теория
### Знаменатель
`q = b₂ / b₁`; `bₙ₊₁ = bₙ · q`, q ≠ 0.

### Формула n-го члена
`bₙ = b₁ · qⁿ⁻¹`.

### Сумма n членов
`Sₙ = b₁(qⁿ − 1)/(q − 1)` при q ≠ 1.

## Подробнее
Если |q| < 1, члены уменьшаются, а сумма бесконечной прогрессии конечна: `S = b₁/(1 − q)`. Например, 1 + 1/2 + 1/4 + … = 2.

Отрицательный знаменатель даёт чередование знаков: 3, −6, 12, −24…

Сложные проценты — геометрическая прогрессия: вклад 10 000 ₽ под 10 % годовых через 3 года составит `10 000 · 1,1³ = 13 310 ₽`.

## Разбор примера
**Пример.** 2, 6, 18, … Найдите 6-й член и сумму первых пяти.

`q = 3`, `b₆ = 2 · 3⁵ = 486`, `S₅ = 2(3⁵ − 1)/(3 − 1) = 242`.

## Типичные ошибки
- Путать формулы арифметической и геометрической прогрессий.
- Возводить q в степень n вместо n − 1.

## Практика
Решите 6 задач на прогрессию и 2 задачи на сложные проценты.

## Итоги
- **Знаменатель.** `q = b₂ / b₁`; `bₙ₊₁ = bₙ · q`, q ≠ 0.
- **Формула n-го члена.** `bₙ = b₁ · qⁿ⁻¹`.
- **Сумма n членов.** `Sₙ = b₁(qⁿ − 1)/(q − 1)` при q ≠ 1.

## Вопросы для самопроверки
1. Чему равен знаменатель прогрессии 4, 12, 36, …?
2. Найдите b₄, если b₁ = 5, q = 2.
3. Как получить следующий член геометрической прогрессии?', '[{"q": "Чему равен знаменатель прогрессии 4, 12, 36, …?", "options": ["3", "8", "4"], "answer": 0, "explain": "12 / 4 = 3."}, {"q": "Найдите b₄, если b₁ = 5, q = 2.", "options": ["40", "20", "80"], "answer": 0, "explain": "5 · 2³ = 40."}, {"q": "Как получить следующий член геометрической прогрессии?", "options": ["Прибавить q", "Умножить на q", "Возвести в степень q"], "answer": 1, "explain": "Каждый член — предыдущий, умноженный на q."}]'::jsonb),
        ('math', 'Треугольники', 'Треугольник — главная фигура школьной геометрии. Почти любая геометрическая задача ОГЭ сводится к треугольникам.

## Сумма углов и виды
Сумма углов — 180°. В равнобедренном углы при основании равны, в равностороннем все по 60°.

## Теорема Пифагора
В прямоугольном: `c² = a² + b²` (c — гипотенуза). Тройки: 3-4-5, 5-12-13, 6-8-10.

## Тригонометрия
`sin A = противолежащий/гипотенуза`, `cos A = прилежащий/гипотенуза`, `tg A = противолежащий/прилежащий`.

## Пример
**Пример.** Катеты 6 и 8. Найдите гипотенузу и синус меньшего угла.

`c = √(36 + 64) = 10`. Меньший угол лежит против меньшего катета: `sin = 6/10 = 0,6`.', 8, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Сумма углов и виды
- Теорема Пифагора
- Тригонометрия

## Теория
### Сумма углов и виды
Сумма углов — 180°. В равнобедренном углы при основании равны, в равностороннем все по 60°.

### Теорема Пифагора
В прямоугольном: `c² = a² + b²` (c — гипотенуза). Тройки: 3-4-5, 5-12-13, 6-8-10.

### Тригонометрия
`sin A = противолежащий/гипотенуза`, `cos A = прилежащий/гипотенуза`, `tg A = противолежащий/прилежащий`.

## Подробнее
Признаки равенства треугольников (две стороны и угол между ними; сторона и два прилежащих угла; три стороны) и подобия (два угла; пропорциональность сторон) — основа доказательных задач второй части.

Средняя линия параллельна стороне и равна её половине. Медиана прямоугольного треугольника, проведённая к гипотенузе, равна половине гипотенузы.

Площадь треугольника: `S = ½ah`, `S = ½ab·sin C`. Для прямоугольного — половина произведения катетов.

## Разбор примера
**Пример.** Катеты 6 и 8. Найдите гипотенузу и синус меньшего угла.

`c = √(36 + 64) = 10`. Меньший угол лежит против меньшего катета: `sin = 6/10 = 0,6`.

## Типичные ошибки
- Применять теорему Пифагора к непрямоугольному треугольнику.
- Путать прилежащий и противолежащий катет.

## Практика
Решите 10 задач: 4 на углы, 4 на теорему Пифагора, 2 на тригонометрию в прямоугольном треугольнике.

## Итоги
- **Сумма углов и виды.** Сумма углов — 180°.
- **Теорема Пифагора.** В прямоугольном: `c² = a² + b²` (c — гипотенуза).
- **Тригонометрия.** `sin A = противолежащий/гипотенуза`, `cos A = прилежащий/гипотенуза`, `tg A = противолежащий/прилежащий`.

## Вопросы для самопроверки
1. Сумма углов треугольника равна:
2. Гипотенуза при катетах 3 и 4 равна:
3. Чему равен sin A?', '[{"q": "Сумма углов треугольника равна:", "options": ["90°", "180°", "360°"], "answer": 1, "explain": "Это базовая теорема геометрии."}, {"q": "Гипотенуза при катетах 3 и 4 равна:", "options": ["5", "7", "6"], "answer": 0, "explain": "√(9 + 16) = 5."}, {"q": "Чему равен sin A?", "options": ["Прилежащий / гипотенуза", "Противолежащий / гипотенуза", "Противолежащий / прилежащий"], "answer": 1, "explain": "Синус — отношение противолежащего катета к гипотенузе."}]'::jsonb);
    INSERT INTO tmp_materials VALUES
        ('math', 'Четырёхугольники', 'Параллелограмм, прямоугольник, ромб, квадрат и трапеция — у каждого свои свойства, которые превращают задачу в пару строк вычислений.

## Параллелограмм
Противоположные стороны и углы равны, диагонали делятся точкой пересечения пополам, соседние углы в сумме 180°.

## Частные случаи
Прямоугольник — диагонали равны; ромб — диагонали перпендикулярны и делят углы пополам; квадрат — всё сразу.

## Трапеция
Основания параллельны; средняя линия равна полусумме оснований.

## Пример
**Пример.** В параллелограмме один угол 65°. Найдите остальные.

Противоположный тоже 65°, соседние: `180° − 65° = 115°`.

**Ответ:** 65°, 115°, 65°, 115°.', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Параллелограмм
- Частные случаи
- Трапеция

## Теория
### Параллелограмм
Противоположные стороны и углы равны, диагонали делятся точкой пересечения пополам, соседние углы в сумме 180°.

### Частные случаи
Прямоугольник — диагонали равны; ромб — диагонали перпендикулярны и делят углы пополам; квадрат — всё сразу.

### Трапеция
Основания параллельны; средняя линия равна полусумме оснований.

## Подробнее
Сумма углов любого выпуклого четырёхугольника — 360°. В равнобедренной трапеции углы при основании равны, а диагонали равны.

Диагональ разбивает четырёхугольник на треугольники — это стандартный приём, когда свойства фигуры напрямую не помогают.

Признак параллелограмма: если две противоположные стороны равны и параллельны — это параллелограмм. Пригодится в задачах на доказательство.

## Разбор примера
**Пример.** В параллелограмме один угол 65°. Найдите остальные.

Противоположный тоже 65°, соседние: `180° − 65° = 115°`.

**Ответ:** 65°, 115°, 65°, 115°.

## Типичные ошибки
- Приписывать параллелограмму свойства ромба.
- Брать сумму оснований трапеции вместо полусуммы.

## Практика
Решите 8 задач на свойства четырёхугольников и 2 задачи на среднюю линию трапеции.

## Итоги
- **Параллелограмм.** Противоположные стороны и углы равны, диагонали делятся точкой пересечения пополам, соседние углы в сумме 180°.
- **Частные случаи.** Прямоугольник — диагонали равны; ромб — диагонали перпендикулярны и делят углы пополам; квадрат — всё сразу.
- **Трапеция.** Основания параллельны; средняя линия равна полусумме оснований.

## Вопросы для самопроверки
1. Чему равна сумма соседних углов параллелограмма?
2. У какой фигуры диагонали перпендикулярны?
3. Средняя линия трапеции с основаниями 6 и 10 равна:', '[{"q": "Чему равна сумма соседних углов параллелограмма?", "options": ["90°", "180°", "360°"], "answer": 1, "explain": "Соседние углы параллелограмма в сумме 180°."}, {"q": "У какой фигуры диагонали перпендикулярны?", "options": ["Прямоугольник", "Ромб", "Любая трапеция"], "answer": 1, "explain": "Диагонали ромба перпендикулярны."}, {"q": "Средняя линия трапеции с основаниями 6 и 10 равна:", "options": ["8", "16", "4"], "answer": 0, "explain": "(6 + 10) / 2 = 8."}]'::jsonb),
        ('math', 'Окружность', 'Задачи на окружность пугают, но опираются всего на несколько фактов про углы, касательные и хорды.

## Углы
Центральный угол равен дуге, вписанный — половине дуги, на которую опирается. Вписанный угол, опирающийся на диаметр, — прямой.

## Касательная
Перпендикулярна радиусу в точке касания. Отрезки касательных из одной точки равны.

## Длина и площадь
`C = 2πR`, `S = πR²`.

## Пример
**Пример.** Центральный угол 80°. Чему равен вписанный угол, опирающийся на ту же дугу?

Дуга 80°, вписанный угол — половина: **40°**.', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Углы
- Касательная
- Длина и площадь

## Теория
### Углы
Центральный угол равен дуге, вписанный — половине дуги, на которую опирается. Вписанный угол, опирающийся на диаметр, — прямой.

### Касательная
Перпендикулярна радиусу в точке касания. Отрезки касательных из одной точки равны.

### Длина и площадь
`C = 2πR`, `S = πR²`.

## Подробнее
Вписанные углы, опирающиеся на одну дугу, равны — это часто ключ к задачам на доказательство.

Вписанный четырёхугольник: сумма противоположных углов 180°. Описанный: суммы противоположных сторон равны.

Радиус вписанной в треугольник окружности `r = S/p` (p — полупериметр), описанной около прямоугольного треугольника — половина гипотенузы.

## Разбор примера
**Пример.** Центральный угол 80°. Чему равен вписанный угол, опирающийся на ту же дугу?

Дуга 80°, вписанный угол — половина: **40°**.

## Типичные ошибки
- Считать вписанный угол равным дуге, а не её половине.
- Забывать, что радиус к точке касания перпендикулярен касательной.

## Практика
Решите 8 задач на углы в окружности и 2 — на касательные.

## Итоги
- **Углы.** Центральный угол равен дуге, вписанный — половине дуги, на которую опирается.
- **Касательная.** Перпендикулярна радиусу в точке касания.
- **Длина и площадь.** `C = 2πR`, `S = πR²`.

## Вопросы для самопроверки
1. Вписанный угол, опирающийся на дугу 100°, равен:
2. Каков угол между касательной и радиусом в точке касания?
3. Площадь круга радиуса 3:', '[{"q": "Вписанный угол, опирающийся на дугу 100°, равен:", "options": ["100°", "50°", "200°"], "answer": 1, "explain": "Вписанный угол — половина дуги."}, {"q": "Каков угол между касательной и радиусом в точке касания?", "options": ["45°", "90°", "180°"], "answer": 1, "explain": "Касательная перпендикулярна радиусу."}, {"q": "Площадь круга радиуса 3:", "options": ["6π", "9π", "3π"], "answer": 1, "explain": "S = πR² = 9π."}]'::jsonb),
        ('math', 'Площади фигур', 'Площади нужны и в геометрических заданиях, и в практических: сколько плитки купить, какую площадь займёт участок.

## Основные формулы
Прямоугольник `ab`, параллелограмм `ah`, треугольник `½ah`, трапеция `½(a + b)h`, ромб `½d₁d₂`.

## Через синус
`S = ab·sin α` для параллелограмма и `½ab·sin C` для треугольника.

## Клетчатая бумага
Достройте фигуру до прямоугольника и вычтите лишнее — или посчитайте по формуле напрямую.

## Пример
**Пример.** Трапеция с основаниями 5 и 9 и высотой 4: `S = ½(5 + 9) · 4 = 28`.', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Основные формулы
- Через синус
- Клетчатая бумага

## Теория
### Основные формулы
Прямоугольник `ab`, параллелограмм `ah`, треугольник `½ah`, трапеция `½(a + b)h`, ромб `½d₁d₂`.

### Через синус
`S = ab·sin α` для параллелограмма и `½ab·sin C` для треугольника.

### Клетчатая бумага
Достройте фигуру до прямоугольника и вычтите лишнее — или посчитайте по формуле напрямую.

## Подробнее
Отношение площадей подобных фигур равно квадрату коэффициента подобия: если стороны увеличить в 2 раза, площадь увеличится в 4.

Сложную фигуру разбивают на простые или дополняют до простой. В практических задачах аккуратно переводите единицы: 1 м² = 10 000 см².

Формула Герона `S = √(p(p − a)(p − b)(p − c))` позволяет найти площадь по трём сторонам.

## Разбор примера
**Пример.** Трапеция с основаниями 5 и 9 и высотой 4: `S = ½(5 + 9) · 4 = 28`.

## Типичные ошибки
- Брать сторону вместо высоты в формуле параллелограмма.
- Путать единицы измерения.

## Практика
Решите 6 задач на клетчатой бумаге и 4 практические задачи на площадь.

## Итоги
- **Основные формулы.** Прямоугольник `ab`, параллелограмм `ah`, треугольник `½ah`, трапеция `½(a + b)h`, ромб `½d₁d₂`.
- **Через синус.** `S = ab·sin α` для параллелограмма и `½ab·sin C` для треугольника.
- **Клетчатая бумага.** Достройте фигуру до прямоугольника и вычтите лишнее — или посчитайте по формуле напрямую.

## Вопросы для самопроверки
1. Площадь треугольника с основанием 10 и высотой 6:
2. Площадь ромба с диагоналями 6 и 8:
3. Во сколько раз увеличится площадь квадрата, если сторону увеличить втрое?', '[{"q": "Площадь треугольника с основанием 10 и высотой 6:", "options": ["60", "30", "16"], "answer": 1, "explain": "½ · 10 · 6 = 30."}, {"q": "Площадь ромба с диагоналями 6 и 8:", "options": ["48", "24", "14"], "answer": 1, "explain": "½ · 6 · 8 = 24."}, {"q": "Во сколько раз увеличится площадь квадрата, если сторону увеличить втрое?", "options": ["3", "6", "9"], "answer": 2, "explain": "Площадь растёт как квадрат коэффициента."}]'::jsonb),
        ('math', 'Вероятность и статистика', 'Вероятность — одно из самых «быстрых» заданий ОГЭ: формула одна, главное — правильно посчитать исходы.

## Классическая вероятность
`P = m / n` — благоприятные исходы делить на все возможные.

## Противоположное событие
`P(не A) = 1 − P(A)`.

## Среднее, медиана, мода
Среднее — сумма на количество; медиана — середина упорядоченного ряда; мода — самое частое значение.

## Пример
**Пример.** В классе 25 учеников, 10 из них ходят на робототехнику. Какова вероятность, что случайно выбранный ученик ходит на робототехнику?

`P = 10/25 = 0,4`.', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Классическая вероятность
- Противоположное событие
- Среднее, медиана, мода

## Теория
### Классическая вероятность
`P = m / n` — благоприятные исходы делить на все возможные.

### Противоположное событие
`P(не A) = 1 − P(A)`.

### Среднее, медиана, мода
Среднее — сумма на количество; медиана — середина упорядоченного ряда; мода — самое частое значение.

## Подробнее
Для двух независимых событий вероятность того, что произойдут оба, равна произведению: две монеты — оба орла с вероятностью `0,5 · 0,5 = 0,25`.

При бросании двух кубиков всего 36 исходов — удобно выписать таблицу 6 × 6 и посчитать нужные клетки.

Медиана устойчива к выбросам: если в ряду зарплат одна гигантская, среднее «уедет», а медиана — нет. Поэтому в новостях часто говорят о медианной зарплате.

## Разбор примера
**Пример.** В классе 25 учеников, 10 из них ходят на робототехнику. Какова вероятность, что случайно выбранный ученик ходит на робототехнику?

`P = 10/25 = 0,4`.

## Типичные ошибки
- Неправильно считать общее число исходов.
- Искать медиану в неупорядоченном ряду.

## Практика
Решите 6 задач на вероятность и 4 — на среднее, медиану и моду.

## Итоги
- **Классическая вероятность.** `P = m / n` — благоприятные исходы делить на все возможные.
- **Противоположное событие.** `P(не A) = 1 − P(A)`.
- **Среднее, медиана, мода.** Среднее — сумма на количество; медиана — середина упорядоченного ряда; мода — самое частое значение.

## Вопросы для самопроверки
1. Вероятность выпадения чётного числа на кубике:
2. Вероятность события 0,3. Вероятность противоположного:
3. Медиана ряда 2, 5, 9, 11, 14:', '[{"q": "Вероятность выпадения чётного числа на кубике:", "options": ["1/6", "1/2", "1/3"], "answer": 1, "explain": "Чётных 3 из 6."}, {"q": "Вероятность события 0,3. Вероятность противоположного:", "options": ["0,3", "0,7", "1,3"], "answer": 1, "explain": "1 − 0,3 = 0,7."}, {"q": "Медиана ряда 2, 5, 9, 11, 14:", "options": ["9", "8,2", "5"], "answer": 0, "explain": "Середина упорядоченного ряда."}]'::jsonb),
        ('math', 'Практико-ориентированные задачи', 'Первые пять заданий ОГЭ — практические: план участка, тарифы, шины, печи, листы бумаги. Они дают много баллов, если внимательно читать условие.

## Чтение условия
Выпишите данные и что нужно найти. Отмечайте единицы измерения.

## Таблицы и схемы
Найдите нужную строку и столбец, сверьте подписи на схеме с текстом.

## Проверка здравым смыслом
Площадь комнаты 300 м² или стоимость тарифа 2 ₽ в год — сигнал об ошибке.

## Пример
**Пример.** Тариф: 350 ₽ в месяц включает 300 минут, сверх — 2,5 ₽ за минуту. Сколько заплатит абонент за 420 минут?

`350 + (420 − 300) · 2,5 = 350 + 300 = 650 ₽`.', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Чтение условия
- Таблицы и схемы
- Проверка здравым смыслом

## Теория
### Чтение условия
Выпишите данные и что нужно найти. Отмечайте единицы измерения.

### Таблицы и схемы
Найдите нужную строку и столбец, сверьте подписи на схеме с текстом.

### Проверка здравым смыслом
Площадь комнаты 300 м² или стоимость тарифа 2 ₽ в год — сигнал об ошибке.

## Подробнее
Задания связаны общим сюжетом: ответ одного часто нужен в следующем. Записывайте промежуточные результаты на черновике.

Масштаб плана: если 1 клетка = 2 м, то площадь клетки = 4 м², а не 2 м² — частая ловушка.

Задачи на выбор выгодного варианта: посчитайте стоимость каждого варианта полностью, с доставкой и скидками, и только потом сравнивайте.

## Разбор примера
**Пример.** Тариф: 350 ₽ в месяц включает 300 минут, сверх — 2,5 ₽ за минуту. Сколько заплатит абонент за 420 минут?

`350 + (420 − 300) · 2,5 = 350 + 300 = 650 ₽`.

## Типичные ошибки
- Забыть про единицы измерения в масштабе.
- Не учесть доставку или скидку в задаче на выбор.

## Практика
Решите два полных варианта практико-ориентированных заданий (по 5 задач) на время — не больше 25 минут на вариант.

## Итоги
- **Чтение условия.** Выпишите данные и что нужно найти.
- **Таблицы и схемы.** Найдите нужную строку и столбец, сверьте подписи на схеме с текстом.
- **Проверка здравым смыслом.** Площадь комнаты 300 м² или стоимость тарифа 2 ₽ в год — сигнал об ошибке.

## Вопросы для самопроверки
1. 1 клетка плана = 2 м. Площадь одной клетки:
2. Тариф 300 ₽ + 5 ₽ за минуту сверх 100. Сколько стоят 120 минут?
3. Что делать перед сравнением вариантов покупки?', '[{"q": "1 клетка плана = 2 м. Площадь одной клетки:", "options": ["2 м²", "4 м²", "1 м²"], "answer": 1, "explain": "2 м · 2 м = 4 м²."}, {"q": "Тариф 300 ₽ + 5 ₽ за минуту сверх 100. Сколько стоят 120 минут?", "options": ["400 ₽", "900 ₽", "350 ₽"], "answer": 0, "explain": "300 + 20 · 5 = 400."}, {"q": "Что делать перед сравнением вариантов покупки?", "options": ["Посчитать полную стоимость каждого", "Выбрать самый дешёвый товар", "Сравнить только доставку"], "answer": 0, "explain": "Сравниваются полные стоимости."}]'::jsonb),
        ('math', 'Пробный ОГЭ', 'Пробный экзамен — генеральная репетиция: тот же формат, те же 3 часа 55 минут, бланки и критерии.

## Структура
25 заданий: первая часть — 19 заданий с кратким ответом, вторая — 6 с развёрнутым решением.

## Стратегия времени
Сначала решите всё, что получается сразу, затем возвращайтесь к сложным. На первую часть — около 1,5 часа.

## Оформление
Во второй части оценивается не только ответ, но и обоснованность решения: пишите шаги и ссылки на теоремы.

## Пример
**Чек-лист перед экзаменом**
- паспорт, гелевые ручки, линейка (калькулятор запрещён);
- справочные материалы выдаются — изучите их заранее;
- ответы первой части переносите в бланк внимательно, без единиц измерения.', 5, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Структура
- Стратегия времени
- Оформление

## Теория
### Структура
25 заданий: первая часть — 19 заданий с кратким ответом, вторая — 6 с развёрнутым решением.

### Стратегия времени
Сначала решите всё, что получается сразу, затем возвращайтесь к сложным. На первую часть — около 1,5 часа.

### Оформление
Во второй части оценивается не только ответ, но и обоснованность решения: пишите шаги и ссылки на теоремы.

## Подробнее
Минимальный проходной балл и шкала перевода публикуются каждый год. Для «4» достаточно уверенно решить первую часть и одно-два задания второй.

После пробника разберите каждую ошибку: вычислительная, невнимательность или незнание темы. Для последней — повторите урок курса.

Накануне экзамена не учите новое: повторите формулы, выспитесь и подготовьте документы.

## Разбор примера
**Чек-лист перед экзаменом**
- паспорт, гелевые ручки, линейка (калькулятор запрещён);
- справочные материалы выдаются — изучите их заранее;
- ответы первой части переносите в бланк внимательно, без единиц измерения.

## Типичные ошибки
- Застрять на одной сложной задаче.
- Ошибки при переносе ответов в бланк.

## Практика
Решите пробный вариант за 3 часа 55 минут и заполните таблицу ошибок по темам.

## Итоги
- **Структура.** 25 заданий: первая часть — 19 заданий с кратким ответом, вторая — 6 с развёрнутым решением.
- **Стратегия времени.** Сначала решите всё, что получается сразу, затем возвращайтесь к сложным.
- **Оформление.** Во второй части оценивается не только ответ, но и обоснованность решения: пишите шаги и ссылки на теоремы.

## Вопросы для самопроверки
1. Сколько заданий в ОГЭ по математике?
2. Можно ли пользоваться калькулятором?
3. Что оценивается во второй части?', '[{"q": "Сколько заданий в ОГЭ по математике?", "options": ["19", "25", "30"], "answer": 1, "explain": "19 в первой части и 6 во второй."}, {"q": "Можно ли пользоваться калькулятором?", "options": ["Да", "Нет", "Только во второй части"], "answer": 1, "explain": "Калькулятор на ОГЭ по математике запрещён."}, {"q": "Что оценивается во второй части?", "options": ["Только ответ", "Решение и обоснование", "Почерк"], "answer": 1, "explain": "Важны шаги и обоснование решения."}]'::jsonb),
        ('eng', 'Present tenses review', 'Начинаем с повторения настоящих времён: они встречаются в каждом разговоре — о себе, своей работе и планах.

## Present Simple
Факты, привычки, расписания: *I work in IT. The train leaves at 7.* В третьем лице добавляем -s: *she works*.

## Present Continuous
Действие прямо сейчас или временная ситуация: *I''m reading. She''s living with friends this month.*

## Stative verbs
Глаголы состояния (know, like, want, believe) обычно не используют в Continuous: *I know*, а не *I''m knowing*.

## Пример
**Сравните:**
- *I usually **drink** tea, but today I''**m drinking** coffee.*
- *He **works** from home on Fridays.* / *He''**s working** on a new project this week.*', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Present Simple
- Present Continuous
- Stative verbs

## Теория
### Present Simple
Факты, привычки, расписания: *I work in IT. The train leaves at 7.* В третьем лице добавляем -s: *she works*.

### Present Continuous
Действие прямо сейчас или временная ситуация: *I''m reading. She''s living with friends this month.*

### Stative verbs
Глаголы состояния (know, like, want, believe) обычно не используют в Continuous: *I know*, а не *I''m knowing*.

## Подробнее
Маркеры времени помогают выбрать форму: always, usually, every day → Simple; now, at the moment, this week, currently → Continuous.

Present Continuous также описывает договорённости о ближайшем будущем: *I''m meeting my manager tomorrow at 10.*

Present Perfect тоже «настоящее время»: он связывает прошлое с настоящим. Подробно разберём его на третьем занятии.

## Разбор примера
**Сравните:**
- *I usually **drink** tea, but today I''**m drinking** coffee.*
- *He **works** from home on Fridays.* / *He''**s working** on a new project this week.*

## Типичные ошибки
- *She work* вместо *she works*.
- *I''m understanding* вместо *I understand*.

## Практика
Напишите 10 предложений о своей неделе: 5 о привычках (Simple) и 5 о том, что происходит сейчас или временно (Continuous).

## Итоги
- **Present Simple.** Факты, привычки, расписания: *I work in IT.
- **Present Continuous.** Действие прямо сейчас или временная ситуация: *I''m reading.
- **Stative verbs.** Глаголы состояния (know, like, want, believe) обычно не используют в Continuous: *I know*, а не *I''m knowing*.

## Вопросы для самопроверки
1. Choose: She ___ in a bank.
2. Choose: Look! It ___.
3. Which verb is usually NOT used in Continuous?', '[{"q": "Choose: She ___ in a bank.", "options": ["work", "works", "is work"], "answer": 1, "explain": "Третье лицо единственного числа — works."}, {"q": "Choose: Look! It ___.", "options": ["snows", "is snowing", "snow"], "answer": 1, "explain": "Действие происходит прямо сейчас."}, {"q": "Which verb is usually NOT used in Continuous?", "options": ["play", "know", "run"], "answer": 1, "explain": "Know — глагол состояния."}]'::jsonb),
        ('eng', 'Past Simple & Past Continuous', 'Чтобы рассказывать истории, нужны два прошедших времени: одно для событий, другое — для фона.

## Past Simple
Завершённые действия в прошлом: *I visited London in 2023.* Правильные глаголы + -ed, неправильные — вторая форма (went, saw).

## Past Continuous
Процесс в определённый момент прошлого: *At 8 pm I was watching a film.*

## Вместе
Длительное действие прерывается коротким: *I was cooking when the phone rang.*

## Пример
*While we **were walking** in the park, it **started** to rain. We **ran** to a café and **waited** there.*', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Past Simple
- Past Continuous
- Вместе

## Теория
### Past Simple
Завершённые действия в прошлом: *I visited London in 2023.* Правильные глаголы + -ed, неправильные — вторая форма (went, saw).

### Past Continuous
Процесс в определённый момент прошлого: *At 8 pm I was watching a film.*

### Вместе
Длительное действие прерывается коротким: *I was cooking when the phone rang.*

## Подробнее
Вопросы и отрицания в Past Simple строятся с did, а основной глагол возвращается в начальную форму: *Did you see it? I didn''t go.*

When обычно вводит короткое действие (Past Simple), while — длительное (Past Continuous).

Неправильные глаголы учат группами по похожему звучанию: sing–sang–sung, ring–rang–rung, drink–drank–drunk.

## Разбор примера
*While we **were walking** in the park, it **started** to rain. We **ran** to a café and **waited** there.*

## Типичные ошибки
- *Did you went?* вместо *Did you go?*
- Использовать Continuous для последовательности событий.

## Практика
Расскажите письменно (120–150 слов) о самом запоминающемся дне прошлого лета, используя оба времени.

## Итоги
- **Past Simple.** Завершённые действия в прошлом: *I visited London in 2023.* Правильные глаголы + -ed, неправильные — вторая форма (went, saw).
- **Past Continuous.** Процесс в определённый момент прошлого: *At 8 pm I was watching a film.*.
- **Вместе.** Длительное действие прерывается коротким: *I was cooking when the phone rang.*.

## Вопросы для самопроверки
1. Choose: Yesterday I ___ to the cinema.
2. Choose: I ___ TV when you called.
3. Correct question:', '[{"q": "Choose: Yesterday I ___ to the cinema.", "options": ["go", "went", "was go"], "answer": 1, "explain": "Завершённое действие — Past Simple."}, {"q": "Choose: I ___ TV when you called.", "options": ["watched", "was watching", "watch"], "answer": 1, "explain": "Длительный фон прерван звонком."}, {"q": "Correct question:", "options": ["Did you saw him?", "Did you see him?", "You did see him?"], "answer": 1, "explain": "После did — начальная форма глагола."}]'::jsonb),
        ('eng', 'Present Perfect', 'Present Perfect — время, которого нет в русском языке, поэтому оно кажется сложным. На деле оно просто связывает прошлое с настоящим.

## Форма
have/has + третья форма глагола: *I have finished. She has been to Spain.*

## Когда используем
Опыт (*Have you ever tried sushi?*), результат сейчас (*I''ve lost my keys*), период, который ещё длится (*this week, today*).

## Отличие от Past Simple
Если указано конкретное время в прошлом (yesterday, in 2020) — только Past Simple.

## Пример
- *I **have visited** Paris twice.* — опыт, неважно когда.
- *I **visited** Paris in 2022.* — конкретное время → Past Simple.
- *She **has worked** here **since** 2021 / **for** three years.*', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Форма
- Когда используем
- Отличие от Past Simple

## Теория
### Форма
have/has + третья форма глагола: *I have finished. She has been to Spain.*

### Когда используем
Опыт (*Have you ever tried sushi?*), результат сейчас (*I''ve lost my keys*), период, который ещё длится (*this week, today*).

### Отличие от Past Simple
Если указано конкретное время в прошлом (yesterday, in 2020) — только Past Simple.

## Подробнее
Since указывает начальную точку (since Monday, since 2020), for — продолжительность (for two hours, for ages).

Слова-маркеры: ever, never, already, yet, just, recently. Yet — в вопросах и отрицаниях в конце предложения, already — обычно между have и глаголом.

Been и gone: *He has been to Rome* — был и вернулся, *He has gone to Rome* — уехал и сейчас там.

## Разбор примера
- *I **have visited** Paris twice.* — опыт, неважно когда.
- *I **visited** Paris in 2022.* — конкретное время → Past Simple.
- *She **has worked** here **since** 2021 / **for** three years.*

## Типичные ошибки
- *I have seen him yesterday.*
- Путать since и for.

## Практика
Составьте 8 вопросов «Have you ever…?» и ответьте на них о себе, добавляя подробности в Past Simple.

## Итоги
- **Форма.** have/has + третья форма глагола: *I have finished.
- **Когда используем.** Опыт (*Have you ever tried sushi?*), результат сейчас (*I''ve lost my keys*), период, который ещё длится (*this week, today*).
- **Отличие от Past Simple.** Если указано конкретное время в прошлом (yesterday, in 2020) — только Past Simple.

## Вопросы для самопроверки
1. Choose: I ___ this film already.
2. Choose: She has lived here ___ 2019.
3. Which is correct?', '[{"q": "Choose: I ___ this film already.", "options": ["saw", "have seen", "see"], "answer": 1, "explain": "Already + результат → Present Perfect."}, {"q": "Choose: She has lived here ___ 2019.", "options": ["for", "since", "from"], "answer": 1, "explain": "Since + точка во времени."}, {"q": "Which is correct?", "options": ["I have met him last week.", "I met him last week.", "I have meet him."], "answer": 1, "explain": "Last week — конкретное время → Past Simple."}]'::jsonb),
        ('eng', 'Future forms', 'В английском несколько способов говорить о будущем, и выбор зависит от того, насколько событие запланировано.

## will
Спонтанные решения, прогнозы, обещания: *I''ll help you. It will rain tomorrow.*

## be going to
Намерения и прогнозы по признакам: *I''m going to learn Spanish. Look at the clouds — it''s going to rain.*

## Present Continuous
Договорённости с конкретным временем: *I''m flying to Kazan on Friday.*

## Пример
- *The phone is ringing.* — *I''**ll** get it!* (решение сейчас)
- *I''**m going to** apply for a new job.* (план)
- *We''**re having** a team meeting at 3.* (договорённость)', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- will
- be going to
- Present Continuous

## Теория
### will
Спонтанные решения, прогнозы, обещания: *I''ll help you. It will rain tomorrow.*

### be going to
Намерения и прогнозы по признакам: *I''m going to learn Spanish. Look at the clouds — it''s going to rain.*

### Present Continuous
Договорённости с конкретным временем: *I''m flying to Kazan on Friday.*

## Подробнее
Present Simple для будущего — для расписаний: *The course starts on December 6.*

После when, if, as soon as в придаточном будущее выражается Present Simple: *I''ll call you when I arrive* (а не *when I will arrive*).

Future Continuous (*This time tomorrow I''ll be flying*) описывает процесс в будущем моменте — полезно для вежливых вопросов: *Will you be using the room?*

## Разбор примера
- *The phone is ringing.* — *I''**ll** get it!* (решение сейчас)
- *I''**m going to** apply for a new job.* (план)
- *We''**re having** a team meeting at 3.* (договорённость)

## Типичные ошибки
- *I will to go.*
- *When I will come…* в придаточном времени.

## Практика
Опишите свои планы на следующий месяц (100 слов), используя все три формы будущего.

## Итоги
- **will.** Спонтанные решения, прогнозы, обещания: *I''ll help you.
- **be going to.** Намерения и прогнозы по признакам: *I''m going to learn Spanish.
- **Present Continuous.** Договорённости с конкретным временем: *I''m flying to Kazan on Friday.*.

## Вопросы для самопроверки
1. Spontaneous decision: ''It''s cold.'' — ''I ___ close the window.''
2. Plan: I ___ study abroad next year.
3. Correct: I''ll call you when I ___.', '[{"q": "Spontaneous decision: ''It''s cold.'' — ''I ___ close the window.''", "options": ["am going to", "will", "close"], "answer": 1, "explain": "Решение в момент речи — will."}, {"q": "Plan: I ___ study abroad next year.", "options": ["am going to", "will be", "study"], "answer": 0, "explain": "Заранее принятое намерение — be going to."}, {"q": "Correct: I''ll call you when I ___.", "options": ["will arrive", "arrive", "arrived"], "answer": 1, "explain": "После when — Present Simple."}]'::jsonb),
        ('eng', 'Modal verbs', 'Модальные глаголы выражают отношение: возможность, обязанность, совет, разрешение. Без них речь звучит грубо или неточно.

## Способность и разрешение
can/could: *I can swim. Could you help me?* (could — вежливее)

## Обязанность
must — внутреннее убеждение или правило, have to — внешняя необходимость, mustn''t — запрет, don''t have to — нет необходимости.

## Совет и вероятность
should — совет, might/may — возможно, must — почти уверен: *She must be at home.*

## Пример
- *You **should** practise every day.*
- *Students **must not** use phones during the test.*
- *You **don''t have to** come early — the meeting starts at 10.*', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Способность и разрешение
- Обязанность
- Совет и вероятность

## Теория
### Способность и разрешение
can/could: *I can swim. Could you help me?* (could — вежливее)

### Обязанность
must — внутреннее убеждение или правило, have to — внешняя необходимость, mustn''t — запрет, don''t have to — нет необходимости.

### Совет и вероятность
should — совет, might/may — возможно, must — почти уверен: *She must be at home.*

## Подробнее
После модальных глаголов идёт инфинитив без to (*can swim*, *should go*), и они не изменяются по лицам: *she can*, а не *she cans*.

Mustn''t и don''t have to — совершенно разные вещи: первое запрещает, второе разрешает не делать.

Прошедшая форма: *could* (умел), *had to* (пришлось), *should have done* (стоило сделать, но не сделал).

## Разбор примера
- *You **should** practise every day.*
- *Students **must not** use phones during the test.*
- *You **don''t have to** come early — the meeting starts at 10.*

## Типичные ошибки
- *You must to go.*
- Путать mustn''t и don''t have to.

## Практика
Напишите правила для онлайн-урока (must/mustn''t) и 5 советов новичку (should).

## Итоги
- **Способность и разрешение.** can/could: *I can swim.
- **Обязанность.** must — внутреннее убеждение или правило, have to — внешняя необходимость, mustn''t — запрет, don''t have to — нет необходимости.
- **Совет и вероятность.** should — совет, might/may — возможно, must — почти уверен: *She must be at home.*.

## Вопросы для самопроверки
1. Choose: You ___ smoke here. It''s forbidden.
2. Polite request:
3. ''It''s Sunday, you ___ get up early.'' (no necessity)', '[{"q": "Choose: You ___ smoke here. It''s forbidden.", "options": ["mustn''t", "don''t have to", "shouldn''t to"], "answer": 0, "explain": "Запрет — mustn''t."}, {"q": "Polite request:", "options": ["Can you to help?", "Could you help me?", "Must you help me?"], "answer": 1, "explain": "Could — вежливая просьба."}, {"q": "''It''s Sunday, you ___ get up early.'' (no necessity)", "options": ["mustn''t", "don''t have to", "can''t"], "answer": 1, "explain": "Нет необходимости — don''t have to."}]'::jsonb),
        ('eng', 'Conditionals 0–1', 'Условные предложения помогают говорить о фактах и реальных возможностях: «если…, то…».

## Zero Conditional
Общие истины: *If you heat water to 100°C, it boils.* (Present + Present)

## First Conditional
Реальная ситуация в будущем: *If it rains, we''ll stay at home.* (Present + will)

## Unless
= if not: *Unless you hurry, you''ll be late.*

## Пример
- *If I **finish** early, I''**ll call** you.*
- *If you **mix** blue and yellow, you **get** green.*', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Zero Conditional
- First Conditional
- Unless

## Теория
### Zero Conditional
Общие истины: *If you heat water to 100°C, it boils.* (Present + Present)

### First Conditional
Реальная ситуация в будущем: *If it rains, we''ll stay at home.* (Present + will)

### Unless
= if not: *Unless you hurry, you''ll be late.*

## Подробнее
В части с if будущее время не используется: *If it rains* (не *will rain*). Части можно менять местами, запятая ставится, только если if-часть стоит первой.

Вместо will во второй части возможны модальные глаголы и повелительное наклонение: *If you see Tom, tell him to call me.*

Похожие союзы: as soon as, when, until, provided that — работают по тем же правилам времени.

## Разбор примера
- *If I **finish** early, I''**ll call** you.*
- *If you **mix** blue and yellow, you **get** green.*

## Типичные ошибки
- *If it will rain…*
- Путать when (точно случится) и if (может случиться).

## Практика
Составьте цепочку из 8 предложений First Conditional: «If I learn English, I''ll…» — каждое следующее начинается с результата предыдущего.

## Итоги
- **Zero Conditional.** Общие истины: *If you heat water to 100°C, it boils.* (Present + Present).
- **First Conditional.** Реальная ситуация в будущем: *If it rains, we''ll stay at home.* (Present + will).
- **Unless.** = if not: *Unless you hurry, you''ll be late.*.

## Вопросы для самопроверки
1. Choose: If it ___ tomorrow, we''ll cancel the trip.
2. Zero Conditional describes:
3. ''Unless'' means:', '[{"q": "Choose: If it ___ tomorrow, we''ll cancel the trip.", "options": ["will rain", "rains", "rained"], "answer": 1, "explain": "В if-части — Present Simple."}, {"q": "Zero Conditional describes:", "options": ["General truths", "Imaginary situations", "Past regrets"], "answer": 0, "explain": "Нулевой тип — общие истины."}, {"q": "''Unless'' means:", "options": ["if", "if not", "when"], "answer": 1, "explain": "Unless = if not."}]'::jsonb),
        ('eng', 'Conditionals 2–3', 'Второй и третий типы условных предложений — о воображаемом: что было бы, если бы…

## Second Conditional
Нереальное настоящее/будущее: *If I had more time, I would travel.* (Past + would)

## Third Conditional
Нереальное прошлое: *If I had studied, I would have passed.* (Past Perfect + would have + V3)

## Were
В формальной речи *If I were you…* для всех лиц — так дают советы.

## Пример
- *If I **won** a million, I **would buy** a house.* (маловероятно)
- *If she **had left** earlier, she **wouldn''t have missed** the train.* (уже не изменить)', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Second Conditional
- Third Conditional
- Were

## Теория
### Second Conditional
Нереальное настоящее/будущее: *If I had more time, I would travel.* (Past + would)

### Third Conditional
Нереальное прошлое: *If I had studied, I would have passed.* (Past Perfect + would have + V3)

### Were
В формальной речи *If I were you…* для всех лиц — так дают советы.

## Подробнее
Смешанные условные связывают прошлое и настоящее: *If I had taken that job, I would be rich now.*

Вместо would можно использовать could и might: *If we had a car, we could go to the lake.*

I wish тоже строится по этой логике: *I wish I knew* (сейчас не знаю), *I wish I had known* (тогда не знал).

## Разбор примера
- *If I **won** a million, I **would buy** a house.* (маловероятно)
- *If she **had left** earlier, she **wouldn''t have missed** the train.* (уже не изменить)

## Типичные ошибки
- *If I would have…* в if-части.
- *If I will have money…* для нереального настоящего.

## Практика
Напишите 5 предложений о том, что бы вы изменили в своём городе (2nd), и 5 — о том, что было бы, если бы в прошлом вы поступили иначе (3rd).

## Итоги
- **Second Conditional.** Нереальное настоящее/будущее: *If I had more time, I would travel.* (Past + would).
- **Third Conditional.** Нереальное прошлое: *If I had studied, I would have passed.* (Past Perfect + would have + V3).
- **Were.** В формальной речи *If I were you…* для всех лиц — так дают советы.

## Вопросы для самопроверки
1. Choose: If I ___ you, I would apologise.
2. Third Conditional refers to:
3. Complete: If he had studied, he ___ passed.', '[{"q": "Choose: If I ___ you, I would apologise.", "options": ["am", "were", "will be"], "answer": 1, "explain": "If I were you — устойчивая форма совета."}, {"q": "Third Conditional refers to:", "options": ["The future", "The present", "The past"], "answer": 2, "explain": "Третий тип — нереальное прошлое."}, {"q": "Complete: If he had studied, he ___ passed.", "options": ["would", "would have", "will have"], "answer": 1, "explain": "would have + V3."}]'::jsonb),
        ('eng', 'Passive voice', 'Пассивный залог нужен, когда важно действие, а не тот, кто его совершил. Он часто встречается в новостях, инструкциях и деловых письмах.

## Форма
be + третья форма глагола: *The report **is written**. The bridge **was built** in 1990.*

## Когда используем
Исполнитель неизвестен, неважен или очевиден: *My bike was stolen. English is spoken here.*

## By
Исполнителя можно указать через by: *The novel was written by Tolstoy.*

## Пример
- Active: *They **will deliver** the parcel tomorrow.*
- Passive: *The parcel **will be delivered** tomorrow.*', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Форма
- Когда используем
- By

## Теория
### Форма
be + третья форма глагола: *The report **is written**. The bridge **was built** in 1990.*

### Когда используем
Исполнитель неизвестен, неважен или очевиден: *My bike was stolen. English is spoken here.*

### By
Исполнителя можно указать через by: *The novel was written by Tolstoy.*

## Подробнее
Время показывает глагол be: *is done* (Present), *was done* (Past), *has been done* (Present Perfect), *will be done* (Future), *is being done* (Continuous).

В научном и деловом стиле пассив делает текст нейтральным: *The data were collected and analysed.*

Конструкция *have something done* — услуга, которую выполняет другой человек: *I had my hair cut.*

## Разбор примера
- Active: *They **will deliver** the parcel tomorrow.*
- Passive: *The parcel **will be delivered** tomorrow.*

## Типичные ошибки
- Пропускать be: *The house built in 1990.*
- Ставить by там, где исполнитель очевиден.

## Практика
Перепишите 10 предложений из новостей в пассивный залог и обратно.

## Итоги
- **Форма.** be + третья форма глагола: *The report **is written**.
- **Когда используем.** Исполнитель неизвестен, неважен или очевиден: *My bike was stolen.
- **By.** Исполнителя можно указать через by: *The novel was written by Tolstoy.*.

## Вопросы для самопроверки
1. Passive of ''They clean the office every day'':
2. Choose: The museum ___ in 1890.
3. We use passive when:', '[{"q": "Passive of ''They clean the office every day'':", "options": ["The office cleans every day.", "The office is cleaned every day.", "The office was clean."], "answer": 1, "explain": "is + V3 в Present Simple."}, {"q": "Choose: The museum ___ in 1890.", "options": ["built", "was built", "has build"], "answer": 1, "explain": "Past Simple Passive."}, {"q": "We use passive when:", "options": ["The doer is unknown or unimportant", "We want to sound informal", "Always with people"], "answer": 0, "explain": "Фокус на действии, а не исполнителе."}]'::jsonb),
        ('eng', 'Reported speech', 'Косвенная речь нужна, чтобы пересказать чужие слова: «Он сказал, что…». В английском при этом обычно «сдвигаются» времена.

## Сдвиг времён
Present → Past, Past → Past Perfect, will → would: *"I''m tired" → She said she was tired.*

## Say и tell
*say (that)…*, но *tell somebody (that)…*: *He told me he was busy.*

## Вопросы и просьбы
*She asked if I liked jazz. He asked me to close the door.*

## Пример
- *"I will call you tomorrow."* → *He said he **would call** me **the next day**.*
- *"Where do you live?"* → *She asked where I **lived**.*', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Сдвиг времён
- Say и tell
- Вопросы и просьбы

## Теория
### Сдвиг времён
Present → Past, Past → Past Perfect, will → would: *"I''m tired" → She said she was tired.*

### Say и tell
*say (that)…*, но *tell somebody (that)…*: *He told me he was busy.*

### Вопросы и просьбы
*She asked if I liked jazz. He asked me to close the door.*

## Подробнее
Меняются и указатели времени и места: now → then, today → that day, tomorrow → the next day, here → there.

Если сказанное остаётся правдой, сдвиг можно не делать: *He said the Earth is round.*

В косвенных вопросах прямой порядок слов, без do/does: *She asked where I lived*, а не *where did I live*.

## Разбор примера
- *"I will call you tomorrow."* → *He said he **would call** me **the next day**.*
- *"Where do you live?"* → *She asked where I **lived**.*

## Типичные ошибки
- *He said me…* вместо *He told me…*
- Вопросительный порядок слов в косвенном вопросе.

## Практика
Перескажите в косвенной речи короткий диалог из сериала (10 реплик).

## Итоги
- **Сдвиг времён.** Present → Past, Past → Past Perfect, will → would: *"I''m tired" → She said she was tired.*.
- **Say и tell.** *say (that)…*, но *tell somebody (that)…*: *He told me he was busy.*.
- **Вопросы и просьбы.** *She asked if I liked jazz.

## Вопросы для самопроверки
1. "I am busy" → He said he ___ busy.
2. Choose: She ___ me that she was late.
3. "Do you like tea?" → He asked ___.', '[{"q": "\"I am busy\" → He said he ___ busy.", "options": ["is", "was", "be"], "answer": 1, "explain": "Present сдвигается в Past."}, {"q": "Choose: She ___ me that she was late.", "options": ["said", "told", "asked"], "answer": 1, "explain": "Tell + объект (me)."}, {"q": "\"Do you like tea?\" → He asked ___.", "options": ["if I liked tea", "do I like tea", "did I like tea"], "answer": 0, "explain": "Косвенный вопрос — if + прямой порядок."}]'::jsonb),
        ('eng', 'Phrasal verbs', 'Фразовые глаголы — глагол плюс частица, которые вместе дают новое значение. Носители используют их постоянно.

## Что это
*look* — смотреть, *look for* — искать, *look after* — заботиться, *look up* — найти в словаре.

## Разделяемые
Некоторые позволяют вставить дополнение внутрь: *turn the light off / turn it off* (местоимение — только внутри).

## Учим в контексте
Запоминайте целыми фразами и темами: работа (*take on, set up*), отношения (*get on with, fall out*).

## Пример
- *Can you **pick** me **up** at 7?*
- *I **gave up** sugar last year.*
- *We **ran out of** milk.*', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Что это
- Разделяемые
- Учим в контексте

## Теория
### Что это
*look* — смотреть, *look for* — искать, *look after* — заботиться, *look up* — найти в словаре.

### Разделяемые
Некоторые позволяют вставить дополнение внутрь: *turn the light off / turn it off* (местоимение — только внутри).

### Учим в контексте
Запоминайте целыми фразами и темами: работа (*take on, set up*), отношения (*get on with, fall out*).

## Подробнее
Одна частица может менять смысл по-разному, но у частиц есть «общие значения»: up — завершённость или увеличение (*eat up, speak up*), off — отделение или прекращение (*switch off, take off*).

В деловой речи фразовые глаголы часто заменяют формальными синонимами: *find out → discover*, *put off → postpone*.

Ведите личный словарик: фразовый глагол, пример из жизни, перевод. 5 новых в неделю — и через полгода вы заметите разницу.

## Разбор примера
- *Can you **pick** me **up** at 7?*
- *I **gave up** sugar last year.*
- *We **ran out of** milk.*

## Типичные ошибки
- *Turn off it* вместо *turn it off*.
- Переводить фразовый глагол по частям.

## Практика
Выучите 10 фразовых глаголов на тему «Работа и учёба» и используйте их в коротком рассказе о своём дне.

## Итоги
- **Что это.** *look* — смотреть, *look for* — искать, *look after* — заботиться, *look up* — найти в словаре.
- **Разделяемые.** Некоторые позволяют вставить дополнение внутрь: *turn the light off / turn it off* (местоимение — только внутри).
- **Учим в контексте.** Запоминайте целыми фразами и темами: работа (*take on, set up*), отношения (*get on with, fall out*).

## Вопросы для самопроверки
1. ''Look for'' means:
2. Correct:
3. ''Give up'' means:', '[{"q": "''Look for'' means:", "options": ["искать", "заботиться", "смотреть вверх"], "answer": 0, "explain": "Look for — искать."}, {"q": "Correct:", "options": ["Turn off it.", "Turn it off.", "Turn off."], "answer": 1, "explain": "Местоимение ставится между глаголом и частицей."}, {"q": "''Give up'' means:", "options": ["отдать", "бросить, сдаться", "поднять"], "answer": 1, "explain": "Give up — прекратить делать что-то."}]'::jsonb),
        ('eng', 'Speaking club: debates', 'Дебаты — лучшая тренировка беглости: нужно быстро формулировать мысль, аргументировать и вежливо возражать.

## Структура аргумента
Point → Reason → Example → Point: тезис, причина, пример, вывод.

## Фразы для мнения
*In my view…, I strongly believe…, It seems to me that…*

## Вежливое несогласие
*I see your point, but… / That''s true to some extent, however…*

## Пример
**Motion:** *Remote work is better than office work.*

*I strongly believe remote work is better **because** people save time on commuting. **For example**, I save two hours a day. **That''s why** I''m more productive at home.*', 5, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Структура аргумента
- Фразы для мнения
- Вежливое несогласие

## Теория
### Структура аргумента
Point → Reason → Example → Point: тезис, причина, пример, вывод.

### Фразы для мнения
*In my view…, I strongly believe…, It seems to me that…*

### Вежливое несогласие
*I see your point, but… / That''s true to some extent, however…*

## Подробнее
Связки делают речь логичной: *firstly, moreover, on the other hand, as a result, to sum up*.

Не бойтесь пауз — используйте «филлеры»: *Well…, Let me think…, That''s an interesting question.* Это естественнее, чем молчание.

Слушайте оппонента и перефразируйте его мысль перед ответом: *So you''re saying that… But…* — так вы показываете уважение и выигрываете время.

## Разбор примера
**Motion:** *Remote work is better than office work.*

*I strongly believe remote work is better **because** people save time on commuting. **For example**, I save two hours a day. **That''s why** I''m more productive at home.*

## Типичные ошибки
- Перечислять аргументы без примеров.
- Перебивать без вежливых фраз.

## Практика
Подготовьте по 3 аргумента «за» и «против» темы «Social media do more harm than good».

## Итоги
- **Структура аргумента.** Point → Reason → Example → Point: тезис, причина, пример, вывод.
- **Фразы для мнения.** *In my view…, I strongly believe…, It seems to me that…*.
- **Вежливое несогласие.** *I see your point, but… / That''s true to some extent, however…*.

## Вопросы для самопроверки
1. PREP structure is:
2. Polite disagreement:
3. Which is a linking word?', '[{"q": "PREP structure is:", "options": ["Point, Reason, Example, Point", "Plan, Read, Edit, Print", "Problem, Result, End, Pause"], "answer": 0, "explain": "Тезис, причина, пример, вывод."}, {"q": "Polite disagreement:", "options": ["You''re wrong.", "I see your point, but…", "No way."], "answer": 1, "explain": "Сначала признаём точку зрения собеседника."}, {"q": "Which is a linking word?", "options": ["moreover", "table", "quickly"], "answer": 0, "explain": "Moreover — «более того»."}]'::jsonb),
        ('eng', 'Final speaking test', 'Итоговое устное задание проверяет, как вы применяете грамматику и лексику курса в живой речи.

## Формат
Монолог 2 минуты по карточке, затем диалог с преподавателем 3–4 минуты.

## Критерии
Беглость, грамматическая точность, словарный запас, произношение, решение коммуникативной задачи.

## Подготовка
Есть 1 минута на заметки: запишите 3–4 пункта плана и ключевые слова.

## Пример
**Карточка:** *Describe a skill you would like to learn.*
- what it is
- why you want to learn it
- how you are going to learn it
- how it will change your life', 5, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Формат
- Критерии
- Подготовка

## Теория
### Формат
Монолог 2 минуты по карточке, затем диалог с преподавателем 3–4 минуты.

### Критерии
Беглость, грамматическая точность, словарный запас, произношение, решение коммуникативной задачи.

### Подготовка
Есть 1 минута на заметки: запишите 3–4 пункта плана и ключевые слова.

## Подробнее
Используйте разные времена и конструкции курса: Present Perfect для опыта, conditionals для гипотез, модальные глаголы для советов. Экзаменатор отмечает разнообразие.

Если забыли слово — объясните его другими словами: *It''s a thing you use to…*. Это навык, который тоже оценивается.

Говорите чуть медленнее обычного: чёткость важнее скорости.

## Разбор примера
**Карточка:** *Describe a skill you would like to learn.*
- what it is
- why you want to learn it
- how you are going to learn it
- how it will change your life

## Типичные ошибки
- Заучивать монолог наизусть.
- Отвечать односложно в диалоге.

## Практика
Запишите на диктофон двухминутный монолог по карточке и прослушайте: отметьте паузы и ошибки.

## Итоги
- **Формат.** Монолог 2 минуты по карточке, затем диалог с преподавателем 3–4 минуты.
- **Критерии.** Беглость, грамматическая точность, словарный запас, произношение, решение коммуникативной задачи.
- **Подготовка.** Есть 1 минута на заметки: запишите 3–4 пункта плана и ключевые слова.

## Вопросы для самопроверки
1. How long is the monologue?
2. If you forget a word, you should:
3. Which is NOT a criterion?', '[{"q": "How long is the monologue?", "options": ["30 seconds", "2 minutes", "10 minutes"], "answer": 1, "explain": "Монолог по карточке — 2 минуты."}, {"q": "If you forget a word, you should:", "options": ["Stop talking", "Paraphrase it", "Switch to Russian"], "answer": 1, "explain": "Объяснить другими словами."}, {"q": "Which is NOT a criterion?", "options": ["Fluency", "Handwriting", "Pronunciation"], "answer": 1, "explain": "Почерк в устной части не оценивается."}]'::jsonb),
        ('eng', 'Present Simple / Continuous', 'Начинаем с повторения настоящих времён: они встречаются в каждом разговоре — о себе, своей работе и планах.

## Present Simple
Факты, привычки, расписания: *I work in IT. The train leaves at 7.* В третьем лице добавляем -s: *she works*.

## Present Continuous
Действие прямо сейчас или временная ситуация: *I''m reading. She''s living with friends this month.*

## Stative verbs
Глаголы состояния (know, like, want, believe) обычно не используют в Continuous: *I know*, а не *I''m knowing*.

## Пример
**Сравните:**
- *I usually **drink** tea, but today I''**m drinking** coffee.*
- *He **works** from home on Fridays.* / *He''**s working** on a new project this week.*', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Present Simple
- Present Continuous
- Stative verbs

## Теория
### Present Simple
Факты, привычки, расписания: *I work in IT. The train leaves at 7.* В третьем лице добавляем -s: *she works*.

### Present Continuous
Действие прямо сейчас или временная ситуация: *I''m reading. She''s living with friends this month.*

### Stative verbs
Глаголы состояния (know, like, want, believe) обычно не используют в Continuous: *I know*, а не *I''m knowing*.

## Подробнее
Маркеры времени помогают выбрать форму: always, usually, every day → Simple; now, at the moment, this week, currently → Continuous.

Present Continuous также описывает договорённости о ближайшем будущем: *I''m meeting my manager tomorrow at 10.*

Present Perfect тоже «настоящее время»: он связывает прошлое с настоящим. Подробно разберём его на третьем занятии.

## Разбор примера
**Сравните:**
- *I usually **drink** tea, but today I''**m drinking** coffee.*
- *He **works** from home on Fridays.* / *He''**s working** on a new project this week.*

## Типичные ошибки
- *She work* вместо *she works*.
- *I''m understanding* вместо *I understand*.

## Практика
Напишите 10 предложений о своей неделе: 5 о привычках (Simple) и 5 о том, что происходит сейчас или временно (Continuous).

## Итоги
- **Present Simple.** Факты, привычки, расписания: *I work in IT.
- **Present Continuous.** Действие прямо сейчас или временная ситуация: *I''m reading.
- **Stative verbs.** Глаголы состояния (know, like, want, believe) обычно не используют в Continuous: *I know*, а не *I''m knowing*.

## Вопросы для самопроверки
1. Choose: She ___ in a bank.
2. Choose: Look! It ___.
3. Which verb is usually NOT used in Continuous?', '[{"q": "Choose: She ___ in a bank.", "options": ["work", "works", "is work"], "answer": 1, "explain": "Третье лицо единственного числа — works."}, {"q": "Choose: Look! It ___.", "options": ["snows", "is snowing", "snow"], "answer": 1, "explain": "Действие происходит прямо сейчас."}, {"q": "Which verb is usually NOT used in Continuous?", "options": ["play", "know", "run"], "answer": 1, "explain": "Know — глагол состояния."}]'::jsonb),
        ('robo', 'Знакомство с Arduino и средой разработки', 'Arduino — маленькая плата-компьютер, которая управляет светодиодами, моторами и датчиками. С неё начинают почти все робототехники.

## Плата Arduino Uno
Микроконтроллер, цифровые пины 0–13, аналоговые входы A0–A5, питание 5 В и 3,3 В, USB для загрузки программ.

## Arduino IDE
Программа пишется на упрощённом C++ (скетч) и загружается кнопкой «Загрузить». Выбор платы и порта — в меню «Инструменты».

## setup и loop
`setup()` выполняется один раз при включении, `loop()` — повторяется бесконечно.

## Пример
```cpp
void setup() {
  pinMode(LED_BUILTIN, OUTPUT);
}
void loop() {
  digitalWrite(LED_BUILTIN, HIGH);  // включить
  delay(500);                       // подождать 0,5 с
  digitalWrite(LED_BUILTIN, LOW);   // выключить
  delay(500);
}
```', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Плата Arduino Uno
- Arduino IDE
- setup и loop

## Теория
### Плата Arduino Uno
Микроконтроллер, цифровые пины 0–13, аналоговые входы A0–A5, питание 5 В и 3,3 В, USB для загрузки программ.

### Arduino IDE
Программа пишется на упрощённом C++ (скетч) и загружается кнопкой «Загрузить». Выбор платы и порта — в меню «Инструменты».

### setup и loop
`setup()` выполняется один раз при включении, `loop()` — повторяется бесконечно.

## Подробнее
На плате есть встроенный светодиод на пине 13 (`LED_BUILTIN`) — первая программа «Blink» работает без единого провода.

Монитор порта (Ctrl+Shift+M) показывает сообщения от платы: `Serial.begin(9600)` в setup и `Serial.println("Привет")` в loop. Это главный инструмент отладки.

Симулятор Tinkercad Circuits позволяет собирать схемы и запускать скетчи прямо в браузере — удобно, если плата ещё не приехала.

## Разбор примера
```cpp
void setup() {
  pinMode(LED_BUILTIN, OUTPUT);
}
void loop() {
  digitalWrite(LED_BUILTIN, HIGH);  // включить
  delay(500);                       // подождать 0,5 с
  digitalWrite(LED_BUILTIN, LOW);   // выключить
  delay(500);
}
```

## Типичные ошибки
- Не выбрать порт или плату в IDE — загрузка не проходит.
- Забыть точку с запятой в конце строки.

## Практика
Измените скетч Blink так, чтобы светодиод мигал сигналом SOS (три коротких, три длинных, три коротких).

## Итоги
- **Плата Arduino Uno.** Микроконтроллер, цифровые пины 0–13, аналоговые входы A0–A5, питание 5 В и 3,3 В, USB для загрузки программ.
- **Arduino IDE.** Программа пишется на упрощённом C++ (скетч) и загружается кнопкой «Загрузить».
- **setup и loop.** `setup()` выполняется один раз при включении, `loop()` — повторяется бесконечно.

## Вопросы для самопроверки
1. Какая функция выполняется один раз при включении?
2. Что делает delay(1000)?
3. На каком пине встроенный светодиод Arduino Uno?', '[{"q": "Какая функция выполняется один раз при включении?", "options": ["loop()", "setup()", "main()"], "answer": 1, "explain": "setup запускается один раз, loop — бесконечно."}, {"q": "Что делает delay(1000)?", "options": ["Ждёт 1 секунду", "Ждёт 1000 секунд", "Мигает 1000 раз"], "answer": 0, "explain": "Задержка задаётся в миллисекундах."}, {"q": "На каком пине встроенный светодиод Arduino Uno?", "options": ["13", "0", "A0"], "answer": 0, "explain": "LED_BUILTIN — пин 13."}]'::jsonb);
    INSERT INTO tmp_materials VALUES
        ('robo', 'Электрическая цепь: ток, напряжение, резистор', 'Чтобы не спалить светодиод и плату, нужно понимать три величины: напряжение, ток и сопротивление.

## Величины
Напряжение U (вольты) — «давление», ток I (амперы) — поток зарядов, сопротивление R (омы) — препятствие.

## Закон Ома
`I = U / R`. Отсюда `R = U / I` — так подбирают резистор.

## Макетная плата
Breadboard позволяет собирать схемы без пайки: отверстия соединены рядами, по краям — шины питания.

## Пример
**Расчёт резистора для светодиода:** питание 5 В, на светодиоде падает 2 В, нужный ток 20 мА.

`R = (5 − 2) / 0,02 = 150 Ом` → берём ближайший стандартный 220 Ом (ток чуть меньше — светодиод проживёт дольше).', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Величины
- Закон Ома
- Макетная плата

## Теория
### Величины
Напряжение U (вольты) — «давление», ток I (амперы) — поток зарядов, сопротивление R (омы) — препятствие.

### Закон Ома
`I = U / R`. Отсюда `R = U / I` — так подбирают резистор.

### Макетная плата
Breadboard позволяет собирать схемы без пайки: отверстия соединены рядами, по краям — шины питания.

## Подробнее
Цепь должна быть замкнута: ток идёт от плюса через нагрузку к минусу (GND). Разрыв в любом месте — и ничего не работает.

Короткое замыкание — соединение плюса с минусом без нагрузки: ток резко растёт, плата может выйти из строя. Всегда проверяйте схему перед подачей питания.

Мультиметр измеряет напряжение (параллельно), ток (последовательно) и сопротивление (при выключенном питании). Это второй после монитора порта инструмент отладки.

## Разбор примера
**Расчёт резистора для светодиода:** питание 5 В, на светодиоде падает 2 В, нужный ток 20 мА.

`R = (5 − 2) / 0,02 = 150 Ом` → берём ближайший стандартный 220 Ом (ток чуть меньше — светодиод проживёт дольше).

## Типичные ошибки
- Подключить светодиод без резистора.
- Перепутать полярность светодиода: длинная ножка — плюс.

## Практика
Соберите на макетной плате цепь «питание 5 В → резистор 220 Ом → светодиод → GND» и измерьте мультиметром напряжение на резисторе.

## Итоги
- **Величины.** Напряжение U (вольты) — «давление», ток I (амперы) — поток зарядов, сопротивление R (омы) — препятствие.
- **Закон Ома.** `I = U / R`.
- **Макетная плата.** Breadboard позволяет собирать схемы без пайки: отверстия соединены рядами, по краям — шины питания.

## Вопросы для самопроверки
1. Закон Ома:
2. Зачем резистор последовательно со светодиодом?
3. Какая ножка светодиода — плюс (анод)?', '[{"q": "Закон Ома:", "options": ["I = U · R", "I = U / R", "I = R / U"], "answer": 1, "explain": "Ток равен напряжению, делённому на сопротивление."}, {"q": "Зачем резистор последовательно со светодиодом?", "options": ["Ограничить ток", "Увеличить яркость", "Для красоты"], "answer": 0, "explain": "Без ограничения тока светодиод сгорит."}, {"q": "Какая ножка светодиода — плюс (анод)?", "options": ["Длинная", "Короткая", "Любая"], "answer": 0, "explain": "Анод — длинная ножка."}]'::jsonb),
        ('robo', 'Светодиоды и цифровые выходы', 'Цифровой выход может быть только в двух состояниях: HIGH (5 В) или LOW (0 В). Этого хватает, чтобы сделать светофор или гирлянду.

## pinMode
`pinMode(pin, OUTPUT)` в setup настраивает пин на выход.

## digitalWrite
`digitalWrite(pin, HIGH)` — включить, `LOW` — выключить.

## Ток пина
Один пин выдаёт до 20–40 мА — хватит для светодиода, но не для мотора.

## Пример
```cpp
const int RED = 2, YELLOW = 3, GREEN = 4;
void setup() {
  pinMode(RED, OUTPUT); pinMode(YELLOW, OUTPUT); pinMode(GREEN, OUTPUT);
}
void loop() {
  digitalWrite(RED, HIGH);    delay(3000); digitalWrite(RED, LOW);
  digitalWrite(YELLOW, HIGH); delay(1000); digitalWrite(YELLOW, LOW);
  digitalWrite(GREEN, HIGH);  delay(3000); digitalWrite(GREEN, LOW);
}
```', 6, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- pinMode
- digitalWrite
- Ток пина

## Теория
### pinMode
`pinMode(pin, OUTPUT)` в setup настраивает пин на выход.

### digitalWrite
`digitalWrite(pin, HIGH)` — включить, `LOW` — выключить.

### Ток пина
Один пин выдаёт до 20–40 мА — хватит для светодиода, но не для мотора.

## Подробнее
Константы с понятными именами (`RED`, `GREEN`) вместо номеров пинов делают программу читаемой: при переносе схемы достаточно поменять одну строку.

Массивы и циклы сокращают код гирлянды: `int leds[] = {2,3,4,5,6};` и `for (int i = 0; i < 5; i++) digitalWrite(leds[i], HIGH);`.

delay останавливает всю программу. Для одновременных действий используют `millis()` — счётчик миллисекунд с момента включения; это разберём на уроке про датчики.

## Разбор примера
```cpp
const int RED = 2, YELLOW = 3, GREEN = 4;
void setup() {
  pinMode(RED, OUTPUT); pinMode(YELLOW, OUTPUT); pinMode(GREEN, OUTPUT);
}
void loop() {
  digitalWrite(RED, HIGH);    delay(3000); digitalWrite(RED, LOW);
  digitalWrite(YELLOW, HIGH); delay(1000); digitalWrite(YELLOW, LOW);
  digitalWrite(GREEN, HIGH);  delay(3000); digitalWrite(GREEN, LOW);
}
```

## Типичные ошибки
- Забыть pinMode — светодиод светит тускло.
- Подключать мотор напрямую к пину.

## Практика
Соберите светофор из трёх светодиодов и добавьте мигание зелёного перед переключением на жёлтый.

## Итоги
- **pinMode.** `pinMode(pin, OUTPUT)` в setup настраивает пин на выход.
- **digitalWrite.** `digitalWrite(pin, HIGH)` — включить, `LOW` — выключить.
- **Ток пина.** Один пин выдаёт до 20–40 мА — хватит для светодиода, но не для мотора.

## Вопросы для самопроверки
1. Какое напряжение на пине при HIGH?
2. Где вызывают pinMode?
3. Можно ли подключить мотор напрямую к пину?', '[{"q": "Какое напряжение на пине при HIGH?", "options": ["0 В", "5 В", "12 В"], "answer": 1, "explain": "Для Arduino Uno HIGH — 5 В."}, {"q": "Где вызывают pinMode?", "options": ["В setup()", "В конце loop()", "Не нужно"], "answer": 0, "explain": "Настройка пинов делается один раз в setup."}, {"q": "Можно ли подключить мотор напрямую к пину?", "options": ["Да", "Нет, нужен драйвер", "Только маленький"], "answer": 1, "explain": "Пин не выдаст нужный ток."}]'::jsonb),
        ('robo', 'Кнопки и цифровые входы', 'Кнопка — простейший датчик. Научимся считывать её состояние и избавляться от «дребезга» контактов.

## digitalRead
`pinMode(pin, INPUT_PULLUP)` и `digitalRead(pin)` возвращают HIGH или LOW.

## Подтягивающий резистор
Без него вход «висит в воздухе» и читает случайные значения. INPUT_PULLUP включает встроенный резистор: не нажата — HIGH, нажата — LOW.

## Дребезг
Контакты кнопки пружинят, и одно нажатие читается как несколько. Решение — короткая пауза или проверка через millis().

## Пример
```cpp
const int BTN = 7, LED = 13;
bool on = false;
void setup() { pinMode(BTN, INPUT_PULLUP); pinMode(LED, OUTPUT); }
void loop() {
  if (digitalRead(BTN) == LOW) {   // нажата
    on = !on;
    digitalWrite(LED, on);
    delay(250);                    // защита от дребезга
  }
}
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- digitalRead
- Подтягивающий резистор
- Дребезг

## Теория
### digitalRead
`pinMode(pin, INPUT_PULLUP)` и `digitalRead(pin)` возвращают HIGH или LOW.

### Подтягивающий резистор
Без него вход «висит в воздухе» и читает случайные значения. INPUT_PULLUP включает встроенный резистор: не нажата — HIGH, нажата — LOW.

### Дребезг
Контакты кнопки пружинят, и одно нажатие читается как несколько. Решение — короткая пауза или проверка через millis().

## Подробнее
Логика INPUT_PULLUP инвертирована: нажатая кнопка даёт LOW. Это поначалу путает, но избавляет от внешнего резистора.

Для отслеживания момента нажатия (а не удержания) сравнивают текущее состояние с предыдущим: событие — переход HIGH → LOW.

Переменная состояния (`bool on`) превращает кнопку в переключатель: так делают выключатель света, смену режимов робота.

## Разбор примера
```cpp
const int BTN = 7, LED = 13;
bool on = false;
void setup() { pinMode(BTN, INPUT_PULLUP); pinMode(LED, OUTPUT); }
void loop() {
  if (digitalRead(BTN) == LOW) {   // нажата
    on = !on;
    digitalWrite(LED, on);
    delay(250);                    // защита от дребезга
  }
}
```

## Типичные ошибки
- Читать вход без подтяжки — случайные срабатывания.
- Ожидать HIGH при нажатии с INPUT_PULLUP.

## Практика
Сделайте игру «Реакция»: светодиод загорается через случайное время, игрок жмёт кнопку, в монитор порта выводится время реакции в миллисекундах.

## Итоги
- **digitalRead.** `pinMode(pin, INPUT_PULLUP)` и `digitalRead(pin)` возвращают HIGH или LOW.
- **Подтягивающий резистор.** Без него вход «висит в воздухе» и читает случайные значения.
- **Дребезг.** Контакты кнопки пружинят, и одно нажатие читается как несколько.

## Вопросы для самопроверки
1. Что вернёт digitalRead нажатой кнопки с INPUT_PULLUP?
2. Что такое дребезг контактов?
3. Зачем подтягивающий резистор?', '[{"q": "Что вернёт digitalRead нажатой кнопки с INPUT_PULLUP?", "options": ["HIGH", "LOW", "1023"], "answer": 1, "explain": "Подтяжка к плюсу, нажатие соединяет с GND."}, {"q": "Что такое дребезг контактов?", "options": ["Многократное срабатывание при одном нажатии", "Поломка кнопки", "Шум мотора"], "answer": 0, "explain": "Контакты пружинят и дают серию импульсов."}, {"q": "Зачем подтягивающий резистор?", "options": ["Чтобы вход не был в неопределённом состоянии", "Для яркости", "Для защиты от воды"], "answer": 0, "explain": "Без подтяжки вход читает шум."}]'::jsonb),
        ('robo', 'Аналоговые датчики', 'Мир не состоит из «да» и «нет»: свет, температура, положение ручки меняются плавно. Для этого есть аналоговые входы.

## analogRead
`analogRead(A0)` возвращает число от 0 до 1023 — напряжение от 0 до 5 В.

## Делитель напряжения
Фоторезистор или потенциометр включают с постоянным резистором — напряжение в средней точке зависит от освещённости или положения.

## map
`map(value, 0, 1023, 0, 100)` переводит показания в нужный диапазон, например в проценты.

## Пример
```cpp
void setup() { Serial.begin(9600); }
void loop() {
  int raw = analogRead(A0);              // фоторезистор
  int light = map(raw, 0, 1023, 0, 100);
  Serial.print("Освещённость: ");
  Serial.print(light);
  Serial.println(" %");
  delay(300);
}
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- analogRead
- Делитель напряжения
- map

## Теория
### analogRead
`analogRead(A0)` возвращает число от 0 до 1023 — напряжение от 0 до 5 В.

### Делитель напряжения
Фоторезистор или потенциометр включают с постоянным резистором — напряжение в средней точке зависит от освещённости или положения.

### map
`map(value, 0, 1023, 0, 100)` переводит показания в нужный диапазон, например в проценты.

## Подробнее
Показания датчиков «шумят». Сглаживание — среднее из нескольких измерений: прочитайте 10 раз, сложите и разделите на 10.

Пороговое управление: `if (light < 30) включить свет;`. Чтобы свет не мигал на границе, используют гистерезис — два порога, на включение и на выключение.

Плоттер по последовательному соединению (Инструменты → Плоттер) рисует график показаний в реальном времени — удобно для калибровки.

## Разбор примера
```cpp
void setup() { Serial.begin(9600); }
void loop() {
  int raw = analogRead(A0);              // фоторезистор
  int light = map(raw, 0, 1023, 0, 100);
  Serial.print("Освещённость: ");
  Serial.print(light);
  Serial.println(" %");
  delay(300);
}
```

## Типичные ошибки
- Подключить датчик к цифровому пину и ждать 0–1023.
- Один порог без гистерезиса — мигание на границе.

## Практика
Сделайте ночник: при уменьшении освещённости ниже порога включается светодиод. Добавьте гистерезис.

## Итоги
- **analogRead.** `analogRead(A0)` возвращает число от 0 до 1023 — напряжение от 0 до 5 В.
- **Делитель напряжения.** Фоторезистор или потенциометр включают с постоянным резистором — напряжение в средней точке зависит от освещённости или положения.
- **map.** `map(value, 0, 1023, 0, 100)` переводит показания в нужный диапазон, например в проценты.

## Вопросы для самопроверки
1. Диапазон analogRead на Arduino Uno:
2. Что делает map()?
3. Как уменьшить шум датчика?', '[{"q": "Диапазон analogRead на Arduino Uno:", "options": ["0–255", "0–1023", "0–5"], "answer": 1, "explain": "10-битный АЦП даёт 1024 значения."}, {"q": "Что делает map()?", "options": ["Переводит число из одного диапазона в другой", "Рисует карту", "Включает датчик"], "answer": 0, "explain": "Масштабирование значений."}, {"q": "Как уменьшить шум датчика?", "options": ["Усреднить несколько измерений", "Увеличить delay до минуты", "Отключить питание"], "answer": 0, "explain": "Среднее сглаживает случайные колебания."}]'::jsonb),
        ('robo', 'ШИМ: яркость и скорость', 'Цифровой пин умеет только включать и выключать, но если делать это очень быстро, можно управлять яркостью и скоростью. Это называется ШИМ.

## Принцип
ШИМ (PWM) — быстрое переключение с разной долей времени включения (скважностью). Глаз и мотор «усредняют» сигнал.

## analogWrite
`analogWrite(pin, 0…255)` — 0 выключено, 255 — полностью включено. Работает на пинах с «~»: 3, 5, 6, 9, 10, 11.

## Применение
Плавная яркость светодиода, скорость мотора через драйвер, цвет RGB-светодиода.

## Пример
```cpp
const int LED = 9;
void setup() { pinMode(LED, OUTPUT); }
void loop() {
  for (int b = 0; b <= 255; b++) { analogWrite(LED, b); delay(5); }
  for (int b = 255; b >= 0; b--) { analogWrite(LED, b); delay(5); }
}
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Принцип
- analogWrite
- Применение

## Теория
### Принцип
ШИМ (PWM) — быстрое переключение с разной долей времени включения (скважностью). Глаз и мотор «усредняют» сигнал.

### analogWrite
`analogWrite(pin, 0…255)` — 0 выключено, 255 — полностью включено. Работает на пинах с «~»: 3, 5, 6, 9, 10, 11.

### Применение
Плавная яркость светодиода, скорость мотора через драйвер, цвет RGB-светодиода.

## Подробнее
RGB-светодиод — три светодиода в одном корпусе. Смешивая яркости красного, зелёного и синего через ШИМ, получают любой цвет.

Связка «потенциометр → ШИМ»: `analogWrite(LED, analogRead(A0) / 4)` — делим на 4, потому что вход даёт 0–1023, а выход принимает 0–255.

Человеческий глаз воспринимает яркость нелинейно, поэтому для плавного свечения используют таблицу гамма-коррекции.

## Разбор примера
```cpp
const int LED = 9;
void setup() { pinMode(LED, OUTPUT); }
void loop() {
  for (int b = 0; b <= 255; b++) { analogWrite(LED, b); delay(5); }
  for (int b = 255; b >= 0; b--) { analogWrite(LED, b); delay(5); }
}
```

## Типичные ошибки
- analogWrite на пине без ~.
- Передавать значение больше 255.

## Практика
Сделайте RGB-ночник: три потенциометра управляют каждым цветом, а кнопка запускает режим плавной радуги.

## Итоги
- **Принцип.** ШИМ (PWM) — быстрое переключение с разной долей времени включения (скважностью).
- **analogWrite.** `analogWrite(pin, 0…255)` — 0 выключено, 255 — полностью включено.
- **Применение.** Плавная яркость светодиода, скорость мотора через драйвер, цвет RGB-светодиода.

## Вопросы для самопроверки
1. Диапазон analogWrite:
2. На каких пинах работает ШИМ?
3. Что означает analogWrite(pin, 127)?', '[{"q": "Диапазон analogWrite:", "options": ["0–1023", "0–255", "0–100"], "answer": 1, "explain": "8-битный ШИМ."}, {"q": "На каких пинах работает ШИМ?", "options": ["На любых", "На пинах с ~", "Только A0–A5"], "answer": 1, "explain": "Пины 3, 5, 6, 9, 10, 11 отмечены ~."}, {"q": "Что означает analogWrite(pin, 127)?", "options": ["Половина мощности", "Выключено", "Максимум"], "answer": 0, "explain": "127 ≈ 50 % скважности."}]'::jsonb),
        ('robo', 'Сервопривод и моторы', 'Чтобы робот двигался, нужны приводы: сервопривод поворачивается на заданный угол, мотор постоянного тока — крутится.

## Сервопривод
Библиотека Servo: `servo.attach(9)`, `servo.write(90)` — повернуть на 90°. Диапазон 0–180°.

## Мотор постоянного тока
Потребляет большой ток — подключается через драйвер (L298N, L9110S), а не к пину напрямую.

## Драйвер
Два пина задают направление, ШИМ на пине Enable — скорость.

## Пример
```cpp
#include <Servo.h>
Servo arm;
void setup() { arm.attach(9); }
void loop() {
  arm.write(0);   delay(800);
  arm.write(90);  delay(800);
  arm.write(180); delay(800);
}
```', 8, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Сервопривод
- Мотор постоянного тока
- Драйвер

## Теория
### Сервопривод
Библиотека Servo: `servo.attach(9)`, `servo.write(90)` — повернуть на 90°. Диапазон 0–180°.

### Мотор постоянного тока
Потребляет большой ток — подключается через драйвер (L298N, L9110S), а не к пину напрямую.

### Драйвер
Два пина задают направление, ШИМ на пине Enable — скорость.

## Подробнее
Моторы и сервоприводы питают от отдельного источника (батарейный отсек), объединив минусы (GND) с Arduino. Иначе при старте мотора плата перезагружается из-за просадки напряжения.

Направление мотора меняют сменой полярности: IN1 = HIGH, IN2 = LOW — вперёд; наоборот — назад; оба LOW — остановка.

Для плавного поворота сервопривода меняют угол в цикле с небольшой задержкой — так движение манипулятора выглядит естественно.

## Разбор примера
```cpp
#include <Servo.h>
Servo arm;
void setup() { arm.attach(9); }
void loop() {
  arm.write(0);   delay(800);
  arm.write(90);  delay(800);
  arm.write(180); delay(800);
}
```

## Типичные ошибки
- Питать мотор от пина 5 В Arduino.
- Не соединить GND драйвера и Arduino.

## Практика
Соберите «шлагбаум»: при нажатии кнопки сервопривод плавно поднимает стрелу, через 3 секунды опускает.

## Итоги
- **Сервопривод.** Библиотека Servo: `servo.attach(9)`, `servo.write(90)` — повернуть на 90°.
- **Мотор постоянного тока.** Потребляет большой ток — подключается через драйвер (L298N, L9110S), а не к пину напрямую.
- **Драйвер.** Два пина задают направление, ШИМ на пине Enable — скорость.

## Вопросы для самопроверки
1. Какой диапазон углов у стандартного сервопривода?
2. Зачем драйвер мотора?
3. Как изменить направление мотора постоянного тока?', '[{"q": "Какой диапазон углов у стандартного сервопривода?", "options": ["0–90°", "0–180°", "0–360°"], "answer": 1, "explain": "Обычный сервопривод поворачивается от 0 до 180°."}, {"q": "Зачем драйвер мотора?", "options": ["Пин не выдаёт нужный ток", "Для красоты", "Чтобы мотор не крутился"], "answer": 0, "explain": "Драйвер коммутирует большой ток."}, {"q": "Как изменить направление мотора постоянного тока?", "options": ["Поменять полярность", "Уменьшить ШИМ", "Нельзя"], "answer": 0, "explain": "Смена полярности меняет направление."}]'::jsonb),
        ('robo', 'Ультразвуковой дальномер', 'Датчик HC-SR04 «видит» препятствия, как летучая мышь: посылает ультразвук и слушает эхо.

## Принцип
Пин Trig запускает импульс, пин Echo возвращает длительность до прихода эха.

## Расчёт расстояния
Звук проходит путь туда и обратно: `расстояние = время · 0,0343 / 2` (см при времени в мкс).

## pulseIn
`pulseIn(ECHO, HIGH)` измеряет длительность импульса в микросекундах.

## Пример
```cpp
const int TRIG = 8, ECHO = 7;
void setup() { pinMode(TRIG, OUTPUT); pinMode(ECHO, INPUT); Serial.begin(9600); }
void loop() {
  digitalWrite(TRIG, LOW);  delayMicroseconds(2);
  digitalWrite(TRIG, HIGH); delayMicroseconds(10);
  digitalWrite(TRIG, LOW);
  long t = pulseIn(ECHO, HIGH);
  float cm = t * 0.0343 / 2;
  Serial.println(cm);
  delay(100);
}
```', 7, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Принцип
- Расчёт расстояния
- pulseIn

## Теория
### Принцип
Пин Trig запускает импульс, пин Echo возвращает длительность до прихода эха.

### Расчёт расстояния
Звук проходит путь туда и обратно: `расстояние = время · 0,0343 / 2` (см при времени в мкс).

### pulseIn
`pulseIn(ECHO, HIGH)` измеряет длительность импульса в микросекундах.

## Подробнее
Рабочий диапазон датчика — примерно 2–400 см. Мягкие поверхности (ткань, поролон) поглощают звук, а наклонные отражают его в сторону — показания будут ошибочными.

Функция расстояния, вынесенная в отдельную `float distanceCm()`, сделает код робота чище — её можно вызывать в любом месте программы.

На основе дальномера делают парктроник: чем ближе препятствие, тем чаще пищит зуммер (`tone(pin, частота)`).

## Разбор примера
```cpp
const int TRIG = 8, ECHO = 7;
void setup() { pinMode(TRIG, OUTPUT); pinMode(ECHO, INPUT); Serial.begin(9600); }
void loop() {
  digitalWrite(TRIG, LOW);  delayMicroseconds(2);
  digitalWrite(TRIG, HIGH); delayMicroseconds(10);
  digitalWrite(TRIG, LOW);
  long t = pulseIn(ECHO, HIGH);
  float cm = t * 0.0343 / 2;
  Serial.println(cm);
  delay(100);
}
```

## Типичные ошибки
- Забыть делить на 2 — расстояние вдвое больше.
- Ставить датчик под углом к препятствию.

## Практика
Сделайте парктроник: зуммер пищит тем чаще, чем ближе препятствие, а при расстоянии меньше 10 см звучит непрерывно.

## Итоги
- **Принцип.** Пин Trig запускает импульс, пин Echo возвращает длительность до прихода эха.
- **Расчёт расстояния.** Звук проходит путь туда и обратно: `расстояние = время · 0,0343 / 2` (см при времени в мкс).
- **pulseIn.** `pulseIn(ECHO, HIGH)` измеряет длительность импульса в микросекундах.

## Вопросы для самопроверки
1. Почему время делят на 2?
2. Какая функция измеряет длительность импульса?
3. Какие поверхности плохо видит ультразвук?', '[{"q": "Почему время делят на 2?", "options": ["Звук идёт туда и обратно", "Так точнее", "Из-за двух пинов"], "answer": 0, "explain": "Измеряется путь до препятствия и обратно."}, {"q": "Какая функция измеряет длительность импульса?", "options": ["pulseIn", "digitalRead", "millis"], "answer": 0, "explain": "pulseIn возвращает длительность в микросекундах."}, {"q": "Какие поверхности плохо видит ультразвук?", "options": ["Мягкие и наклонные", "Стены", "Металл"], "answer": 0, "explain": "Мягкие поглощают, наклонные отражают в сторону."}]'::jsonb),
        ('robo', 'Робот-машинка: езда по линии', 'Собираем первого настоящего робота: машинка едет по чёрной линии и объезжает препятствия.

## Датчики линии
ИК-датчик различает тёмное и светлое: над чёрной линией отражение слабое.

## Алгоритм с двумя датчиками
Оба на белом — вперёд; левый на линии — поворот налево; правый на линии — направо.

## Пропорциональное управление
Чем сильнее отклонение, тем сильнее поворот: `поправка = k · (левый − правый)`.

## Пример
```cpp
void loop() {
  bool L = digitalRead(LEFT_SENSOR);   // 1 — чёрное
  bool R = digitalRead(RIGHT_SENSOR);
  if (!L && !R)      drive(180, 180);  // прямо
  else if (L && !R)  drive(60, 180);   // влево
  else if (!L && R)  drive(180, 60);   // вправо
  else               drive(0, 0);      // перекрёсток — стоп
}
```', 8, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Датчики линии
- Алгоритм с двумя датчиками
- Пропорциональное управление

## Теория
### Датчики линии
ИК-датчик различает тёмное и светлое: над чёрной линией отражение слабое.

### Алгоритм с двумя датчиками
Оба на белом — вперёд; левый на линии — поворот налево; правый на линии — направо.

### Пропорциональное управление
Чем сильнее отклонение, тем сильнее поворот: `поправка = k · (левый − правый)`.

## Подробнее
Функция `drive(left, right)` скрывает работу с драйвером: внутри — analogWrite и направления. Главный цикл становится понятным алгоритмом.

Калибровка: значения датчиков зависят от освещения и поверхности. Перед заездом измерьте показания над белым и чёрным и выберите порог посередине.

Объезд препятствия добавляется как ещё одно условие: если дальномер показал меньше 15 см — остановиться, повернуть, проехать вперёд и вернуться к линии.

## Разбор примера
```cpp
void loop() {
  bool L = digitalRead(LEFT_SENSOR);   // 1 — чёрное
  bool R = digitalRead(RIGHT_SENSOR);
  if (!L && !R)      drive(180, 180);  // прямо
  else if (L && !R)  drive(60, 180);   // влево
  else if (!L && R)  drive(180, 60);   // вправо
  else               drive(0, 0);      // перекрёсток — стоп
}
```

## Типичные ошибки
- Слишком высокая скорость — робот «вылетает» с поворота.
- Не калибровать датчики под освещение.

## Практика
Проведите робота по трассе с двумя поворотами и замерьте лучшее время из трёх попыток.

## Итоги
- **Датчики линии.** ИК-датчик различает тёмное и светлое: над чёрной линией отражение слабое.
- **Алгоритм с двумя датчиками.** Оба на белом — вперёд; левый на линии — поворот налево; правый на линии — направо.
- **Пропорциональное управление.** Чем сильнее отклонение, тем сильнее поворот: `поправка = k · (левый − правый)`.

## Вопросы для самопроверки
1. Почему над чёрной линией датчик даёт другой сигнал?
2. Левый датчик на линии, правый на белом. Куда поворачивать?
3. Что делает калибровка?', '[{"q": "Почему над чёрной линией датчик даёт другой сигнал?", "options": ["Чёрное слабо отражает ИК-свет", "Чёрное горячее", "Линия магнитная"], "answer": 0, "explain": "ИК-датчик измеряет отражение."}, {"q": "Левый датчик на линии, правый на белом. Куда поворачивать?", "options": ["Налево", "Направо", "Остановиться"], "answer": 0, "explain": "Линия ушла влево."}, {"q": "Что делает калибровка?", "options": ["Подбирает порог под условия", "Заряжает батарею", "Ускоряет моторы"], "answer": 0, "explain": "Порог зависит от освещения и поверхности."}]'::jsonb),
        ('robo', 'Защита проекта', 'Финальное занятие: вы показываете собственное устройство и рассказываете, как оно работает.

## Что показать
Задача, которую решает устройство, схема, ключевой фрагмент кода, демонстрация работы.

## Документация
Схема (Fritzing или Tinkercad), список компонентов, фото сборки, код с комментариями.

## Критерии
Работоспособность, аккуратность сборки, понятность кода, ответы на вопросы.

## Пример
**Примеры проектов:** умная теплица (датчик влажности + помпа), сигнализация с дальномером, робот-сортировщик по цвету, метеостанция с экраном.', 5, '## Цели занятия
После занятия вы сможете объяснить своими словами и применить на практике:
- Что показать
- Документация
- Критерии

## Теория
### Что показать
Задача, которую решает устройство, схема, ключевой фрагмент кода, демонстрация работы.

### Документация
Схема (Fritzing или Tinkercad), список компонентов, фото сборки, код с комментариями.

### Критерии
Работоспособность, аккуратность сборки, понятность кода, ответы на вопросы.

## Подробнее
Возьмите запасные батарейки и провода: на защите всё, что может отвалиться, обязательно отвалится. Проверьте устройство за день до выступления.

Расскажите, что не получилось с первого раза и как вы нашли ошибку, — это показывает инженерное мышление.

Дальше можно перейти к ESP32 (Wi-Fi), 3D-печати корпусов или соревнованиям по робототехнике — преподаватель подскажет секции.

## Разбор примера
**Примеры проектов:** умная теплица (датчик влажности + помпа), сигнализация с дальномером, робот-сортировщик по цвету, метеостанция с экраном.

## Типичные ошибки
- Нет запасного питания.
- Код без комментариев — сложно объяснить.

## Практика
Подготовьте схему, список компонентов и 5-минутное выступление о своём проекте.

## Итоги
- **Что показать.** Задача, которую решает устройство, схема, ключевой фрагмент кода, демонстрация работы.
- **Документация.** Схема (Fritzing или Tinkercad), список компонентов, фото сборки, код с комментариями.
- **Критерии.** Работоспособность, аккуратность сборки, понятность кода, ответы на вопросы.

## Вопросы для самопроверки
1. Что обязательно показать на защите?
2. В какой программе можно нарисовать схему?
3. Что ценится при рассказе о проблемах?', '[{"q": "Что обязательно показать на защите?", "options": ["Работу устройства", "Только код", "Только фото"], "answer": 0, "explain": "Главное — работающая демонстрация."}, {"q": "В какой программе можно нарисовать схему?", "options": ["Tinkercad", "Paint 3D", "Excel"], "answer": 0, "explain": "Tinkercad и Fritzing позволяют рисовать схемы."}, {"q": "Что ценится при рассказе о проблемах?", "options": ["Как вы нашли и исправили ошибку", "Скрыть их", "Обвинить детали"], "answer": 0, "explain": "Это показывает инженерное мышление."}]'::jsonb);
    INSERT INTO lesson_materials (lesson_id, theory_md, theory_min, lecture_md, quiz_json, updated_by, updated_at)
    SELECT l.id, m.theory, m.mins, m.lecture, m.quiz, l.teacher_id, l.scheduled_at - INTERVAL '3 days'
    FROM lessons l JOIN courses c ON c.id = l.course_id
    JOIN (VALUES ('Python для начинающих (весна 2026)', 'py'), ('Python для начинающих (осень 2026)', 'py'), ('Веб-разработка: HTML, CSS, JavaScript', 'web'), ('Математика: подготовка к ОГЭ (2026/27)', 'math'), ('Математика: подготовка к ОГЭ — вечерняя группа (2026/27)', 'math'), ('English A2 — интенсив', 'eng'), ('English B1 — зимний поток', 'eng'), ('Робототехника и Arduino: первый робот (2026/27)', 'robo'), ('Робототехника и Arduino — группа выходного дня (2026/27)', 'robo')) AS cs(title, scope) ON cs.title = c.title
    JOIN tmp_materials m ON m.scope = cs.scope AND m.title = l.title
    ON CONFLICT (lesson_id) DO NOTHING;
    SELECT count(*) INTO v_n FROM lessons l JOIN courses c ON c.id = l.course_id
    WHERE c.status = 'published' AND NOT EXISTS (SELECT 1 FROM lesson_materials lm WHERE lm.lesson_id = l.id);
    IF v_n > 0 THEN
        RAISE WARNING 'У % уроков опубликованных курсов нет материалов', v_n;
    END IF;
    -- несколько учеников уже прошли тесты после теории (без начисления баллов задним числом)
    INSERT INTO lesson_quiz_attempts (lesson_id, student_user_id, correct, total, score, passed, answers_json, created_at)
    SELECT lm.lesson_id, e.student_user_id, x.ok, 3, round(100.0 * x.ok / 3, 1), x.ok >= 2, '{}',
           l.scheduled_at - INTERVAL '5 hours'
    FROM lesson_materials lm JOIN lessons l ON l.id = lm.lesson_id
    JOIN enrollments e ON e.course_id = l.course_id AND e.status IN ('active', 'completed')
    CROSS JOIN LATERAL (SELECT CASE WHEN (e.student_user_id + l.id) % 7 = 0 THEN 1
                                    WHEN (e.student_user_id + l.id) % 3 = 0 THEN 2 ELSE 3 END AS ok) x
    WHERE l.status = 'completed' AND (e.student_user_id + l.id) % 4 <> 0 AND e.student_user_id NOT IN (5, 6);

    -- 8. Профили и фотографии преподавателей и методиста
    INSERT INTO user_profiles (user_id, headline, about, experience_years, education, city, avatar, updated_at)
    SELECT id, 'Методист направления, автор учебных программ', 'Отвечаю за то, чтобы программы курсов были последовательными, а итоговые тесты — честными. Собираю обратную связь от учеников и родителей, разбираю спорные отзывы и помогаю преподавателям улучшать уроки. Если что-то в курсе кажется непонятным или несправедливым — пишите мне в чат, отвечаю в течение рабочего дня.', 14, 'МПГУ, математический факультет; магистратура «Цифровая педагогика»', 'Москва',
           'data:image/jpeg;base64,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', TIMESTAMPTZ '2026-09-01 12:00+03' FROM users WHERE email = 'method@school.ru'
    ON CONFLICT (user_id) DO NOTHING;
    INSERT INTO user_profiles (user_id, headline, about, experience_years, education, city, avatar, updated_at)
    SELECT id, 'Преподаватель Python', 'Программист, веду курсы Python для начинающих. Работаю по своей программе.', 2, 'Колледж информационных технологий', 'Тверь',
           'data:image/jpeg;base64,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', TIMESTAMPTZ '2026-09-01 12:00+03' FROM users WHERE email = 'teacher1@school.ru'
    ON CONFLICT (user_id) DO NOTHING;
    INSERT INTO user_profiles (user_id, headline, about, experience_years, education, city, avatar, updated_at)
    SELECT id, 'Преподаватель английского языка', 'Преподаю английский. Главное — грамматика и правила, разговорная практика потом.', 3, 'Филологический факультет, заочно', 'Рязань',
           'data:image/jpeg;base64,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', TIMESTAMPTZ '2026-09-01 12:00+03' FROM users WHERE email = 'teacher2@school.ru'
    ON CONFLICT (user_id) DO NOTHING;
    INSERT INTO user_profiles (user_id, headline, about, experience_years, education, city, avatar, updated_at)
    SELECT id, 'Учитель математики высшей категории, эксперт ОГЭ', 'Готовлю к ОГЭ и ЕГЭ больше пятнадцати лет, восемь из них — эксперт предметной комиссии, поэтому хорошо знаю, за что снимают баллы во второй части. На уроках объясняю через простые примеры, а сложные темы разбиваю на шаги. Каждую домашнюю работу проверяю с комментариями: не просто «неверно», а где именно ошибка и как её избежать.', 17, 'МГУ им. М. В. Ломоносова, механико-математический факультет', 'Москва',
           'data:image/jpeg;base64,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', TIMESTAMPTZ '2026-09-01 12:00+03' FROM users WHERE email = 'belova@school.ru'
    ON CONFLICT (user_id) DO NOTHING;
    INSERT INTO user_profiles (user_id, headline, about, experience_years, education, city, avatar, updated_at)
    SELECT id, 'Frontend-разработчик, преподаёт веб-разработку и Python', 'Восемь лет делаю интерфейсы в продуктовых IT-компаниях, последние четыре года параллельно преподаю. На моих уроках мы пишем реальный код с первого занятия: сначала разбираем, зачем это нужно, потом делаем вместе, потом — самостоятельно. Помогаю собрать портфолио на GitHub и подготовиться к первым собеседованиям.', 8, 'ИТМО, «Программная инженерия»', 'Санкт-Петербург',
           'data:image/jpeg;base64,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', TIMESTAMPTZ '2026-09-01 12:00+03' FROM users WHERE email = 'orlov@school.ru'
    ON CONFLICT (user_id) DO NOTHING;
    INSERT INTO user_profiles (user_id, headline, about, experience_years, education, city, avatar, updated_at)
    SELECT id, 'Преподаватель английского, CELTA, IELTS 8.5', 'Жила и работала в Великобритании, сертифицированный преподаватель CELTA. Веду разговорные курсы для взрослых: на уроке вы говорите 70 % времени, а я помогаю звучать естественно. Грамматику объясняю коротко и сразу превращаю в живую речь — дебаты, ролевые игры, обсуждение новостей.', 11, 'Лингвистический университет; CELTA (Cambridge)', 'Казань',
           'data:image/jpeg;base64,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', TIMESTAMPTZ '2026-09-01 12:00+03' FROM users WHERE email = 'miller@school.ru'
    ON CONFLICT (user_id) DO NOTHING;
    INSERT INTO user_profiles (user_id, headline, about, experience_years, education, city, avatar, updated_at)
    SELECT id, 'Инженер-электроник, наставник сборной по робототехнике', 'Двенадцать лет разрабатывал электронику для промышленного оборудования, теперь учу школьников собирать роботов. Мои ученики трижды выходили в финал WRO. Объясняю на пальцах и на макетной плате: никакой теории без работающего устройства в конце урока. Если что-то не заработало — разберёмся вместе по видео в чате.', 12, 'МЭИ, «Электроника и наноэлектроника»', 'Нижний Новгород',
           'data:image/jpeg;base64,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', TIMESTAMPTZ '2026-09-01 12:00+03' FROM users WHERE email = 'gavrilov@school.ru'
    ON CONFLICT (user_id) DO NOTHING;
    INSERT INTO user_profiles (user_id, headline, about, experience_years, education, city, avatar, updated_at)
    SELECT id, 'Преподаватель математики', 'Веду математику. Требую дисциплины и самостоятельной работы.', 4, 'Педагогический университет', 'Курск',
           'data:image/jpeg;base64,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', TIMESTAMPTZ '2026-09-01 12:00+03' FROM users WHERE email = 'zaytsev@school.ru'
    ON CONFLICT (user_id) DO NOTHING;
    INSERT INTO user_profiles (user_id, headline, about, experience_years, education, city, avatar, updated_at)
    SELECT id, 'Преподаватель робототехники', 'Занимаюсь Arduino как хобби, веду группу выходного дня.', 1, 'Технический колледж', 'Ярославль',
           'data:image/jpeg;base64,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', TIMESTAMPTZ '2026-09-01 12:00+03' FROM users WHERE email = 'lebedev@school.ru'
    ON CONFLICT (user_id) DO NOTHING;
    INSERT INTO user_profiles (user_id, headline, about, city, interests, updated_at) VALUES
        (5, NULL, 'Учусь в 7 классе, люблю собирать роботов и программировать игры.', 'Москва', 'робототехника, Python, футбол',
         TIMESTAMPTZ '2026-10-01 18:00+03'),
        (6, NULL, 'Студентка, учу английский для работы и Python для анализа данных.', 'Москва', 'английский, данные, путешествия',
         TIMESTAMPTZ '2026-10-01 18:00+03')
    ON CONFLICT (user_id) DO NOTHING;
    -- 10. Отзывы о преподавателях (ставят ученики, оплатившие курс; ученики 5 и 6 оставят свои сами)
    v_uid := (SELECT id FROM users WHERE email = 'orlov@school.ru');
    FOR rc IN WITH pool AS (
                  SELECT x.course_id, x.teacher_id, e.student_user_id AS sid,
                         row_number() OVER (ORDER BY md5(e.student_user_id::TEXT || 'orlov@school.ru')) AS n,
                         GREATEST((SELECT min(l.scheduled_at) FROM lessons l WHERE l.course_id = x.course_id AND l.teacher_id = v_uid)
                                  + INTERVAL '20 days', TIMESTAMPTZ '2026-01-15') AS from_ts
                  FROM (SELECT DISTINCT ON (e2.student_user_id) e2.student_user_id, e2.course_id
                        FROM enrollments e2
                        WHERE e2.student_user_id NOT IN (5, 6)
                          AND EXISTS (SELECT 1 FROM fn_pl_reviewable(e2.student_user_id) r
                                      WHERE r.teacher_id = v_uid AND r.course_id = e2.course_id)
                        ORDER BY e2.student_user_id, e2.enrolled_at DESC) e
                  CROSS JOIN LATERAL (SELECT e.course_id, v_uid AS teacher_id) x)
              SELECT p.*, r.rating, r.body, r.reply
              FROM pool p JOIN (VALUES
            (1, 5, 'Лучший преподаватель, который у меня был. Объясняет так, что даже сложные вещи вроде fetch и промисов становятся понятными. На каждое ДЗ подробный комментарий.', 'Спасибо! Рад, что асинхронность наконец «щёлкнула» — дальше будет только интереснее.'),
            (2, 5, 'Сын раньше вообще не интересовался программированием, а теперь сам сидит вечерами над своим сайтом. Константин Андреевич умеет заинтересовать.', NULL),
            (3, 5, 'Очень структурно: сначала зачем, потом пример, потом сами. Проект на GitHub уже показала в колледже — сказали, что очень хорошо для первого курса.', NULL),
            (4, 4, 'Всё понравилось, но темп во втором модуле был высоковат — Grid пришлось пересматривать в записи. Зато в записи всё понятно.', 'Справедливо, учту в следующем потоке и добавлю ещё одно практическое занятие по Grid.'),
            (5, 5, 'Отвечает в чате даже в выходные, разбирает ошибки по скриншоту. Видно, что человек сам работает разработчиком и знает, что реально пригодится.', NULL),
            (6, 5, 'Python для начинающих — идеально для 12 лет. Дочка в восторге от игры, которую сделала на финальном проекте.', NULL),
            (7, 5, 'Понравилось, что не просто дают задания, а объясняют, как искать ошибки самому. Это пригодилось больше, чем любая отдельная тема.', NULL)) AS r(n, rating, body, reply) ON r.n = p.n
    LOOP
        v_ts := LEAST(rc.from_ts + (rc.n * 9 + rc.sid % 11) * INTERVAL '1 day',
                      date_trunc('hour', now()) - (rc.n * 3 + rc.sid % 3) * INTERVAL '1 day' - (rc.sid % 9) * INTERVAL '1 hour');
        INSERT INTO teacher_reviews (teacher_id, student_user_id, course_id, rating, body, created_at, updated_at, reply_text, reply_at)
        VALUES (rc.teacher_id, rc.sid, rc.course_id, rc.rating, rc.body, v_ts, v_ts, rc.reply,
                CASE WHEN rc.reply IS NOT NULL THEN v_ts + INTERVAL '1 day' END);
    END LOOP;
    IF (SELECT count(*) FROM teacher_reviews WHERE teacher_id = v_uid) < 7 THEN
        RAISE WARNING 'Не хватило учеников для отзывов о %', 'orlov@school.ru';
    END IF;
    v_uid := (SELECT id FROM users WHERE email = 'teacher1@school.ru');
    FOR rc IN WITH pool AS (
                  SELECT x.course_id, x.teacher_id, e.student_user_id AS sid,
                         row_number() OVER (ORDER BY md5(e.student_user_id::TEXT || 'teacher1@school.ru')) AS n,
                         GREATEST((SELECT min(l.scheduled_at) FROM lessons l WHERE l.course_id = x.course_id AND l.teacher_id = v_uid)
                                  + INTERVAL '20 days', TIMESTAMPTZ '2026-01-15') AS from_ts
                  FROM (SELECT DISTINCT ON (e2.student_user_id) e2.student_user_id, e2.course_id
                        FROM enrollments e2
                        WHERE e2.student_user_id NOT IN (5, 6)
                          AND EXISTS (SELECT 1 FROM fn_pl_reviewable(e2.student_user_id) r
                                      WHERE r.teacher_id = v_uid AND r.course_id = e2.course_id)
                        ORDER BY e2.student_user_id, e2.enrolled_at DESC) e
                  CROSS JOIN LATERAL (SELECT e.course_id, v_uid AS teacher_id) x)
              SELECT p.*, r.rating, r.body, r.reply
              FROM pool p JOIN (VALUES
            (1, 2, 'Уроки часто начинаются с опозданием на 10–15 минут. Объяснения сумбурные, приходилось разбираться по видео на YouTube.', 'Извините за задержки, были технические проблемы с подключением. Постараюсь исправить.'),
            (2, 1, 'За месяц ни одного комментария к домашним заданиям — только оценка. Непонятно, что было не так.', NULL),
            (3, 3, 'Материал в целом нормальный, но преподаватель читает со слайдов и редко отвечает на вопросы в чате.', NULL),
            (4, 2, 'Урок про циклы перенесли дважды без предупреждения. Ребёнок ждал у компьютера.', NULL),
            (5, 2, 'Задания не соответствуют тому, что объясняли на уроке. Пришлось обращаться к методисту.', NULL),
            (6, 3, 'Есть хорошие моменты, но очень медленный темп — первые три занятия почти одно и то же.', NULL)) AS r(n, rating, body, reply) ON r.n = p.n
    LOOP
        v_ts := LEAST(rc.from_ts + (rc.n * 9 + rc.sid % 11) * INTERVAL '1 day',
                      date_trunc('hour', now()) - (rc.n * 3 + rc.sid % 3) * INTERVAL '1 day' - (rc.sid % 9) * INTERVAL '1 hour');
        INSERT INTO teacher_reviews (teacher_id, student_user_id, course_id, rating, body, created_at, updated_at, reply_text, reply_at)
        VALUES (rc.teacher_id, rc.sid, rc.course_id, rc.rating, rc.body, v_ts, v_ts, rc.reply,
                CASE WHEN rc.reply IS NOT NULL THEN v_ts + INTERVAL '1 day' END);
    END LOOP;
    IF (SELECT count(*) FROM teacher_reviews WHERE teacher_id = v_uid) < 6 THEN
        RAISE WARNING 'Не хватило учеников для отзывов о %', 'teacher1@school.ru';
    END IF;
    v_uid := (SELECT id FROM users WHERE email = 'teacher2@school.ru');
    FOR rc IN WITH pool AS (
                  SELECT x.course_id, x.teacher_id, e.student_user_id AS sid,
                         row_number() OVER (ORDER BY md5(e.student_user_id::TEXT || 'teacher2@school.ru')) AS n,
                         GREATEST((SELECT min(l.scheduled_at) FROM lessons l WHERE l.course_id = x.course_id AND l.teacher_id = v_uid)
                                  + INTERVAL '20 days', TIMESTAMPTZ '2026-01-15') AS from_ts
                  FROM (SELECT DISTINCT ON (e2.student_user_id) e2.student_user_id, e2.course_id
                        FROM enrollments e2
                        WHERE e2.student_user_id NOT IN (5, 6)
                          AND EXISTS (SELECT 1 FROM fn_pl_reviewable(e2.student_user_id) r
                                      WHERE r.teacher_id = v_uid AND r.course_id = e2.course_id)
                        ORDER BY e2.student_user_id, e2.enrolled_at DESC) e
                  CROSS JOIN LATERAL (SELECT e.course_id, v_uid AS teacher_id) x)
              SELECT p.*, r.rating, r.body, r.reply
              FROM pool p JOIN (VALUES
            (1, 2, 'Весь урок — правила и упражнения из учебника. Говорить почти не дают, хотя курс заявлен как интенсив.', NULL),
            (2, 1, 'Преподаватель резко поправляет при всех, ребёнок начал бояться отвечать. Перевели в другую группу.', NULL),
            (3, 3, 'Грамматику объясняет понятно, но скучно. Разговорной практики очень не хватает.', 'Спасибо за отзыв, добавлю больше диалогов в следующих уроках.'),
            (4, 2, 'Домашние задания проверяются через неделю и больше, к следующему уроку обратной связи нет.', NULL),
            (5, 2, 'Не подготовлен к уроку: искал материалы прямо во время занятия.', NULL),
            (6, 4, 'Мне подошло — я люблю чёткие правила. Но тем, кто хочет говорить, наверное, будет скучно.', NULL)) AS r(n, rating, body, reply) ON r.n = p.n
    LOOP
        v_ts := LEAST(rc.from_ts + (rc.n * 9 + rc.sid % 11) * INTERVAL '1 day',
                      date_trunc('hour', now()) - (rc.n * 3 + rc.sid % 3) * INTERVAL '1 day' - (rc.sid % 9) * INTERVAL '1 hour');
        INSERT INTO teacher_reviews (teacher_id, student_user_id, course_id, rating, body, created_at, updated_at, reply_text, reply_at)
        VALUES (rc.teacher_id, rc.sid, rc.course_id, rc.rating, rc.body, v_ts, v_ts, rc.reply,
                CASE WHEN rc.reply IS NOT NULL THEN v_ts + INTERVAL '1 day' END);
    END LOOP;
    IF (SELECT count(*) FROM teacher_reviews WHERE teacher_id = v_uid) < 6 THEN
        RAISE WARNING 'Не хватило учеников для отзывов о %', 'teacher2@school.ru';
    END IF;
    v_uid := (SELECT id FROM users WHERE email = 'miller@school.ru');
    FOR rc IN WITH pool AS (
                  SELECT x.course_id, x.teacher_id, e.student_user_id AS sid,
                         row_number() OVER (ORDER BY md5(e.student_user_id::TEXT || 'miller@school.ru')) AS n,
                         GREATEST((SELECT min(l.scheduled_at) FROM lessons l WHERE l.course_id = x.course_id AND l.teacher_id = v_uid)
                                  + INTERVAL '20 days', TIMESTAMPTZ '2026-01-15') AS from_ts
                  FROM (SELECT DISTINCT ON (e2.student_user_id) e2.student_user_id, e2.course_id
                        FROM enrollments e2
                        WHERE e2.student_user_id NOT IN (5, 6)
                          AND EXISTS (SELECT 1 FROM fn_pl_reviewable(e2.student_user_id) r
                                      WHERE r.teacher_id = v_uid AND r.course_id = e2.course_id)
                        ORDER BY e2.student_user_id, e2.enrolled_at DESC) e
                  CROSS JOIN LATERAL (SELECT e.course_id, v_uid AS teacher_id) x)
              SELECT p.*, r.rating, r.body, r.reply
              FROM pool p JOIN (VALUES
            (1, 5, 'Джулия — супер! За три месяца перестала бояться говорить, на работе теперь сама веду созвоны с зарубежными коллегами.', 'This made my day! Keep speaking every day — you''re doing great.'),
            (2, 5, 'Разговорный клуб и дебаты — лучшее, что было в курсе. Ни одного скучного урока.', NULL),
            (3, 5, 'Очень бережно исправляет ошибки, не перебивая. Объясняет разницу между временами так, что запоминается навсегда.', NULL),
            (4, 4, 'Курс отличный, но хотелось бы больше письменных заданий — для экзамена это важно.', 'Thank you! В зимнем потоке добавила блок по письму — обязательно попробуйте.'),
            (5, 5, 'Уже второй курс у Джулии. Произношение подтянула заметно, муж подтверждает :)', NULL),
            (6, 5, 'Материалы к каждому уроку, видеоразборы и тесты — всё под рукой. Готовилась к IELTS, получила 6.0.', NULL),
            (7, 5, 'Живые темы, современная лексика, никакой зубрёжки. Рекомендую всем, кто застрял на уровне «понимаю, но не говорю».', NULL)) AS r(n, rating, body, reply) ON r.n = p.n
    LOOP
        v_ts := LEAST(rc.from_ts + (rc.n * 9 + rc.sid % 11) * INTERVAL '1 day',
                      date_trunc('hour', now()) - (rc.n * 3 + rc.sid % 3) * INTERVAL '1 day' - (rc.sid % 9) * INTERVAL '1 hour');
        INSERT INTO teacher_reviews (teacher_id, student_user_id, course_id, rating, body, created_at, updated_at, reply_text, reply_at)
        VALUES (rc.teacher_id, rc.sid, rc.course_id, rc.rating, rc.body, v_ts, v_ts, rc.reply,
                CASE WHEN rc.reply IS NOT NULL THEN v_ts + INTERVAL '1 day' END);
    END LOOP;
    IF (SELECT count(*) FROM teacher_reviews WHERE teacher_id = v_uid) < 7 THEN
        RAISE WARNING 'Не хватило учеников для отзывов о %', 'miller@school.ru';
    END IF;
    v_uid := (SELECT id FROM users WHERE email = 'belova@school.ru');
    FOR rc IN WITH pool AS (
                  SELECT x.course_id, x.teacher_id, e.student_user_id AS sid,
                         row_number() OVER (ORDER BY md5(e.student_user_id::TEXT || 'belova@school.ru')) AS n,
                         GREATEST((SELECT min(l.scheduled_at) FROM lessons l WHERE l.course_id = x.course_id AND l.teacher_id = v_uid)
                                  + INTERVAL '20 days', TIMESTAMPTZ '2026-01-15') AS from_ts
                  FROM (SELECT DISTINCT ON (e2.student_user_id) e2.student_user_id, e2.course_id
                        FROM enrollments e2
                        WHERE e2.student_user_id NOT IN (5, 6)
                          AND EXISTS (SELECT 1 FROM fn_pl_reviewable(e2.student_user_id) r
                                      WHERE r.teacher_id = v_uid AND r.course_id = e2.course_id)
                        ORDER BY e2.student_user_id, e2.enrolled_at DESC) e
                  CROSS JOIN LATERAL (SELECT e.course_id, v_uid AS teacher_id) x)
              SELECT p.*, r.rating, r.body, r.reply
              FROM pool p JOIN (VALUES
            (1, 5, 'Ирина Викторовна — чудо. Сын сдал ОГЭ на 5, хотя в начале года еле решал первую часть.', 'Спасибо! Это заслуга и вашего сына — он очень старался.'),
            (2, 5, 'Объясняет спокойно и по шагам. После каждого урока понятно, что делать дома. Контрольные в формате ОГЭ очень помогли.', NULL),
            (3, 5, 'Знает экзамен изнутри: показывала, за что снимают баллы во второй части. Это бесценно.', NULL),
            (4, 4, 'Всё отлично, но домашние задания объёмные — уходило по 2 часа. Зато результат есть.', 'Понимаю. Задания со звёздочкой можно пропускать, если не хватает времени, — достаточно основной части.'),
            (5, 5, 'Геометрия всегда была слабым местом, а теперь решаю задачи на окружность быстрее одноклассников.', NULL),
            (6, 5, 'Комментарии к каждой работе — не просто «неверно», а где ошибка и как правильно. Дочь стала увереннее.', NULL),
            (7, 5, 'Лучший курс подготовки, который мы пробовали (а пробовали три). Рекомендую.', NULL)) AS r(n, rating, body, reply) ON r.n = p.n
    LOOP
        v_ts := LEAST(rc.from_ts + (rc.n * 9 + rc.sid % 11) * INTERVAL '1 day',
                      date_trunc('hour', now()) - (rc.n * 3 + rc.sid % 3) * INTERVAL '1 day' - (rc.sid % 9) * INTERVAL '1 hour');
        INSERT INTO teacher_reviews (teacher_id, student_user_id, course_id, rating, body, created_at, updated_at, reply_text, reply_at)
        VALUES (rc.teacher_id, rc.sid, rc.course_id, rc.rating, rc.body, v_ts, v_ts, rc.reply,
                CASE WHEN rc.reply IS NOT NULL THEN v_ts + INTERVAL '1 day' END);
    END LOOP;
    IF (SELECT count(*) FROM teacher_reviews WHERE teacher_id = v_uid) < 7 THEN
        RAISE WARNING 'Не хватило учеников для отзывов о %', 'belova@school.ru';
    END IF;
    v_uid := (SELECT id FROM users WHERE email = 'zaytsev@school.ru');
    FOR rc IN WITH pool AS (
                  SELECT x.course_id, x.teacher_id, e.student_user_id AS sid,
                         row_number() OVER (ORDER BY md5(e.student_user_id::TEXT || 'zaytsev@school.ru')) AS n,
                         GREATEST((SELECT min(l.scheduled_at) FROM lessons l WHERE l.course_id = x.course_id AND l.teacher_id = v_uid)
                                  + INTERVAL '20 days', TIMESTAMPTZ '2026-01-15') AS from_ts
                  FROM (SELECT DISTINCT ON (e2.student_user_id) e2.student_user_id, e2.course_id
                        FROM enrollments e2
                        WHERE e2.student_user_id NOT IN (5, 6)
                          AND EXISTS (SELECT 1 FROM fn_pl_reviewable(e2.student_user_id) r
                                      WHERE r.teacher_id = v_uid AND r.course_id = e2.course_id)
                        ORDER BY e2.student_user_id, e2.enrolled_at DESC) e
                  CROSS JOIN LATERAL (SELECT e.course_id, v_uid AS teacher_id) x)
              SELECT p.*, r.rating, r.body, r.reply
              FROM pool p JOIN (VALUES
            (1, 2, 'Объясняет очень быстро и раздражается на вопросы. Сын боится переспрашивать.', NULL),
            (2, 1, 'Половину урока отчитывал группу за несделанные ДЗ. Новую тему так и не разобрали.', NULL),
            (3, 2, 'Домашние задания проверяются с большой задержкой, комментариев нет — только баллы.', NULL),
            (4, 3, 'Сильный математик, но объяснять не умеет. Если уже понимаешь тему — нормально, если нет — бесполезно.', 'Постараюсь уделять больше времени разбору задач на уроке.'),
            (5, 2, 'Задачи сразу повышенной сложности, без разбора базовых. Для подготовки к ОГЭ с нуля не подходит.', NULL),
            (6, 1, 'Пропустил урок без предупреждения, замену не нашли. Перешли в группу Беловой.', NULL)) AS r(n, rating, body, reply) ON r.n = p.n
    LOOP
        v_ts := LEAST(rc.from_ts + (rc.n * 9 + rc.sid % 11) * INTERVAL '1 day',
                      date_trunc('hour', now()) - (rc.n * 3 + rc.sid % 3) * INTERVAL '1 day' - (rc.sid % 9) * INTERVAL '1 hour');
        INSERT INTO teacher_reviews (teacher_id, student_user_id, course_id, rating, body, created_at, updated_at, reply_text, reply_at)
        VALUES (rc.teacher_id, rc.sid, rc.course_id, rc.rating, rc.body, v_ts, v_ts, rc.reply,
                CASE WHEN rc.reply IS NOT NULL THEN v_ts + INTERVAL '1 day' END);
    END LOOP;
    IF (SELECT count(*) FROM teacher_reviews WHERE teacher_id = v_uid) < 6 THEN
        RAISE WARNING 'Не хватило учеников для отзывов о %', 'zaytsev@school.ru';
    END IF;
    v_uid := (SELECT id FROM users WHERE email = 'gavrilov@school.ru');
    FOR rc IN WITH pool AS (
                  SELECT x.course_id, x.teacher_id, e.student_user_id AS sid,
                         row_number() OVER (ORDER BY md5(e.student_user_id::TEXT || 'gavrilov@school.ru')) AS n,
                         GREATEST((SELECT min(l.scheduled_at) FROM lessons l WHERE l.course_id = x.course_id AND l.teacher_id = v_uid)
                                  + INTERVAL '20 days', TIMESTAMPTZ '2026-01-15') AS from_ts
                  FROM (SELECT DISTINCT ON (e2.student_user_id) e2.student_user_id, e2.course_id
                        FROM enrollments e2
                        WHERE e2.student_user_id NOT IN (5, 6)
                          AND EXISTS (SELECT 1 FROM fn_pl_reviewable(e2.student_user_id) r
                                      WHERE r.teacher_id = v_uid AND r.course_id = e2.course_id)
                        ORDER BY e2.student_user_id, e2.enrolled_at DESC) e
                  CROSS JOIN LATERAL (SELECT e.course_id, v_uid AS teacher_id) x)
              SELECT p.*, r.rating, r.body, r.reply
              FROM pool p JOIN (VALUES
            (1, 5, 'Пётр Семёнович — настоящий инженер и отличный наставник. Сын собрал робота, который ездит по линии, и теперь мечтает о WRO.', 'Отличная работа! Ждём его на отборе в сборную весной.'),
            (2, 5, 'Каждое занятие — работающее устройство. Ребёнок гордо показывает всей семье светофоры и парктроники.', NULL),
            (3, 5, 'Помог разобраться, почему не работала схема, прямо по фотографии в чате. Очень терпеливый.', NULL),
            (4, 5, 'Объясняет закон Ома так, что понял даже я, папа-гуманитарий :) Ребёнок в восторге.', NULL),
            (5, 4, 'Всё здорово, но набор пришёл с опозданием на неделю — первые два урока занимались в симуляторе.', 'Да, была задержка у службы доставки. Tinkercad как раз для таких случаев — спасибо, что не бросили!'),
            (6, 5, 'Понравилась защита проекта: дети показывали свои устройства, задавали друг другу вопросы. Очень живо.', NULL),
            (7, 5, 'Видно огромный опыт. Рассказывает истории из реального производства — дети слушают раскрыв рот.', NULL)) AS r(n, rating, body, reply) ON r.n = p.n
    LOOP
        v_ts := LEAST(rc.from_ts + (rc.n * 9 + rc.sid % 11) * INTERVAL '1 day',
                      date_trunc('hour', now()) - (rc.n * 3 + rc.sid % 3) * INTERVAL '1 day' - (rc.sid % 9) * INTERVAL '1 hour');
        INSERT INTO teacher_reviews (teacher_id, student_user_id, course_id, rating, body, created_at, updated_at, reply_text, reply_at)
        VALUES (rc.teacher_id, rc.sid, rc.course_id, rc.rating, rc.body, v_ts, v_ts, rc.reply,
                CASE WHEN rc.reply IS NOT NULL THEN v_ts + INTERVAL '1 day' END);
    END LOOP;
    IF (SELECT count(*) FROM teacher_reviews WHERE teacher_id = v_uid) < 7 THEN
        RAISE WARNING 'Не хватило учеников для отзывов о %', 'gavrilov@school.ru';
    END IF;
    v_uid := (SELECT id FROM users WHERE email = 'lebedev@school.ru');
    FOR rc IN WITH pool AS (
                  SELECT x.course_id, x.teacher_id, e.student_user_id AS sid,
                         row_number() OVER (ORDER BY md5(e.student_user_id::TEXT || 'lebedev@school.ru')) AS n,
                         GREATEST((SELECT min(l.scheduled_at) FROM lessons l WHERE l.course_id = x.course_id AND l.teacher_id = v_uid)
                                  + INTERVAL '20 days', TIMESTAMPTZ '2026-01-15') AS from_ts
                  FROM (SELECT DISTINCT ON (e2.student_user_id) e2.student_user_id, e2.course_id
                        FROM enrollments e2
                        WHERE e2.student_user_id NOT IN (5, 6)
                          AND EXISTS (SELECT 1 FROM fn_pl_reviewable(e2.student_user_id) r
                                      WHERE r.teacher_id = v_uid AND r.course_id = e2.course_id)
                        ORDER BY e2.student_user_id, e2.enrolled_at DESC) e
                  CROSS JOIN LATERAL (SELECT e.course_id, v_uid AS teacher_id) x)
              SELECT p.*, r.rating, r.body, r.reply
              FROM pool p JOIN (VALUES
            (1, 2, 'Схемы на уроке часто не работают, и преподаватель сам не может понять почему. Половина занятия уходит на отладку.', NULL),
            (2, 1, 'Код для робота просто дают скопировать без объяснений. Ребёнок не понимает, что делает программа.', NULL),
            (3, 2, 'Камера не показывает макетную плату, ничего не видно. Просили поправить — без изменений.', 'Купил штатив для камеры, со следующего урока плата будет видна.'),
            (4, 3, 'Тема интересная, но подача слабая. Спасает только то, что ребёнок сам увлекается электроникой.', NULL),
            (5, 2, 'На вопросы в чате отвечает через несколько дней.', NULL),
            (6, 2, 'Сравнивали с группой Гаврилова — там за то же время прошли вдвое больше.', NULL)) AS r(n, rating, body, reply) ON r.n = p.n
    LOOP
        v_ts := LEAST(rc.from_ts + (rc.n * 9 + rc.sid % 11) * INTERVAL '1 day',
                      date_trunc('hour', now()) - (rc.n * 3 + rc.sid % 3) * INTERVAL '1 day' - (rc.sid % 9) * INTERVAL '1 hour');
        INSERT INTO teacher_reviews (teacher_id, student_user_id, course_id, rating, body, created_at, updated_at, reply_text, reply_at)
        VALUES (rc.teacher_id, rc.sid, rc.course_id, rc.rating, rc.body, v_ts, v_ts, rc.reply,
                CASE WHEN rc.reply IS NOT NULL THEN v_ts + INTERVAL '1 day' END);
    END LOOP;
    IF (SELECT count(*) FROM teacher_reviews WHERE teacher_id = v_uid) < 6 THEN
        RAISE WARNING 'Не хватило учеников для отзывов о %', 'lebedev@school.ru';
    END IF;

    -- 11. Библиотека: статьи и видеоразборы по направлениям
    INSERT INTO library_items (discipline, kind, title, summary, level, minutes, body_md, chapters_json, author_id, created_at)
    VALUES ('Информатика', 'article', 'Как читать сообщения об ошибках', 'Traceback в Python и консоль браузера: где искать причину и как не паниковать.', 'Начальный', 8,
            '## Ошибка — это подсказка

Сообщение об ошибке пугает только первые пару раз. На самом деле интерпретатор прямо говорит, что случилось и где.

## Python: читаем traceback снизу вверх

```text
Traceback (most recent call last):
  File "game.py", line 12, in <module>
    score = int(answer)
ValueError: invalid literal for int() with base 10: ''пять''
```

- **Последняя строка** — тип ошибки и пояснение: `ValueError`, в `int()` передали строку «пять».
- **Строка выше** — код, который упал, и номер строки (12).

## Частые ошибки

- `NameError` — опечатка в имени переменной или переменная ещё не создана.
- `IndentationError` — сбиты отступы.
- `TypeError` — операция с неподходящими типами, например `''5'' + 3`.
- `IndexError` — обращение к несуществующему элементу списка.

## Браузер: консоль JavaScript

Откройте F12 → Console. Красная строка содержит ошибку и ссылку на файл и строку — кликните по ней, и браузер покажет место в коде.

## Алгоритм

1. Прочитайте последнюю строку ошибки.
2. Найдите номер строки в своём коде.
3. Выведите значения переменных перед этой строкой (`print` или `console.log`).
4. Если не понятно — скопируйте текст ошибки в поиск: с ней почти наверняка уже кто-то сталкивался.', '[]'::jsonb, (SELECT id FROM users WHERE email = 'orlov@school.ru'),
            TIMESTAMPTZ '2026-09-01 10:00+03' + INTERVAL '0 days');
    INSERT INTO library_items (discipline, kind, title, summary, level, minutes, body_md, chapters_json, author_id, created_at)
    VALUES ('Информатика', 'article', 'Git за 10 минут', 'Минимум команд, чтобы сохранять историю проекта и выкладывать его на GitHub.', 'Начальный', 10,
            '## Зачем нужен Git

Git хранит историю изменений проекта: можно вернуться к любой версии, понять, что и когда сломалось, и работать вместе с другими.

## Пять главных команд

```bash
git init                 # создать репозиторий в папке проекта
git add .                # подготовить все изменения к сохранению
git commit -m "Меню"     # сохранить снимок с описанием
git remote add origin https://github.com/user/site.git
git push -u origin main  # отправить на GitHub
```

## Хорошие коммиты

- Один коммит — одно логическое изменение.
- Описание отвечает на вопрос «что сделано»: «Добавил адаптивное меню», а не «правки».
- Коммитьте часто — маленькие шаги проще откатить.

## .gitignore

Файл `.gitignore` перечисляет то, что не нужно хранить в репозитории: `node_modules/`, `.venv/`, файлы с паролями.

## Публикация сайта

В настройках репозитория на GitHub откройте Pages, выберите ветку `main` — через минуту сайт будет доступен по адресу `user.github.io/site`.', '[]'::jsonb, (SELECT id FROM users WHERE email = 'orlov@school.ru'),
            TIMESTAMPTZ '2026-09-01 10:00+03' + INTERVAL '9 days');
    INSERT INTO library_items (discipline, kind, title, summary, level, minutes, body_md, chapters_json, author_id, created_at)
    VALUES ('Информатика', 'video', 'Разбор: как устроен веб-запрос', 'Что происходит между вводом адреса и появлением страницы.', 'Средний', 6,
            NULL, '[{"icon": "globe", "seconds": 8, "title": "Вы вводите адрес", "text": "Браузер узнаёт IP-адрес сервера через DNS — как телефонную книгу интернета.", "points": ["DNS", "IP-адрес"]}, {"icon": "code", "seconds": 8, "title": "HTTP-запрос", "text": "Браузер отправляет запрос GET /index.html и заголовки: язык, cookies, тип браузера.", "points": ["метод", "путь", "заголовки"]}, {"icon": "chip", "seconds": 8, "title": "Сервер отвечает", "text": "Сервер возвращает статус (200, 404, 500) и тело ответа — HTML, JSON или картинку.", "points": ["200 OK", "404 Not Found"]}, {"icon": "layout", "seconds": 8, "title": "Браузер строит страницу", "text": "HTML превращается в DOM, CSS — в стили, затем браузер рисует пиксели на экране.", "points": ["DOM", "CSSOM", "отрисовка"]}, {"icon": "rocket", "seconds": 8, "title": "JavaScript и fetch", "text": "Скрипты подгружают данные без перезагрузки — так работают ленты и чаты.", "points": ["fetch", "JSON"]}]'::jsonb, (SELECT id FROM users WHERE email = 'orlov@school.ru'),
            TIMESTAMPTZ '2026-09-01 10:00+03' + INTERVAL '18 days');
    INSERT INTO library_items (discipline, kind, title, summary, level, minutes, body_md, chapters_json, author_id, created_at)
    VALUES ('Информатика', 'video', 'Разбор задачи: игра «Угадай число»', 'Пошаговое решение классической задачи на циклы и условия.', 'Начальный', 5,
            NULL, '[{"icon": "book", "seconds": 8, "title": "Постановка задачи", "text": "Компьютер загадывает число от 1 до 100, игрок угадывает, программа подсказывает.", "points": ["random", "input"]}, {"icon": "code", "seconds": 8, "title": "Загадываем число", "text": "number = random.randint(1, 100) — случайное целое в диапазоне.", "points": ["import random"]}, {"icon": "chart", "seconds": 8, "title": "Цикл попыток", "text": "while True: читаем ответ, сравниваем, подсказываем «больше» или «меньше».", "points": ["while", "if / elif"]}, {"icon": "exam", "seconds": 8, "title": "Обработка ввода", "text": "try/except ValueError — если ввели не число, просим повторить.", "points": ["try", "except"]}, {"icon": "cert", "seconds": 8, "title": "Итог", "text": "Считаем попытки и выводим результат. Улучшение — таблица рекордов в файле.", "points": ["счётчик", "файл рекордов"]}]'::jsonb, (SELECT id FROM users WHERE email = 'orlov@school.ru'),
            TIMESTAMPTZ '2026-09-01 10:00+03' + INTERVAL '27 days');
    INSERT INTO library_items (discipline, kind, title, summary, level, minutes, body_md, chapters_json, author_id, created_at)
    VALUES ('Языки', 'article', 'Present Perfect или Past Simple: шпаргалка', 'Как выбрать время за 5 секунд — с примерами из реальной речи.', 'Средний', 7,
            '## Главный вопрос

Спросите себя: **важно ли, когда это было?**

- Да, есть конкретное время (yesterday, in 2020, last week) → **Past Simple**: *I met him last year.*
- Нет, важен опыт или результат сейчас → **Present Perfect**: *I''ve met him before.*

## Маркеры

| Present Perfect | Past Simple |
|---|---|
| ever, never, already, yet, just | yesterday, ago, last…, in 2019 |
| this week, today (ещё не закончилось) | when I was a child |
| since, for (до сих пор) | for (закончилось) |

## Типичные ситуации

- Новости: *The company **has launched** a new app.* — потом детали в Past Simple: *It **was released** on Monday.*
- Резюме и собеседование: *I **have worked** in sales for 5 years.*
- Рассказ о поездке: *I **visited** Rome in May. It **was** amazing.*

## Проверьте себя

1. I ___ (lose) my keys. Can you help me? → *have lost*
2. She ___ (graduate) in 2021. → *graduated*', '[]'::jsonb, (SELECT id FROM users WHERE email = 'miller@school.ru'),
            TIMESTAMPTZ '2026-09-01 10:00+03' + INTERVAL '0 days');
    INSERT INTO library_items (discipline, kind, title, summary, level, minutes, body_md, chapters_json, author_id, created_at)
    VALUES ('Языки', 'article', 'Как учить слова, чтобы они не забывались', 'Интервальные повторения, контекст и активное использование.', 'Начальный', 6,
            '## Почему слова забываются

Мозг удаляет то, что не используется. Слово, увиденное один раз, через неделю забудется почти наверняка.

## Три правила

1. **Контекст, а не списки.** Учите фразы: не *decision*, а *make a decision*.
2. **Интервальные повторения.** Повторяйте через 1 день, 3 дня, неделю, месяц — приложения Anki и Quizlet делают это автоматически.
3. **Активное использование.** Составьте с новым словом своё предложение, произнесите вслух, напишите в сообщении.

## 10 минут в день

- 5 новых фраз из урока или сериала;
- повторение карточек;
- одно короткое голосовое сообщение на английском (себе или другу).

## Личный словарь

Записывайте: фраза → пример из вашей жизни → перевод. Пример: *put off* → *I always put off my homework* → откладывать.', '[]'::jsonb, (SELECT id FROM users WHERE email = 'miller@school.ru'),
            TIMESTAMPTZ '2026-09-01 10:00+03' + INTERVAL '9 days');
    INSERT INTO library_items (discipline, kind, title, summary, level, minutes, body_md, chapters_json, author_id, created_at)
    VALUES ('Языки', 'video', 'Произношение: звуки, которых нет в русском', 'th, w, долгие и краткие гласные — с упражнениями.', 'Начальный', 6,
            NULL, '[{"icon": "chat", "seconds": 8, "title": "Звук th", "text": "Кончик языка между зубами, выдыхаем: think, three. Звонкий вариант — this, mother.", "points": ["think", "this"]}, {"icon": "chat", "seconds": 8, "title": "Звук w", "text": "Губы трубочкой, затем резко раскрываем: water, window. Не путать с русским «в».", "points": ["water", "we"]}, {"icon": "book", "seconds": 8, "title": "Долгие и краткие", "text": "ship / sheep, full / fool — длина гласной меняет смысл слова.", "points": ["ship – sheep", "live – leave"]}, {"icon": "people", "seconds": 8, "title": "Связная речь", "text": "Носители соединяют слова: an apple звучит как «энэпл».", "points": ["linking", "weak forms"]}, {"icon": "exam", "seconds": 8, "title": "Упражнение", "text": "Запишите себя, читая скороговорку: Three thin thinkers thinking thick thoughts.", "points": ["запись", "сравнение"]}]'::jsonb, (SELECT id FROM users WHERE email = 'miller@school.ru'),
            TIMESTAMPTZ '2026-09-01 10:00+03' + INTERVAL '18 days');
    INSERT INTO library_items (discipline, kind, title, summary, level, minutes, body_md, chapters_json, author_id, created_at)
    VALUES ('Языки', 'video', 'Small talk: как начать и поддержать разговор', 'Фразы для созвонов, конференций и поездок.', 'Средний', 5,
            NULL, '[{"icon": "chat", "seconds": 8, "title": "Начало", "text": "How''s it going? / How was your weekend? — универсальные вопросы для старта.", "points": ["How''s it going?"]}, {"icon": "people", "seconds": 8, "title": "Открытые вопросы", "text": "Вместо Do you like…? спросите What do you like about…? — так разговор продолжится.", "points": ["What…?", "How…?"]}, {"icon": "book", "seconds": 8, "title": "Реакции", "text": "Really? That sounds great! / Oh, I see. — показывают, что вы слушаете.", "points": ["Really?", "That''s interesting"]}, {"icon": "briefcase", "seconds": 8, "title": "На работе", "text": "Безопасные темы: проект, погода, планы на выходные. Избегаем политики и зарплат.", "points": ["safe topics"]}, {"icon": "globe", "seconds": 8, "title": "Завершение", "text": "It was nice talking to you. / Let''s catch up later. — вежливо закрываем разговор.", "points": ["Nice talking to you"]}]'::jsonb, (SELECT id FROM users WHERE email = 'miller@school.ru'),
            TIMESTAMPTZ '2026-09-01 10:00+03' + INTERVAL '27 days');
    INSERT INTO library_items (discipline, kind, title, summary, level, minutes, body_md, chapters_json, author_id, created_at)
    VALUES ('Математика', 'article', 'Шпаргалка формул для ОГЭ', 'Всё, что нужно помнить к экзамену, на одной странице.', 'Начальный', 10,
            '## Алгебра

- Квадрат суммы и разности: `(a ± b)² = a² ± 2ab + b²`
- Разность квадратов: `a² − b² = (a − b)(a + b)`
- Дискриминант: `D = b² − 4ac`, корни `x = (−b ± √D) / 2a`
- Теорема Виета: `x₁ + x₂ = −p`, `x₁x₂ = q`

## Прогрессии

- Арифметическая: `aₙ = a₁ + (n − 1)d`, `Sₙ = (a₁ + aₙ)n / 2`
- Геометрическая: `bₙ = b₁qⁿ⁻¹`, `Sₙ = b₁(qⁿ − 1)/(q − 1)`

## Геометрия

- Сумма углов треугольника 180°, четырёхугольника — 360°
- Теорема Пифагора: `c² = a² + b²`
- Площади: треугольник `½ah`, параллелограмм `ah`, трапеция `½(a + b)h`, круг `πR²`
- Вписанный угол равен половине дуги

## Вероятность

- `P = m / n`, `P(не A) = 1 − P(A)`

Справочные материалы на экзамене выдают, но знание формул наизусть экономит время.', '[]'::jsonb, (SELECT id FROM users WHERE email = 'belova@school.ru'),
            TIMESTAMPTZ '2026-09-01 10:00+03' + INTERVAL '0 days');
    INSERT INTO library_items (discipline, kind, title, summary, level, minutes, body_md, chapters_json, author_id, created_at)
    VALUES ('Математика', 'article', 'Как не терять баллы в первой части', 'Пять типичных ошибок и как их избежать.', 'Начальный', 6,
            '## 1. Невнимательное чтение

Подчёркивайте, что спрашивают: «наибольший корень», «в процентах», «в сантиметрах».

## 2. Ошибки в знаках

Особенно при переносе через знак равенства и делении неравенства на отрицательное число. Проверяйте подстановкой.

## 3. Перенос в бланк

Десятичную дробь записывают через запятую, без пробелов и единиц измерения. Каждая цифра — в отдельной клетке.

## 4. Время

На первую часть — не больше 1,5 часа. Если задача не идёт больше 5 минут — пропустите и вернитесь.

## 5. Самопроверка

Оставьте 15 минут: перерешайте задания, где сомневались, и сверьте бланк с черновиком.

**Совет:** решайте один вариант в неделю на время — к маю формат станет привычным.', '[]'::jsonb, (SELECT id FROM users WHERE email = 'belova@school.ru'),
            TIMESTAMPTZ '2026-09-01 10:00+03' + INTERVAL '9 days');
    INSERT INTO library_items (discipline, kind, title, summary, level, minutes, body_md, chapters_json, author_id, created_at)
    VALUES ('Математика', 'video', 'Разбор: квадратные уравнения за 5 минут', 'Три способа решения и когда какой выбирать.', 'Средний', 5,
            NULL, '[{"icon": "formula", "seconds": 8, "title": "Неполные уравнения", "text": "ax² + bx = 0 → вынести x; ax² + c = 0 → x² = −c/a.", "points": ["x(ax + b) = 0"]}, {"icon": "formula", "seconds": 8, "title": "Дискриминант", "text": "D = b² − 4ac. Знак D определяет число корней.", "points": ["D > 0", "D = 0", "D < 0"]}, {"icon": "chart", "seconds": 8, "title": "Теорема Виета", "text": "Для приведённого уравнения подберите корни по сумме и произведению.", "points": ["x₁ + x₂ = −p", "x₁x₂ = q"]}, {"icon": "exam", "seconds": 8, "title": "Как выбрать способ", "text": "Нет свободного члена или b — неполное; удобные числа — Виета; иначе — дискриминант.", "points": ["быстро и без ошибок"]}, {"icon": "cert", "seconds": 8, "title": "Проверка", "text": "Подставьте корни в исходное уравнение — 30 секунд, которые спасают балл.", "points": ["подстановка"]}]'::jsonb, (SELECT id FROM users WHERE email = 'belova@school.ru'),
            TIMESTAMPTZ '2026-09-01 10:00+03' + INTERVAL '18 days');
    INSERT INTO library_items (discipline, kind, title, summary, level, minutes, body_md, chapters_json, author_id, created_at)
    VALUES ('Математика', 'video', 'Разбор: задачи на окружность', 'Вписанные и центральные углы, касательные — на примерах ОГЭ.', 'Продвинутый', 6,
            NULL, '[{"icon": "formula", "seconds": 8, "title": "Центральный и вписанный", "text": "Центральный угол равен дуге, вписанный — половине дуги.", "points": ["∠ = дуга", "∠ = ½ дуги"]}, {"icon": "chart", "seconds": 8, "title": "Опора на диаметр", "text": "Вписанный угол, опирающийся на диаметр, — прямой.", "points": ["90°"]}, {"icon": "formula", "seconds": 8, "title": "Касательная", "text": "Радиус в точку касания перпендикулярен касательной; отрезки касательных равны.", "points": ["⊥ радиус"]}, {"icon": "exam", "seconds": 8, "title": "Задача ОГЭ", "text": "Найти угол между хордой и касательной: он равен половине дуги, заключённой между ними.", "points": ["½ дуги"]}, {"icon": "book", "seconds": 8, "title": "Вписанный четырёхугольник", "text": "Сумма противоположных углов — 180°.", "points": ["∠A + ∠C = 180°"]}]'::jsonb, (SELECT id FROM users WHERE email = 'belova@school.ru'),
            TIMESTAMPTZ '2026-09-01 10:00+03' + INTERVAL '27 days');
    INSERT INTO library_items (discipline, kind, title, summary, level, minutes, body_md, chapters_json, author_id, created_at)
    VALUES ('Инженерия', 'article', 'Техника безопасности при работе с электроникой', 'Что можно, что нельзя и как не сжечь плату.', 'Начальный', 5,
            '## Безопасно

Arduino работает от 5 В — это безопасное напряжение для человека. Опасность грозит не вам, а компонентам.

## Правила

1. **Собирайте схему при отключённом питании**, проверяйте и только потом подключайте USB.
2. **Не замыкайте 5V и GND** — плата может выйти из строя.
3. **Светодиоды — только с резистором** (220–330 Ом).
4. **Моторы — через драйвер** и от отдельного питания с общим GND.
5. **Литиевые аккумуляторы** не прокалывайте, не перегревайте и заряжайте только специальным зарядным устройством.
6. **Паяльник** (если используете) — только со взрослым, на подставке, в проветриваемом помещении.

## Если что-то пошло не так

Пахнет горелым или деталь греется — немедленно отключите питание и проверьте схему.', '[]'::jsonb, (SELECT id FROM users WHERE email = 'gavrilov@school.ru'),
            TIMESTAMPTZ '2026-09-01 10:00+03' + INTERVAL '0 days');
    INSERT INTO library_items (discipline, kind, title, summary, level, minutes, body_md, chapters_json, author_id, created_at)
    VALUES ('Инженерия', 'article', 'Как найти ошибку в схеме', 'Пошаговая отладка: от питания до кода.', 'Средний', 7,
            '## Метод «разделяй и проверяй»

Не меняйте всё сразу — проверяйте по одному звену.

## 1. Питание

Горит ли индикатор ON на плате? Есть ли 5 В на шине питания макетки (мультиметр)?

## 2. Соединения

- Провод вставлен в тот же ряд, что и ножка компонента?
- Шины питания на длинных макетках бывают разорваны посередине.
- Светодиод стоит правильной полярностью (длинная ножка к плюсу)?

## 3. Код

- Номер пина в коде совпадает со схемой?
- Есть `pinMode` в `setup`?
- Выведите значения в монитор порта: `Serial.println(digitalRead(7));`

## 4. Компонент

Замените подозрительную деталь на заведомо рабочую.

**Совет:** сфотографируйте схему сверху и пришлите в чат преподавателю — так ошибку часто видно за минуту.', '[]'::jsonb, (SELECT id FROM users WHERE email = 'gavrilov@school.ru'),
            TIMESTAMPTZ '2026-09-01 10:00+03' + INTERVAL '9 days');
    INSERT INTO library_items (discipline, kind, title, summary, level, minutes, body_md, chapters_json, author_id, created_at)
    VALUES ('Инженерия', 'video', 'Разбор: как работает ШИМ', 'Почему быстрое мигание превращается в яркость.', 'Средний', 5,
            NULL, '[{"icon": "chip", "seconds": 8, "title": "Цифровой пин", "text": "Умеет только два состояния: 0 В и 5 В. Как же получить «половину»?", "points": ["HIGH", "LOW"]}, {"icon": "chart", "seconds": 8, "title": "Быстрое переключение", "text": "Пин включается и выключается ~500 раз в секунду. Доля времени включения — скважность.", "points": ["скважность", "490 Гц"]}, {"icon": "code", "seconds": 8, "title": "analogWrite", "text": "analogWrite(9, 127) — включено половину времени, светодиод светит вполсилы.", "points": ["0–255"]}, {"icon": "robot", "seconds": 8, "title": "Моторы", "text": "Мотор тоже «усредняет» импульсы — так регулируют скорость через драйвер.", "points": ["скорость", "драйвер"]}, {"icon": "book", "seconds": 8, "title": "Где ещё", "text": "Сервоприводы, звук, управление вентиляторами — ШИМ повсюду.", "points": ["серво", "зуммер"]}]'::jsonb, (SELECT id FROM users WHERE email = 'gavrilov@school.ru'),
            TIMESTAMPTZ '2026-09-01 10:00+03' + INTERVAL '18 days');
    INSERT INTO library_items (discipline, kind, title, summary, level, minutes, body_md, chapters_json, author_id, created_at)
    VALUES ('Инженерия', 'video', 'Проект: умная теплица на Arduino', 'Датчик влажности почвы, помпа и экран — пример итогового проекта.', 'Продвинутый', 7,
            NULL, '[{"icon": "rocket", "seconds": 8, "title": "Идея", "text": "Растение поливается само, когда почва пересыхает.", "points": ["автополив"]}, {"icon": "chip", "seconds": 8, "title": "Компоненты", "text": "Arduino, датчик влажности, реле, маленькая помпа, LCD-экран.", "points": ["датчик", "реле", "помпа"]}, {"icon": "code", "seconds": 8, "title": "Логика", "text": "Если влажность ниже порога — включить помпу на 3 секунды, подождать минуту, проверить снова.", "points": ["порог", "гистерезис"]}, {"icon": "chart", "seconds": 8, "title": "Экран", "text": "Показываем влажность и время последнего полива.", "points": ["LCD 16×2"]}, {"icon": "cert", "seconds": 8, "title": "Защита", "text": "Показываем схему, код и видео работы. Улучшения: Wi-Fi и уведомления на телефон.", "points": ["ESP32", "Telegram-бот"]}]'::jsonb, (SELECT id FROM users WHERE email = 'gavrilov@school.ru'),
            TIMESTAMPTZ '2026-09-01 10:00+03' + INTERVAL '27 days');
    INSERT INTO library_done (user_id, item_id, done_at)
    SELECT 5, id, TIMESTAMPTZ '2026-10-12 19:00+03' FROM library_items WHERE discipline IN ('Информатика', 'Инженерия') AND kind = 'article';
END
$demo$;

DO $$
DECLARE t TEXT;
BEGIN
    FOREACH t IN ARRAY ARRAY['users', 'user_roles', 'courses', 'lessons', 'enrollments', 'homework_submissions',
                             'certificates', 'payments', 'kor_tests']
    LOOP
        EXECUTE format('ALTER TABLE %I ENABLE TRIGGER trg_audit_row', t);
    END LOOP;
END $$;
