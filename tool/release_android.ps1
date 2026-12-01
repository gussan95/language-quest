<#
.SYNOPSIS
Language Quest の Android Release APK をビルドし、GitHub Releases へアップロードします。

.DESCRIPTION
1. pubspec.yaml のビルド番号 (+N) を自動インクリメントします（-NoBump で抑止可）。
2. flutter build apk --release を実行します（-Repo 指定時は UPDATE_REPO を既定値として埋め込みます）。
3. 成果物をルート直下の LanguageQuest.apk へコピーします。
4. gh CLI または環境変数 GITHUB_TOKEN を用いて GitHub Releases に公開します（-SkipUpload で抑止可）。

.EXAMPLE
.\tool\release_android.ps1 -Repo "yourname/language-quest"
.EXAMPLE
.\tool\release_android.ps1 -Repo "yourname/language-quest" -Notes "単語検索とバグ修正"
#>
param(
    [string]$Repo = "",
    [string]$Notes = "",
    [switch]$NoBump,
    [switch]$SkipUpload
)

$ErrorActionPreference = "Stop"
$ProjectRoot = Split-Path -Parent $PSScriptRoot
Push-Location $ProjectRoot

try {
    $PubspecPath = Join-Path $ProjectRoot "pubspec.yaml"
    if (-not (Test-Path $PubspecPath)) {
        throw "pubspec.yaml が見つかりません: $PubspecPath"
    }

    if ([string]::IsNullOrWhiteSpace($Repo)) {
        if (-not [string]::IsNullOrWhiteSpace($env:LANGUAGE_QUEST_UPDATE_REPO)) {
            $Repo = $env:LANGUAGE_QUEST_UPDATE_REPO.Trim()
        } elseif (Test-Path (Join-Path $ProjectRoot ".update_repo")) {
            $Repo = (Get-Content (Join-Path $ProjectRoot ".update_repo") -Raw).Trim()
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($Repo)) {
        if ($Repo -match "^https?://github\.com/([^/]+/[^/]+?)(?:\.git)?/?$") {
            $Repo = $Matches[1]
        }
        Set-Content -Path (Join-Path $ProjectRoot ".update_repo") -Value $Repo -Encoding UTF8
    }

    $pubspecRaw = Get-Content -Path $PubspecPath -Raw -Encoding UTF8
    if ($pubspecRaw -notmatch "(?m)^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$") {
        throw "pubspec.yaml の version 行（X.Y.Z+N）を解析できませんでした。"
    }
    $semVer = $Matches[1]
    $buildNum = [int]$Matches[2]
    if (-not $NoBump) {
        $buildNum++
        $newVersionLine = "version: $semVer+$buildNum"
        $pubspecRaw = [regex]::Replace($pubspecRaw, "(?m)^version:\s*\d+\.\d+\.\d+\+\d+\s*$", $newVersionLine)
        [System.IO.File]::WriteAllText($PubspecPath, $pubspecRaw, (New-Object System.Text.UTF8Encoding($false)))
        Write-Host "バージョンを更新しました: v$semVer+$buildNum"
    } else {
        Write-Host "現在のバージョンでビルドします: v$semVer+$buildNum"
    }

    $flutterCmd = Get-Command flutter -ErrorAction SilentlyContinue
    $flutterBat = if ($flutterCmd) { $flutterCmd.Source } else { Join-Path $env:USERPROFILE "develop\flutter\bin\flutter.bat" }
    if (-not (Test-Path $flutterBat)) {
        throw "flutter コマンドが見つかりません: $flutterBat"
    }

    $buildArgs = @("build", "apk", "--release")
    if (-not [string]::IsNullOrWhiteSpace($Repo)) {
        $buildArgs += "--dart-define=UPDATE_REPO=$Repo"
    }

    Write-Host "APK ビルドを開始します..."
    & $flutterBat @buildArgs
    if ($LASTEXITCODE -ne 0) {
        throw "flutter build apk --release が失敗しました（終了コード: $LASTEXITCODE）。"
    }

    $builtApk = Join-Path $ProjectRoot "build\app\outputs\flutter-apk\app-release.apk"
    $destApk = Join-Path $ProjectRoot "LanguageQuest.apk"
    Copy-Item -Path $builtApk -Destination $destApk -Force
    $apkInfo = Get-Item $destApk
    Write-Host "LanguageQuest.apk を更新しました（$($apkInfo.Length) bytes）"

    if ($SkipUpload) {
        Write-Host "SkipUpload 指定のためアップロードをスキップしました。"
        exit 0
    }

    if ([string]::IsNullOrWhiteSpace($Repo)) {
        Write-Host ""
        Write-Host "GitHub リポジトリが未指定のため、アップロードをスキップしました。" -ForegroundColor Yellow
        Write-Host "次回は次のように指定してください: .\tool\release_android.ps1 -Repo `"ユーザー名/リポジトリ名`""
        exit 0
    }

    $tag = "v$semVer-b$buildNum"
    $title = "Language Quest v$semVer+$buildNum"
    if ([string]::IsNullOrWhiteSpace($Notes)) {
        $Notes = "Language Quest Android リリース版（v$semVer+$buildNum）"
    }

    $ghCmd = Get-Command gh -ErrorAction SilentlyContinue
    if ($ghCmd) {
        Write-Host "gh CLI で GitHub Releases ($Repo / $tag) へ公開しています..."
        & $ghCmd.Source release create $tag $destApk --repo $Repo --title $title --notes $Notes
        if ($LASTEXITCODE -ne 0) {
            throw "gh release create に失敗しました。"
        }
        Write-Host "リリースを公開しました: https://github.com/$Repo/releases/tag/$tag" -ForegroundColor Green
        exit 0
    }

    if (-not [string]::IsNullOrWhiteSpace($env:GITHUB_TOKEN)) {
        Write-Host "GITHUB_TOKEN を使用して GitHub Releases ($Repo / $tag) へ公開しています..."
        $headers = @{
            "Authorization" = "Bearer $($env:GITHUB_TOKEN)"
            "Accept"        = "application/vnd.github+json"
            "User-Agent"    = "LanguageQuest-ReleaseScript"
        }
        $payload = @{
            tag_name         = $tag
            target_commitish = "main"
            name             = $title
            body             = $Notes
            draft            = $false
            prerelease       = $false
        } | ConvertTo-Json

        $releaseRes = Invoke-RestMethod -Method Post `
            -Uri "https://api.github.com/repos/$Repo/releases" `
            -Headers $headers `
            -ContentType "application/json; charset=utf-8" `
            -Body ([System.Text.Encoding]::UTF8.GetBytes($payload))

        $uploadBase = ($releaseRes.upload_url -replace "\{\?name,label\}$", "")
        $uploadUri = "${uploadBase}?name=LanguageQuest.apk"
        $apkBytes = [System.IO.File]::ReadAllBytes($destApk)
        $assetRes = Invoke-RestMethod -Method Post `
            -Uri $uploadUri `
            -Headers $headers `
            -ContentType "application/vnd.android.package-archive" `
            -Body $apkBytes

        Write-Host "リリースを公開しました: $($releaseRes.html_url)" -ForegroundColor Green
        Write-Host "APK URL: $($assetRes.browser_download_url)"
        exit 0
    }

    Write-Host ""
    Write-Host "APK の作成が完了しました: $destApk" -ForegroundColor Cyan
    Write-Host "自動アップロードするには次のいずれかを実行してください："
    Write-Host "  1) GitHub CLI (gh) を入れて 'gh auth login' 後に本スクリプトを再実行"
    Write-Host "  2) 環境変数 `$env:GITHUB_TOKEN に Personal Access Token を設定して再実行"
    Write-Host "手動公開する場合は、https://github.com/$Repo/releases/new でタグ「$tag」を作成し、LanguageQuest.apk を添付してください。"
}
finally {
    Pop-Location
}
