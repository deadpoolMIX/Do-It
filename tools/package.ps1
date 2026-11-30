param(
    [ValidateSet('both', 'windows', 'android')]
    [string]$Target = 'both',
    [switch]$PackageOnly,
    [string]$AndroidDevice,
    [switch]$SkipAndroidInstall
)

$ErrorActionPreference = 'Stop'

function Install-AndroidApk([string]$Adb, [string]$Device, [string]$Apk) {
    if ($Device -match ':\d+$') {
        $endpoints = @($Device)
    } else {
        $devicePattern = [regex]::Escape($Device)
        $online = & $Adb devices | ForEach-Object {
            if ($_ -match "^(${devicePattern}:\d+)\s+device\s*$") { $Matches[1] }
        }
        $discovered = & $Adb mdns services | ForEach-Object {
            if ($_ -match "\s_adb-tls-connect\._tcp\s+(${devicePattern}:\d+)\s*$") { $Matches[1] }
        }
        $endpoints = @($online; $discovered) | Select-Object -Unique
    }

    foreach ($endpoint in $endpoints) {
        & $Adb connect $endpoint | Out-Host
        if ((& $Adb -s $endpoint get-state 2>$null) -ne 'device') { continue }
        & $Adb -s $endpoint install -r $Apk | Out-Host
        if ($LASTEXITCODE -eq 0) { return }
        Write-Warning "APK 已输出，但覆盖安装失败 ($endpoint)。"
        return
    }
    Write-Warning "APK 已输出，但找不到已配对的无线 ADB 设备 ($Device)。"
}

$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    $versionLine = Select-String -Path 'pubspec.yaml' -Pattern '^version:\s*([^+ ]+)' | Select-Object -First 1
    $version = $versionLine.Matches[0].Groups[1].Value
    $env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
    $flutter = Join-Path $root '.toolchain/flutter/bin/flutter.bat'
    if (!(Test-Path $flutter)) { $flutter = (Get-Command flutter).Source }
    New-Item -ItemType Directory -Force -Path output | Out-Null

    if ($Target -ne 'android') {
        if (!$PackageOnly) {
            & $flutter build windows --release
            if ($LASTEXITCODE -ne 0) { throw 'Windows Release build failed' }
        }
        $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
        $vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
        $redist = Get-ChildItem -Directory (Join-Path $vs 'VC/Redist/MSVC') |
            Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } |
            Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
        $release = 'build/windows/x64/runner/Release'
        Copy-Item (Join-Path $redist.FullName 'x64/Microsoft.VC143.CRT/*.dll') -Destination $release
        $compiler = Join-Path $root '.toolchain/inno/ISCC.exe'
        if (!(Test-Path $compiler)) { $compiler = (Get-Command ISCC.exe).Source }
        & $compiler "/DAppVersion=$version" 'tools/windows-installer.iss'
        if ($LASTEXITCODE -ne 0) { throw 'Windows installer packaging failed' }
    }

    if ($Target -ne 'windows') {
        if (!(Test-Path 'android/key.properties')) { throw 'Missing Android signing configuration' }
        if (!$env:ANDROID_HOME) { $env:ANDROID_HOME = Join-Path $env:LOCALAPPDATA 'Android/Sdk' }
        if (!$env:JAVA_HOME) { $env:JAVA_HOME = Join-Path $env:ProgramFiles 'Android/Android Studio/jbr' }
        if (!$PackageOnly) {
            & $flutter build apk --release
            if ($LASTEXITCODE -ne 0) { throw 'Android Release build failed' }
        }
        $signTools = Get-ChildItem -Directory (Join-Path $env:ANDROID_HOME 'build-tools') |
            Where-Object { Test-Path (Join-Path $_.FullName 'apksigner.bat') } |
            Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
        $apk = 'build/app/outputs/flutter-apk/app-release.apk'
        & (Join-Path $signTools.FullName 'apksigner.bat') verify --verbose $apk
        if ($LASTEXITCODE -ne 0) { throw 'Android APK signature verification failed' }
        Copy-Item -LiteralPath $apk -Destination 'output/DoIt-android.apk' -Force
        if (!$SkipAndroidInstall) {
            $deviceFile = '.toolchain/adb-device.txt'
            if (!$AndroidDevice -and (Test-Path -LiteralPath $deviceFile)) {
                $AndroidDevice = (Get-Content -LiteralPath $deviceFile -Raw).Trim()
            }
            $adb = Join-Path $env:ANDROID_HOME 'platform-tools/adb.exe'
            if ($AndroidDevice -and (Test-Path -LiteralPath $adb)) {
                Install-AndroidApk $adb $AndroidDevice (Resolve-Path 'output/DoIt-android.apk').Path
            } else {
                Write-Warning 'APK 已输出。无线安装需要 ADB 和已配对手机的地址。'
            }
        }
    }
} finally {
    Pop-Location
}
