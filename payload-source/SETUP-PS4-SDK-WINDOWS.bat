@echo off
setlocal
cd /d "%~dp0"
echo This script downloads the official PS4 SDK to your WSL home folder.
echo It does not connect to, alter, or install anything on your PlayStation.
choice /m "Continue"
if errorlevel 2 exit /b 1
wsl.exe -- bash ./install-sdk-wsl.sh
set "RC=%ERRORLEVEL%"
pause
exit /b %RC%
