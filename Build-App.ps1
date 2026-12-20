param(
    [string]$Version = '7.0.9',
    [string]$Source
)

$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $Source) { $Source = Join-Path $root "JWL+OBS Assistant v$Version new UI.ps1" }
$out = Join-Path $root "JWL+OBS Assistant v$Version.exe"
$icon = Join-Path $root 'Installer\jwl-assistant.ico'

if (-not (Test-Path $Source)) { throw "Source script not found: $Source" }
if (-not (Test-Path $icon)) { throw "Icon not found: $icon" }

# The Zoom helper ships next to the EXE (and the installer copies it from here): both files must be there and parse.
foreach ($helperFile in 'JWL-ZoomHelper.ps1', 'JWL-ZoomHelperClient.ps1') {
    $helperPath = Join-Path $root "ZoomHelper\$helperFile"
    if (-not (Test-Path $helperPath)) { throw "Zoom helper file not found: $helperPath (the app needs the ZoomHelper folder next to the EXE)" }
    $helperErrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($helperPath, [ref]$null, [ref]$helperErrors)
    if ($helperErrors -and $helperErrors.Count -gt 0) {
        $helperErrors | Select-Object -First 5 | ForEach-Object { Write-Host $_.ToString() -ForegroundColor Red }
        throw "$helperFile has $($helperErrors.Count) parse error(s) - not building."
    }
}
$helperVersion = (Select-String -Path (Join-Path $root 'ZoomHelper\JWL-ZoomHelper.ps1') -Pattern 'public const string Version = "([^"]+)"' | Select-Object -First 1)
if ($helperVersion) { Write-Host "Zoom helper v$($helperVersion.Matches[0].Groups[1].Value) found in ZoomHelper\ (it ships next to the EXE)" -ForegroundColor Cyan }

# Refuse to compile a script that does not parse.
$parseErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($Source, [ref]$null, [ref]$parseErrors)
if ($parseErrors -and $parseErrors.Count -gt 0) {
    $parseErrors | Select-Object -First 5 | ForEach-Object { Write-Host $_.ToString() -ForegroundColor Red }
    throw "Source script has $($parseErrors.Count) parse error(s) - not building."
}

Import-Module ps2exe

# The module files carry an index (tools\Update-Index.ps1): warn when it is out of date (a function added, renamed or moved)
try {
    & (Join-Path $root 'tools\Update-Index.ps1') -Check *>&1 | ForEach-Object { if ("$_" -match 'OUT OF DATE') { Write-Host "$_" -ForegroundColor Yellow } }
}
catch { Write-Host "Index check skipped: $($_.Exception.Message)" -ForegroundColor Yellow }

# A script split into modules (the "MODULE IMPORTS" block, v7.1.0) is flattened first: ps2exe compiles a single file, so Build.ps1 writes the
# main script with the module files inlined to dist\ and that file is compiled. A single-file script is compiled as it is.
if ((Get-Content -LiteralPath $Source -Raw -Encoding UTF8) -match 'BEGIN MODULE IMPORTS') {
    $flat = Join-Path $root ('dist\' + (Split-Path $Source -Leaf))
    & (Join-Path $root 'Build.ps1') -SourceScript $Source -OutputPath $flat
    if (-not (Test-Path $flat)) { throw "Build.ps1 did not write $flat" }
    $Source = $flat
}

# The EXE file version must be numeric: a letter suffix (7.0.5b) becomes the 4th part (a=1, b=2, ...).
$fileVersion = '0.0.0.0'
if ($Version -match '^(\d+)\.(\d+)\.(\d+)([a-zA-Z]?)$') {
    $letterNo = if ($Matches[4]) { [int][char]$Matches[4].ToLower() - [int][char]'a' + 1 } else { 0 }
    $fileVersion = "$($Matches[1]).$($Matches[2]).$($Matches[3]).$letterNo"
}

$params = @{
    inputFile  = $Source
    outputFile = $out
    iconFile   = $icon
    x64        = $true
    sta        = $true
    noConsole  = $true
    title      = 'JWL Assistant'
    product    = 'JWL Assistant'
    company    = 'mvpapen'
    copyright  = 'Copyright (c) 2026 Michel von Papen'
    version    = $fileVersion
}

Invoke-ps2exe @params
Write-Host "EXE built -> $out" -ForegroundColor Green
