@echo off
chcp 65001 >nul
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0verify-install.ps1"
set "SELFCHECK_CODE=%ERRORLEVEL%"
echo SELFCHECK_EXIT=%SELFCHECK_CODE%
echo.
pause
exit /b %SELFCHECK_CODE%
