@echo off
setlocal
cd /d "%~dp0"
where wsl.exe >nul 2>&1
if errorlevel 1 (
  echo WSL with Ubuntu is required. See START-PS4-900-AR.md.
  pause
  exit /b 2
)
wsl.exe -- bash ./build-ps4.sh
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" echo Build failed. See START-PS4-900-AR.md.
pause
exit /b %RC%
