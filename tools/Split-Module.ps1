<#
.SYNOPSIS
  Moves one area of the main script (Zoom, Mixer) into its own module file (v7.1.0 split).

.DESCRIPTION
  Works on the syntax tree, so every moved function or variable assignment is copied as it is (with the comment lines directly above it) and
  nothing is edited. Only TOP-LEVEL functions whose names match the profile's function patterns, and top-level variable assignments whose names
  match its variable patterns and whose right-hand side needs nothing defined earlier in the main script, are moved. Neighbouring moved
  statements are moved together with the comments between them. The main script keeps one comment line per moved run and gets one dot-source
  line in its "MODULE IMPORTS" block (the block is created if there is none yet):

      . (Join-Path $PSScriptRoot 'Mixer\JWL-Mixer.ps1')

  Dot-sourcing keeps the module in the main script's scope, so every $script: variable and function works as before. Build.ps1 inlines the
  dot-sourced files before ps2exe compiles the app.
  Checks before anything is written: both files parse, the function names are exactly the original ones (no function lost or doubled), each moved
  function is character for character the same, and no statement that stays behind (before a moved assignment) touches a moved variable.

.EXAMPLE
  .\tools\Split-Module.ps1 -Profile Mixer -Source '.\JWL+OBS Assistant v7.1.0a.ps1' -OutMain '.\JWL+OBS Assistant v7.1.0b.ps1'
  .\tools\Split-Module.ps1 -Profile Mixer -Source ... -OutMain ... -DryRun     # only lists what would move
#>
param(
    [Parameter(Mandatory)][ValidateSet('Zoom', 'Mixer')][string]$Profile,
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][string]$OutMain,
    [string]$OutModule,
    [string]$SourceLabel,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

# --- what belongs to each area -----------------------------------------------------------------------------------------------------------------
$Profiles = @{
    Zoom  = @{
        Relative = 'Zoom\JWL-Zoom.ps1'
        Title    = 'Zoom module'
        What     = 'Everything the app does with Zoom: the Zoom helper adapter (ZoomHelper\JWL-ZoomHelper.ps1), the status read, the Participants / Polls / Attendance steps, Auto Hand Alert, Auto-Admit and the Zoom join.'
        Functions = @(
            '.*Zoom.*', '.*HandAlert.*', '.*HandScan.*', 'Start-AutoHandScan', 'Complete-AutoHandScan', 'Start-AutoHandAlertMonitor', 'Stop-AutoHandAlertMonitor', 'Stop-AutoHandScanRunspace',
            '.*WaitingRoom.*', '.*Admit.*', 'Start-PollsRunspace', 'Start-ParticipantsPanelRunspace', '.*Attendance.*'
        )
        Keep     = @('.*WebPresenter.*', '.*StartMenu.*', '^(Wait-ZoomStartupSettled|Get-ZoomStartupNote|Start-ZoomStartup|Set-ZoomStartupStep|Stop-ZoomStartup)$')
        Variables = @(
            '(?i)^\$script:_?zoom\w*', '(?i)^\$script:ZoomHelper\w*', '(?i)^\$script:_?autoHand\w*', '(?i)^\$script:_?hand(Alert|Scan|Mode|Force|Overlay|Schedule)\w*',
            '(?i)^\$script:HandOverlay\w*', '(?i)^\$script:_?waitingRoom\w*', '(?i)^\$script:_?admit\w*', '(?i)^\$script:_?attendance\w*', '(?i)^\$script:_?polls\w*',
            '(?i)^\$script:_?participants\w*', '(?i)^\$script:_?status(Shared|Async\w*|PS|Runspace|Scan\w*|Poll\w*|Next\w*|Last\w*|Miss\w*|Schedule)$',
            '(?i)^\$script:_?pollsActivated$', '(?i)^\$script:_?panelsPolls\w*'
        )
    }
    Mixer = @{
        Relative = 'Mixer\JWL-Mixer.ps1'
        Title    = 'Mixer module'
        What     = 'Everything the app does with the Behringer X-Air / XR mixer: finding it on the network, OSC send and receive, the meter stream, snapshots, faders, Auto Mode and ducking, and the mixer panel.'
        Functions = @(
            '.*Xr.*', '.*XAir.*', '.*Mixer.*', 'Read-Osc\w+', 'Sync-SnapPanelHighlight', 'Update-AutoModeFaderDisplay', 'Start-AutoMode', 'Stop-AutoMode',
            'ConvertTo-LinearFader', 'ConvertTo-Decibels', 'Start-AutoScanCheck', 'Start-AutoScanAsync', 'Test-MediaAudioActive', '.*Duck.*'
        )
        Keep     = @('.*WebPresenter.*', '.*Zoom.*', '.*StartMenu.*')
        Variables = @(
            '(?i)^\$script:_?xr\w*', '(?i)^\$script:_?mixer\w*', '(?i)^\$script:_?meter\w*', '(?i)^\$script:_?rawPkt\w*', '(?i)^\$script:_?duck\w*',
            '(?i)^\$script:_(storedPodiumFader|storedAllMicFaders|belowThresholdSince|aboveThresholdSince|lastMediaLevel)$',
            '(?i)^\$XR_\w+$'
        )
    }
}
$P = $Profiles[$Profile]
if (-not $OutModule) { $OutModule = Join-Path (Split-Path -Parent (Split-Path -Parent $PSCommandPath)) $P.Relative }
$rel = $P.Relative
if (-not $SourceLabel) { $SourceLabel = [IO.Path]::GetFileNameWithoutExtension($Source) -replace '^JWL\+OBS Assistant ', '' }

# --- read -------------------------------------------------------------------------------------------------------------------------------------
$utf8Bom = New-Object System.Text.UTF8Encoding $true
$text = [System.IO.File]::ReadAllText((Resolve-Path $Source).Path, [System.Text.Encoding]::UTF8)
$nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
$tokens = $null; $errs = $null
$ast = [System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$errs)
if ($errs.Count) { throw "The source does not parse: $($errs[0])" }
$statements = @($ast.EndBlock.Statements)
"Source: $($statements.Count) top-level statements, $($text.Length) characters"

function Test-Match([string]$name, [string[]]$patterns) {
    foreach ($p in $patterns) { if ($name -match "^(?:$p)$") { return $true } }
    return $false
}

# A moved assignment must not need anything defined earlier in the main script: no variable and no command outside of script blocks
# (apart from New-Object of a plain collection type). Script blocks are only evaluated later.
function Test-SelfContained($assign) {
    $rhs = $assign.Right
    $inBlock = { param($node) $p = $node.Parent; while ($p -and $p -ne $rhs) { if ($p -is [System.Management.Automation.Language.ScriptBlockExpressionAst]) { return $true }; $p = $p.Parent }; return $false }
    foreach ($v in $rhs.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] }, $true)) {
        if (& $inBlock $v) { continue }
        if ($v.VariablePath.UserPath -in @('true', 'false', 'null')) { continue }
        return $false
    }
    foreach ($c in $rhs.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)) {
        if (& $inBlock $c) { continue }
        if ($c.GetCommandName() -eq 'New-Object' -and $c.CommandElements.Count -ge 2 -and $c.CommandElements[1].Extent.Text -match '^System\.Collections') { continue }
        return $false
    }
    return $true
}

# --- decide ------------------------------------------------------------------------------------------------------------------------------------
$decision = @()
$notMoved = New-Object System.Collections.Generic.List[string]
foreach ($st in $statements) {
    $d = @{ Move = $false; Kind = ''; Name = '' }
    if ($st -is [System.Management.Automation.Language.FunctionDefinitionAst]) {
        $d.Kind = 'function'; $d.Name = $st.Name
        if ((Test-Match $st.Name $P.Functions) -and -not (Test-Match $st.Name $P.Keep)) { $d.Move = $true }
    }
    elseif ($st -is [System.Management.Automation.Language.AssignmentStatementAst] -and $st.Left -is [System.Management.Automation.Language.VariableExpressionAst]) {
        $vn = '$' + $st.Left.VariablePath.UserPath
        if (Test-Match $vn $P.Variables) {
            $d.Kind = 'variable'; $d.Name = $vn
            if (Test-SelfContained $st) { $d.Move = $true } else { $notMoved.Add("$vn (line $($st.Extent.StartLineNumber): needs something defined earlier, left in the main script)") }
        }
    }
    $decision += , $d
}

# --- runs of neighbouring moved statements -----------------------------------------------------------------------------------------------------
function Get-StartWithComments([int]$offset) {
    if ($offset -eq 0) { return 0 }
    $start = $text.LastIndexOf("`n", [Math]::Max(0, $offset - 1)) + 1
    while ($start -gt 0) {
        $prevEnd = $start - 1
        $prevStart = $text.LastIndexOf("`n", [Math]::Max(0, $prevEnd - 1)) + 1
        $line = $text.Substring($prevStart, $prevEnd - $prevStart).Trim()
        if ($line.StartsWith('#') -and -not $line.StartsWith('#requires') -and -not $line.StartsWith('# [moved to ')) { $start = $prevStart } else { break }
    }
    return $start
}
function Get-EndOfLine([int]$offset) {
    $nlPos = $text.IndexOf("`n", $offset)
    if ($nlPos -lt 0) { return $text.Length }
    return $nlPos + 1
}

$runs = New-Object System.Collections.Generic.List[object]
$i = 0
while ($i -lt $statements.Count) {
    if (-not $decision[$i].Move) { $i++; continue }
    $j = $i
    while ($j + 1 -lt $statements.Count -and $decision[$j + 1].Move) { $j++ }
    $start = Get-StartWithComments $statements[$i].Extent.StartOffset
    $end = Get-EndOfLine $statements[$j].Extent.EndOffset
    $names = @(for ($k = $i; $k -le $j; $k++) { $decision[$k].Name })
    $runs.Add(@{ Start = $start; End = $end; Names = $names; First = $i; Last = $j })
    $i = $j + 1
}
$nFun = @($decision | Where-Object { $_.Move -and $_.Kind -eq 'function' }).Count
$nVar = @($decision | Where-Object { $_.Move -and $_.Kind -eq 'variable' }).Count
"Profile $Profile : moving $($runs.Count) runs: $nFun functions, $nVar variable assignments"
for ($r = 1; $r -lt $runs.Count; $r++) { if ($runs[$r].Start -lt $runs[$r - 1].End) { throw "Runs overlap near offset $($runs[$r].Start)" } }

if ($DryRun) {
    "Functions that would move:"; $decision | Where-Object { $_.Move -and $_.Kind -eq 'function' } | ForEach-Object { "  $($_.Name)" }
    "Variables that would move:"; $decision | Where-Object { $_.Move -and $_.Kind -eq 'variable' } | ForEach-Object { "  $($_.Name)" }
    if ($notMoved.Count) { "Left in the main script on purpose:"; $notMoved | ForEach-Object { "  $_" } }
    return
}

# A statement that stays behind, in front of a moved assignment, must not use that variable: moving the assignment to the top of the script
# would change what it sees.
$movedVars = @{}
for ($k = 0; $k -lt $statements.Count; $k++) { if ($decision[$k].Move -and $decision[$k].Kind -eq 'variable') { $movedVars[$decision[$k].Name] = $k } }
$early = New-Object System.Collections.Generic.List[string]
for ($k = 0; $k -lt $statements.Count; $k++) {
    if ($decision[$k].Move) { continue }
    $stmt = $statements[$k]
    if ($stmt -is [System.Management.Automation.Language.FunctionDefinitionAst]) { continue }   # a function body only runs later
    foreach ($v in $stmt.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] }, $true)) {
        $nm = '$' + $v.VariablePath.UserPath
        if ($movedVars.ContainsKey($nm) -and $movedVars[$nm] -gt $k) {
            $inBlock = $false; $p = $v.Parent; while ($p -and $p -ne $stmt) { if ($p -is [System.Management.Automation.Language.ScriptBlockExpressionAst]) { $inBlock = $true; break }; $p = $p.Parent }
            if (-not $inBlock) { $early.Add("line $($stmt.Extent.StartLineNumber) uses $nm before its assignment moves up") }
        }
    }
}
if ($early.Count) { "WARNING: statements that stay behind use a moved variable before its original place:"; $early | Select-Object -Unique | ForEach-Object { "  $_" } }

# --- build the module ----------------------------------------------------------------------------------------------------------------------------
$sb = New-Object System.Text.StringBuilder
$head = @(
    '# =============================================================================',
    "# JWL Assistant - $($P.Title) (v7.1.0 split)",
    '# =============================================================================',
    "# $($P.What)",
    "# Loaded by the main script with  . (Join-Path `$PSScriptRoot '$rel')  so it runs in the main script's scope: every `$script: variable and",
    '# function works exactly as before. Build.ps1 inlines this file before ps2exe compiles the app. Generated from the main script by',
    '# tools\Split-Module.ps1 (code moved as it was, nothing edited). Do not rely on $PSScriptRoot / $MyInvocation in here: they describe this',
    '# file when it is loaded by the main script, not the main script itself.',
    '# ============================================================================='
)
[void]$sb.Append(($head -join $nl) + $nl + $nl)
foreach ($run in $runs) {
    $fromLine = ($text.Substring(0, $run.Start).Split("`n").Count)
    [void]$sb.Append("# ---- moved from the main script ($SourceLabel, line $fromLine): $($run.Names[0])$(if ($run.Names.Count -gt 1) { " ... $($run.Names[-1]) ($($run.Names.Count) items)" }) ----$nl")
    [void]$sb.Append($text.Substring($run.Start, $run.End - $run.Start).TrimEnd("`r", "`n") + $nl + $nl)
}
$moduleText = $sb.ToString()

# --- build the main script ---------------------------------------------------------------------------------------------------------------------
$main = New-Object System.Text.StringBuilder
$pos = 0
foreach ($run in $runs) {
    [void]$main.Append($text.Substring($pos, $run.Start - $pos))
    $label = if ($run.Names.Count -eq 1) { $run.Names[0] } else { "$($run.Names[0]) ... $($run.Names[-1]) ($($run.Names.Count) items)" }
    [void]$main.Append("# [moved to $rel] $label$nl")
    $pos = $run.End
}
[void]$main.Append($text.Substring($pos))
$mainText = $main.ToString()

$endMarker = '# --- END MODULE IMPORTS ---'
$importLine = ". (Join-Path `$PSScriptRoot '$rel')"
$endAt = $mainText.IndexOf($endMarker)
if ($endAt -ge 0) {
    $mainText = $mainText.Insert($endAt, "# $($P.Title) (v7.1.0 split): $($P.What.Split('.')[0]).$nl$importLine$nl")
}
else {
    $banner = "# =============================$nl# == JWL Assistant v"
    $bannerAt = $mainText.IndexOf($banner)
    if ($bannerAt -lt 0) { throw 'Could not find the first version banner to put the module import in front of.' }
    $import = "# --- BEGIN MODULE IMPORTS (Build.ps1 inlines these before ps2exe compilation) ---$nl" +
    "# $($P.Title) (v7.1.0 split): $($P.What.Split('.')[0]).$nl$importLine$nl" +
    "# --- END MODULE IMPORTS ---$nl$nl"
    $mainText = $mainText.Insert($bannerAt, $import)
}

# --- checks --------------------------------------------------------------------------------------------------------------------------------------
function Get-TopFunctions([string]$code, [string]$label) {
    $e = $null; $t = $null
    $a = [System.Management.Automation.Language.Parser]::ParseInput($code, [ref]$t, [ref]$e)
    if ($e.Count) { throw "$label does not parse: $($e[0])" }
    $h = @{}
    foreach ($s in $a.EndBlock.Statements) { if ($s -is [System.Management.Automation.Language.FunctionDefinitionAst]) { $h[$s.Name] = $s.Extent.Text } }
    return $h
}
$orig = Get-TopFunctions $text 'the source'
$newMain = Get-TopFunctions $mainText 'the new main script'
$newMod = Get-TopFunctions $moduleText 'the module'
foreach ($n in $newMain.Keys) { if ($newMod.ContainsKey($n)) { throw "Function $n is in both files" } }
$union = @{}; foreach ($n in $newMain.Keys) { $union[$n] = $newMain[$n] }; foreach ($n in $newMod.Keys) { $union[$n] = $newMod[$n] }
if ($union.Count -ne $orig.Count) { throw "Function count differs: original $($orig.Count), now $($union.Count)" }
foreach ($n in $orig.Keys) {
    if (-not $union.ContainsKey($n)) { throw "Function $n was lost" }
    if ($union[$n] -ne $orig[$n]) { throw "Function $n changed" }
}
"Checks passed: $($orig.Count) functions, all present once and character for character the same ($($newMod.Count) in the module, $($newMain.Count) in the main script)"
if ($notMoved.Count) { "Left in the main script on purpose:"; $notMoved | ForEach-Object { "  $_" } }

# --- write ---------------------------------------------------------------------------------------------------------------------------------------
$moduleDir = Split-Path -Parent $OutModule
if ($moduleDir -and -not (Test-Path $moduleDir)) { New-Item -ItemType Directory -Force $moduleDir | Out-Null }
[System.IO.File]::WriteAllText($OutModule, $moduleText, $utf8Bom)
[System.IO.File]::WriteAllText($OutMain, $mainText, $utf8Bom)
"Written: $OutMain ($($mainText.Split("`n").Count) lines), $OutModule ($($moduleText.Split("`n").Count) lines)"
