@echo off
setlocal EnableExtensions DisableDelayedExpansion
rem ASCII only: resolve the Unicode script name by wildcard under any code page.
set "SAYIT_PS1="
set "SAYIT_MULTI="
for %%F in ("%~dp0*SayIt.ps1") do (
  if defined SAYIT_PS1 (
    set "SAYIT_MULTI=1"
  ) else (
    set "SAYIT_PS1=%%~fF"
  )
)
if defined SAYIT_MULTI (
  echo More than one SayIt config script found next to this launcher. 1>&2
  exit /b 1
)
if not defined SAYIT_PS1 (
  echo SayIt config script not found next to this launcher. 1>&2
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SAYIT_PS1%" %*
exit /b %errorlevel%
