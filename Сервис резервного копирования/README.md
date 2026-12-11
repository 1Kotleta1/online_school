# Микросервис резервного копирования

Дополнительный сервис платформы онлайн-школы (неделя 7). Отдельный процесс со своим портом
(**5002**) и своей учётной записью СУБД **`os_backup`** (чтение всех данных, `pg_dump`, проверочная БД).
Пароль этой роли знает только микросервис: панель администратора и ядро REST API обращаются
к нему по HTTP со служебным токеном.

| Метод | Назначение |
|---|---|
| `GET /health` | состояние сервиса, подключение к БД, наличие `pg_dump` (без токена) |
| `GET /api/v1/backups` | список копий (имя, размер, время, SHA-256) |
| `POST /api/v1/backups` | создать копию (`pg_dump -Fc`) и записать её в `backup_history` |
| `POST /api/v1/backups/{имя}/restore-check` | развернуть копию в проверочную БД и сверить число строк |
| `GET /api/v1/backups/{имя}/file` | скачать файл копии |

## Защита

* Заголовок `Authorization: Bearer <BACKUP_SVC_TOKEN>`, сравнение `hmac.compare_digest`.
* Заголовок `X-Actor-Id` — id администратора, от имени которого действует вызывающий сервис;
  СУБД повторно проверяет его (`fn_admin_assert` в `sp_register_backup`) и пишет журнал.
* Одновременно выполняется одна операция; имя файла проверяется регулярным выражением
  (выход за пределы каталога копий невозможен); ошибки — JSON `{"error": {...}}`.

## Запуск

**`run_backup_service.bat`** (создаёт `.venv`). Переменные окружения:

| Переменная | По умолчанию | Назначение |
|---|---|---|
| `BACKUP_SVC_DB_HOST`, `BACKUP_SVC_DB_PORT`, `BACKUP_SVC_DB_NAME` | localhost, 5432, online_school | подключение к БД |
| `BACKUP_SVC_DB_USER`, `BACKUP_SVC_DB_PASSWORD` | os_backup, Backup#2026 (стенд) | учётная запись копирования |
| `BACKUP_SVC_PG_BIN` | `C:\Program Files\PostgreSQL\17\bin`, если есть | папка с `pg_dump.exe` / `pg_restore.exe` |
| `BACKUP_SVC_DIR` | `backups\` рядом со скриптом | каталог копий |
| `BACKUP_SVC_RESTORE_DB` | online_school_panel_check | проверочная БД |
| `BACKUP_SVC_TOKEN` | local-stand-service-token (стенд) | служебный токен; тот же в `PANEL_BACKUP_SERVICE_TOKEN` и `CORE_API_BACKUP_TOKEN` |
| `BACKUP_SVC_HOST`, `BACKUP_SVC_PORT` | 127.0.0.1, 5002 | адрес сервиса |

## Тесты

```
python tests\test_backup_api.py
```
18 проверок: health, отказ без токена и с неверным токеном, отказ без `X-Actor-Id` и от имени
не администратора, создание копии и SHA-256, скачивание, запрет обхода пути, проверка
восстановления со сверкой строк, запись в `backup_history`, JSON-ошибки 404/405.
Результат последнего прогона: **18 из 18**.

## Файлы

```
backup_api.py            REST-сервис (Flask + waitress)
backup_core.py           pg_dump / pg_restore, SHA-256, проверка восстановления
run_backup_service.bat   запуск
requirements.txt         Flask, psycopg, waitress
tests/test_backup_api.py автотест
```
