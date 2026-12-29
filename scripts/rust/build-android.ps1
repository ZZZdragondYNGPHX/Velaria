param([string]$NdkPath = $env:ANDROID_NDK_HOME)
$ErrorActionPreference = 'Stop'
if (-not $NdkPath) { throw '请通过 -NdkPath 提供 Android NDK 目录。' }
$ndkBin = Join-Path (Resolve-Path -LiteralPath $NdkPath).Path 'toolchains\llvm\prebuilt\windows-x86_64\bin'
$cargoPath = (Get-Command cargo -ErrorAction SilentlyContinue).Source
if (-not $cargoPath) { $cargoPath = Join-Path $env:USERPROFILE '.cargo\bin\cargo.exe' }
$workspaceRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$targetDirectory = $env:CARGO_TARGET_DIR
$buildRoot = if ($env:VELARIA_BUILD) { $env:VELARIA_BUILD } else { [IO.Path]::GetFullPath((Join-Path $workspaceRoot '..\VelariaBuild')) }
if (-not $targetDirectory) { $targetDirectory = Join-Path $buildRoot 'backend-target' }
New-Item -ItemType Directory -Path (Join-Path $buildRoot 'tmp') -Force | Out-Null
$settings = @{
    TEMP = (Join-Path $buildRoot 'tmp')
    TMP = (Join-Path $buildRoot 'tmp')
    CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER = (Join-Path $ndkBin 'aarch64-linux-android24-clang.cmd')
    CC_aarch64_linux_android = (Join-Path $ndkBin 'aarch64-linux-android24-clang.cmd')
    CXX_aarch64_linux_android = (Join-Path $ndkBin 'aarch64-linux-android24-clang++.cmd')
    AR_aarch64_linux_android = (Join-Path $ndkBin 'llvm-ar.exe')
    CXXSTDLIB_aarch64_linux_android = 'c++_static'
    CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS = '-C link-arg=-Wl,-z,max-page-size=16384'
}
$previous = @{}
try {
    foreach ($key in $settings.Keys) {
        $previous[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
        [Environment]::SetEnvironmentVariable($key, $settings[$key], 'Process')
    }
    & $cargoPath build --manifest-path (Join-Path $workspaceRoot 'Cargo.toml') --locked --target-dir $targetDirectory -p native-adapter --target aarch64-linux-android --release
    if ($LASTEXITCODE -ne 0) { throw 'Android 本机库构建失败。' }
    $library = Join-Path $targetDirectory 'aarch64-linux-android\release\libnative_adapter.so'
    & (Join-Path $ndkBin 'llvm-readelf.exe') -h -l -d $library
    if ($LASTEXITCODE -ne 0) { throw 'Android 本机库检查失败。' }
} finally {
    foreach ($key in $previous.Keys) { [Environment]::SetEnvironmentVariable($key, $previous[$key], 'Process') }
}
