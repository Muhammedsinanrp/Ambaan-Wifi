@echo off
setlocal
cd /d "%~dp0"
title Ambaan Wi-Fi Guard Launcher

where python >nul 2>&1
if %errorlevel% neq 0 (
    where py >nul 2>&1
    if %errorlevel% neq 0 (
        echo Python was not found on your system PATH.
        echo For Windows with zero installation, please run:
        echo    ..\AmbaanWiFiGuard-AllInOne.exe
        pause
        exit /b 1
    )
    set "PY=py -3"
) else (
    set "PY=python"
)

if not exist ".venv\Scripts\python.exe" (
    echo First time setup: creating Python environment...
    %PY% -m venv .venv
    .venv\Scripts\python.exe -m pip install --upgrade pip
    .venv\Scripts\python.exe -m pip install -r requirements.txt
)

echo Starting Ambaan Wi-Fi Guard...
start "" ".venv\Scripts\pythonw.exe" main.py %*
