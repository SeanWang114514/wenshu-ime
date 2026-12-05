@echo off
rem Open the Wenshu v-menu visual settings window (ASCII only on purpose).
if not defined RIME_DIR for /f "tokens=2*" %%a in ('reg query "HKCU\SOFTWARE\Wenshu\IME" /v RimeUserDir 2^>nul') do set "RIME_DIR=%%b"
if not defined RIME_DIR set "RIME_DIR=%APPDATA%\Wenshu"
> "%RIME_DIR%\open-settings.flag" echo open
start "Wenshu V-Menu Watcher" /min powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0vmenu-watcher-wenshu.ps1" -RimeDir "%RIME_DIR%" >nul 2>&1
