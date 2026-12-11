@echo off
rem ------------------------------------------------------------------
rem  Admin panel launcher (Flask). Settings: see README.md
rem  Values below are defaults for the LOCAL TEST STAND only;
rem  any variable already set in the environment is kept.
rem ------------------------------------------------------------------
chcp 65001 >nul
cd /d "%~dp0"

if not defined PANEL_DB_HOST         set PANEL_DB_HOST=localhost
if not defined PANEL_DB_PORT         set PANEL_DB_PORT=5432
if not defined PANEL_DB_NAME         set PANEL_DB_NAME=online_school
if not defined PANEL_DB_USER         set PANEL_DB_USER=os_admin
if not defined PANEL_DB_PASSWORD     set PANEL_DB_PASSWORD=Admin#2026
rem backup microservice (run_backup_service.bat) and core API (run_core_api.bat)
if not defined PANEL_BACKUP_SERVICE_URL   set PANEL_BACKUP_SERVICE_URL=http://127.0.0.1:5002
if not defined PANEL_BACKUP_SERVICE_TOKEN set PANEL_BACKUP_SERVICE_TOKEN=local-stand-service-token
if not defined PANEL_CORE_API_URL         set PANEL_CORE_API_URL=http://127.0.0.1:5001

where python >nul 2>nul || (echo Python not found in PATH & pause & exit /b 1)

if not exist ".venv\Scripts\python.exe" (
    echo Creating virtual environment .venv ...
    python -m venv .venv || (pause & exit /b 1)
    ".venv\Scripts\python.exe" -m pip install -q -r requirements.txt || (pause & exit /b 1)
)

".venv\Scripts\python.exe" app.py
pause
