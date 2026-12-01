@echo off
rem Language Quest：PC 用の完成版（web）を作り、Android アプリを作れる環境かを確認する
cd /d "%~dp0"
echo [1/2] PC 用の完成版を作っています（数分かかります）...
call flutter build web --release > prepare-log.txt 2>&1
if errorlevel 1 (
  echo 完成版の作成に失敗しました。prepare-log.txt を確認してください。
) else (
  echo 完成版を build\web に作りました。
)
echo [2/2] Android アプリを作れる環境か確認しています...
echo ===== flutter doctor ===== >> prepare-log.txt
call flutter doctor -v >> prepare-log.txt 2>&1
echo ===== done ===== >> prepare-log.txt
echo 終わりました。この画面は閉じてかまいません。
pause
