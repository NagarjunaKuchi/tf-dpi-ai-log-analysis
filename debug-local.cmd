@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0deploy\local\start.ps1" -DebugApp %*
set code=%errorlevel%
echo.
if not defined CI pause
exit /b %code%
