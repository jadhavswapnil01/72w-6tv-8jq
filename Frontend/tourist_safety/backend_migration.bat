@echo off
SET BASE_DIR=C:\Dev\smart-tourist-safety-app\Backend

echo Creating Backend folder structure...

REM Root Backend directory
mkdir "%BASE_DIR%"

REM Docker files
type nul > "%BASE_DIR%\docker-compose.yml"
type nul > "%BASE_DIR%\docker-compose.dev.yml"
type nul > "%BASE_DIR%\Dockerfile"
type nul > "%BASE_DIR%\Dockerfile.worker"
type nul > "%BASE_DIR%\requirements.txt"
type nul > "%BASE_DIR%\start-docker.ps1"

REM Nginx
mkdir "%BASE_DIR%\nginx"
type nul > "%BASE_DIR%\nginx\nginx.conf"

REM Server
mkdir "%BASE_DIR%\server"
type nul > "%BASE_DIR%\server\async_db.py"
type nul > "%BASE_DIR%\server\redis_client.py"
type nul > "%BASE_DIR%\server\worker.py"

REM Tasks
mkdir "%BASE_DIR%\server\tasks"
type nul > "%BASE_DIR%\server\tasks\__init__.py"
type nul > "%BASE_DIR%\server\tasks\medical_tasks.py"
type nul > "%BASE_DIR%\server\tasks\face_tasks.py"

REM Routers
mkdir "%BASE_DIR%\server\routers"
type nul > "%BASE_DIR%\server\routers\sse_stream.py"

echo.
echo Backend structure created successfully!
pause
