# Диаграммы классов (UML)

Две диаграммы классов построены по реальному коду проекта: схеме БД (`БД/schema.sql`, недели 5–8),
процедурам и функциям СУБД и Python-коду трёх сервисов.

| Файл | Что это | Чем открыть |
|---|---|---|
| `диаграмма_классов_предметная_область.png` | **предметная область**: 21 класс + 5 перечислений (пользователи и роли, курсы, уроки, задания, зачисления, оплаты, сертификаты, аудит, ключи, резервные копии) | любой просмотрщик; вставлять в ПЗ |
| `диаграмма_классов_предметная_область.drawio` | то же, редактируемое | https://app.diagrams.net или draw.io Desktop (File → Open) |
| `диаграмма_классов_предметная_область.mmd` | то же в текстовом виде Mermaid | https://mermaid.live (вставить текст) |
| `диаграмма_классов_приложение.png` / `.drawio` / `.mmd` | **программные классы**: модули и Flask-приложения панели, ядра API и сервиса копий, их настройки, запускатель exe, исключения, связи с БД | так же |
| `gen_class_diagrams.py` | генератор всех шести файлов | `python gen_class_diagrams.py` (нужен matplotlib) |

Если поменялась схема БД или код, исправьте классы в `gen_class_diagrams.py` (функции `domain()` и
`application()`, координаты `x, y, w` каждого класса) и запустите сценарий заново. Можно править и
`.drawio` вручную, но тогда следующий запуск генератора перезапишет файл.

## Обозначения (UML 2.5)

| Обозначение | Значение | Пример на диаграмме |
|---|---|---|
| линия с пустым треугольником | обобщение (наследование) | `Student` → `User` |
| сплошной ромб | композиция: часть не существует без целого | `Course` ◆— `Lesson`, `Lesson` ◆— `HomeworkSubmission`, `Enrollment` ◆— `Certificate` |
| пустой ромб | агрегация | `StudyPlan` ◇— `Course` |
| сплошная линия | ассоциация, у концов — кратность (`1`, `0..1`, `0..*`, `1..*`) | `Student 1 — 0..* Enrollment` |
| пунктир со стрелкой | зависимость (`«use»`, `«create»`, HTTP, SQL) | `app` ⇢ `backup_client` |
| курсив в имени | абстрактный класс | `User` |
| `-` / `+` | закрытый / открытый член класса | |
| `{unique}`, `{≥ 0}`, `{AES-256}` | ограничения (из CHECK, UNIQUE, шифрования) | |

Цвета: синий — пользователи и роли, зелёный — учебный процесс, жёлтый — оплаты, фиолетовый —
безопасность и служебные данные, серый — перечисления (значения CHECK-ограничений статусов).
На диаграмме приложения: голубой — панель, зелёный — ядро API, жёлтый — сервис копий, синий — exe.

## Как классы соответствуют БД и API

Роли `Parent`, `Student`, `Teacher`, `Methodist`, `Administrator` в БД — не отдельные таблицы,
а записи `users` + `user_roles` (поэтому они наследники абстрактного `User`). Операции классов
реализованы процедурами и функциями СУБД, а наружу выведены методами REST API ядра:

| Операция класса | Объект БД | Где вызывается |
|---|---|---|
| `User.login()` | `fn_authenticate`, `fn_api_session_valid` | ядро `POST /api/v1/auth/login`, панель `/login` |
| `User.changePassword()` | `fn_change_password` | панель «Мой профиль», кабинет |
| `Student.enroll()` / `Parent.payForChild()` | `sp_enroll_and_pay` | ядро, раздел ученика / родителя |
| `Student.submitHomework()` / `HomeworkSubmission.submit()` | `sp_submit_homework` | ядро, раздел ученика |
| `Student.loyaltySummary()` | `fn_loyalty_summary` | ядро, раздел ученика |
| `Student.progress()` / `Parent.childProgress()` | `fn_stat_student_progress` | ядро, статистика |
| `Teacher.assignHomework()` | `sp_assign_homework` | ядро, раздел преподавателя |
| `Teacher.gradeHomework()` / `HomeworkSubmission.grade()` | `sp_grade_homework` | ядро, раздел преподавателя |
| `HomeworkSubmission.markOverdue()` | `sp_mark_overdue_homework` | ядро / задание по расписанию |
| `Methodist.archiveStudyPlan()` / `StudyPlan.archive()` | `sp_archive_study_plan` | ядро, раздел методиста |
| `Methodist.issueCertificate()` | `sp_issue_certificate` | ядро, раздел методиста |
| `Enrollment.certificateEligibility()` | `fn_certificate_eligibility` | ядро |
| `Certificate.verify()` | `fn_verify_certificate` | ядро, публичная проверка сертификата |
| `Payment.calcRefund()` / `Parent.refundQuote()` | `fn_calc_refund_amount` | ядро |
| `Payment.refund()` / `Parent.requestRefund()` | `sp_refund_payment` | ядро |
| `Administrator.createUser()` | `fn_admin_create_user` | панель «Пользователи» |
| `Administrator.grantRole()` / `revokeRole()` | `sp_admin_grant_role`, `sp_admin_revoke_role` (и `sp_assign_role`) | панель, карточка пользователя |
| `Administrator.setActive()` / `unlock()` / `resetPassword()` | `sp_admin_set_active`, `sp_admin_unlock`, `sp_admin_reset_password` | панель, карточка пользователя |
| `Administrator.revealPII()` | `fn_decrypt_pii`, `fn_decrypt_full_name`, `fn_decrypt_phone` | панель, кнопки «Расшифровать» |
| `Administrator.rotateKey()` / `EncryptionKey.rotate()` | `sp_rotate_encryption_key` | панель «Шифрование и вход» |
| `Administrator.archiveTeacher()` | `sp_archive_teacher`, `sp_restore_teacher` | панель «Архив» |
| `Administrator.createBackup()` / `BackupRecord.create()` | микросервис `POST /api/v1/backups` → `sp_register_backup` | панель «Резервные копии», ядро |
| `BackupRecord.restoreCheck()` | микросервис `restore_check` | панель «Резервные копии» |
| `Administrator.exportReport()` | `fn_stat_*`, `sp_stat_log_report` | панель «Статистика», ядро `/reports` |
| `AuditLog.write()` | `sp_write_audit` и триггеры `trg_fn_*` | автоматически при любом изменении |
| `AuditLog.archive()` | `sp_run_archive_policy` (`archive.*`) | панель «Архив» |

## Куда вставить в пояснительную записку

* Рисунок «Диаграмма классов предметной области» — в раздел проектирования (рядом с ER-диаграммой
  недели 2) или в раздел 12 «Техническая документация» (неделя 10).
* Рисунок «Диаграмма классов приложения» — в раздел 8 (архитектура клиент-серверного приложения)
  или в раздел 12.
* Подпись по ГОСТ: «Рисунок 12.N – Диаграмма классов предметной области», под рисунком.
* В `make_pz_docx.py` рисунки вставляются так же, как схемы недель 7–8 (см. `ЧТО_ДЕЛАТЬ_ДАЛЬШЕ.md`).
