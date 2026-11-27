@echo off
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Apply-OBS-Settings.ps1" %*
echo.
pause
