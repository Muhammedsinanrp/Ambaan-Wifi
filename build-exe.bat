@echo off
setlocal
set "CSC=C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if not exist "%CSC%" (
    echo Error: csc.exe not found at %CSC%
    exit /b 1
)

"%CSC%" /nologo /target:winexe /optimize+ /out:"%~dp0AmbaanWiFiGuard.exe" /reference:System.Windows.Forms.dll "%~dp0src\AmbaanWiFiGuardLauncher.cs"
if errorlevel 1 exit /b 1

"%CSC%" /nologo /target:exe /optimize+ /out:"%~dp0AmbaanWiFiAnalyzer.exe" "%~dp0src\AmbaanWiFiAnalyzerLauncher.cs"
if errorlevel 1 exit /b 1

echo Built AmbaanWiFiGuard.exe and AmbaanWiFiAnalyzer.exe successfully.
