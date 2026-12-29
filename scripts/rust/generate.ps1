param([string]$DartSdkPath)
$ErrorActionPreference = 'Stop'
$workspaceRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$sdkRoot = Join-Path $workspaceRoot 'sdk'
$oldPath = $env:Path
$oldTarget = $env:CARGO_TARGET_DIR
$oldTemp = $env:TEMP
$oldTmp = $env:TMP
$oldCargoHome = $env:CARGO_HOME
try {
    $env:Path = (Join-Path $env:USERPROFILE '.cargo\bin') + ';' + $env:Path
    if ($DartSdkPath) { $env:Path = (Join-Path $DartSdkPath 'bin') + ';' + $env:Path }
    $buildRoot = if ($env:VELARIA_BUILD) { $env:VELARIA_BUILD } else { [IO.Path]::GetFullPath((Join-Path $workspaceRoot '..\VelariaBuild')) }
    if (-not $env:CARGO_HOME) { $env:CARGO_HOME = Join-Path $buildRoot 'cargo' }
    if (-not $env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR = Join-Path $buildRoot 'backend-target' }
    $env:TEMP = Join-Path $buildRoot 'tmp'
    $env:TMP = $env:TEMP
    New-Item -ItemType Directory -Path $env:TEMP -Force | Out-Null
    & cargo run --manifest-path (Join-Path $workspaceRoot 'Cargo.toml') --locked -p headless-cli '--' schema (Join-Path $sdkRoot 'schema\api-v1.json')
    if ($LASTEXITCODE -ne 0) { throw '协议生成失败。' }
    & py -3 (Join-Path $sdkRoot 'tools\generate_dart.py')
    if ($LASTEXITCODE -ne 0) { throw 'Dart 类型生成失败。' }
    $rustRoot = '\\?\' + (Join-Path $workspaceRoot 'crates\native')
    $rustOutput = Join-Path $rustRoot 'src\frb_generated.rs'
    # FRB 2.13 expects Windows output paths to use the same canonical prefix as rust_root.
    Push-Location $workspaceRoot
    try {
        & flutter_rust_bridge_codegen generate --rust-input crate::bridge --rust-root $rustRoot --rust-output $rustOutput --dart-output (Join-Path $sdkRoot 'dart\lib\src\native') --dart-root (Join-Path $sdkRoot 'dart') --no-web --no-dart-fix
        if ($LASTEXITCODE -ne 0) { throw '本机绑定生成失败。' }
        & cargo fmt --manifest-path (Join-Path $workspaceRoot 'Cargo.toml') --all
        if ($LASTEXITCODE -ne 0) { throw '本机绑定格式整理失败。' }
    } finally { Pop-Location }
} finally {
    $env:Path = $oldPath
    $env:CARGO_TARGET_DIR = $oldTarget
    $env:TEMP = $oldTemp
    $env:TMP = $oldTmp
    $env:CARGO_HOME = $oldCargoHome
}
