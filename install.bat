@echo off
setlocal EnableExtensions
chcp 65001 >nul 2>&1
title SpireAdvisor ^& SpireNet One-Click Installer

:: Run from the script directory without unconditional UAC elevation:
:: - Most Steam libraries do not require Administrator rights.
:: - Avoiding RunAs preserves the current user's LOCALAPPDATA and allows
::   dragging folders from Explorer into the console window (UIPI).
cd /d "%~dp0"

echo ========================================================
echo   SpireAdvisor ^& SpireNet One-Click Installer
echo ========================================================
echo.

:: ---------------------------------------------------------
:: 1. Prefer local install.ps1; otherwise fetch official raw
:: ---------------------------------------------------------
set "EXIT_CODE=0"
if exist "%~dp0install.ps1" goto :run_local
goto :run_remote

:run_local
echo [INFO] Found local install.ps1, running locally...
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
set "EXIT_CODE=%errorlevel%"
goto :done

:run_remote
echo [INFO] Local install.ps1 not found, fetching official script from GitHub...
echo.
set "TMP_PS1=%TEMP%\spire-advisor-install-%RANDOM%-%RANDOM%.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference = 'Stop'; " ^
  "$prevProgress = $ProgressPreference; " ^
  "$ProgressPreference = 'SilentlyContinue'; " ^
  "try { " ^
  "  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]3072; " ^
  "  $url = 'https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/install.ps1'; " ^
  "  Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 20 -OutFile $env:TMP_PS1; " ^
  "  if (-not (Test-Path -LiteralPath $env:TMP_PS1)) { throw 'Downloaded file is missing.' }; " ^
  "  $size = (Get-Item -LiteralPath $env:TMP_PS1).Length; " ^
  "  if ($size -le 0 -or $size -gt 1048576) { throw ('Unexpected script size: ' + $size + ' bytes.') }; " ^
  "  $head = (Get-Content -LiteralPath $env:TMP_PS1 -TotalCount 10 -ErrorAction SilentlyContinue) -join [Environment]::NewLine; " ^
  "  if ($head -notmatch 'SpireAdvisor') { throw 'Downloaded file does not look like install.ps1.' } " ^
  "} catch { " ^
  "  Remove-Item -LiteralPath $env:TMP_PS1 -Force -ErrorAction SilentlyContinue; " ^
  "  Write-Host ('[ERROR] Unable to fetch official install.ps1 from GitHub: ' + $_.Exception.Message) -ForegroundColor Red; " ^
  "  Write-Host '[INFO] For security, untrusted third-party proxies are not used to execute installer scripts.' -ForegroundColor Yellow; " ^
  "  Write-Host '[INFO] Please download install.ps1 directly from https://github.com/Losmus/spire-advisor-installer and place it next to install.bat.' -ForegroundColor Yellow; " ^
  "  exit 1 " ^
  "} finally { " ^
  "  $ProgressPreference = $prevProgress " ^
  "}"

if errorlevel 1 (
    set "EXIT_CODE=1"
) else (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%TMP_PS1%" %*
    set "EXIT_CODE=%errorlevel%"
)
if exist "%TMP_PS1%" del /f /q "%TMP_PS1%" >nul 2>&1
goto :done

:done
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
