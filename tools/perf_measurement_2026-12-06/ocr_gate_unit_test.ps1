param([string]$Script)
# Unit test of v7.0.24c change C (OCR change detection in scanTimer). Extracts the REAL OcrFrameGate helper, Invoke-OcrScanResult,
# Write-OcrGateSummary and the real scanTimer tick scriptblock from the script and drives them with fake frames, a fake Tesseract process,
# a fake clock and fake OBS/UI calls.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
$txt = [IO.File]::ReadAllText($Script)

# ---- the compiled helper, exactly as in the script ----
$a = $txt.IndexOf('# --- BEGIN OcrFrameGate ---'); $b = $txt.IndexOf('# --- END OcrFrameGate ---')
if ($a -lt 0 -or $b -lt $a) { throw 'OcrFrameGate block not found' }
Invoke-Expression $txt.Substring($a, $b - $a)

# ---- functions and the tick scriptblock by AST ----
$tok = $null; $err = $null
$ast = [System.Management.Automation.Language.Parser]::ParseInput($txt, [ref]$tok, [ref]$err)
foreach ($fn in 'Invoke-OcrScanResult', 'Write-OcrGateSummary', 'New-OcrTempPngPath') {
    $d = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fn }, $true)
    if (-not $d) { if ($fn -eq 'New-OcrTempPngPath') { continue }; throw "function $fn not found" }
    . ([scriptblock]::Create($d.Extent.Text))
}
$call = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Member.Value -eq 'Add_Tick' -and $n.Expression.Extent.Text -eq '$scanTimer' }, $true)
if (-not $call) { throw 'scanTimer Add_Tick not found' }
$tick = [scriptblock]::Create($call.Arguments[0].Extent.Text.Trim().TrimStart('{').TrimEnd('}'))

# ---- fakes ----
$script:clock = [datetime]'2026-12-07 22:00:00'
function Get-Date { param($Format) if ($Format) { return $script:clock.ToString($Format) }; return $script:clock }
$script:logs = New-Object System.Collections.Generic.List[string]
function Log($m) { $script:logs.Add([string]$m) }
function Write-ThrottledLog($k, $m, $s) { }
$script:health = New-Object System.Collections.Generic.List[bool]
function Set-OcrHealth([bool]$w) { $script:health.Add($w) }
$script:chips = New-Object System.Collections.Generic.List[string]
function Set-Chip($v) { $script:chips.Add([string]$v) }
$script:tooltips = 0
function Update-JwlOcrTooltip { $script:tooltips++ }
function Get-CameraScene { 'Speaker' }
$script:switches = New-Object System.Collections.Generic.List[string]
function Switch-ProgramScene($s) { $script:switches.Add([string]$s); return $true }
function ConvertTo-BinaryImage($bmp) { return $bmp.Clone() }
$script:frameQueue = New-Object System.Collections.Generic.Queue[object]
$script:roiCalls = 0
function Get-ROI { $script:roiCalls++; $f = $script:frameQueue.Dequeue(); if ($null -eq $f) { return $null }; return (New-Frame $f) }
# a 12x8 frame; the argument is a colour index plus optional size/pixel tweak
function New-Frame($f) {
    $w = 12; $h = 8; if ($f.W) { $w = $f.W }; if ($f.H) { $h = $f.H }
    $bm = New-Object System.Drawing.Bitmap $w, $h
    $col = [System.Drawing.Color]::FromArgb(255, [int]$f.C, 40, 60)
    for ($y = 0; $y -lt $h; $y++) { for ($x = 0; $x -lt $w; $x++) { $bm.SetPixel($x, $y, $col) } }
    if ($null -ne $f.Px) { $bm.SetPixel(3, 3, [System.Drawing.Color]::FromArgb(255, 1, 2, 3)) }
    return $bm
}
# fake Tesseract process: launches are counted, the output file is written when Start() runs
$script:launches = 0; $script:procText = '5:3.'; $script:procExit = 0; $script:procWritesFile = $true; $script:procRunning = $false
function New-Object {
    if ($args[0] -is [string] -and $args[0] -eq 'System.Diagnostics.ProcessStartInfo') { return [pscustomobject]@{ FileName = ''; Arguments = ''; UseShellExecute = $true; CreateNoWindow = $false } }
    if ($args[0] -is [string] -and $args[0] -eq 'System.Diagnostics.Process') {
        $p = [pscustomobject]@{ StartInfo = $null; HasExitedValue = $false; ExitCode = 0 }
        $p | Add-Member -MemberType ScriptMethod -Name Start -Value {
            $script:launches++
            $m = [regex]::Matches($this.StartInfo.Arguments, '"([^"]*)"'); $outBase = $m[1].Groups[1].Value
            if ($script:procWritesFile) { [IO.File]::WriteAllText($outBase + '.txt', $script:procText) }
            $this.ExitCode = $script:procExit
            $this.HasExitedValue = (-not $script:procRunning)
            return $true
        }
        $p | Add-Member -MemberType ScriptProperty -Name HasExited -Value { $this.HasExitedValue }
        $p | Add-Member -MemberType ScriptMethod -Name Dispose -Value { }
        return $p
    }
    Microsoft.PowerShell.Utility\New-Object @args
}
$script:pass = 0; $script:fail = 0
$script:ownLeftovers = New-Object System.Collections.Generic.List[string]   # pictures / outputs of passes this test's scenarios left unfinished (removed at the end)
function Check($name, $cond) { if ($cond) { $script:pass++; "  PASS  $name" } else { $script:fail++; "  FAIL  $name" } }
function Reset-State {
    if ($script:_ocrPngTmp) { $script:ownLeftovers.Add([string]$script:_ocrPngTmp) }
    if ($script:_ocrOutBase) { $script:ownLeftovers.Add([string]$script:_ocrOutBase) }
    $script:clock = [datetime]'2026-12-07 22:00:00'; $script:logs.Clear(); $script:health.Clear(); $script:chips.Clear(); $script:switches.Clear(); $script:tooltips = 0
    $script:frameQueue.Clear(); $script:roiCalls = 0; $script:launches = 0
    $script:procText = '5:3.'; $script:procExit = 0; $script:procWritesFile = $true; $script:procRunning = $false
    $script:running = $true; $script:_ftbActive = $false
    $script:Cfg = [pscustomobject]@{ ROI = [pscustomobject]@{ TL = 1; BR = 2 }; Tesseract = "$env:ComSpec"; Keyword = '5:3'; OBS = [pscustomobject]@{ SceneMed = 'Media' } }
    $script:sbLeft = [pscustomobject]@{ Text = '' }
    $script:ConfirmHits = 1; $script:MinSwitchMs = 1000
    $script:_lastHit = $null; $script:_stableCount = 0; $script:_lastSwitch = $script:clock; $script:_lastOcrText = $null
    $script:_lastProgramScene = 'Speaker'; $script:_preMediaScene = $null
    $script:_ocrProc = $null; $script:_ocrPngTmp = $null; $script:_ocrOutBase = $null
    $script:_ocrGateText = $null; $script:_ocrGateTicks = 0; $script:_ocrGateSkipped = 0; $script:_ocrGateSince = $script:clock
    [OcrFrameGate]::Reset()
}
function Tick([int]$n = 1) { for ($i = 0; $i -lt $n; $i++) { $script:clock = $script:clock.AddMilliseconds(300); & $tick } }
function Feed($list) { foreach ($f in $list) { $script:frameQueue.Enqueue($f) } }
$A = @{ C = 10 }; $B = @{ C = 200 }

'== H1 helper: identical / different / uncertain'
[OcrFrameGate]::Reset()
$f1 = New-Frame $A; $f2 = New-Frame $A; $f3 = New-Frame @{ C = 10; Px = 1 }; $f4 = New-Frame @{ C = 10; W = 20 }
Check 'no reference yet -> -1' ([OcrFrameGate]::Check($f1) -eq -1)
Check 'Hold works' ([OcrFrameGate]::Hold($f1))
Check 'held but not committed is still no reference -> -1' ([OcrFrameGate]::Check($f2) -eq -1)
Check 'Commit gives a reference' ([OcrFrameGate]::Commit() -and [OcrFrameGate]::HasReference)
Check 'identical frame -> 1' ([OcrFrameGate]::Check($f2) -eq 1)
Check 'one pixel different -> 0' ([OcrFrameGate]::Check($f3) -eq 0)
Check 'other size -> -1 (uncertain)' ([OcrFrameGate]::Check($f4) -eq -1)
Check 'null bitmap -> -1' ([OcrFrameGate]::Check($null) -eq -1)
$dead = New-Frame $A; $dead.Dispose()
Check 'disposed bitmap -> -1, no exception' ([OcrFrameGate]::Check($dead) -eq -1)
Check 'Hold of a disposed bitmap fails cleanly' (-not [OcrFrameGate]::Hold($dead))
Check 'Commit without a held frame drops the reference' ((-not [OcrFrameGate]::Commit()) -and (-not [OcrFrameGate]::HasReference))
Check 'after Reset -1' (([OcrFrameGate]::Reset()) -eq $null -and [OcrFrameGate]::Check($f2) -eq -1)
[OcrFrameGate]::Hold($f1) | Out-Null; [void][OcrFrameGate]::Commit()
$sw = [System.Diagnostics.Stopwatch]::StartNew(); for ($i = 0; $i -lt 500; $i++) { [void][OcrFrameGate]::Check($f2) }; $per = $sw.Elapsed.TotalMilliseconds / 500
Check ("compare is fast ({0:N3} ms per call on a 12x8 frame)" -f $per) ($per -lt 0.5)
foreach ($x in $f1, $f2, $f3, $f4) { $x.Dispose() }

'== S1 static picture: one Tesseract launch, then no process; the decision still runs every tick with the stored text'
Reset-State; Feed @($A, $A, $A, $A, $A, $A, $A, $A, $A, $A)
Tick 10
Check 'exactly 1 Tesseract launch in 10 ticks' ($script:launches -eq 1)
Check 'first pass collected on tick 2 (cycle as before)' ($script:health.Count -ge 1)
Check 'picture captured and compared on every start tick (ROI read 9 times: tick 1 + ticks 3-10)' ($script:roiCalls -eq 9)
Check 'the stored result keeps being judged: scene switch attempts continue (1 s MinSwitchMs)' ($script:switches.Count -ge 2)
Check 'all switch attempts target a scene (hit: back to the camera scene / Speaker)' (@($script:switches | ? { $_ -ne 'Speaker' }).Count -eq 0)
Check 'tooltip refreshed only for the real pass' ($script:tooltips -eq 1)
Check 'chip drawn once, not on every unchanged tick' ($script:chips.Count -eq 1)
Check 'OCR health updated only by the real pass' ($script:health.Count -eq 1)

'== S2 a change launches Tesseract in that very tick'
Reset-State; Feed @($A, $A, $A, $B, $B, $B)
Tick 4; $before = $script:launches
Tick 1; $afterChange = $script:launches
Check 'static so far: 1 launch' ($before -eq 1)
Check 'the changed frame started Tesseract in the same tick' ($afterChange -eq 2)
Tick 2
Check 'then static again: no further launches' ($script:launches -eq 2)

'== S3 a failed Tesseract run is never remembered'
Reset-State; $script:procWritesFile = $false; Feed @($A, $A, $A, $A, $A, $A)
Tick 4
Check 'no output file -> relaunched on every start tick (2 launches in 4 ticks)' ($script:launches -eq 2)
Reset-State; $script:procExit = 1; Feed @($A, $A, $A, $A)
Tick 4
Check 'exit code 1 -> not remembered either (2 launches in 4 ticks)' ($script:launches -eq 2)
Reset-State; $script:procExit = 0; $script:procWritesFile = $true; Feed @($A, $A, $A, $A, $A, $A)
Tick 6
Check 'after a clean run it is remembered (1 launch in 6 ticks)' ($script:launches -eq 1)

'== S4 uncertain comparison (other region size) runs OCR'
Reset-State; Feed @($A, $A, @{ C = 10; W = 20 }, @{ C = 10; W = 20 }, @{ C = 10; W = 20 })
Tick 5
Check 'size change -> a new real pass, then static again (2 launches)' ($script:launches -eq 2)

'== S5 Auto Toggle restart forgets the reference'
Reset-State; Feed @($A, $A, $A, $A, $A, $A)
Tick 3
[OcrFrameGate]::Reset(); $script:_ocrGateText = $null; $script:_lastHit = $null     # what Start-AutoToggle does
Tick 1
Check 'first tick after a restart launches a real pass' ($script:launches -eq 2)

'== S6 a keyword change applies to the stored text without a new OCR'
Reset-State; Feed @($A, $A, $A, $A, $A, $A, $A, $A)
Tick 4; $script:Cfg.Keyword = '9:9'; $l0 = $script:launches; $script:chips.Clear(); $script:switches.Clear()
Tick 4
Check 'no new Tesseract run' ($script:launches -eq $l0)
Check 'chip redrawn as Absent when the hit turned into a miss' ($script:chips -contains 'Absent')
Check 'the miss leads to the Media scene' ($script:switches -contains 'Media')

'== S7 a picture that keeps changing behaves exactly as before (start, collect, start, collect)'
Reset-State; Feed @(@{ C = 1 }, @{ C = 2 }, @{ C = 3 }, @{ C = 4 }, @{ C = 5 }, @{ C = 6 }, @{ C = 7 }, @{ C = 8 }, @{ C = 9 }, @{ C = 11 })
Tick 10
Check '5 launches in 10 ticks (one pass per two ticks)' ($script:launches -eq 5)
Check 'ROI read on the start ticks only (5 times)' ($script:roiCalls -eq 5)

'== S8 capture failure keeps the old behaviour and drops the reference'
Reset-State; Feed @($A, $A, $null, $A)
Tick 4
Check 'null capture reported as before' ($script:sbLeft.Text -eq 'ROI invalid.' -and $script:health -contains $false)
$l = $script:launches; Tick 1
Check 'reference was dropped: next good frame launches Tesseract' ($script:launches -eq $l + 1)

'== S9 while Tesseract is still running nothing is captured'
Reset-State; $script:procRunning = $true; Feed @($A, $A, $A)
Tick 1; $r0 = $script:roiCalls; Tick 2
Check 'ROI not read while the process runs' ($script:roiCalls -eq $r0)
Check 'only one process was started' ($script:launches -eq 1)

'== S10 summary line every 5 minutes'
Reset-State; Feed @($A, $A, $A, $A)
Tick 4; $script:clock = $script:clock.AddMinutes(5); Feed @($A); Tick 1
Check 'summary logged' (($script:logs -join "`n") -match 'OCR change detection: \d+ scans in the last 5 min, \d+ unchanged')

'== S12 no orphan temp files (the old code left one empty tmp*.tmp behind per OCR pass)'
$tempDir = [System.IO.Path]::GetTempPath()
Reset-State; Feed @(@{ C = 1 }, @{ C = 2 }, @{ C = 3 }, @{ C = 4 }, @{ C = 5 }, @{ C = 6 }, @{ C = 7 }, @{ C = 8 }, @{ C = 9 }, @{ C = 11 })
# The picture of each pass is remembered (the scan keeps its path in $script:_ocrPngTmp from the start tick to the collect tick), so the checks
# below look at exactly these files and not at whole-folder counts, which other programs (the running app, scanners) can change at any moment.
$ownPics = New-Object System.Collections.Generic.List[string]
for ($i = 0; $i -lt 10; $i++) { Tick 1; if ($script:_ocrPngTmp -and -not $ownPics.Contains([string]$script:_ocrPngTmp)) { $ownPics.Add([string]$script:_ocrPngTmp) } }
if (Get-Command New-OcrTempPngPath -ErrorAction SilentlyContinue) {
    $p1 = New-OcrTempPngPath; $p2 = New-OcrTempPngPath
    Check 'helper gives unique jwlocr_*.png paths in %TEMP%' (($p1 -ne $p2) -and ($p1 -like (Join-Path $tempDir 'jwlocr_*.png')))
    Check 'helper creates nothing' ((-not (Test-Path $p1)) -and (-not (Test-Path $p2)))
    Check ('all {0} pictures of these passes were deleted when the passes were collected' -f $ownPics.Count) (($ownPics.Count -eq 5) -and (@($ownPics | Where-Object { Test-Path $_ }).Count -eq 0))
    Check 'the passes use jwlocr_*.png pictures in %TEMP% (the old code made tmp*.png)' (@($ownPics | Where-Object { $_ -notlike (Join-Path $tempDir 'jwlocr_*.png') }).Count -eq 0)
    Check 'no empty tmp*.tmp companion file was made for any of them (the old leak)' (@($ownPics | Where-Object { Test-Path ([IO.Path]::ChangeExtension($_, '.tmp')) }).Count -eq 0)
}
else { '  (script has the old temp-file code: skipped)' }
Check 'the script no longer calls GetTempFileName' ($txt -notmatch '\]::GetTempFileName')
# Remove only what this test's own scenarios left behind (a pass still "running" when its scenario ended), never other programs' files
if ($script:_ocrPngTmp) { $script:ownLeftovers.Add([string]$script:_ocrPngTmp) }
if ($script:_ocrOutBase) { $script:ownLeftovers.Add([string]$script:_ocrOutBase) }
foreach ($lf in @($script:ownLeftovers)) { Remove-Item $lf -ErrorAction SilentlyContinue }

'== S11 only the Auto Toggle OCR code knows the gate (hand-raise / Zoom status code is untouched)'
$users = @(); $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Extent.Text -match 'OcrFrameGate' }, $true) | % { $users += $_.Name }
Check ('functions that mention OcrFrameGate: ' + ($users -join ', ')) (@($users | ? { $_ -notin 'Start-AutoToggle', 'Write-OcrGateSummary', 'Invoke-OcrScanResult' }).Count -eq 0)
foreach ($n in 'Start-AutoHandScan', 'Start-ZoomStatusRunspace', 'Start-WaitingRoomRunspace', 'Start-AttendanceRunspace', 'Start-ParticipantsPanelRunspace') {
    $d = $ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n }, $true)
    if ($d) { Check "$n does not use the gate, Get-ROI or Tesseract" ($d.Extent.Text -notmatch 'OcrFrameGate|Get-ROI|tesseract') }
}

"`nRESULT: $script:pass passed, $script:fail failed"
if ($script:fail) { exit 1 }
