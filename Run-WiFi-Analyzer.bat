@echo off
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0WiFiNetworkAnalyzerPro.ps1"
pause
