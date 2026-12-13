param(
    [switch]$IncludeLegacyArm32 = $true,
    [switch]$IncludeX86_64 = $false,
    [switch]$DebugApk
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$appDir = Join-Path $repoRoot 'app'

if (-not $env:FLUTTER_ROOT -and (Test-Path 'D:\Work\_sdks\flutter')) {
    $env:FLUTTER_ROOT = 'D:\Work\_sdks\flutter'
}
if (-not $env:ANDROID_HOME -and (Test-Path 'D:\Work\_sdks\asdk')) {
    $env:ANDROID_HOME = 'D:\Work\_sdks\asdk'
    $env:ANDROID_SDK_ROOT = 'D:\Work\_sdks\asdk'
}
if (-not $env:JAVA_HOME -and (Test-Path 'C:\Program Files\Java\jdk-21.0.10')) {
    $env:JAVA_HOME = 'C:\Program Files\Java\jdk-21.0.10'
}
if ($env:FLUTTER_ROOT) {
    $env:PATH = "$env:FLUTTER_ROOT\bin;$env:PATH"
}
if ($env:JAVA_HOME) {
    $env:PATH = "$env:JAVA_HOME\bin;$env:PATH"
}

$targetList = @('android-arm64')
if ($IncludeLegacyArm32) { $targetList += 'android-arm' }
if ($IncludeX86_64) { $targetList += 'android-x64' }
$targets = $targetList -join ','
$symbolsDir = 'build/app/outputs/symbols'

$previousGradleOpts = $env:GRADLE_OPTS
Push-Location $appDir
try {
    # Force Gradle 8.13 to use compatible JDK 21 instead of bundled JBR 25.
    if ($env:JAVA_HOME -and $previousGradleOpts -notmatch '-Dorg\.gradle\.java\.home=') {
        $jdk = $env:JAVA_HOME.Replace('\', '/').TrimEnd('/')
        $env:GRADLE_OPTS = "$previousGradleOpts -Dorg.gradle.java.home=`"$jdk`""
    }
    if ($DebugApk) {
        flutter build apk --debug --no-version-check --no-pub
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        return
    }

    flutter build apk --release --split-per-abi `
        --target-platform $targets `
        --split-debug-info=$symbolsDir `
        --no-version-check
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    $apkDir = Join-Path $appDir 'build\app\outputs\flutter-apk'
    $apks = Get-ChildItem -Path $apkDir -Filter 'app-*-release.apk' | Sort-Object Name
    Write-Host ''
    Write-Host 'Android split APKs:'
    $apks | ForEach-Object {
        Write-Host ("  {0}  ({1:N2} MB)" -f $_.Name, ($_.Length / 1MB))
    }

    $apksigner = Get-ChildItem -Path "$env:ANDROID_HOME\build-tools" -Filter 'apksigner.bat' -Recurse -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending |
        Select-Object -First 1
    if ($apksigner) {
        foreach ($apk in $apks) {
            Write-Host "Verifying $($apk.Name)..."
            & $apksigner.FullName verify --print-certs --min-sdk-version 29 $apk.FullName
            if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        }
    }
} finally {
    $env:GRADLE_OPTS = $previousGradleOpts
    Pop-Location
}
