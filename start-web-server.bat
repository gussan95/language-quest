@echo off
cd /d "%~dp0"
echo Language Quest preview server: http://localhost:8081  (close this window to stop)
flutter run -d web-server --web-port 8081
pause
