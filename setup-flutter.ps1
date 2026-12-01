# Language Quest - Flutter セットアップ & ブラウザ起動スクリプト
# 1) Git の確認（なければ winget でインストール）
# 2) Flutter SDK (stable) を %USERPROFILE%\develop\flutter に展開
# 3) ユーザー環境変数 Path に flutter\bin を追加
# 4) プロジェクトの準備 → テスト → ブラウザで起動
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest を高速化
$ProjectDir = $PSScriptRoot
$LogPath = Join-Path $ProjectDir 'setup-log.txt'
Start-Transcript -Path $LogPath -Force | Out-Null

function Step($msg) { Write-Host ""; Write-Host "=== $msg ===" -ForegroundColor Cyan }

function Refresh-Path {
  $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
              [Environment]::GetEnvironmentVariable('Path', 'User')
}

try {
  # ---------- 1. Git ----------
  Step '1/5 Git の確認'
  Refresh-Path
  if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    Write-Host 'Git が見つからないため、winget でインストールします。'
    winget install --id Git.Git -e --source winget --accept-package-agreements --accept-source-agreements
    Refresh-Path
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
      $gitBin = 'C:\Program Files\Git\cmd'
      if (Test-Path $gitBin) { $env:Path += ";$gitBin" }
    }
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
      throw 'Git のインストールを確認できませんでした。'
    }
  }
  git --version

  # ---------- 2. Flutter SDK ----------
  Step '2/5 Flutter SDK の準備'
  $DevDir = Join-Path $env:USERPROFILE 'develop'
  $FlutterDir = Join-Path $DevDir 'flutter'
  $FlutterBin = Join-Path $FlutterDir 'bin'
  if (Test-Path (Join-Path $FlutterBin 'flutter.bat')) {
    Write-Host "既にインストール済み: $FlutterDir"
  } else {
    New-Item -ItemType Directory -Force -Path $DevDir | Out-Null
    $meta = Invoke-RestMethod 'https://storage.googleapis.com/flutter_infra_release/releases/releases_windows.json'
    $hash = $meta.current_release.stable
    $rel = $meta.releases | Where-Object { $_.hash -eq $hash -and $_.channel -eq 'stable' } | Select-Object -First 1
    if (-not $rel) { throw 'Flutter stable 版の情報を取得できませんでした。' }
    $url = "$($meta.base_url)/$($rel.archive)"
    $zip = Join-Path $DevDir (Split-Path $rel.archive -Leaf)
    Write-Host "Flutter $($rel.version) をダウンロードします（約1GB、数分かかります）"
    Write-Host $url
    Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
    if ($rel.sha256) {
      $actual = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
      if ($actual -ne $rel.sha256.ToLower()) { throw 'ダウンロードしたファイルのハッシュが一致しません。' }
      Write-Host 'ハッシュ確認 OK'
    }
    Write-Host '展開中…（数分かかります）'
    tar -xf $zip -C $DevDir
    if ($LASTEXITCODE -ne 0) { throw 'zip の展開に失敗しました。' }
    Remove-Item $zip -Force
  }

  # ---------- 3. Path ----------
  Step '3/5 環境変数 Path の設定'
  $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
  if (-not $userPath) { $userPath = '' }
  if (($userPath -split ';') -notcontains $FlutterBin) {
    $newPath = if ($userPath.TrimEnd(';')) { $userPath.TrimEnd(';') + ';' + $FlutterBin } else { $FlutterBin }
    [Environment]::SetEnvironmentVariable('Path', $newPath, 'User')
    Write-Host "ユーザーの Path に追加しました: $FlutterBin"
  } else {
    Write-Host 'Path は設定済みです。'
  }
  Refresh-Path

  Write-Host '初回起動のため Flutter を準備しています…'
  flutter config --no-analytics | Out-Null
  flutter --version

  # ---------- 4. Project ----------
  Step '4/5 プロジェクトの準備とテスト'
  Set-Location $ProjectDir
  flutter create --platforms=android,web --project-name language_quest .
  if ($LASTEXITCODE -ne 0) { throw 'flutter create に失敗しました。' }
  flutter pub get
  if ($LASTEXITCODE -ne 0) { throw 'flutter pub get に失敗しました。' }
  flutter test
  if ($LASTEXITCODE -ne 0) {
    Write-Host 'テストに失敗した項目があります（setup-log.txt に記録）。アプリの起動は続行します。' -ForegroundColor Yellow
  } else {
    Write-Host 'テストはすべて成功しました。' -ForegroundColor Green
  }

  # ---------- 5. Run ----------
  Step '5/5 ブラウザで起動'
  $chrome = @(
    "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
    "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
    "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe"
  ) | Where-Object { Test-Path $_ } | Select-Object -First 1
  $device = if ($chrome) { 'chrome' } else { 'edge' }
  Write-Host "ブラウザ: $device（終了するときはこの画面で q を押してください）"
  Stop-Transcript | Out-Null
  flutter run -d $device --web-port 8080
}
catch {
  Write-Host ''
  Write-Host "エラー: $($_.Exception.Message)" -ForegroundColor Red
  try { Stop-Transcript | Out-Null } catch {}
}
Write-Host ''
Read-Host 'Enter キーで閉じます'
