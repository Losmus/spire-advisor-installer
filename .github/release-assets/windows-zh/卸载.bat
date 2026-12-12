@echo off
setlocal EnableExtensions
chcp 65001 >nul 2>&1
title SpireAdvisor ^& SpireNet 卸载工具
cd /d "%~dp0"

echo ========================================================
echo   SpireAdvisor ^& SpireNet 卸载工具（简体中文）
echo ========================================================
echo.

if not exist "%~dp0install.ps1" (
    echo [ERROR] 未找到同目录下的 install.ps1，请先完整解压整个压缩包后再运行。
    echo.
    pause
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" -lang zh -uninstall %*
set "EXIT_CODE=%errorlevel%"

echo.
echo ========================================================
if %EXIT_CODE% neq 0 (
    echo [ERROR] 执行退出（错误码 %EXIT_CODE%），请查看上方提示信息。
) else (
    echo [DONE] 操作已结束。
)
echo ========================================================
set "_SPIRE_FIRST_ARG=%~1"
if not defined _SPIRE_FIRST_ARG pause
exit /b %EXIT_CODE%
