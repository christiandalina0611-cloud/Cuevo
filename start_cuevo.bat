@echo off
setlocal EnableDelayedExpansion
title Cuevo — AI Interview Copilot & Teleprompter Hub

cd /d "%~dp0"

echo [Cuevo] Checking Python backend environment...
if not exist "backend\.venv\Scripts\python.exe" (
    echo [Cuevo] Creating Python virtual environment...
    python -m venv backend\.venv
    if errorlevel 1 (
        echo [ERROR] Python 3.11+ is required and must be on PATH.
        pause
        exit /b 1
    )
    echo [Cuevo] Installing Windows backend dependencies (WASAPI loopback + Whisper + Hotkeys)...
    backend\.venv\Scripts\python.exe -m pip install --upgrade pip
    backend\.venv\Scripts\pip.exe install -r backend\requirements-windows.txt
    if errorlevel 1 (
        echo [WARN] Optional native packages failed; falling back to core requirements...
        backend\.venv\Scripts\pip.exe install -r backend\requirements.txt
    )
)

echo [Cuevo] Checking desktop UI bundle...
if not exist "desktop\dist\index.html" (
    where npm >nul 2>nul
    if %errorlevel%==0 (
        echo [Cuevo] Installing desktop dependencies and building UI...
        pushd desktop
        call npm install
        call npm run build
        popd
    ) else (
        echo [WARN] npm not found. Backend API/WS will start on port 8765.
    )
)

echo [Cuevo] Starting Cuevo Backend + Hub on http://localhost:8765 ...
start "" cmd /c "timeout /t 2 /nobreak >nul && start http://localhost:8765"
cd backend
.venv\Scripts\python.exe -m uvicorn app.main:app --host 0.0.0.0 --port 8765
