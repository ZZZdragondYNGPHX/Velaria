[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Position = 0, ValueFromRemainingArguments = $true)][string[]]$CliArguments,
    [Parameter(ValueFromPipeline = $true)][AllowEmptyString()][string]$InputLine
)
begin {
    $pipedLines = [Collections.Generic.List[string]]::new()
}
process {
    if ($PSBoundParameters.ContainsKey('InputLine')) { $pipedLines.Add($InputLine) }
}
end {
    $ErrorActionPreference = 'Stop'
    $workspaceRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $cargo = Get-Command cargo -ErrorAction SilentlyContinue
    if ($cargo) { $cargoPath = $cargo.Source }
    else { $cargoPath = Join-Path $env:USERPROFILE '.cargo\bin\cargo.exe' }
    if (-not (Test-Path -LiteralPath $cargoPath)) { throw '请先安装 rust-toolchain.toml 指定的 Rust 工具链。' }
    $targetDirectory = $env:CARGO_TARGET_DIR
    $buildRoot = if ($env:VELARIA_BUILD) { $env:VELARIA_BUILD } else { [IO.Path]::GetFullPath((Join-Path $workspaceRoot '..\VelariaBuild')) }
    if (-not $targetDirectory) { $targetDirectory = Join-Path $buildRoot 'backend-target' }
    $oldTemp = $env:TEMP
    $oldTmp = $env:TMP
    $oldCargoHome = $env:CARGO_HOME
    try {
        if (-not $env:CARGO_HOME) { $env:CARGO_HOME = Join-Path $buildRoot 'cargo' }
        $env:TEMP = Join-Path $buildRoot 'tmp'
        $env:TMP = $env:TEMP
        New-Item -ItemType Directory -Path $env:TEMP -Force | Out-Null
        $cargoArguments = @('run', '--manifest-path', (Join-Path $workspaceRoot 'Cargo.toml'), '--locked', '--target-dir', $targetDirectory, '-p', 'headless-cli', '--') + $CliArguments
        if ($pipedLines.Count -gt 0) {
            $pipedLines | & $cargoPath @cargoArguments
        } else {
            & $cargoPath @cargoArguments
        }
        $resultCode = $LASTEXITCODE
    } finally {
        $env:TEMP = $oldTemp
        $env:TMP = $oldTmp
        $env:CARGO_HOME = $oldCargoHome
    }
    exit $resultCode
}
