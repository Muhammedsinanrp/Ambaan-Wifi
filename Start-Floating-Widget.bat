@echo off
cd /d "%~dp0"
start "" /b powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0WiFi-Floating-Widget.ps1"
exit /b 0
