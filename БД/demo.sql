-- =====================================================================
-- Платформа онлайн-школы — демонстрация серверной логики
-- Запускается после schema.sql, seed.sql, crud.sql, views.sql, procedures.sql
-- =====================================================================
-- ---------------------------------------------------------------------
-- 1. CRUD-операции

-- ---------------------------------------------------------------------
-- Create: новый ученик и назначение ему роли
SELECT fn_users_create('student3@school.ru', 'hash_s3', 'Морозов Илья Олегович',
                       '+79008889900', '{"lang":"ru"}') AS new_user_id;
CALL sp_assign_role(8, 'student', 1);
-- Update + Read
SELECT fn_users_update(8, p_phone => '+79008889901',
                          p_preferences => '{"lang":"ru","theme":"light"}');
SELECT * FROM fn_users_get(8);
-- Create + Update курса (публикация)
SELECT fn_courses_create(2, 'English A2 — вечерний поток', 10000, 100) AS new_course_id;
SELECT fn_courses_update(4, p_status => 'published');
SELECT id, title, price, loyalty_points, status FROM fn_courses_get(p_status => 'published');
-- Create + Delete урока (урок без заданий удаляется физически)
SELECT fn_lessons_create(4, 4, 'Past Simple', '2026-10-05 18:00+03') AS lesson_id;
SELECT fn_lessons_create(4, 4, 'Черновик урока') AS draft_lesson_id;
SELECT fn_lessons_delete(6);
SELECT id, course_id, title, status FROM fn_lessons_get(4);

-- ---------------------------------------------------------------------
-- 2. Сквозной сценарий хранимых процедур

-- ---------------------------------------------------------------------
-- Родитель записывает ребёнка на курс и оплачивает его
CALL sp_enroll_and_pay(5, 3, 7, 'ENG-A2-2', NULL);
-- Преподаватель выдаёт задание, ученик сдаёт, преподаватель оценивает
CALL sp_assign_homework(4, 4, now() + INTERVAL '7 days', NULL);
CALL sp_submit_homework(4, 5);
CALL sp_grade_homework(4, 4, 88, 'Времена употреблены верно');
-- Методист выдаёт сертификат и начисляет баллы лояльности
CALL sp_issue_certificate(4, 2, NULL);

-- ---------------------------------------------------------------------
-- 3. Проверка бизнес-правил (ожидаемые ошибки)

-- ---------------------------------------------------------------------
DO $$ DECLARE v_id INTEGER; BEGIN
    CALL sp_enroll_and_pay(5, 3, 7, 'ENG-A2-2', v_id);
EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'Повторная запись: %', SQLERRM;
END $$;
DO $$ DECLARE v_id INTEGER; BEGIN
    CALL sp_enroll_and_pay(5, 2, 7, 'PY-PRO', v_id);
EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'Черновик курса: %', SQLERRM;
END $$;
DO $$ DECLARE v_id INTEGER; BEGIN
    CALL sp_enroll_and_pay(6, 4, 7, 'ENG-EVE', v_id);
EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'Чужой плательщик: %', SQLERRM;
END $$;
DO $$ BEGIN
    CALL sp_grade_homework(3, 4, 50, 'Проверка');
EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'Чужой урок: %', SQLERRM;
END $$;
DO $$ DECLARE v_no VARCHAR; BEGIN
    CALL sp_issue_certificate(1, 2, v_no);
EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'Долги по заданиям: %', SQLERRM;
END $$;
DO $$ BEGIN
    CALL sp_assign_role(8, 'admin', 3);
EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'Назначение роли: %', SQLERRM;
END $$;

-- ---------------------------------------------------------------------
-- 4. Представления

-- ---------------------------------------------------------------------
SELECT * FROM v_users_roles ORDER BY id;
SELECT course_title, discipline, methodist, price, lessons_count, students_count
FROM v_course_catalog ORDER BY course_id;
SELECT student, course_title, lesson_title, teacher, scheduled_at, lesson_status
FROM v_student_schedule ORDER BY student, scheduled_at;
SELECT * FROM v_student_progress ORDER BY enrollment_id;
SELECT parent, student, course_title, enrollment_status, avg_score FROM v_parent_children;
SELECT * FROM v_teacher_workload ORDER BY teacher_id;
SELECT * FROM v_payments_summary ORDER BY course_id;
SELECT certificate_no, student, course_title, issued_by, loyalty_balance, status
FROM v_certificates_registry;
SELECT id, user_id, action, entity_type, entity_id FROM audit_log ORDER BY id;
