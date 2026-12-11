# Неделя 6. Безопасность и администрирование

План недели: шифрование чувствительных данных, разграничение доступа (RBAC + RLS),
аудит, архивирование, резервное копирование и восстановление, мониторинг производительности.
Пользовательский интерфейс администратора находится в отдельной папке **`Панель администратора`**.

## Что сделано

| Файл | Содержание |
|---|---|
| `sql/01_crypto.sql` | pgcrypto: пароли только как **bcrypt-хеш** (триггер хеширует даже при прямом INSERT); телефон шифруется **AES-256** (`pgp_sym_encrypt`), в открытом столбце хранится маска `+7900***2233`; **ФИО** тоже шифруется AES-256 (`full_name_enc`), в открытом столбце — маска «Фамилия И. О.»; `fn_decrypt_full_name` и `fn_decrypt_pii` (ФИО и телефоны списка) — только админ, каждый просмотр в аудите; поиск по полному ФИО внутри СУБД (`security.fn_full_name_matches`); ключи в закрытой схеме `security`; политика паролей; `fn_authenticate` с блокировкой на 15 минут после 5 ошибок; `fn_change_password`; `fn_decrypt_phone` (только админ, с записью в аудит); **ротация ключа** `sp_rotate_encryption_key` |
| `sql/02_rbac.sql` | 7 групповых ролей `school_*` и 6 ролей входа `os_*`; отзыв прав у PUBLIC; функции через SECURITY DEFINER с фиксированным `search_path`; **права на уровне столбцов** (админ не видит `password_hash`, `phone_enc`, `full_name_enc`); **RLS** на `payments`, `homework_submissions`, `lessons`; представления `v_my_*` для «своих» данных; `v_role_privileges` |
| `sql/03_audit.sql` | универсальный триггер аудита на 11 таблицах (при UPDATE сохраняются только изменённые поля, пароли и шифротекст не попадают в журнал); журнал **только для добавления** (UPDATE / DELETE / TRUNCATE запрещены триггерами); `v_audit_log`, `fn_security_events` |
| `sql/04_archive.sql` | схема `archive`; снимок учебного плана при архивировании; `sp_archive_teacher` / `sp_restore_teacher` с передачей запланированных уроков замене; политики хранения и `sp_run_archive_policy` (аудит старше 365 дней переносится в архив, неактивные курсы переводятся в archived) |
| `sql/05_monitoring.sql` | `pg_stat_statements`, `log_min_duration_statement = 500 мс`; `fn_slow_queries`, `fn_db_health` (8 метрик с оценкой ok / warn / crit), `fn_table_stats`, `fn_active_sessions` (с блокировками) |
| `sql/06_admin_api.sql` | прикладной интерфейс панели администратора: дашборд, пользователи, роли, блокировки, сброс пароля, журнал резервных копий `backup_history` |
| `backup/backup.ps1` | резервная копия `pg_dump -Fc` под ролью `os_backup`, файл `.sha256`, регистрация в `backup_history`, удаление копий старше 14 дней |
| `backup/restore.ps1` | проверка контрольной суммы, восстановление в **отдельную** БД, сравнение числа строк с рабочей БД |
| `backup/Регламент_резервного_копирования.md` | регламент: расписание, хранение, проверка, порядок аварийного восстановления |
| `tests/test_security.sql` | **70 проверок** S1–S34: шифрование телефона и ФИО, пароли, блокировки, RBAC (`SET ROLE os_*`), RLS, аудит, архив, ротация ключа, API администратора |
| `ПЗ_Неделя_6_Безопасность_и_администрирование.md` | текст для пояснительной записки |

## Матрица ролей

| Роль приложения | Групповая роль СУБД | Роль входа | Что разрешено |
|---|---|---|---|
| гость | school_guest | — | проверка сертификата, просмотр каталога |
| ученик | school_student | os_student | свои уроки, задания, платежи, сертификаты (RLS + `v_my_*`) |
| родитель | school_parent | os_parent | данные своих детей |
| преподаватель | school_teacher | os_teacher | свои уроки и проверка работ по ним |
| методист | school_methodist | os_methodist | учебные планы, курсы, зачисления, сертификаты |
| администратор | school_admin | os_admin | чтение всего (кроме секретов), изменения только через API |
| резервное копирование | school_backup | os_backup | чтение всех данных для pg_dump |

## Тестовые учётные записи (только для учебного стенда)

| Пользователь приложения | Пароль | | Роль СУБД | Пароль |
|---|---|---|---|---|
| admin@school.ru | Admin#2026 | | os_admin | Admin#2026 |
| method@school.ru | Method#2026 | | os_methodist | Methodist#2026 |
| teacher1@school.ru | Teacher1#2026 | | os_teacher | Teacher#2026 |
| teacher2@school.ru | Teacher2#2026 | | os_student | Student#2026 |
| student1@school.ru | Student1#2026 | | os_parent | Parent#2026 |
| student2@school.ru | Student2#2026 | | os_backup | Backup#2026 |
| parent1@school.ru | Parent1#2026 | | | |

В рабочей среде пароли ролей обязательно меняются: `ALTER ROLE os_admin PASSWORD '…';`

## Куда смотреть на защите

1. Полная сборка и все тесты (из корня курсового проекта):
   ```
   powershell -ExecutionPolicy Bypass -File install_db.ps1 -PgBin "C:\Program Files\PostgreSQL\17\bin" -Password <пароль postgres> -RunTests
   ```
2. Показать шифрование: `SELECT email, full_name, full_name_enc, phone, phone_enc, password_hash FROM users LIMIT 3;`
   (под postgres): в `full_name` и `phone` хранятся маски, в `*_enc` шифротекст, в `password_hash` строка `$2a$10$…`.
3. Показать RBAC: `SET ROLE os_student; SELECT * FROM users;` вернёт `permission denied`.
4. Резервное копирование:
   ```
   powershell -ExecutionPolicy Bypass -File "6 неделя - Безопасность и администрирование\backup\backup.ps1" -PgBin "C:\Program Files\PostgreSQL\17\bin"
   powershell -ExecutionPolicy Bypass -File "6 неделя - Безопасность и администрирование\backup\restore.ps1" -File <путь к .dump> -PgBin "C:\Program Files\PostgreSQL\17\bin"
   ```
5. Всё то же самое через интерфейс: папка `Панель администратора`, запуск `run_panel.bat`.

> Для `pg_stat_statements` в `postgresql.conf` должно быть `shared_preload_libraries = 'pg_stat_statements'`
> (после изменения нужен перезапуск сервера). Без этой настройки скрипты выполняются, а отчёт
> о медленных запросах будет пустым.
