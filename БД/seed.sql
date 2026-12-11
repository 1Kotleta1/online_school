-- =====================================================================
-- Платформа онлайн-школы — тестовые данные
-- =====================================================================

-- roles
INSERT INTO roles (code, name, description) VALUES
('admin',     'Администратор', 'Полный доступ к системе'),
('methodist', 'Методист',      'Формирует учебные планы и выдаёт сертификаты'),
('teacher',   'Преподаватель', 'Ведёт уроки и проверяет домашние задания'),
('student',   'Ученик',        'Обучается на курсах'),
('parent',    'Родитель',      'Оплачивает обучение и следит за успеваемостью');

-- users (пароли — заглушки-хэши)
INSERT INTO users (email, password_hash, full_name, phone, preferences_json, is_active) VALUES
('admin@school.ru',    'hash_admin',  'Иванова Ольга Петровна',   '+79001112233', '{"theme":"dark"}',          TRUE),
('method@school.ru',   'hash_method', 'Смирнов Артём Игоревич',   '+79002223344', '{"lang":"ru"}',             TRUE),
('teacher1@school.ru', 'hash_t1',     'Кузнецова Мария Сергеевна','+79003334455', '{}',                        TRUE),
('teacher2@school.ru', 'hash_t2',     'Попов Дмитрий Львович',    '+79004445566', '{}',                        TRUE),
('student1@school.ru', 'hash_s1',     'Волков Никита Андреевич',  '+79005556677', '{"notifications":true}',    TRUE),
('student2@school.ru', 'hash_s2',     'Соколова Анна Максимовна', '+79006667788', '{}',                        TRUE),
('parent1@school.ru',  'hash_p1',     'Волкова Елена Юрьевна',    '+79007778899', '{}',                        TRUE);

-- user_roles
INSERT INTO user_roles (user_id, role_id, assigned_by) VALUES
(1, 1, 1),  -- admin
(2, 2, 1),  -- methodist
(3, 3, 1),  -- teacher
(4, 3, 1),  -- teacher
(5, 4, 1),  -- student
(6, 4, 1),  -- student
(7, 5, 1);  -- parent

-- parent_student_links
INSERT INTO parent_student_links (parent_user_id, student_user_id, relation_type, confirmed_at) VALUES
(7, 5, 'parent', now());

-- study_plans
INSERT INTO study_plans (title, discipline, methodist_id, criteria_json) VALUES
('Основы программирования на Python', 'Информатика', 2, '{"min_score":60,"lessons":10}'),
('Английский язык: уровень A2',       'Языки',       2, '{"min_score":70,"lessons":8}');

-- courses
INSERT INTO courses (study_plan_id, title, price, loyalty_points, status) VALUES
(1, 'Python для начинающих (весна 2026)', 15000.00, 150, 'published'),
(1, 'Python: продвинутый курс',           22000.00, 220, 'draft'),
(2, 'English A2 — интенсив',              12000.00, 120, 'published');

-- lessons
INSERT INTO lessons (course_id, teacher_id, title, video_url, scheduled_at, status) VALUES
(1, 3, 'Введение. Установка окружения', 'https://vid/1', '2026-03-01 10:00+03', 'completed'),
(1, 3, 'Переменные и типы данных',      'https://vid/2', '2026-03-03 10:00+03', 'completed'),
(1, 3, 'Условия и циклы',               NULL,            '2026-03-05 10:00+03', 'planned'),
(3, 4, 'Present Simple / Continuous',   'https://vid/3', '2026-03-02 18:00+03', 'completed');

-- enrollments
INSERT INTO enrollments (student_user_id, course_id, status, group_name) VALUES
(5, 1, 'active',    'PY-2026-A'),
(6, 1, 'active',    'PY-2026-A'),
(6, 3, 'completed', 'ENG-A2-1');

-- homework_submissions
INSERT INTO homework_submissions (lesson_id, student_user_id, deadline_at, submitted_at, score, feedback, status) VALUES
(1, 5, '2026-03-02 23:59+03', '2026-03-02 20:15+03', 85.00, 'Хорошо, есть мелкие недочёты', 'graded'),
(1, 6, '2026-03-02 23:59+03', '2026-03-02 22:40+03', 92.00, 'Отлично',                       'graded'),
(2, 5, '2026-03-04 23:59+03', NULL,                  NULL,  NULL,                            'pending');

-- certificates
INSERT INTO certificates (enrollment_id, certificate_no, issued_by, loyalty_balance, status) VALUES
(3, 'CERT-ENG-A2-000123', 2, 120, 'issued');

-- payments
INSERT INTO payments (enrollment_id, paid_by_user_id, amount, status, paid_at) VALUES
(1, 7, 15000.00, 'paid',    '2026-02-25 12:00+03'),
(2, 6, 15000.00, 'paid',    '2026-02-26 09:30+03'),
(3, 6, 12000.00, 'paid',    '2026-01-15 14:00+03');

-- audit_log
INSERT INTO audit_log (user_id, action, entity_type, entity_id) VALUES
(1, 'CREATE_USER',      'users',        5),
(2, 'CREATE_PLAN',      'study_plans',  1),
(3, 'GRADE_HOMEWORK',   'homework',     1),
(2, 'ISSUE_CERTIFICATE','certificates', 1);
