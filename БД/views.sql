-- =====================================================================
-- Платформа онлайн-школы — серверная логика: представления (PostgreSQL)
-- =====================================================================
-- ---------------------------------------------------------------------
-- v_users_roles — пользователи и их роли (без хэша пароля)

-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_users_roles AS
SELECT u.id,
       u.full_name,
       u.email,
       u.phone,
       u.is_active,
       COALESCE(STRING_AGG(r.name, ', ' ORDER BY r.id), '—') AS roles
FROM users u
LEFT JOIN user_roles ur ON ur.user_id = u.id
LEFT JOIN roles r       ON r.id = ur.role_id
GROUP BY u.id, u.full_name, u.email, u.phone, u.is_active;

-- ---------------------------------------------------------------------
-- v_course_catalog — витрина опубликованных курсов

-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_course_catalog AS
SELECT c.id                          AS course_id,
       c.title                       AS course_title,
       sp.title                      AS study_plan,
       sp.discipline,
       m.full_name                   AS methodist,
       c.price,
       c.loyalty_points,
       (SELECT COUNT(*) FROM lessons l
         WHERE l.course_id = c.id AND l.status <> 'cancelled')        AS lessons_count,
       (SELECT COUNT(*) FROM enrollments e
         WHERE e.course_id = c.id AND e.status IN ('active','completed')) AS students_count
FROM courses c
JOIN study_plans sp ON sp.id = c.study_plan_id
JOIN users m        ON m.id = sp.methodist_id
WHERE c.status = 'published'
  AND sp.archived_at IS NULL;

-- ---------------------------------------------------------------------
-- v_student_schedule — расписание занятий учеников

-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_student_schedule AS
SELECT e.student_user_id,
       s.full_name      AS student,
       c.title          AS course_title,
       e.group_name,
       l.id             AS lesson_id,
       l.title          AS lesson_title,
       t.full_name      AS teacher,
       l.scheduled_at,
       l.status         AS lesson_status,
       l.video_url
FROM enrollments e
JOIN users s   ON s.id = e.student_user_id
JOIN courses c ON c.id = e.course_id
JOIN lessons l ON l.course_id = c.id
JOIN users t   ON t.id = l.teacher_id
WHERE e.status = 'active'
  AND l.status <> 'cancelled';

-- ---------------------------------------------------------------------
-- v_student_progress — успеваемость ученика по каждому зачислению

-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_student_progress AS
SELECT e.id                                               AS enrollment_id,
       s.full_name                                        AS student,
       c.title                                            AS course_title,
       e.status                                           AS enrollment_status,
       COUNT(h.id)                                        AS homework_total,
       COUNT(h.id) FILTER (WHERE h.status = 'graded')     AS homework_graded,
       COUNT(h.id) FILTER (WHERE h.status IN ('pending','late')) AS homework_debts,
       ROUND(AVG(h.score), 2)                             AS avg_score,
       cert.certificate_no
FROM enrollments e
JOIN users s   ON s.id = e.student_user_id
JOIN courses c ON c.id = e.course_id
LEFT JOIN lessons l ON l.course_id = c.id
LEFT JOIN homework_submissions h
       ON h.lesson_id = l.id AND h.student_user_id = e.student_user_id
LEFT JOIN certificates cert
       ON cert.enrollment_id = e.id AND cert.status = 'issued'
GROUP BY e.id, s.full_name, c.title, e.status, cert.certificate_no;

-- ---------------------------------------------------------------------
-- v_parent_children — дети родителя и их успеваемость (кабинет родителя)

-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_parent_children AS
SELECT psl.parent_user_id,
       p.full_name          AS parent,
       psl.student_user_id,
       sp.student,
       sp.course_title,
       sp.enrollment_status,
       sp.avg_score,
       sp.homework_debts
FROM parent_student_links psl
JOIN users p ON p.id = psl.parent_user_id
JOIN enrollments e ON e.student_user_id = psl.student_user_id
JOIN v_student_progress sp ON sp.enrollment_id = e.id
WHERE psl.confirmed_at IS NOT NULL;

-- ---------------------------------------------------------------------
-- v_teacher_workload — загрузка преподавателей

-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_teacher_workload AS
SELECT t.id                                                   AS teacher_id,
       t.full_name                                            AS teacher,
       COUNT(DISTINCT l.id)                                   AS lessons_total,
       COUNT(DISTINCT l.id) FILTER (WHERE l.status = 'completed') AS lessons_completed,
       COUNT(h.id) FILTER (WHERE h.status IN ('submitted','late')
                             AND h.submitted_at IS NOT NULL)  AS to_check,
       ROUND(AVG(h.score), 2)                                 AS avg_given_score
FROM users t
JOIN user_roles ur ON ur.user_id = t.id
JOIN roles r       ON r.id = ur.role_id AND r.code = 'teacher'
LEFT JOIN lessons l ON l.teacher_id = t.id
LEFT JOIN homework_submissions h ON h.lesson_id = l.id
GROUP BY t.id, t.full_name;

-- ---------------------------------------------------------------------
-- v_payments_summary — выручка по курсам

-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_payments_summary AS
SELECT c.id                                                           AS course_id,
       c.title                                                        AS course_title,
       COUNT(DISTINCT e.id)                                           AS enrollments,
       COALESCE(SUM(p.amount) FILTER (WHERE p.status = 'paid'), 0)     AS paid_total,
       COALESCE(SUM(p.amount) FILTER (WHERE p.status = 'pending'), 0)  AS pending_total,
       COALESCE(SUM(p.amount) FILTER (WHERE p.status = 'refunded'), 0) AS refunded_total
FROM courses c
LEFT JOIN enrollments e ON e.course_id = c.id
LEFT JOIN payments p    ON p.enrollment_id = e.id
GROUP BY c.id, c.title;

-- ---------------------------------------------------------------------
-- v_certificates_registry — реестр выданных сертификатов

-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_certificates_registry AS
SELECT cert.certificate_no,
       s.full_name       AS student,
       c.title           AS course_title,
       m.full_name       AS issued_by,
       cert.issued_at,
       cert.loyalty_balance,
       cert.status
FROM certificates cert
JOIN enrollments e ON e.id = cert.enrollment_id
JOIN users s       ON s.id = e.student_user_id
JOIN courses c     ON c.id = e.course_id
JOIN users m       ON m.id = cert.issued_by;
