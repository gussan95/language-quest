<#
.SYNOPSIS
Language Quest のバージョン更新・検証・ビルド・Git Push・GitHub Release 公開を自動実行します。

.DESCRIPTION
以下の順序でリリース作業を自動化します：
1. pubspec.yaml のバージョン番号とビルド番号を更新（-NoBump で抑止可）
2. 静的解析（flutter analyze）・自動テスト（flutter test）（-SkipChecks で抑止可）
3. 最新バージョン番号で Release APK をビルドし、aapt2 で APK 内部のバージョン一致を検証
4. GitHub（main ブランチ）へコミット・Push（-SkipGit で抑止可）
5. アプリ内部バージョンと一致するタグ（vX.Y.Z+N）で GitHub Release を作成
6. 最新 APK（LanguageQuest.apk）を Release アセットへ登録（-SkipUpload で抑止可）

.EXAMPLE
.\tool\release_android.ps1 -Repo "gussan95/language-quest"
.EXAMPLE
.\tool\release_android.ps1 -Repo "gussan95/language-quest" -Version "1.0.2" -Notes "不具合修正"
#>
param(
    [string]$Repo = "",
    [string]$Notes = "",
    [ValidateSet("patch", "minor", "major", "build")]
    [string]$Bump = "patch",
    [string]$Version = "",
    [int]$BuildNumber = 0,
    [switch]$NoBump,
    [switch]$SkipChecks,
    [switch]$SkipGit,
    [switch]$SkipUpload
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ProjectRoot = Split-Path -Parent $PSScriptRoot
Push-Location $ProjectRoot

function Invoke-External {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][string[]]$Arguments,
        [string]$FailureMessage = ""
    )

    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & $FilePath @Arguments
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevPref
    }
    if ($code -ne 0) {
        if ([string]::IsNullOrWhiteSpace($FailureMessage)) {
            throw "コマンドが失敗しました（終了コード: $code）: $FilePath"
        }
        throw "$FailureMessage（終了コード: $code）"
    }
}

function Resolve-GitHubRepo {
    param([string]$InputRepo, [string]$RootDir)

    $candidate = $InputRepo
    if ([string]::IsNullOrWhiteSpace($candidate)) {
        if (-not [string]::IsNullOrWhiteSpace($env:LANGUAGE_QUEST_UPDATE_REPO)) {
            $candidate = $env:LANGUAGE_QUEST_UPDATE_REPO.Trim()
        } elseif (Test-Path (Join-Path $RootDir ".update_repo")) {
            $candidate = (Get-Content (Join-Path $RootDir ".update_repo") -Raw).Trim()
        } else {
            $gitCmd = Get-Command git -ErrorAction SilentlyContinue
            if ($gitCmd) {
                $originUrl = (& $gitCmd.Source remote get-url origin 2>$null)
                if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($originUrl)) {
                    $candidate = ($originUrl | Select-Object -First 1).Trim()
                }
            }
        }
    }

    if ([string]::IsNullOrWhiteSpace($candidate)) {
        return ""
    }

    $candidate = $candidate.Trim()
    if ($candidate -match "^(?:https?://)?github\.com/([^/]+/[^/]+?)(?:\.git)?/?$") {
        $candidate = $Matches[1]
    } elseif ($candidate -match "^git@github\.com:([^/]+/[^/]+?)(?:\.git)?$") {
        $candidate = $Matches[1]
    }
    return $candidate
}

function Resolve-Aapt2Path {
    param([string]$RootDir)

    $sdkCandidates = @()
    $localPropsPath = Join-Path $RootDir "android\local.properties"
    if (Test-Path $localPropsPath) {
        $sdkLine = Get-Content $localPropsPath | Where-Object { $_ -match "^sdk\.dir=(.+)$" } | Select-Object -First 1
        if ($sdkLine -and ($sdkLine -match "^sdk\.dir=(.+)$")) {
            $rawDir = $Matches[1].Trim() -replace "\\\\", "\" -replace "\\:", ":"
            $sdkCandidates += $rawDir
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($env:ANDROID_HOME)) {
        $sdkCandidates += $env:ANDROID_HOME.Trim()
    }
    if (-not [string]::IsNullOrWhiteSpace($env:ANDROID_SDK_ROOT)) {
        $sdkCandidates += $env:ANDROID_SDK_ROOT.Trim()
    }
    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $sdkCandidates += (Join-Path $env:LOCALAPPDATA "Android\Sdk")
    }

    foreach ($sdk in ($sdkCandidates | Select-Object -Unique)) {
        if ([string]::IsNullOrWhiteSpace($sdk) -or -not (Test-Path $sdk)) {
            continue
        }
        $buildTools = Join-Path $sdk "build-tools"
        if (-not (Test-Path $buildTools)) {
            continue
        }
        $aapt2 = Get-ChildItem -Path $buildTools -Filter "aapt2.exe" -Recurse -ErrorAction SilentlyContinue |
            Sort-Object FullName |
            Select-Object -Last 1
        if ($aapt2) {
            return $aapt2.FullName
        }
    }
    return $null
}

function Get-GitHubTokenFromCredentialManager {
    if (-not [string]::IsNullOrWhiteSpace($env:GITHUB_TOKEN)) {
        return $env:GITHUB_TOKEN.Trim()
    }
    $gitCmd = Get-Command git -ErrorAction SilentlyContinue
    if (-not $gitCmd) {
        return $null
    }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $gitCmd.Source
    $psi.Arguments = "-c credential.interactive=never credential fill"
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true

    $proc = [System.Diagnostics.Process]::Start($psi)
    try {
        $proc.StandardInput.Write("protocol=https`nhost=github.com`n`n")
        $proc.StandardInput.Close()
        $stdout = $proc.StandardOutput.ReadToEnd()
        $null = $proc.StandardError.ReadToEnd()
        $proc.WaitForExit()
        if ($proc.ExitCode -ne 0) {
            return $null
        }
        if ($stdout -match "(?m)^password=(.+)$") {
            return $Matches[1].Trim()
        }
    } finally {
        $proc.Dispose()
    }
    return $null
}

try {
    $PubspecPath = Join-Path $ProjectRoot "pubspec.yaml"
    if (-not (Test-Path $PubspecPath)) {
        throw "pubspec.yaml が見つかりません: $PubspecPath"
    }

    $Repo = Resolve-GitHubRepo -InputRepo $Repo -RootDir $ProjectRoot
    if (-not [string]::IsNullOrWhiteSpace($Repo)) {
        Set-Content -Path (Join-Path $ProjectRoot ".update_repo") -Value $Repo -Encoding UTF8
    }

    # 1. pubspec.yaml のバージョン番号とビルド番号を更新
    Write-Host "=== [1/6] バージョン番号の確認・更新 ===" -ForegroundColor Cyan
    $pubspecRaw = Get-Content -Path $PubspecPath -Raw -Encoding UTF8
    if ($pubspecRaw -notmatch "(?m)^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$") {
        throw "pubspec.yaml の version 行（X.Y.Z+N）を解析できませんでした。"
    }
    $major = [int]$Matches[1]
    $minor = [int]$Matches[2]
    $patch = [int]$Matches[3]
    $buildNum = [int]$Matches[4]

    if (-not $NoBump) {
        if (-not [string]::IsNullOrWhiteSpace($Version)) {
            if ($Version.Trim() -notmatch "^(\d+)\.(\d+)\.(\d+)$") {
                throw "-Version は X.Y.Z 形式で指定してください: $Version"
            }
            $major = [int]$Matches[1]
            $minor = [int]$Matches[2]
            $patch = [int]$Matches[3]
        } else {
            switch ($Bump) {
                "major" { $major++; $minor = 0; $patch = 0 }
                "minor" { $minor++; $patch = 0 }
                "patch" { $patch++ }
                "build" { }
            }
        }
        if ($BuildNumber -gt 0) {
            $buildNum = $BuildNumber
        } else {
            $buildNum++
        }
        $semVer = "$major.$minor.$patch"
        $newVersionLine = "version: $semVer+$buildNum"
        $pubspecRaw = [regex]::Replace($pubspecRaw, "(?m)^version:\s*\d+\.\d+\.\d+\+\d+\s*$", $newVersionLine)
        [System.IO.File]::WriteAllText($PubspecPath, $pubspecRaw, (New-Object System.Text.UTF8Encoding($false)))
        Write-Host "pubspec.yaml を更新しました: v$semVer+$buildNum"
    } else {
        $semVer = "$major.$minor.$patch"
        Write-Host "現在のバージョンを維持します: v$semVer+$buildNum"
    }

    $flutterCmd = Get-Command flutter -ErrorAction SilentlyContinue
    $flutterBat = if ($flutterCmd) { $flutterCmd.Source } else { Join-Path $env:USERPROFILE "develop\flutter\bin\flutter.bat" }
    if (-not (Test-Path $flutterBat)) {
        throw "flutter コマンドが見つかりません: $flutterBat"
    }

    # 2. 静的解析・自動テスト
    Write-Host "=== [2/6] 静的解析・自動テスト ===" -ForegroundColor Cyan
    if (-not $SkipChecks) {
        Invoke-External -FilePath $flutterBat -Arguments @("pub", "get") -FailureMessage "flutter pub get が失敗しました"
        Invoke-External -FilePath $flutterBat -Arguments @("analyze") -FailureMessage "flutter analyze が失敗しました"
        Invoke-External -FilePath $flutterBat -Arguments @("test") -FailureMessage "flutter test が失敗しました"
    } else {
        Write-Host "SkipChecks 指定のため静的解析・テストをスキップしました。"
    }

    # 3. 最新バージョン番号で APK をビルド＆内部バージョン検証
    Write-Host "=== [3/6] Release APK ビルド・バージョン検証 ===" -ForegroundColor Cyan
    $buildArgs = @(
        "build", "apk", "--release",
        "--dart-define=APP_VERSION=$semVer+$buildNum"
    )
    if (-not [string]::IsNullOrWhiteSpace($Repo)) {
        $buildArgs += "--dart-define=UPDATE_REPO=$Repo"
    }

    Invoke-External -FilePath $flutterBat -Arguments $buildArgs -FailureMessage "flutter build apk --release が失敗しました"

    $builtApk = Join-Path $ProjectRoot "build\app\outputs\flutter-apk\app-release.apk"
    $destApk = Join-Path $ProjectRoot "LanguageQuest.apk"
    if (-not (Test-Path $builtApk)) {
        throw "ビルドされた APK が見つかりません: $builtApk"
    }
    Copy-Item -Path $builtApk -Destination $destApk -Force
    $apkInfo = Get-Item $destApk

    $aapt2Path = Resolve-Aapt2Path -RootDir $ProjectRoot
    if (-not $aapt2Path) {
        throw "aapt2.exe が見つかりませんでした。APK 内部バージョンの検証に失敗しました。"
    }
    $badgingLines = & $aapt2Path dump badging $destApk
    if ($LASTEXITCODE -ne 0) {
        throw "aapt2 dump badging の実行に失敗しました。"
    }
    $pkgLine = $badgingLines | Where-Object { $_ -match "^package:\s" } | Select-Object -First 1
    if (-not $pkgLine -or $pkgLine -notmatch "name='([^']+)'\s+versionCode='(\d+)'\s+versionName='([^']+)'") {
        throw "APK の package 情報を読み取れませんでした: $pkgLine"
    }
    $apkAppId = $Matches[1]
    $apkVersionCode = [int]$Matches[2]
    $apkVersionName = $Matches[3]

    if ($apkAppId -ne "com.example.language_quest") {
        throw "applicationId が想定と異なります: $apkAppId"
    }
    if ($apkVersionName -ne $semVer -or $apkVersionCode -ne $buildNum) {
        throw "APK 内部バージョン (${apkVersionName}+${apkVersionCode}) が pubspec.yaml (${semVer}+${buildNum}) と一致しません。"
    }
    Write-Host "LanguageQuest.apk を更新・検証しました: $apkAppId v$apkVersionName+$apkVersionCode ($($apkInfo.Length) bytes)"

    # 4. GitHub へコミット・Push
    Write-Host "=== [4/6] Git コミット・Push ===" -ForegroundColor Cyan
    if (-not $SkipGit) {
        $gitCmd = Get-Command git -ErrorAction SilentlyContinue
        if (-not $gitCmd) {
            throw "git コマンドが見つかりません。"
        }
        Invoke-External -FilePath $gitCmd.Source -Arguments @("add", "-A") -FailureMessage "git add に失敗しました"
        $stagedFiles = & $gitCmd.Source diff --cached --name-only
        foreach ($file in $stagedFiles) {
            if ($file -match "\.apk$|-log\.txt$") {
                & $gitCmd.Source reset | Out-Null
                throw "公開禁止ファイルがステージされています: $file"
            }
        }
        & $gitCmd.Source diff --cached --quiet
        if ($LASTEXITCODE -ne 0) {
            Invoke-External -FilePath $gitCmd.Source -Arguments @("commit", "-m", "Release v$semVer+$buildNum") -FailureMessage "git commit に失敗しました"
        } else {
            Write-Host "コミット対象の変更はありませんでした。"
        }
        Invoke-External -FilePath $gitCmd.Source -Arguments @("-c", "credential.interactive=never", "push", "origin", "main") -FailureMessage "git push origin main に失敗しました"
        Write-Host "main ブランチを GitHub へ Push しました。"
    } else {
        Write-Host "SkipGit 指定のため Git コミット・Push をスキップしました。"
    }

    if ($SkipUpload) {
        Write-Host "SkipUpload 指定のため GitHub Release 作成をスキップしました。"
        exit 0
    }

    if ([string]::IsNullOrWhiteSpace($Repo)) {
        throw "GitHub リポジトリが未指定のため Release を作成できません。-Repo `"ユーザー名/リポジトリ名`" を指定してください。"
    }

    # 5. アプリ内部のバージョンと一致するタグで GitHub Release を作成
    # 6. 最新 APK を Release へ登録
    $tag = "v$semVer+$buildNum"
    $title = "Language Quest v$semVer+$buildNum"
    if ([string]::IsNullOrWhiteSpace($Notes)) {
        $Notes = "Language Quest Android リリース版（v$semVer+$buildNum）"
    }

    Write-Host "=== [5/6] GitHub Release 作成 ($tag) ===" -ForegroundColor Cyan
    $ghCmd = Get-Command gh -ErrorAction SilentlyContinue
    if ($ghCmd) {
        & $ghCmd.Source release create $tag $destApk --repo $Repo --title $title --notes $Notes --target main
        if ($LASTEXITCODE -ne 0) {
            throw "gh release create に失敗しました。"
        }
        Write-Host "=== [6/6] APK 登録完了 ===" -ForegroundColor Green
        Write-Host "リリースを公開しました: https://github.com/$Repo/releases/tag/$tag" -ForegroundColor Green
        exit 0
    }

    $token = Get-GitHubTokenFromCredentialManager
    if ([string]::IsNullOrWhiteSpace($token)) {
        throw @"
GitHub 認証情報が見つかりませんでした（gh CLI・GITHUB_TOKEN・Git Credential Manager のいずれも未設定です）。
'gh auth login' を実行するか環境変数 GITHUB_TOKEN を設定したうえで再実行してください。
"@
    }

    $headers = @{
        "Authorization"        = "Bearer $token"
        "Accept"               = "application/vnd.github+json"
        "User-Agent"           = "LanguageQuest-ReleaseScript"
        "X-GitHub-Api-Version" = "2022-11-28"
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

    Write-Host "=== [6/6] 最新 APK を Release へ登録 ===" -ForegroundColor Cyan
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
}
finally {
    Pop-Location
}
