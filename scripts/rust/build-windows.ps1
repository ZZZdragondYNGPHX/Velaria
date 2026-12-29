param([switch]$Release, [switch]$Verify, [string]$DartSdkPath)
$ErrorActionPreference = 'Stop'
$workspaceRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$buildRoot = if ($env:VELARIA_BUILD) { $env:VELARIA_BUILD } else { [IO.Path]::GetFullPath((Join-Path $workspaceRoot '..\VelariaBuild')) }
$savedEnvironment = @{}
foreach ($name in @('Path', 'CARGO_HOME', 'CARGO_TARGET_DIR', 'PUB_CACHE', 'TEMP', 'TMP', 'VELARIA_NATIVE_LIBRARY')) {
    $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}
try {
    $env:Path = (Join-Path $env:USERPROFILE '.cargo\bin') + ';' + $env:Path
    if (-not $env:CARGO_HOME) { $env:CARGO_HOME = Join-Path $buildRoot 'cargo' }
    if (-not $env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR = Join-Path $buildRoot 'backend-target' }
    if (-not $env:PUB_CACHE) { $env:PUB_CACHE = Join-Path $buildRoot 'pub-cache' }
    $env:TEMP = Join-Path $buildRoot 'tmp'
    $env:TMP = $env:TEMP
    New-Item -ItemType Directory -Path $env:TEMP -Force | Out-Null
    $configuration = if ($Release) { 'release' } else { 'debug' }
    $buildArguments = @('build', '--locked', '-p', 'headless-cli', '-p', 'native-adapter')
    if ($Release) { $buildArguments += '--release' }
    Push-Location $workspaceRoot
    try {
        & cargo @buildArguments
        if ($LASTEXITCODE -ne 0) { throw 'Windows 后端构建未完成。' }
        $env:VELARIA_NATIVE_LIBRARY = Join-Path $env:CARGO_TARGET_DIR "$configuration\native_adapter.dll"
        if ($Verify) {
            & cargo test --workspace --locked
            if ($LASTEXITCODE -ne 0) { throw 'Rust 验证未通过。' }
            if (-not $DartSdkPath) { $DartSdkPath = Join-Path $buildRoot 'dart-sdk' }
            if (Test-Path -LiteralPath (Join-Path $DartSdkPath 'bin\dart.exe')) {
                $env:Path = (Join-Path $DartSdkPath 'bin') + ';' + $env:Path
            }
            $sdkSource = Join-Path $workspaceRoot 'sdk\dart'
            $sdkCheck = Join-Path $env:TEMP ('dart-sdk-check-' + [Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $sdkCheck | Out-Null
            Get-ChildItem -LiteralPath $sdkSource | Copy-Item -Destination $sdkCheck -Recurse
            Write-Output "SDK 验证目录 $sdkCheck"
            Push-Location $sdkCheck
            try {
                & dart pub get --enforce-lockfile
                if ($LASTEXITCODE -ne 0) { throw 'Dart 依赖准备未完成。' }
                & dart analyze
                if ($LASTEXITCODE -ne 0) { throw 'Dart 分析未通过。' }
                & dart test --reporter expanded
                if ($LASTEXITCODE -ne 0) { throw 'Dart 本机验证未通过。' }
            } finally { Pop-Location }
        }
        Write-Output "CLI $(Join-Path $env:CARGO_TARGET_DIR "$configuration\story-cli.exe")"
        Write-Output "DLL $env:VELARIA_NATIVE_LIBRARY"
    } finally { Pop-Location }
} finally {
    foreach ($name in $savedEnvironment.Keys) {
        [Environment]::SetEnvironmentVariable($name, $savedEnvironment[$name], 'Process')
    }
}
