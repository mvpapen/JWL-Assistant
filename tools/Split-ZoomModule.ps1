<#
.SYNOPSIS
  Moves the Zoom code out of the main script into Zoom\JWL-Zoom.ps1 (v7.1.0 split, stage 1).

.DESCRIPTION
  Works on the syntax tree, so every moved function or variable assignment is copied as it is (with the comment lines directly above it) and
  nothing is edited. Only TOP-LEVEL functions whose names match $FunctionPatterns, and top-level $script: assignments whose names match
  $VariablePatterns and whose right-hand side does not need anything defined earlier in the main script, are moved. Runs of neighbouring moved
  statements are moved together with the comments between them. The main script gets one line per moved run and a block that loads the module:

      # --- BEGIN MODULE IMPORTS (Build.ps1 inlines these before ps2exe compilation) ---
      . (Join-Path $PSScriptRoot 'Zoom\JWL-Zoom.ps1')
      # --- END MODULE IMPORTS ---

  Dot-sourcing keeps the module in the main script's scope, so every $script: variable and function works as before.
  Checks before anything is written: both files parse, the function names are exactly the original ones (no function lost or doubled), and each
  moved function is character for character the same.

.EXAMPLE
  .\tools\Split-ZoomModule.ps1 -Source '.\JWL+OBS Assistant v7.0.27p.ps1' -OutMain '.\JWL+OBS Assistant v7.1.0a.ps1' -OutModule '.\Zoom\JWL-Zoom.ps1'
#>
param(
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][string]$OutMain,
    [Parameter(Mandatory)][string]$OutModule,
    [string]$ModuleRelativePath = 'Zoom\JWL-Zoom.ps1',
    [switch]$Report
)

$ErrorActionPreference = 'Stop'

# --- what is Zoom -----------------------------------------------------------------------------------------------------------------------------
# Function names (regular expressions, matched against the whole name). The first matching "keep" wins over an include pattern.
$FunctionPatterns = @(
    '.*Zoom.*',                                   # every Zoom function ...
    '.*HandAlert.*', '.*HandScan.*', 'Start-AutoHandScan', 'Complete-AutoHandScan', 'Start-AutoHandAlertMonitor', 'Stop-AutoHandAlertMonitor', 'Stop-AutoHandScanRunspace',
    '.*WaitingRoom.*', '.*Admit.*',
    'Start-PollsRunspace', 'Start-ParticipantsPanelRunspace', '.*Attendance.*'
)
$KeepInMain = @(
    '.*WebPresenter.*',                           # the Web Presenter's own page zoom
    '.*StartMenu.*',                              # the Start menu (it only calls into Zoom)
    '^(Wait-ZoomStartupSettled|Get-ZoomStartupNote|Start-ZoomStartup|Set-ZoomStartupStep|Stop-ZoomStartup)$'   # the Start menu's Zoom progress steps
)
# $script: variables that belong to Zoom (state, timers, runspaces, script blocks)
$VariablePatterns = @(
    '(?i)^\$script:_?zoom\w*', '(?i)^\$script:ZoomHelper\w*', '(?i)^\$script:_?autoHand\w*', '(?i)^\$script:_?hand(Alert|Scan|Mode|Force|Overlay|Schedule)\w*',
    '(?i)^\$script:HandOverlay\w*', '(?i)^\$script:_?waitingRoom\w*', '(?i)^\$script:_?admit\w*', '(?i)^\$script:_?attendance\w*', '(?i)^\$script:_?polls\w*',
    '(?i)^\$script:_?participants\w*', '(?i)^\$script:_?status(Shared|Async\w*|PS|Runspace|Scan\w*|Poll\w*|Next\w*|Last\w*|Miss\w*|Schedule)$',
    '(?i)^\$script:_?pollsActivated$', '(?i)^\$script:_?panelsPolls\w*'
)
# Commands a moved assignment may call outside a script block (they are available at once, nothing from the main script is needed).
# Get-Date is NOT one of them: a value taken from the clock (e.g. $script:_zoomHealthStart, "seconds since the app started") must keep the moment
# it had before, not the moment the module is loaded.
$SafeCommands = @('New-Object')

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
# (apart from the safe ones). Script blocks are only evaluated later.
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
        # New-Object only for plain collection types: a WinForms / WPF type (a Timer, say) needs the assembly that the main script loads later
        if ($c.GetCommandName() -eq 'New-Object' -and $c.CommandElements.Count -ge 2 -and $c.CommandElements[1].Extent.Text -match '^System\.Collections') { continue }
        return $false
    }
    return $true
}

# --- decide ------------------------------------------------------------------------------------------------------------------------------------
$decision = @()   # per statement: @{ Move; Kind; Name }
$notMoved = New-Object System.Collections.Generic.List[string]
foreach ($st in $statements) {
    $d = @{ Move = $false; Kind = ''; Name = '' }
    if ($st -is [System.Management.Automation.Language.FunctionDefinitionAst]) {
        $d.Kind = 'function'; $d.Name = $st.Name
        if ((Test-Match $st.Name $FunctionPatterns) -and -not (Test-Match $st.Name $KeepInMain)) { $d.Move = $true }
    }
    elseif ($st -is [System.Management.Automation.Language.AssignmentStatementAst] -and $st.Left -is [System.Management.Automation.Language.VariableExpressionAst]) {
        $vn = '$' + $st.Left.VariablePath.UserPath
        if ($vn -match '^\$script:' -and (Test-Match $vn $VariablePatterns)) {
            $d.Kind = 'variable'; $d.Name = $vn
            if (Test-SelfContained $st) { $d.Move = $true } else { $notMoved.Add("$vn (needs something defined earlier, left in the main script)") }
        }
    }
    $decision += , $d
}

# --- runs of neighbouring moved statements -----------------------------------------------------------------------------------------------------
# Start of a statement including the comment lines directly above it (no blank line between)
function Get-StartWithComments([int]$offset) {
    $lineStart = $text.LastIndexOf("`n", [Math]::Max(0, $offset - 1)) + 1
    if ($offset -eq 0) { return 0 }
    $start = $lineStart
    while ($start -gt 0) {
        $prevEnd = $start - 1                                   # the newline before this line
        $prevStart = $text.LastIndexOf("`n", [Math]::Max(0, $prevEnd - 1)) + 1
        $line = $text.Substring($prevStart, $prevEnd - $prevStart).Trim()
        if ($line.StartsWith('#') -and -not $line.StartsWith('#requires')) { $start = $prevStart } else { break }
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
"Moving $($runs.Count) runs: $(@($decision | ? { $_.Move -and $_.Kind -eq 'function' }).Count) functions, $(@($decision | ? { $_.Move -and $_.Kind -eq 'variable' }).Count) variable assignments"

# Runs must not overlap (a leading comment block never reaches back into the previous statement)
for ($r = 1; $r -lt $runs.Count; $r++) { if ($runs[$r].Start -lt $runs[$r - 1].End) { throw "Runs overlap near offset $($runs[$r].Start)" } }

# --- build the module ----------------------------------------------------------------------------------------------------------------------------
$sb = New-Object System.Text.StringBuilder
$head = @(
    '# =============================================================================',
    '# JWL Assistant - Zoom module (v7.1.0 split, stage 1)',
    '# =============================================================================',
    '# Everything the app does with Zoom: the Zoom helper adapter (ZoomHelper\JWL-ZoomHelper.ps1), the status read, the Participants / Polls /',
    '# Attendance steps, Auto Hand Alert, Auto-Admit and the Zoom join. Loaded by the main script with',
    "#     . (Join-Path `$PSScriptRoot '$ModuleRelativePath')",
    '# so it runs in the main script''s scope: every $script: variable and function works exactly as before. Build.ps1 inlines this file',
    '# before ps2exe compiles the app. Generated from the main script by tools\Split-ZoomModule.ps1 (code moved as it was, nothing edited).',
    '# Do not rely on $PSScriptRoot / $MyInvocation in here: they describe this file, not the main script.',
    '# ============================================================================='
)
[void]$sb.Append(($head -join $nl) + $nl + $nl)
foreach ($run in $runs) {
    $fromLine = ($text.Substring(0, $run.Start).Split("`n").Count)
    [void]$sb.Append("# ---- moved from the main script (v7.0.27p, line $fromLine): $($run.Names[0])$(if ($run.Names.Count -gt 1) { " ... $($run.Names[-1]) ($($run.Names.Count) items)" }) ----$nl")
    [void]$sb.Append($text.Substring($run.Start, $run.End - $run.Start).TrimEnd("`r", "`n") + $nl + $nl)
}
$moduleText = $sb.ToString()

# --- build the main script ---------------------------------------------------------------------------------------------------------------------
$main = New-Object System.Text.StringBuilder
$pos = 0
foreach ($run in $runs) {
    [void]$main.Append($text.Substring($pos, $run.Start - $pos))
    $label = if ($run.Names.Count -eq 1) { $run.Names[0] } else { "$($run.Names[0]) ... $($run.Names[-1]) ($($run.Names.Count) items)" }
    [void]$main.Append("# [moved to $ModuleRelativePath] $label$nl")
    $pos = $run.End
}
[void]$main.Append($text.Substring($pos))
$mainText = $main.ToString()

# The import block goes in front of the first version banner (after the STA bootstrap and the single-instance guard)
$banner = "# =============================$nl# == JWL Assistant v"
$bannerAt = $mainText.IndexOf($banner)
if ($bannerAt -lt 0) { throw 'Could not find the first version banner to put the module import in front of.' }
$import = "# --- BEGIN MODULE IMPORTS (Build.ps1 inlines these before ps2exe compilation) ---$nl" +
"# Zoom (v7.1.0 split): everything the app does with Zoom lives in its own file, loaded into this script's scope$nl" +
". (Join-Path `$PSScriptRoot '$ModuleRelativePath')$nl" +
"# --- END MODULE IMPORTS ---$nl$nl"
$mainText = $mainText.Insert($bannerAt, $import)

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
$bad = [regex]::Matches($moduleText, '\$PSScriptRoot|\$MyInvocation|\$PSCommandPath') | ForEach-Object { $_.Value } | Select-Object -Unique
if ($bad) { "WARNING: the module mentions $($bad -join ', ') - check that these mean the main script" }
if ($notMoved.Count) { "Left in the main script on purpose:"; $notMoved | ForEach-Object { "  $_" } }

# --- write ---------------------------------------------------------------------------------------------------------------------------------------
$moduleDir = Split-Path -Parent $OutModule
if ($moduleDir -and -not (Test-Path $moduleDir)) { New-Item -ItemType Directory -Force $moduleDir | Out-Null }
[System.IO.File]::WriteAllText($OutModule, $moduleText, $utf8Bom)
[System.IO.File]::WriteAllText($OutMain, $mainText, $utf8Bom)
"Written: $OutMain ($($mainText.Split("`n").Count) lines), $OutModule ($($moduleText.Split("`n").Count) lines)"
if ($Report) {
    "Moved variables:"; $decision | ? { $_.Move -and $_.Kind -eq 'variable' } | % { "  $($_.Name)" }
}
