param([switch]$Release, [switch]$Verify, [string]$FlutterSdkPath)
$ErrorActionPreference = 'Stop'
$workspaceRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$buildRoot = if ($env:VELARIA_BUILD) { $env:VELARIA_BUILD } else {
    [IO.Path]::GetFullPath((Join-Path $workspaceRoot '..\VelariaBuild'))
}
$frontendBuild = if ($env:VELARIA_FRONTEND_BUILD) { $env:VELARIA_FRONTEND_BUILD } elseif (
    Test-Path -LiteralPath (Join-Path $workspaceRoot '.git') -PathType Leaf
) { Join-Path $buildRoot "worktrees\$([IO.Path]::GetFileName($workspaceRoot))\frontend" } else {
    Join-Path $buildRoot 'frontend'
}
$saved = @{}
foreach ($key in @('Path', 'CARGO_HOME', 'CARGO_TARGET_DIR', 'PUB_CACHE', 'TEMP', 'TMP',
    'VELARIA_NATIVE_LIBRARY', 'VELARIA_DATA_DIR', 'VELARIA_WEBVIEW2_SDK_DIR')) {
    $saved[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
}
function Invoke-Checked([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program 执行失败（$LASTEXITCODE）。" }
}
function Copy-SourceTree([string]$Source, [string]$Destination) {
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    foreach ($entry in Get-ChildItem -LiteralPath $Source -Force) {
        if ($entry.Name -in @('build', '.dart_tool', 'ephemeral', '.git', '.pub', '.pub-cache',
            '.flutter-plugins-dependencies', 'coverage') -or
            ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
        $target = Join-Path $Destination $entry.Name
        if ($entry.PSIsContainer) { Copy-SourceTree $entry.FullName $target }
        else { Copy-Item -LiteralPath $entry.FullName -Destination $target }
    }
}
try {
    if (-not $FlutterSdkPath) { $FlutterSdkPath = Join-Path $buildRoot 'frontend\flutter' }
    if (Test-Path -LiteralPath (Join-Path $FlutterSdkPath 'bin\flutter.bat')) {
        $env:Path = (Join-Path $FlutterSdkPath 'bin') + ';' + $env:Path
    } else {
        $FlutterSdkPath = Split-Path (Split-Path (Get-Command flutter.bat -ErrorAction Stop).Source)
    }
    $env:Path = (Join-Path $env:USERPROFILE '.cargo\bin') + ';' + $env:Path
    if (-not $env:CARGO_HOME) { $env:CARGO_HOME = Join-Path $buildRoot 'cargo' }
    $env:CARGO_TARGET_DIR = Join-Path $frontendBuild 'target'
    $env:PUB_CACHE = Join-Path $buildRoot 'pub-cache'
    $env:TEMP = Join-Path $frontendBuild 'tmp'
    $env:TMP = $env:TEMP
    New-Item -ItemType Directory -Path $env:TEMP -Force | Out-Null
    $sdkVersion = '1.0.3179.45'
    $packages = Join-Path $buildRoot 'windows\nuget'
    Invoke-Checked nuget @('install', 'Microsoft.Web.WebView2', '-Version', $sdkVersion,
        '-Source', 'https://api.nuget.org/v3/index.json', '-OutputDirectory', $packages,
        '-NonInteractive', '-DirectDownload')
    $env:VELARIA_WEBVIEW2_SDK_DIR = Join-Path $packages "Microsoft.Web.WebView2.$sdkVersion"
    $profile = if ($Release) { 'release' } else { 'debug' }
    $cargoArgs = @('build', '--locked', '--target', 'x86_64-pc-windows-msvc',
        '-p', 'native-adapter', '-p', 'headless-cli')
    if ($Release) { $cargoArgs += '--release' }
    Push-Location $workspaceRoot
    try {
        if ($Release) {
            # Offline license collection reads the locked workspace dependency graph.
            Invoke-Checked cargo @('fetch', '--locked', '--target', 'x86_64-pc-windows-msvc')
        }
        Invoke-Checked cargo $cargoArgs
    } finally { Pop-Location }
    $rust = Join-Path $env:CARGO_TARGET_DIR "x86_64-pc-windows-msvc\$profile"
    $env:VELARIA_NATIVE_LIBRARY = Join-Path $rust 'native_adapter.dll'
    $run = Join-Path $frontendBuild ('windows-build\' + [Guid]::NewGuid().ToString('N'))
    $appRoot = Join-Path $run 'app'
    Copy-SourceTree (Join-Path $workspaceRoot 'app') $appRoot
    Copy-SourceTree (Join-Path $workspaceRoot 'sdk\dart') (Join-Path $run 'sdk\dart')
    Copy-SourceTree (Join-Path $workspaceRoot 'samples') (Join-Path $run 'samples')
    $env:VELARIA_DATA_DIR = Join-Path $run 'data'
    Push-Location $appRoot
    try {
        Invoke-Checked flutter @('pub', 'get', '--enforce-lockfile')
        Invoke-Checked flutter @('build', 'windows', "--$profile")
        $bundle = Join-Path $appRoot "build\windows\x64\runner\$profile"
        if ($Release) {
            $receipt = Join-Path $run 'archive-path.txt'
            Invoke-Checked python @('-B', (Join-Path $PSScriptRoot 'package_windows.py'), 'pack', '--workspace', $workspaceRoot,
                '--bundle', $bundle, '--rust', $rust, '--flutter', $FlutterSdkPath,
                '--output', (Join-Path $frontendBuild 'releases'), '--receipt', $receipt)
            $archive = [IO.File]::ReadAllText($receipt)
            Write-Output "Windows ZIP: $archive"
            if ($Verify) {
                Invoke-Checked python @('-B', (Join-Path $PSScriptRoot 'verify_windows_bundle.py'), $archive, '--output', (Join-Path $run 'verification'))
            }
        }
        if ($Verify) {
            Invoke-Checked flutter @('analyze')
            Invoke-Checked flutter @('test')
            Invoke-Checked flutter @('test', 'integration_test/flow_01_library_test.dart', '-d', 'windows')
        }
    } finally { Pop-Location }
    Write-Output "构建与验证目录：$run"
    Write-Output "应用：$bundle\velaria.exe"
} finally {
    foreach ($key in $saved.Keys) {
        [Environment]::SetEnvironmentVariable($key, $saved[$key], 'Process')
    }
}
