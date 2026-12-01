@echo off
cd /d "%~dp0"
set BROWSER=edge
if exist "%ProgramFiles%\Google\Chrome\Application\chrome.exe" set BROWSER=chrome
if exist "%ProgramFiles(x86)%\Google\Chrome\Application\chrome.exe" set BROWSER=chrome
if exist "%LOCALAPPDATA%\Google\Chrome\Application\chrome.exe" set BROWSER=chrome
echo Starting Language Quest in %BROWSER% (press q here to quit)...
flutter run -d %BROWSER% --web-port 8080
pause
