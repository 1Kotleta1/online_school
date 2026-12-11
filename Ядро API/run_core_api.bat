@echo off
rem ------------------------------------------------------------------
rem  Core REST API + web cabinet launcher (port 5001). See README.md
rem  Values below are defaults for the LOCAL TEST STAND only;
rem  any variable already set in the environment is kept.
rem  CORE_API_BACKUP_TOKEN must equal BACKUP_SVC_TOKEN (backup service).
rem ------------------------------------------------------------------
chcp 65001 >nul
cd /d "%~dp0"

if not defined CORE_API_DB_HOST               set CORE_API_DB_HOST=localhost
if not defined CORE_API_DB_PORT               set CORE_API_DB_PORT=5432
if not defined CORE_API_DB_NAME               set CORE_API_DB_NAME=online_school
if not defined CORE_API_DB_GUEST_PASSWORD     set CORE_API_DB_GUEST_PASSWORD=Guest#2026
if not defined CORE_API_DB_STUDENT_PASSWORD   set CORE_API_DB_STUDENT_PASSWORD=Student#2026
if not defined CORE_API_DB_PARENT_PASSWORD    set CORE_API_DB_PARENT_PASSWORD=Parent#2026
if not defined CORE_API_DB_TEACHER_PASSWORD   set CORE_API_DB_TEACHER_PASSWORD=Teacher#2026
if not defined CORE_API_DB_METHODIST_PASSWORD set CORE_API_DB_METHODIST_PASSWORD=Methodist#2026
if not defined CORE_API_DB_ADMIN_PASSWORD     set CORE_API_DB_ADMIN_PASSWORD=Admin#2026
if not defined CORE_API_BACKUP_URL            set CORE_API_BACKUP_URL=http://127.0.0.1:5002
if not defined CORE_API_BACKUP_TOKEN          set CORE_API_BACKUP_TOKEN=local-stand-service-token
if not defined CORE_API_PANEL_URL             set CORE_API_PANEL_URL=http://127.0.0.1:5000

where python >nul 2>nul || (echo Python not found in PATH & pause & exit /b 1)

if not exist ".venv\Scripts\python.exe" (
    echo Creating virtual environment .venv ...
    python -m venv .venv || (pause & exit /b 1)
    ".venv\Scripts\python.exe" -m pip install -q -r requirements.txt || (pause & exit /b 1)
)

".venv\Scripts\python.exe" core_api.py
pause
