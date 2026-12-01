@echo off
cd /d "%~dp0"
echo Android SDK licenses: answer y to each question.
call flutter doctor --android-licenses
echo.
echo ===== flutter doctor ===== 
call flutter doctor > licenses-log.txt 2>&1
type licenses-log.txt
pause
