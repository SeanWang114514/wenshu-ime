@echo off
setlocal
set "UI=%~dp0VMenuSettings.exe"
if not exist "%UI%" set "UI=%ProgramFiles%\Wenshu\VMenuSettings.exe"
if not exist "%UI%" exit /b 1
if not defined RIME_DIR for /f "tokens=2*" %%a in ('reg query "HKCU\SOFTWARE\Wenshu\IME" /v RimeUserDir 2^>nul') do set "RIME_DIR=%%b"
if not defined RIME_DIR set "RIME_DIR=%APPDATA%\Wenshu"
start "Wenshu Settings" "%UI%" --rime "%RIME_DIR%" --mutex WenshuVMenuSettingsGui --show
