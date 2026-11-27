@echo off
setlocal EnableDelayedExpansion
set "CSC=C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if not exist "%CSC%" (
    echo ERROR: csc.exe not found. .NET Framework 4 required.
    exit /b 1
)
set "BASE=%~dp0"
set "OUT=%BASE%AmbaanWiFiGuard-AllInOne.exe"

:: Core script resources
set "RES=/resource:"%BASE%WiFi-Floating-Widget.ps1",WiFi-Floating-Widget.ps1"
set "RES=%RES% /resource:"%BASE%WiFiNetworkAnalyzerPro.ps1",WiFiNetworkAnalyzerPro.ps1"
set "RES=%RES% /resource:"%BASE%NetSafety.ps1",NetSafety.ps1"

:: Asset resources (all files in assets\)
for %%F in ("%BASE%assets\*.*") do (
    set "RES=!RES! /resource:"%%~fF",assets.%%~nxF"
)

echo Building AmbaanWiFiGuard-AllInOne.exe ...
"%CSC%" /nologo /target:winexe /optimize+ /out:"%OUT%" /reference:System.Windows.Forms.dll !RES! "%BASE%src\AmbaanAllInOne.cs"
if %errorlevel% neq 0 ( echo BUILD FAILED & exit /b 1 )

echo.
echo SUCCESS: %OUT%
for %%F in ("%OUT%") do echo Size: %%~zF bytes
