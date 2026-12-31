@echo off
chcp 65001 >nul
title 安装文枢输入法
net session >nul 2>&1
if %errorlevel% neq 0 (
  powershell -NoProfile -Command "& {Start-Process -Verb RunAs -FilePath '%~f0'}"
  exit /b
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1"
echo.
echo 安装流程结束，按任意键关闭。
pause >nul
