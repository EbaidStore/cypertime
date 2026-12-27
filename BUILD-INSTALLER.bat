@echo off
setlocal
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0BUILD-WINDOWS.ps1"
if errorlevel 1 goto :fail
set "ISCC=%ProgramFiles(x86)%\Inno Setup 6\ISCC.exe"
if not exist "%ISCC%" set "ISCC=%ProgramFiles%\Inno Setup 6\ISCC.exe"
if not exist "%ISCC%" (echo Install Inno Setup 6 first. & goto :fail)
"%ISCC%" "%~dp0stage\cybertime-setup.iss"
if errorlevel 1 goto :fail
echo Installer ready in stage\CyberTime-Setup.exe
pause
exit /b 0
:fail
echo BUILD FAILED. Keep this window open and send the error.
pause
exit /b 1
