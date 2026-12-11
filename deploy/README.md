# Развёртывание платформы

## Локальный Windows-стенд

Рабочий EXE по-прежнему запускается из корня проекта со всеми соседними папками. Актуальные страницы, стили и серверные исходники загружаются из этих папок при запуске. `pgsql.zip` из портативной поставки содержит сервер, psql, pg_dump и pg_restore. Для нагрузочного теста нужен отдельный `pgbench` PostgreSQL 17 либо Linux-контейнер CI. Используйте отдельный кластер PostgreSQL для проверок с ролью, способной создавать базы и роли. В конфигурации PostgreSQL установите `shared_preload_libraries = 'pg_stat_statements'` и перезапустите кластер.

~~~powershell
python -m pip install -r requirements-ci.txt
$env:PGPASSWORD = Read-Host 'Пароль PostgreSQL' -MaskInput
pwsh -NoProfile -File ./run_all_tests.ps1 -PgHost 127.0.0.1 -PgPort 5432 -PgUser postgres -PgBin 'C:\Program Files\PostgreSQL\17\bin'
Remove-Item Env:PGPASSWORD
~~~

В Windows PowerShell 5.1 можно заменить первую строку чтения пароля заранее настроенным `PGPASSFILE` или использовать PowerShell 7. При проверке только функционала добавьте `-SkipLoad`. Папку `results` используйте для протоколов. Обычно сценарий создаёт отдельные `school_test_*` базы и удаляет их в конце. Назначайте прогону отдельный кластер, потому что системные роли `os_*` действуют на весь кластер и при первом тесте создаются из SQL проекта. При подключении к готовому QA-кластеру можно задать `SCHOOL_ROLE_DB_PASSWORD` для каждой роли, например `SCHOOL_ADMIN_DB_PASSWORD`.

Для отдельного замера настройте PGHOST, PGPORT, PGUSER, PGPASSWORD и PGDATABASE на выделенную учебную БД. Используйте одинаковые параметры для сравнимости.

~~~powershell
python qa/load_test.py --pgbench 'C:\Program Files\PostgreSQL\17\bin\pgbench.exe' --clients 1 8 24 --seconds 30 --out results/load
~~~

## Первое сохранение в Git

Создайте пустой репозиторий в GitHub. Из корня проекта выполните команды. Перед коммитом проверьте вывод `git status` на неожиданные персональные данные и файлы локального стенда.

~~~powershell
git init -b main
git add --all
git status --short
git commit -m "Add school platform, week 9 tests and week 10 deployment"
git remote add origin https://github.com/OWNER/REPOSITORY.git
git push -u origin main
~~~

Workflow `.github/workflows/test.yml` публикует артефакт `school-test-report`. Перейдите в Actions → Course project tests and deploy → нужный прогон. В правилах ветки main выберите успешный статус `postgres-tests` как условие слияния, если репозиторий использует pull request.

## Compose

~~~powershell
Copy-Item .env.example .env
# Заполните .env уникальными случайными значениями, затем проверьте ключи.
docker compose config --quiet
docker compose up -d --build
docker compose ps -a
docker compose logs provision
curl.exe --fail http://127.0.0.1:5001/api/v1/health
~~~

Локальные адреса — `http://127.0.0.1:5001` для кабинета и `http://127.0.0.1:5000` для панели. Первый вход использует `SCHOOL_ADMIN_EMAIL` и `SCHOOL_ADMIN_PASSWORD`. Контейнер provision завершается с кодом 0 после загрузки схемы и регистрации администратора. Сервисы запускаются после выполнения этого шага. PostgreSQL и сервис копий доступны по внутренней сети Compose. `docker compose down` останавливает стенд и сохраняет тома.

Для облака задайте `SCHOOL_CORE_URL` и `SCHOOL_PANEL_URL` с HTTPS, установите `PANEL_HTTPS=1` и направьте эти два хоста через ваш HTTPS reverse proxy на локальные порты 5001 и 5000. Порты PostgreSQL и сервиса копий остаются внутренними. Храните секреты в настройках платформы или в закрытом .env на хосте. Используйте отдельный кластер при первом развёртывании. Bootstrap предназначен для пустой базы и повторного запуска с тем же маркером. Перенос существующих данных и будущие изменения схемы требуют отдельно проверенной процедуры миграции. Действующий отзыв токенов ограничен одним процессом ядра и его временем жизни. Для горизонтального масштабирования потребуется общее постоянное хранилище отзывов.

Для проверки существующей конфигурации устраните причину из `docker compose logs provision`, затем повторите `docker compose up -d`. Ротация учётных данных существующего сервера выполняется отдельно с изменением ролей в БД и секретов контейнеров согласованно.

## Онлайн-стенд на Render (GitHub Actions → Render)

Демонстрационный стенд работает в одном контейнере `deploy/Dockerfile.render` на бесплатном тарифе Render. В контейнере работают PostgreSQL 17, сервис резервного копирования, ядро REST API и панель администратора. Наружу открыт один порт `$PORT`:

| Адрес | Что открывается |
|---|---|
| `https://<сервис>.onrender.com/` | личный кабинет (гость, ученик, родитель, преподаватель, методист, администратор) |
| `/api/docs`, `/api/v1/openapi.json` | документация REST API |
| `/panel/` | панель администратора (`admin@school.ru`) |

База с демонстрационными данными собирается при сборке образа (`python deploy/render.py build`), поэтому запуск на 0,1 CPU занимает секунды. При каждом запуске `deploy/render.py run` создаёт новые пароли ролей `os_*`, ключи сессий и служебный токен сервиса копий. Эти значения нигде не сохраняются. Диск бесплатного тарифа не постоянный. Через 15 минут без запросов сервис засыпает, после пробуждения стенд возвращается к исходным демонстрационным данным. Первый запрос после сна ждёт около минуты.

Конвейер `.github/workflows/test.yml` при каждом push в `main` выполняет три задания:

1. `postgres-tests` собирает рабочий образ и прогоняет все наборы проверок (SQL недель 5–8, ядро, панель, сервис копий, конкурентность, нагрузка). Отчёт сохраняется в артефакт `school-test-report`.
2. `render-image` собирает образ Render, запускает контейнер и проверяет `/api/v1/health`, каталог, кабинет и страницу входа панели.
3. `deploy` запускается только после успеха обоих заданий. Он вызывает Deploy Hook Render и ждёт, пока новая версия ответит.

Первая настройка (один раз):

1. Render → New → Blueprint → выберите репозиторий GitHub. Render прочитает `render.yaml` и создаст веб-сервис `vector-online-school` (Free).
2. В Render откройте сервис → Settings → Deploy Hook → скопируйте адрес.
3. В GitHub откройте репозиторий → Settings → Secrets and variables → Actions:
   - секрет `RENDER_DEPLOY_HOOK_URL` — адрес Deploy Hook;
   - переменная `RENDER_SERVICE_URL` — адрес сервиса, например `https://vector-online-school.onrender.com`.
4. Запустите Actions → Course project tests and deploy → Run workflow или сделайте push в `main`.

Автодеплой Render по коммиту выключен (`autoDeployTrigger: "off"`). Новая версия попадает на стенд только через GitHub Actions после зелёных тестов.

Локальная проверка того же образа:

~~~powershell
docker build -f deploy/Dockerfile.render -t online-school:render .
docker run --rm -p 10000:10000 online-school:render
~~~

Стенд открывается по адресу `http://127.0.0.1:10000/`, панель — по адресу `http://127.0.0.1:10000/panel/`.

## Сборка пояснительной записки и импорт реестра

~~~powershell
python make_pz_docx.py --weeks 9 10 --output-dir results/pz
python qa/export_catalog.py "9 неделя - Тестирование/checks-template.csv"
python qa/export_catalog.py results/baseline.csv --from-report results/ИМЯ_ПРОГОНА/checks.csv
~~~

В make_pz_docx.py в список BUILDS добавлены записи для недель 9 и 10 с шаблонами папок и исходных файлов. В build добавлен параметр output_dir, который используется при doc.save. В main добавлены параметры --weeks и --output-dir. Парсер convert принимает ограждённые листинги с обратными кавычками и тильдами. Без --weeks собираются все доступные разделы. После объединения документов сверяют последовательность рисунков и таблиц, разрывы страниц и заголовки продолжений в Word.
