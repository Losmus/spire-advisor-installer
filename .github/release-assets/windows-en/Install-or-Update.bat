@echo off
setlocal EnableExtensions
chcp 65001 >nul 2>&1
title SpireAdvisor ^& SpireNet Installer
cd /d "%~dp0"

echo ========================================================
echo   SpireAdvisor ^& SpireNet Install / Update (English)
echo ========================================================
echo.

if not exist "%~dp0install.ps1" (
    echo [ERROR] install.ps1 not found next to this script. Please extract the entire zip first.
    echo.
    pause
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" -lang en %*
set "EXIT_CODE=%errorlevel%"

echo.
echo ========================================================
if %EXIT_CODE% neq 0 (
    echo [ERROR] Installer exited with code %EXIT_CODE%. Please check the messages above.
) else (
    echo [DONE] Process finished.
)
echo ========================================================
set "_SPIRE_FIRST_ARG=%~1"
if not defined _SPIRE_FIRST_ARG pause
exit /b %EXIT_CODE%
