@echo off
if exist "%LOCALAPPDATA%\QuotaBubble\uninstall.ps1" (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%LOCALAPPDATA%\QuotaBubble\uninstall.ps1"
) else (
  echo Not installed.
)
pause
