param([string]$Script)
$ErrorActionPreference = 'Stop'
$txt = [IO.File]::ReadAllText($Script)
$tok = $null; $err = $null
$ast = [System.Management.Automation.Language.Parser]::ParseInput($txt, [ref]$tok, [ref]$err)
foreach ($fn in 'Test-ZoomMicChangeExplained', 'Add-ZoomHealthEvent', 'Get-ZoomHealthWarn', 'Register-ZoomKeyVerify', 'Switch-ZoomScanPause', 'Suspend-ZoomScans', 'Test-ZoomInputBusy') {
    $d = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fn }, $true)
    if (-not $d) { throw "function $fn not found" }
    . ([scriptblock]::Create($d.Extent.Text))
}
# controllable clock and logger
$script:clock = [datetime]'2026-12-07 18:00:00'
function Get-Date { param($Format) if ($Format) { return $script:clock.ToString($Format) }; return $script:clock }
$script:logs = New-Object System.Collections.Generic.List[string]
function Log($m) { $script:logs.Add(("[{0:HH:mm:ss}] {1}" -f $script:clock, $m)) }
function Write-ThrottledLog($k, $m, $s) { $script:logs.Add(("[{0:HH:mm:ss}] (throttled) {1}" -f $script:clock, $m)) }
$script:pass = 0; $script:fail = 0
function Check($name, $cond) { if ($cond) { $script:pass++; "  PASS  $name" } else { $script:fail++; "  FAIL  $name" } }

function Reset-State {
    $script:clock = [datetime]'2026-12-07 18:00:00'
    $script:_zoomHealthStart = $script:clock.AddMinutes(-40)
    $script:_zoomHealthEvents = New-Object System.Collections.Generic.List[object]
    $script:_zoomHealthWarn = $false
    $script:_zoomHealthLastSlow = [DateTime]::MinValue
    $script:_zoomMicExplainedSec = 30
    $script:_zoomLastKeySentAt = [DateTime]::MinValue
    $script:_lastManualToggleTime = $null
    $script:_zoomKeyVerify = $null
    $script:_zoomPollSeq = 0
    $script:_zoomManualPauseUntil = $null
    $script:_zoomInputBusyUntil = $null
    $script:_zoomScansStopped = $false
    $script:logs.Clear()
}
# the same decision the status poll makes for every mic change (see Start-ZoomStatusRunspace's completion handler)
function Mic-Flip { if (Test-ZoomMicChangeExplained) { 'explained' } else { Add-ZoomHealthEvent 'flap'; 'counted' } }
function At([int]$sec) { $script:clock = ([datetime]'2026-12-07 18:00:00').AddSeconds($sec) }

'== 1. last night: keys at +0, +61, +80 s, mic flips at +14, +19, +89, +104 s (all within 30 s of a key)'
Reset-State
$warnSeen = $false; $res = @()
At 0;   Register-ZoomKeyVerify 'Mic'
At 14;  $res += Mic-Flip; $warnSeen = $warnSeen -or (Get-ZoomHealthWarn)
At 19;  $res += Mic-Flip; $warnSeen = $warnSeen -or (Get-ZoomHealthWarn)
At 61;  Register-ZoomKeyVerify 'Mic'
At 80;  Register-ZoomKeyVerify 'Mic'   # the "sending it again" key
At 89;  $res += Mic-Flip; $warnSeen = $warnSeen -or (Get-ZoomHealthWarn)
At 104; $res += Mic-Flip; $warnSeen = $warnSeen -or (Get-ZoomHealthWarn)
Check 'all four flips judged explained' (($res -join ',') -eq 'explained,explained,explained,explained')
Check 'no warning raised' (-not $warnSeen)

'== 2. mic flips with NO key from the app (Zoom or someone else toggling) still raise the warning'
Reset-State
$res = @(); foreach ($t in 10, 30, 50, 70) { At $t; $res += Mic-Flip }
Check 'four flips counted' (($res -join ',') -eq 'counted,counted,counted,counted')
Check 'warning raised' (Get-ZoomHealthWarn)

'== 3. a flip 31 s after the key is counted; 30 s after is not'
Reset-State; At 0; Register-ZoomKeyVerify 'Mic'
At 30; $a = Mic-Flip
At 31; $b = Mic-Flip
Check '30 s -> explained' ($a -eq 'explained'); Check '31 s -> counted' ($b -eq 'counted')

'== 4. mic button click (sets the manual-toggle time) also explains a flip'
Reset-State; At 0; $script:_lastManualToggleTime = Get-Date
At 12; Check 'flip after a mic-button click is explained' ((Mic-Flip) -eq 'explained')

'== 5. slow-scan warning is unchanged'
Reset-State
foreach ($t in 0, 12, 25) { At $t; Add-ZoomHealthEvent 'slow' }
Check 'three slow scans raise the warning' (Get-ZoomHealthWarn)

'== 6. clicking the warning pauses scans; the pause ends early when the warning clears by itself'
Reset-State
foreach ($t in 0, 12, 25) { At $t; Add-ZoomHealthEvent 'slow' }
At 26; Check 'warning is on' (Get-ZoomHealthWarn)
At 30; Switch-ZoomScanPause
Check 'scans are paused after the click' (Test-ZoomInputBusy)
At 60; [void](Get-ZoomHealthWarn); Check 'still paused while the warning is on' (Test-ZoomInputBusy)
At 126; [void](Get-ZoomHealthWarn)   # the slow events are now older than 2 min
Check 'warning cleared' (-not $script:_zoomHealthWarn)
Check 'pause ended early (about 1 min 36 s before its 2 min were up)' (-not (Test-ZoomInputBusy) -and -not $script:_zoomManualPauseUntil)
Check 'the early end is logged' (($script:logs -join "`n") -match 'pause ended early')

'== 7. the pause is unchanged when the warning was never cleared by itself (runs its full 2 min)'
Reset-State
foreach ($t in 0, 12, 25) { At $t; Add-ZoomHealthEvent 'slow' }
At 30; Switch-ZoomScanPause
At 100; [void](Get-ZoomHealthWarn); Check 'still paused at +70 s' (Test-ZoomInputBusy)
At 151; Check 'pause over after 2 min' (-not (Test-ZoomInputBusy))

'== 8. a second click still resumes at once'
Reset-State
foreach ($t in 0, 12, 25) { At $t; Add-ZoomHealthEvent 'slow' }
At 30; Switch-ZoomScanPause; At 40; Switch-ZoomScanPause
Check 'resumed by the second click' (-not (Test-ZoomInputBusy))

"`nRESULT: $script:pass passed, $script:fail failed"
if ($script:fail) { exit 1 }
