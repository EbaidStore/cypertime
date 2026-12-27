@echo off
rem Opens the cashier screen as a desktop app window (Edge app mode, available on every Windows 10/11).
set URL=http://localhost:5080
for %%E in ("%ProgramFiles(x86)%\Microsoft\Edge\Application\msedge.exe" "%ProgramFiles%\Microsoft\Edge\Application\msedge.exe") do (
  if exist %%E ( start "" %%E --app=%URL% --start-maximized & exit /b 0 )
)
for %%C in ("%ProgramFiles%\Google\Chrome\Application\chrome.exe" "%ProgramFiles(x86)%\Google\Chrome\Application\chrome.exe") do (
  if exist %%C ( start "" %%C --app=%URL% --start-maximized & exit /b 0 )
)
start "" %URL%
