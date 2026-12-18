@echo off
cd /d "%~dp0"
if exist "%~dp0app\codex-usage-monitor.exe" (
    start "" "%~dp0app\codex-usage-monitor.exe"
) else (
    powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0app\Widget.ps1"
    if errorlevel 1 pause
)
