@echo off
cd /d "%~dp0"
echo Building Android app (this takes several minutes the first time)...
call flutter pub get > android-log.txt 2>&1
call flutter build apk --release >> android-log.txt 2>&1
if exist build\app\outputs\flutter-apk\app-release.apk (
  copy /Y build\app\outputs\flutter-apk\app-release.apk LanguageQuest.apk >> android-log.txt
  echo ===== OK: LanguageQuest.apk ===== >> android-log.txt
  echo OK: LanguageQuest.apk
) else (
  echo ===== FAILED ===== >> android-log.txt
  echo FAILED. See android-log.txt
)
pause
