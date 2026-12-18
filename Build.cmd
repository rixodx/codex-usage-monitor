@echo off
setlocal
cd /d "%~dp0"
set "WIDGET_CSC=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if not exist "%WIDGET_CSC%" set "WIDGET_CSC=%WINDIR%\Microsoft.NET\Framework\v4.0.30319\csc.exe"
if not exist "%WIDGET_CSC%" (
    echo .NET Framework C# compiler was not found.
    exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Build-Icon.ps1"
if errorlevel 1 exit /b %errorlevel%
"%WIDGET_CSC%" /nologo /target:winexe /codepage:65001 /reference:System.Windows.Forms.dll /win32icon:assets\app.ico /out:app\codex-usage-monitor.exe app\Launcher.cs app\DesktopIdentity.cs
exit /b %errorlevel%
