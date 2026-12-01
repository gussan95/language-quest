@echo off
cd /d "%~dp0"
echo Running flutter analyze and flutter test... (log: check-log.txt)
echo ===== dart format ===== > check-log.txt
call dart format lib test >> check-log.txt 2>&1
echo ===== flutter analyze ===== >> check-log.txt
call flutter analyze >> check-log.txt 2>&1
echo ===== flutter test ===== >> check-log.txt
call flutter test --reporter expanded >> check-log.txt 2>&1
echo ===== done ===== >> check-log.txt
echo Done. See check-log.txt
timeout /t 5
