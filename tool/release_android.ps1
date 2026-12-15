<#
.SYNOPSIS
Language Quest のバージョン更新・検証・ビルド・Git Push・GitHub Release 公開・整合性検証を一貫自動実行します。

.DESCRIPTION
以下の順序でリリース作業を自動化します：
1. pubspec.yaml（および app_update_service.dart の既定バージョン）を更新（-NoBump で抑止可）
2. 静的解析（flutter analyze）・自動テスト（flutter test）（-SkipChecks で抑止可）
3. Web・Android リリースビルドを実施し、aapt2 で APK 内部の applicationId / バージョン一致を検証
4. GitHub（main ブランチ）へコミット・Push（-SkipGit で抑止可）
5. GitHub CLI（gh）認証確認後、アプリ内部バージョンと一致するタグ（vX.Y.Z+N）で GitHub Release を作成
6. 最新 APK（LanguageQuest.apk）を Release アセットへアップロード（-SkipUpload で抑止可）
7. 公開された GitHub Release とローカル APK のタグ・サイズ・SHA-256 ダイジェスト一致を検証

.EXAMPLE
.\tool\release_android.ps1 -Repo "gussan95/language-quest" -Notes "新機能と不具合修正"
.EXAMPLE
.\tool\release_android.ps1 -Version "1.0.3" -BuildNumber 5 -Notes "機能改善"
#>
param(
    [string]$Repo = "",
    [string]$Notes = "",
    [string]$CommitMessage = "",
    [ValidateSet("patch", "minor", "major", "build")]
    [string]$Bump = "patch",
    [string]$Version = "",
    [int]$BuildNumber = 0,
    [switch]$NoBump,
    [switch]$SkipChecks,
    [switch]$SkipWebBuild,
    [switch]$SkipBuild,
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

function Resolve-GhPath {
    $ghCmd = Get-Command gh -ErrorAction SilentlyContinue
    if ($ghCmd) {
        return $ghCmd.Source
    }
    $candidates = @("C:\Program Files\GitHub CLI\gh.exe")
    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $candidates += (Join-Path $env:LOCALAPPDATA "Programs\GitHub CLI\gh.exe")
    }
    if (-not [string]::IsNullOrWhiteSpace(${env:ProgramFiles(x86)})) {
        $candidates += (Join-Path ${env:ProgramFiles(x86)} "GitHub CLI\gh.exe")
    }
    foreach ($candidate in $candidates) {
        if (Test-Path $candidate) {
            return $candidate
        }
    }
    return $null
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

function Update-AppUpdateServiceDefaultVersion {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)][int]$Major,
        [Parameter(Mandatory = $true)][int]$Minor,
        [Parameter(Mandatory = $true)][int]$Patch,
        [Parameter(Mandatory = $true)][int]$BuildNum
    )

    $servicePath = Join-Path $RootDir "lib\update\app_update_service.dart"
    if (-not (Test-Path $servicePath)) {
        return
    }
    $content = [System.IO.File]::ReadAllText($servicePath, [System.Text.Encoding]::UTF8)
    $verStr = "$Major.$Minor.$Patch+$BuildNum"
    $updated = [regex]::Replace(
        $content,
        "(defaultAppVersion\s*=\s*String\.fromEnvironment\(\s*'APP_VERSION',\s*defaultValue:\s*')[^']+(')",
        "`${1}$verStr`${2}"
    )
    $updated = [regex]::Replace(
        $updated,
        "const AppVersion\(major:\s*\d+,\s*minor:\s*\d+,\s*patch:\s*\d+,\s*buildNumber:\s*\d+\)",
        "const AppVersion(major: $Major, minor: $Minor, patch: $Patch, buildNumber: $BuildNum)"
    )
    if ($updated -ne $content) {
        [System.IO.File]::WriteAllText($servicePath, $updated, (New-Object System.Text.UTF8Encoding($false)))
        Write-Host "app_update_service.dart の既定バージョンを同期しました: $verStr"
    }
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

    # 1. pubspec.yaml（および app_update_service.dart）のバージョン番号とビルド番号を更新
    Write-Host "=== [1/7] バージョン番号・ビルド番号の確認・更新 ===" -ForegroundColor Cyan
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
        Update-AppUpdateServiceDefaultVersion -RootDir $ProjectRoot -Major $major -Minor $minor -Patch $patch -BuildNum $buildNum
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
    Write-Host "=== [2/7] 静的解析・自動テスト ===" -ForegroundColor Cyan
    if (-not $SkipChecks) {
        Invoke-External -FilePath $flutterBat -Arguments @("pub", "get") -FailureMessage "flutter pub get が失敗しました"
        Invoke-External -FilePath $flutterBat -Arguments @("analyze") -FailureMessage "flutter analyze が失敗しました"
        Invoke-External -FilePath $flutterBat -Arguments @("test") -FailureMessage "flutter test が失敗しました"
    } else {
        Write-Host "SkipChecks 指定のため静的解析・テストをスキップしました。"
    }

    # 3. Web・Android リリースビルド＆APK 内部バージョン検証
    Write-Host "=== [3/7] Web・Android リリースビルド・APK 検証 ===" -ForegroundColor Cyan
    if (-not $SkipWebBuild) {
        $webArgs = @(
            "build", "web", "--release",
            "--dart-define=APP_VERSION=$semVer+$buildNum"
        )
        Invoke-External -FilePath $flutterBat -Arguments $webArgs -FailureMessage "flutter build web --release が失敗しました"
        Write-Host "Web リリースビルドが完了しました (build\web)。"
    } else {
        Write-Host "SkipWebBuild 指定のため Web ビルドをスキップしました。"
    }

    $builtApk = Join-Path $ProjectRoot "build\app\outputs\flutter-apk\app-release.apk"
    $destApk = Join-Path $ProjectRoot "LanguageQuest.apk"
    if (-not $SkipBuild) {
        $buildArgs = @(
            "build", "apk", "--release",
            "--dart-define=APP_VERSION=$semVer+$buildNum"
        )
        if (-not [string]::IsNullOrWhiteSpace($Repo)) {
            $buildArgs += "--dart-define=UPDATE_REPO=$Repo"
        }

        Invoke-External -FilePath $flutterBat -Arguments $buildArgs -FailureMessage "flutter build apk --release が失敗しました"

        if (-not (Test-Path $builtApk)) {
            throw "ビルドされた APK が見つかりません: $builtApk"
        }
        Copy-Item -Path $builtApk -Destination $destApk -Force
    } else {
        Write-Host "SkipBuild 指定のため APK ビルドをスキップし、既存の LanguageQuest.apk を検証します。"
        if (-not (Test-Path $destApk)) {
            throw "既存の LanguageQuest.apk が見つかりません: $destApk"
        }
    }
    $apkInfo = Get-Item $destApk
    $localSha256 = (Get-FileHash -Path $destApk -Algorithm SHA256).Hash.ToLower()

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
    Write-Host "LanguageQuest.apk 検証 OK: $apkAppId v$apkVersionName+$apkVersionCode ($($apkInfo.Length) bytes / sha256:$localSha256)"

    $apksignerBat = Join-Path (Split-Path -Parent $aapt2Path) "apksigner.bat"
    if (Test-Path $apksignerBat) {
        if ([string]::IsNullOrWhiteSpace($env:JAVA_HOME) -or -not (Test-Path (Join-Path $env:JAVA_HOME "bin\java.exe"))) {
            $javaCmd = Get-Command java -ErrorAction SilentlyContinue
            if ($javaCmd) {
                $env:JAVA_HOME = Split-Path -Parent (Split-Path -Parent $javaCmd.Source)
            } else {
                $jbrJava = Get-ChildItem "C:\Program Files\Android" -Filter "java.exe" -Recurse -ErrorAction SilentlyContinue |
                    Select-Object -First 1
                if ($jbrJava) {
                    $env:JAVA_HOME = Split-Path -Parent (Split-Path -Parent $jbrJava.FullName)
                }
            }
        }
        $prevPref = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try {
            $sigOut = & $apksignerBat verify --print-certs $destApk 2>&1
            $sigCode = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $prevPref
        }
        if ($sigCode -ne 0) {
            throw "APK 署名検証に失敗しました: $sigOut"
        }
        Write-Host "APK 署名検証 OK:" -ForegroundColor Green
        $sigOut | Where-Object { $_ -match "Signer #1 certificate (DN|SHA-256 digest)" } | ForEach-Object { Write-Host "  $_" }
    }

    # 4. GitHub へコミット・Push
    Write-Host "=== [4/7] Git コミット・Push ===" -ForegroundColor Cyan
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
            $msg = if ([string]::IsNullOrWhiteSpace($CommitMessage)) { "Release v$semVer+$buildNum" } else { $CommitMessage.Trim() }
            Invoke-External -FilePath $gitCmd.Source -Arguments @("commit", "-m", $msg) -FailureMessage "git commit に失敗しました"
        } else {
            Write-Host "コミット対象の変更はありませんでした。"
        }
        Invoke-External -FilePath $gitCmd.Source -Arguments @("-c", "credential.interactive=never", "push", "origin", "main") -FailureMessage "git push origin main に失敗しました"
        Write-Host "main ブランチを GitHub へ Push しました。"
    } else {
        Write-Host "SkipGit 指定のため Git コミット・Push をスキップしました。"
    }

    if ($SkipUpload) {
        Write-Host "SkipUpload 指定のため GitHub Release 作成・整合性確認をスキップしました。"
        exit 0
    }

    if ([string]::IsNullOrWhiteSpace($Repo)) {
        throw "GitHub リポジトリが未指定のため Release を作成できません。-Repo `"ユーザー名/リポジトリ名`" を指定してください。"
    }

    $fullCommitSha = ""
    $gitExe = Get-Command git -ErrorAction SilentlyContinue
    if ($gitExe) {
        $shaOut = & $gitExe.Source rev-parse HEAD 2>$null
        if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($shaOut)) {
            $fullCommitSha = ($shaOut | Select-Object -First 1).Trim()
            Write-Host "Release 対象コミット (main HEAD): $fullCommitSha"
        }
    }

    # 5. GitHub Release 作成 & 6. APK アップロード
    $tag = "v$semVer+$buildNum"
    $title = "Language Quest v$semVer+$buildNum"
    $hasCustomNotes = -not [string]::IsNullOrWhiteSpace($Notes)
    if (-not $hasCustomNotes) {
        $Notes = "Language Quest Android リリース版（v$semVer+$buildNum）"
    }

    $ghPath = Resolve-GhPath
    if ($ghPath) {
        Write-Host "=== [5/7] GitHub CLI 認証確認 & Release 作成・更新 ($tag) ===" -ForegroundColor Cyan
        Invoke-External -FilePath $ghPath -Arguments @("auth", "status") -FailureMessage "gh CLI で GitHub にログインされていません。'gh auth login' を実行してください"

        $prevPref = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try {
            $null = & $ghPath release view $tag --repo $Repo --json tagName 2>$null
            $releaseExists = ($LASTEXITCODE -eq 0)
        } finally {
            $ErrorActionPreference = $prevPref
        }

        Write-Host "=== [6/7] APK アセットアップロード ($destApk) ===" -ForegroundColor Cyan
        if ($releaseExists) {
            Write-Host "既存リリース ($tag) が見つかりました。最新 APK でアセットを更新します。"
            if ($hasCustomNotes) {
                Invoke-External -FilePath $ghPath -Arguments @(
                    "release", "edit", $tag,
                    "--repo", $Repo,
                    "--title", $title,
                    "--notes", $Notes
                ) -FailureMessage "gh release edit に失敗しました"
            }
            Invoke-External -FilePath $ghPath -Arguments @(
                "release", "upload", $tag, $destApk,
                "--repo", $Repo,
                "--clobber"
            ) -FailureMessage "gh release upload に失敗しました"
        } else {
            Invoke-External -FilePath $ghPath -Arguments @(
                "release", "create", $tag, $destApk,
                "--repo", $Repo,
                "--title", $title,
                "--notes", $Notes,
                "--target", "main"
            ) -FailureMessage "gh release create に失敗しました"
        }
    } else {
        if ([string]::IsNullOrWhiteSpace($env:GITHUB_TOKEN)) {
            throw @"
GitHub CLI (gh) が見つからず、環境変数 GITHUB_TOKEN も未設定です。
GitHub CLI をインストールして 'gh auth login' を実行したうえで再実行してください。
"@
        }
        Write-Host "=== [5/7] GITHUB_TOKEN を使用して GitHub Release 作成 ($tag) ===" -ForegroundColor Cyan
        $headers = @{
            "Authorization"        = "Bearer $($env:GITHUB_TOKEN.Trim())"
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

        Write-Host "=== [6/7] 最新 APK を Release へアップロード ===" -ForegroundColor Cyan
        $uploadBase = ($releaseRes.upload_url -replace "\{\?name,label\}$", "")
        $uploadUri = "${uploadBase}?name=LanguageQuest.apk"
        $apkBytes = [System.IO.File]::ReadAllBytes($destApk)
        $null = Invoke-RestMethod -Method Post `
            -Uri $uploadUri `
            -Headers $headers `
            -ContentType "application/vnd.android.package-archive" `
            -Body $apkBytes
    }

    # 7. 公開されたバージョンと APK の整合性確認
    Write-Host "=== [7/7] 公開済みリリースと APK の整合性確認 ===" -ForegroundColor Cyan
    if ($ghPath) {
        $prevPref = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try {
            $latestJson = & $ghPath api "repos/$Repo/releases/latest"
            $apiCode = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $prevPref
        }
        if ($apiCode -ne 0 -or -not $latestJson) {
            throw "公開後の最新リリース取得（gh api repos/$Repo/releases/latest）に失敗しました。"
        }
        $latestRelease = ($latestJson -join "`n") | ConvertFrom-Json
    } else {
        $latestRelease = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" `
            -Headers @{
                "Accept"               = "application/vnd.github+json"
                "User-Agent"           = "LanguageQuest-ReleaseScript"
                "Cache-Control"        = "no-cache"
                "X-GitHub-Api-Version" = "2022-11-28"
            }
    }

    if ($latestRelease.tag_name -ne $tag) {
        throw "公開済み最新タグ（$($latestRelease.tag_name)）が期待値（$tag）と一致しません。"
    }
    $apkAsset = $latestRelease.assets | Where-Object { $_.name -eq "LanguageQuest.apk" } | Select-Object -First 1
    if (-not $apkAsset) {
        throw "公開済みリリース（$tag）に LanguageQuest.apk アセットが見つかりません。"
    }
    if ([int64]$apkAsset.size -ne [int64]$apkInfo.Length) {
        throw "APK サイズ不一致: GitHub=$($apkAsset.size) bytes / ローカル=$($apkInfo.Length) bytes"
    }
    if ($apkAsset.browser_download_url -notmatch "^https://.*\.apk$") {
        throw "不正な APK ダウンロード URL: $($apkAsset.browser_download_url)"
    }
    if (-not [string]::IsNullOrWhiteSpace($apkAsset.digest)) {
        $expectedDigest = "sha256:$localSha256"
        if ($apkAsset.digest.ToLower() -ne $expectedDigest) {
            throw "APK SHA-256 不一致: GitHub=$($apkAsset.digest) / ローカル=$expectedDigest"
        }
    }

    Write-Host "整合性検証 OK: tag=$($latestRelease.tag_name), size=$($apkAsset.size) bytes, digest=sha256:$localSha256" -ForegroundColor Green
    Write-Host "リリース URL: $($latestRelease.html_url)" -ForegroundColor Green
    Write-Host "APK URL: $($apkAsset.browser_download_url)"
}
finally {
    Pop-Location
}
