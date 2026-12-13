param(
    [ValidateSet('windows', 'android', 'test')]
    [string]$Target = 'windows'
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$CrateDir = Join-Path $Root 'rust\survey_rust_core'

if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) {
    Write-Warning 'Rust toolchain (cargo) not found on PATH. Survey GT will run using Dart fallback compute parity.'
    exit 0
}

Push-Location $CrateDir
try {
    if ($Target -eq 'test') {
        cargo test --release
        exit $LASTEXITCODE
    }

    if ($Target -eq 'windows') {
        $OutDir = Join-Path $Root 'app\build\native_assets\windows'
        New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

        $zigCmd = Get-Command zig -ErrorAction SilentlyContinue
        $hasGnuTarget = $false
        if ($zigCmd) {
            $installedTargets = (& rustup target list --installed 2>$null)
            if ($installedTargets -contains 'x86_64-pc-windows-gnu') {
                $hasGnuTarget = $true
            }
        }

        if ($zigCmd -and $hasGnuTarget) {
            $zigLinkerDir = Join-Path $CrateDir 'target\zig-linker'
            New-Item -ItemType Directory -Force -Path $zigLinkerDir | Out-Null
            $zigLinkerCmd = Join-Path $zigLinkerDir 'zig-cc.cmd'
            Set-Content -LiteralPath $zigLinkerCmd -Encoding ASCII -Value ("@echo off`r`n`"$($zigCmd.Source)`" cc -target x86_64-windows-gnu %*`r`n")
            $env:CARGO_TARGET_X86_64_PC_WINDOWS_GNU_LINKER = $zigLinkerCmd
            cargo build --release --target x86_64-pc-windows-gnu
            if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
            Copy-Item -Force (Join-Path $CrateDir 'target\x86_64-pc-windows-gnu\release\survey_rust_core.dll') $OutDir
            Write-Host "Copied survey_rust_core.dll (x86_64-pc-windows-gnu + zig) -> $OutDir" -ForegroundColor Green
        } else {
            cargo build --release
            if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
            Copy-Item -Force (Join-Path $CrateDir 'target\release\survey_rust_core.dll') $OutDir
            Write-Host "Copied survey_rust_core.dll -> $OutDir" -ForegroundColor Green
        }
    }
    elseif ($Target -eq 'android') {
        $JniLibs = Join-Path $Root 'app\android\app\src\main\jniLibs'
        # Android 15-17 强制要求 64 位原生库 16 KB ELF 页对齐（-Wl,-z,max-page-size=16384）。
        $pageFlag = '-C link-arg=-Wl,-z,max-page-size=16384'
        $env:CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS = $pageFlag
        $env:CARGO_TARGET_X86_64_LINUX_ANDROID_RUSTFLAGS = $pageFlag

        if (Get-Command cargo-ndk -ErrorAction SilentlyContinue) {
            cargo ndk -p 29 -t arm64-v8a -t armeabi-v7a -t x86_64 -o $JniLibs build --release
            if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        } else {
            $androidHome = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } elseif (Test-Path 'D:\Work\_sdks\asdk') { 'D:\Work\_sdks\asdk' } else { '' }
            $ndkRoot = if ($androidHome) {
                Get-ChildItem (Join-Path $androidHome 'ndk') -Directory -ErrorAction SilentlyContinue |
                    Sort-Object Name -Descending |
                    Select-Object -First 1 -ExpandProperty FullName
            } else { '' }
            if (-not $ndkRoot) {
                throw 'Android NDK not found under ANDROID_HOME\ndk; install NDK or cargo-ndk.'
            }
            $llvmBin = Join-Path $ndkRoot 'toolchains\llvm\prebuilt\windows-x86_64\bin'
            $arPath = Join-Path $llvmBin 'llvm-ar.exe'
            $specs = @(
                @{ Triple = 'aarch64-linux-android'; Abi = 'arm64-v8a'; Linker = 'aarch64-linux-android29-clang.cmd'; EnvKey = 'AARCH64_LINUX_ANDROID' },
                @{ Triple = 'armv7-linux-androideabi'; Abi = 'armeabi-v7a'; Linker = 'armv7a-linux-androideabi29-clang.cmd'; EnvKey = 'ARMV7_LINUX_ANDROIDEABI' },
                @{ Triple = 'x86_64-linux-android'; Abi = 'x86_64'; Linker = 'x86_64-linux-android29-clang.cmd'; EnvKey = 'X86_64_LINUX_ANDROID' }
            )
            $toolchainArgs = @()
            $toolchains = (& rustup toolchain list 2>$null)
            if ($toolchains -match 'stable-x86_64-pc-windows-gnu') {
                $toolchainArgs = @('+stable-x86_64-pc-windows-gnu')
            }
            foreach ($s in $specs) {
                $linkerPath = Join-Path $llvmBin $s.Linker
                if (-not (Test-Path $linkerPath)) {
                    throw "NDK linker missing: $linkerPath"
                }
                Set-Item "Env:CARGO_TARGET_$($s.EnvKey)_LINKER" $linkerPath
                Set-Item "Env:CARGO_TARGET_$($s.EnvKey)_AR" $arPath
                & cargo @toolchainArgs build --release --target $s.Triple
                if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
                $abiDir = Join-Path $JniLibs $s.Abi
                New-Item -ItemType Directory -Force -Path $abiDir | Out-Null
                Copy-Item -Force (Join-Path $CrateDir "target\$($s.Triple)\release\libsurvey_rust_core.so") $abiDir
            }
        }
        Write-Host "Built 16KB-aligned Android .so libraries into $JniLibs" -ForegroundColor Green
    }
}
finally {
    Pop-Location
}
