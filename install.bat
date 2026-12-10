@echo off
setlocal EnableExtensions
chcp 65001 >nul 2>&1
title SpireAdvisor ^& SpireNet One-Click Installer

:: ---------------------------------------------------------
:: 1. Elevate to Administrator if needed (for Program Files)
:: ---------------------------------------------------------
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Requesting Administrator privileges...
    set "_SPIRE_BAT_PATH=%~f0"
    set "_SPIRE_BAT_ARGS=%*"
    powershell -NoProfile -ExecutionPolicy Bypass -Command ^
      "$p = @{ FilePath = $env:_SPIRE_BAT_PATH; Verb = 'RunAs' }; " ^
      "if ($env:_SPIRE_BAT_ARGS) { $p.ArgumentList = $env:_SPIRE_BAT_ARGS }; " ^
      "Start-Process @p"
    exit /b
)

:: Restore working directory to the script location after UAC elevation
cd /d "%~dp0"

echo ========================================================
echo   SpireAdvisor ^& SpireNet One-Click Installer
echo ========================================================
echo.

:: ---------------------------------------------------------
:: 2. Prefer local install.ps1; otherwise fetch from GitHub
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
echo [INFO] Local install.ps1 not found, fetching latest from GitHub...
echo.
set "TMP_PS1=%TEMP%\spire-advisor-install-%RANDOM%-%RANDOM%.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference = 'Stop'; " ^
  "[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]3072; " ^
  "$urls = @(" ^
  "  'https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/install.ps1'," ^
  "  'https://gh-proxy.com/https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/install.ps1'," ^
  "  'https://v4.gh-proxy.org/https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/install.ps1'," ^
  "  'https://ghfast.top/https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/install.ps1'," ^
  "  'https://ghproxy.net/https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/install.ps1'" ^
  "); " ^
  "$ok = $false; " ^
  "foreach ($u in $urls) { " ^
  "  try { " ^
  "    Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 15 -OutFile $env:TMP_PS1; " ^
  "    if ((Test-Path -LiteralPath $env:TMP_PS1) -and (Get-Item -LiteralPath $env:TMP_PS1).Length -gt 0) { " ^
  "      $head = (Get-Content -LiteralPath $env:TMP_PS1 -TotalCount 10 -ErrorAction SilentlyContinue) -join [Environment]::NewLine; " ^
  "      if ($head -match 'SpireAdvisor') { $ok = $true; break } " ^
  "    } " ^
  "  } catch {} " ^
  "  Write-Host ('[WARN] Failed to fetch from ' + $u + ', trying next...') -ForegroundColor Yellow " ^
  "} " ^
  "if (-not $ok) { Remove-Item -LiteralPath $env:TMP_PS1 -Force -ErrorAction SilentlyContinue; throw 'Unable to download install.ps1 from GitHub or any built-in mirror.' }"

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
if "%~1"=="" pause
exit /b %EXIT_CODE%
