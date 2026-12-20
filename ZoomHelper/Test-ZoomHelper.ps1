<#
.SYNOPSIS
  Tests JWL-ZoomHelper.ps1 through JWL-ZoomHelperClient.ps1.

.DESCRIPTION
  Part 1 (always): protocol, error replies, text encoding, timeout and restart. Needs no Zoom meeting.
  Part 2 (with a Zoom meeting open and its Participants panel showing): the participants and raised-hands reads,
  the fast path and the recovery from a reset. Skipped tests say why.
  The poll-attendance test only reads: with the Polls panel closed it reports no votes (still a pass).

  -Watch reads the raised hands every -IntervalSec seconds until Ctrl+C, restarting the helper when the reader is unreadable.
#>
param(
    [switch]$Watch,
    [double]$IntervalSec = 1,
    [switch]$SkipLive
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'JWL-ZoomHelperClient.ps1')

$script:pass = 0; $script:fail = 0; $script:skip = 0
function Test-Case([string]$Name, [scriptblock]$Body) {
    $result = $null
    try { $result = & $Body } catch { $result = "exception: $($_.Exception.Message)" }
    if ($result -is [string] -and $result.StartsWith('SKIP')) { $script:skip++; Write-Host ("  SKIP  {0}  ({1})" -f $Name, $result.Substring(4).Trim(': ')) -ForegroundColor Yellow }
    elseif ($result -eq $true) { $script:pass++; Write-Host ("  PASS  {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  FAIL  {0}  -> {1}" -f $Name, $result) -ForegroundColor Red }
}

if ($Watch) {
    $s = Start-JwlZoomHelper -OnLog { param($l) Write-Host "  [helper] $l" -ForegroundColor DarkGray }
    if (-not $s.ok) { Write-Host "Helper did not start: $($s.error) $($s.detail)" -ForegroundColor Red; exit 1 }
    Write-Host "Watching raised hands every $IntervalSec s (Ctrl+C to stop)"
    try {
        while ($true) {
            $r = Invoke-JwlZoomHelper -Type 'raised-hands' -TimeoutSec 15
            $stamp = (Get-Date).ToString('HH:mm:ss')
            if ($r.ok) {
                $hands = @($r.raisedHands) -join ', '
                Write-Host ("{0}  hands=[{1}]  rows={2}  {3} ms{4}{5}" -f $stamp, $hands, $r.rows, $r.elapsedMs,
                    $(if ($r.fast) { ' fast' } else { '' }), $(if ($r.recovered) { ' RECOVERED' } else { '' }))
            }
            elseif ($r.error -eq 'unreadable') {
                Write-Host "$stamp  unreadable after a reset: starting a fresh helper process" -ForegroundColor Yellow
                Stop-JwlZoomHelper
            }
            else { Write-Host "$stamp  $($r.error)" -ForegroundColor DarkYellow }
            Start-Sleep -Milliseconds ([int]($IntervalSec * 1000))
        }
    }
    finally { Stop-JwlZoomHelper }
    return
}

Write-Host "`nPart 1: helper and protocol (no meeting needed)" -ForegroundColor Cyan
$start = Start-JwlZoomHelper
Test-Case 'helper starts and is ready' { if ($start.ok -and $start.version -eq 1) { $true } else { "$($start | ConvertTo-Json -Compress)" } }
if (-not $start.ok) { Write-Host "Cannot go on: $($start.error) $($start.detail)" -ForegroundColor Red; exit 1 }
Write-Host ("        first start took {0} ms" -f $start.ms)

$ping = Invoke-JwlZoomHelper -Type ping
Test-Case 'ping answers with its facts' { if ($ping.ok -and $ping.protocol -eq 1 -and $null -ne $ping.zoomRunning) { $true } else { $ping | ConvertTo-Json -Compress } }
Write-Host ("        helper {0}, Zoom running: {1}, version: {2}, meeting windows: {3}" -f $ping.helperVersion, $ping.zoomRunning, $ping.zoomVersion, $ping.meetingWindows)

Test-Case 'the reply carries the request id and elapsedMs' { $r = Invoke-JwlZoomHelper -Type ping; if ($r.id -gt 0 -and $r.elapsedMs -ge 0) { $true } else { $r | ConvertTo-Json -Compress } }
Test-Case 'unknown command is refused' { $r = Invoke-JwlZoomHelper -Type 'nonsense'; if (-not $r.ok -and $r.error -eq 'unknown-command') { $true } else { $r | ConvertTo-Json -Compress } }
Test-Case 'invalid JSON is refused and the helper goes on' {
    $r = Invoke-JwlZoomHelper -Type raw -RawLine 'this is not json'
    $again = Invoke-JwlZoomHelper -Type ping
    if (-not $r.ok -and $r.error -eq 'invalid-request' -and $again.ok) { $true } else { "$($r | ConvertTo-Json -Compress) / $($again | ConvertTo-Json -Compress)" }
}
Test-Case 'a line that is JSON but no request is refused' { $r = Invoke-JwlZoomHelper -Type raw -RawLine '[1,2,3]'; if (-not $r.ok -and $r.error -eq 'invalid-request') { $true } else { $r | ConvertTo-Json -Compress } }
Test-Case 'text with accents and symbols gets through' {
    $r = Invoke-JwlZoomHelper -Type 'raised-hands' -Params @{ phrase = "caf$([char]0xE9) $([char]0x270B) $([char]0x4F60)" }
    if ($r.error -in @('invalid-request', 'unexpected', 'helper-exited', 'helper-timeout')) { "error $($r.error) $($r.detail)" } else { $true }
}
Test-Case 'windows lists an array' { $r = Invoke-JwlZoomHelper -Type windows; if ($r.ok -and $null -ne $r.windows -or ($r.ok -and $ping.zoomRunning -eq $false)) { $true } else { $r | ConvertTo-Json -Compress } }

$diag = Invoke-JwlZoomHelper -Type diagnose
Test-Case 'diagnose gives a verdict' { if ($diag.ok -and $diag.state -in @('no-meeting', 'ready', 'recovered', 'unreadable')) { $true } else { $diag | ConvertTo-Json -Compress } }
Write-Host ("        verdict: {0}  (Zoom meeting window elements: {1})" -f $diag.state, $(if ($diag.host) { $diag.elements } else { '-' }))

Test-Case 'reset answers' { $r = Invoke-JwlZoomHelper -Type reset; if ($r.ok) { $true } else { $r | ConvertTo-Json -Compress } }

Test-Case 'a helper that does not answer is stopped and replaced' {
    $before = (Invoke-JwlZoomHelper -Type ping).pid
    $t = Invoke-JwlZoomHelper -Type sleep -Params @{ ms = 6000 } -TimeoutSec 2 -Retry 0
    $alive = Test-JwlZoomHelperRunning
    $after = Invoke-JwlZoomHelper -Type ping
    if ($t.error -eq 'helper-timeout' -and -not $alive -and $after.ok -and $after.pid -ne $before) { $true } else { "timeout=$($t.error) aliveAfterTimeout=$alive pidBefore=$before pidAfter=$($after.pid)" }
}
Test-Case 'restart is quick once the helper is compiled' {
    Stop-JwlZoomHelper
    $s = Start-JwlZoomHelper
    Write-Host ("        restart took {0} ms" -f $s.ms)
    if ($s.ok -and $s.ms -lt 8000) { $true } else { "$($s | ConvertTo-Json -Compress)" }
}
Test-Case 'a late answer from before a restart is not taken for the new one' {
    Stop-JwlZoomHelper
    $a = Invoke-JwlZoomHelper -Type ping
    $b = Invoke-JwlZoomHelper -Type ping
    if ($a.ok -and $b.ok -and $b.id -gt $a.id) { $true } else { "$($a.id) $($b.id)" }
}

Write-Host "`nPart 2: live Zoom meeting" -ForegroundColor Cyan
$live = $null
if ($SkipLive) { $live = 'SKIP: -SkipLive' }
elseif ($diag.state -eq 'no-meeting') { $live = 'SKIP: no Zoom meeting window (join a meeting, open the Participants panel, run again)' }
elseif ($diag.state -eq 'unreadable') { $live = 'unreadable' }

Test-Case 'the meeting window is readable' {
    if ($live -like 'SKIP*') { return $live }
    $d = Invoke-JwlZoomHelper -Type diagnose
    if ($d.state -in @('ready', 'recovered')) { $true } else { "state $($d.state): elements $($d.elements) after reset $($d.elementsAfterReset)" }
}
$parts = $null
Test-Case 'participants lists rows (Participants panel open)' {
    if ($live -like 'SKIP*') { return $live }
    $script:parts = Invoke-JwlZoomHelper -Type participants
    if (-not $script:parts.ok) { return "error $($script:parts.error)" }
    if (@($script:parts.participants).Count -eq 0) { return 'SKIP: panel not open (no rows) - press Alt+U in Zoom and run again' }
    $true
}
if ($script:parts -and $script:parts.ok -and @($script:parts.participants).Count -gt 0) {
    Write-Host ("        {0} rows in {1} ms, host window {2} ({3})" -f @($script:parts.participants).Count, $script:parts.elapsedMs, $script:parts.host.handle, $script:parts.host.class)
    foreach ($p in @($script:parts.participants) | Select-Object -First 5) { Write-Host ("        - {0}{1}{2}" -f $p.name, $(if ($p.me) { ' (me)' } else { '' }), $(if ($p.handRaised) { ' [hand]' } else { '' })) }
}
Test-Case 'the participants row of this computer is marked' {
    if (-not ($script:parts -and $script:parts.ok -and @($script:parts.participants).Count -gt 0)) { return 'SKIP: no rows' }
    if (@($script:parts.participants | Where-Object { $_.me }).Count -ge 1) { $true } else { 'no row says (me)' }
}
Test-Case 'a second read uses the remembered list and is quick' {
    if (-not ($script:parts -and $script:parts.ok -and @($script:parts.participants).Count -gt 0)) { return 'SKIP: no rows' }
    $a = Invoke-JwlZoomHelper -Type participants
    $b = Invoke-JwlZoomHelper -Type participants
    Write-Host ("        full read {0} ms, then {1} ms (fast: {2})" -f $script:parts.elapsedMs, $b.elapsedMs, $b.fast)
    if ($b.ok -and $b.fast -eq $true) { $true } else { "fast=$($b.fast) $($b | ConvertTo-Json -Compress -Depth 2)" }
}
Test-Case 'raised-hands answers with a list' {
    if (-not ($script:parts -and $script:parts.ok -and @($script:parts.participants).Count -gt 0)) { return 'SKIP: no rows' }
    $r = Invoke-JwlZoomHelper -Type 'raised-hands'
    Write-Host ("        raised hands now: [{0}]" -f (@($r.raisedHands) -join ', '))
    if ($r.ok -and $r.PSObject.Properties['raisedHands']) { $true } else { $r | ConvertTo-Json -Compress }
}
Test-Case 'own-status finds your own tile or row with mic and camera' {
    if ($live -like 'SKIP*') { return $live }
    $r = Invoke-JwlZoomHelper -Type 'own-status'
    if ($r.ok -and $r.found) { Write-Host ("        via {0}: mic={1} camera={2} ({3} ms)" -f $r.via, $r.micOn, $r.cameraOn, $r.elapsedMs); if ($null -ne $r.micOn) { $true } else { 'mic state not in the text' } }
    else { "ok=$($r.ok) found=$($r.found) error=$($r.error) unreadable=$($r.unreadable)" }
}
Test-Case 'waiting-room reads the waiting room without admitting (dryRun)' {
    if ($live -like 'SKIP*') { return $live }
    $r = Invoke-JwlZoomHelper -Type 'waiting-room' -Params @{ admit = @(); cooldown = @(); dryRun = $true }
    if (-not $r.ok) { return "error $($r.error)" }
    Write-Host ("        waiting: [{0}], headers: [{1}], admitted: {2}" -f (@($r.waiting) -join ', '), (@($r.headers) -join ', '), @($r.admitted).Count)
    if (@($r.admitted).Count -eq 0 -and @($r.attempted).Count -eq 0) { $true } else { 'a dry run admitted somebody' }
}
Test-Case 'poll-attendance reads the Polls panel without touching Zoom' {
    if ($live -like 'SKIP*') { return $live }
    $r = Invoke-JwlZoomHelper -Type 'poll-attendance'
    if (-not $r.ok) { return "error $($r.error)" }
    if ($r.found) { Write-Host ("        attendance {0}, {1} of {2} responded, {3} texts, {4} ms" -f $r.attendance, $r.responded, $r.total, $r.texts, $r.elapsedMs) }
    else { Write-Host ("        no votes read (state {0}, {1} texts) - open the Polls panel with a poll that has votes to see numbers" -f $r.state, $r.texts) }
    if ($r.PSObject.Properties['found'] -and $r.state -in 'panel-found', 'panel-not-found') { $true } else { $r | ConvertTo-Json -Compress }
}
Test-Case 'press-button presses nothing when the state is already as wanted, and refuses an unknown button' {
    if ($live -like 'SKIP*') { return $live }
    $o = Invoke-JwlZoomHelper -Type 'own-status'
    if (-not ($o.ok -and $o.found -and $null -ne $o.micOn)) { return 'SKIP: own state not readable' }
    $want = if ($o.micOn) { 'on' } else { 'off' }
    $r = Invoke-JwlZoomHelper -Type 'press-button' -Params @{ what = 'mic'; want = $want }
    $bad = Invoke-JwlZoomHelper -Type 'press-button' -Params @{ what = 'volume' }
    if ($r.ok -and $r.already -eq $true -and -not $bad.ok -and $bad.error -eq 'invalid-request') { $true } else { "already=$($r.already) error=$($r.error) bad=$($bad.error)" }
}
Test-Case 'after a reset the list is read again' {
    if (-not ($script:parts -and $script:parts.ok -and @($script:parts.participants).Count -gt 0)) { return 'SKIP: no rows' }
    [void](Invoke-JwlZoomHelper -Type reset)
    $r = Invoke-JwlZoomHelper -Type participants
    if ($r.ok -and @($r.participants).Count -gt 0) { $true } else { "error $($r.error)" }
}
Test-Case 'a brand new helper process reads the same rows' {
    if (-not ($script:parts -and $script:parts.ok -and @($script:parts.participants).Count -gt 0)) { return 'SKIP: no rows' }
    Stop-JwlZoomHelper
    $r = Invoke-JwlZoomHelper -Type participants
    if ($r.ok -and @($r.participants).Count -eq @($script:parts.participants).Count) { $true } else { "rows $(@($r.participants).Count) vs $(@($script:parts.participants).Count), error $($r.error)" }
}

Stop-JwlZoomHelper
Write-Host ("`n{0} passed, {1} failed, {2} skipped" -f $script:pass, $script:fail, $script:skip) -ForegroundColor $(if ($script:fail) { 'Red' } else { 'Cyan' })
Receive-JwlZoomHelperLog
$log = $script:JwlZoomHelper.LogLines
if ($log.Count) { Write-Host "`nHelper log:" -ForegroundColor DarkGray; $log | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkGray } }
exit $(if ($script:fail) { 1 } else { 0 })
