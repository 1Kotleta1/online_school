@echo off
rem ------------------------------------------------------------------
rem  Backup microservice launcher (REST, port 5002). See README.md
rem  Values below are defaults for the LOCAL TEST STAND only;
rem  any variable already set in the environment is kept.
rem  BACKUP_SVC_TOKEN must equal PANEL_BACKUP_SERVICE_TOKEN (panel)
rem  and CORE_API_BACKUP_TOKEN (core API).
rem ------------------------------------------------------------------
chcp 65001 >nul
cd /d "%~dp0"

if not defined BACKUP_SVC_DB_HOST     set BACKUP_SVC_DB_HOST=localhost
if not defined BACKUP_SVC_DB_PORT     set BACKUP_SVC_DB_PORT=5432
if not defined BACKUP_SVC_DB_NAME     set BACKUP_SVC_DB_NAME=online_school
if not defined BACKUP_SVC_DB_USER     set BACKUP_SVC_DB_USER=os_backup
if not defined BACKUP_SVC_DB_PASSWORD set BACKUP_SVC_DB_PASSWORD=Backup#2026
if not defined BACKUP_SVC_TOKEN       set BACKUP_SVC_TOKEN=local-stand-service-token
if not defined BACKUP_SVC_PG_BIN if exist "C:\Program Files\PostgreSQL\17\bin\pg_dump.exe" set "BACKUP_SVC_PG_BIN=C:\Program Files\PostgreSQL\17\bin"

where python >nul 2>nul || (echo Python not found in PATH & pause & exit /b 1)

if not exist ".venv\Scripts\python.exe" (
    echo Creating virtual environment .venv ...
    python -m venv .venv || (pause & exit /b 1)
    ".venv\Scripts\python.exe" -m pip install -q -r requirements.txt || (pause & exit /b 1)
)

".venv\Scripts\python.exe" backup_api.py
pause
