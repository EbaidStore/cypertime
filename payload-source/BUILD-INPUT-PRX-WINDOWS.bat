@echo off
setlocal
cd /d "%~dp0"
wsl.exe -- bash ./build-input-prx.sh
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" echo Build failed. See ../START-INPUT-LOCK-AR.md.
pause
exit /b %RC%
