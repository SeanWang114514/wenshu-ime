@echo off
chcp 65001 >nul
title Wenshu IME - rebuild and restart
rem ===================================================================
rem Standalone Wenshu deployment helper. It uses only Wenshu's own
rem registry key, user directory and bundled runtime; it does not require,
rem invoke or modify Weasel (小狼毫).
rem   1) write the custom.yaml semantics back into build\rime_ice.schema.yaml
rem      (including restoring the v2/v3 symbol tables)
rem   2) restart WenshuServer so the new compiled schema and lua files load
rem This script is idempotent and safe to run repeatedly.
rem Kept ASCII-only on purpose: cmd.exe decodes a .bat with the active code
rem page and desyncs on multi-byte characters split across read buffers.
rem ===================================================================
rem Resolve the user dir: env override -> Wenshu registry -> %APPDATA%\Wenshu.
if not defined RIME_DIR for /f "tokens=2*" %%a in ('reg query "HKCU\SOFTWARE\Wenshu\IME" /v RimeUserDir 2^>nul') do set "RIME_DIR=%%b"
if not defined RIME_DIR set "RIME_DIR=%APPDATA%\Wenshu"

echo [1/2] syncing rime_ice.custom.yaml into the compiled schema ...
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0patch-build-schema.ps1" -RimeDir "%RIME_DIR%"
if errorlevel 1 (
  echo.
  echo [ERROR] patch failed, see the output above.
  pause
  exit /b 1
)

echo.
echo [2/2] restarting the Wenshu service ...
powershell -NoProfile -ExecutionPolicy Bypass -Command "$ws = Join-Path $env:ProgramFiles 'Wenshu\WenshuServer.exe'; if (-not (Test-Path -LiteralPath $ws)) { $p = Get-Process WenshuServer -ErrorAction SilentlyContinue | Select-Object -First 1; if ($p) { $ws = $p.Path } }; if (-not $ws -or -not (Test-Path -LiteralPath $ws)) { 'WenshuServer.exe not found. Run WenshuIME-Setup first.'; exit 1 }; Get-Process WenshuServer -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep -Seconds 1; Start-Process -FilePath $ws -WorkingDirectory (Split-Path -Parent $ws); Start-Sleep -Seconds 3; if (Get-Process WenshuServer -ErrorAction SilentlyContinue) { 'WenshuServer started' } else { 'WenshuServer FAILED to start' }"

echo.
echo Done. Switch to Wenshu and type v to open the feature menu.
pause
