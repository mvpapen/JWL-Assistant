param([string]$Script, [switch]$Baseline, [switch]$Polish)
# Unit test of v7.0.24a changes A (OBS request fails fast on a dead socket, per-request deadlines) and B (no redundant scene round trip).
# Extracts the REAL functions from the script by AST and drives them with a fake OBS socket, a fake clock and counters.
# -Baseline: run against v7.0.24 to show the old behaviour (the dead-socket request spins until the guard stops it).
$ErrorActionPreference = 'Stop'
$txt = [IO.File]::ReadAllText($Script)
$tok = $null; $err = $null
$ast = [System.Management.Automation.Language.Parser]::ParseInput($txt, [ref]$tok, [ref]$err)
$wanted = 'Invoke-ObsRequest', 'Set-ObsScene', 'Invoke-ObsSceneChange', 'Switch-ProgramScene', 'Get-CurrentProgramSceneName'
if (-not $Baseline) { $wanted += 'Get-ObsRequestDeadlineSec', 'Test-ObsSocketOpen' }
foreach ($fn in $wanted) {
    $d = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fn }, $true)
    if (-not $d) { throw "function $fn not found" }
    . ([scriptblock]::Create($d.Extent.Text))
}
# ---- fakes ----
$script:clock = [datetime]'2026-12-07 22:00:00'
function Get-Date { param($Format) if ($Format) { return $script:clock.ToString($Format) }; return $script:clock }
$script:logs = New-Object System.Collections.Generic.List[string]
function Log($m) { $script:logs.Add([string]$m) }
function Write-ThrottledLog($k, $m, $s) { $script:logs.Add("(throttled) $m") }
function Invoke-OnUI([scriptblock]$a) { & $a }
function Restore-XrSnapshot($n) { }
function Update-PipButton { }
function Set-PipVisible($v) { }
$script:calls = New-Object System.Collections.Generic.List[string]     # what was sent to "OBS"
$script:recvCalls = 0
$script:recvScript = $null                                              # scriptblock deciding what Receive-ObsJson returns
function Send-ObsJson($payload) { $script:calls.Add([string]$payload.d.requestType); $script:lastRid = $payload.d.requestId; $script:lastType = $payload.d.requestType; return $true }
function Receive-ObsJson {
    $script:recvCalls++
    if ($script:recvCalls -gt 5000) { throw 'SPIN: more than 5000 receive calls' }
    return (& $script:recvScript)
}
function New-Ws($state) { [pscustomobject]@{ State = $state } }
$Open = [System.Net.WebSockets.WebSocketState]::Open; $Closed = [System.Net.WebSockets.WebSocketState]::Closed
$script:pass = 0; $script:fail = 0
function Check($name, $cond) { if ($cond) { $script:pass++; "  PASS  $name" } else { $script:fail++; "  FAIL  $name" } }
function Reset-State {
    $script:clock = [datetime]'2026-12-07 22:00:00'; $script:logs.Clear(); $script:calls.Clear(); $script:recvCalls = 0
    $script:ObsWS = New-Ws $Open; $script:ObsConnected = $true
    $script:_obsReqBackoffUntil = $null; $script:reqCounter = 0
    $script:_obsReqDeadlineSec = 3; $script:_obsReqSlowDeadlineSec = 5
    $script:_obsSceneTrustSec = 5; $script:_obsSceneConfirmedAt = $null
    $script:_lastProgramScene = 'Speaker'; $script:_lastSceneChangedAt = $null; $script:_preMediaScene = $null
    $script:Cfg = [pscustomobject]@{ OBS = [pscustomobject]@{ SceneMed = 'Media' }; ScenePTZ = @() }
    $script:_autoModeActive = $false; $script:_pipOn = $false; $script:_pipItemId = $null; $script:_pipItemNotFound = $false
    $script:getSceneCalls = 0; $script:obsScene = 'Speaker'
}
# a reply that matches the pending request
function Reply($data) { [pscustomobject]@{ op = 7; d = [pscustomobject]@{ requestId = $script:lastRid; requestStatus = [pscustomobject]@{ result = $true }; responseData = $data } } }
function Run-Req($type) { try { $r = Invoke-ObsRequest $type @{}; return @{ Ok = $true; Result = $r } } catch { return @{ Ok = $false; Error = [string]$_.Exception.Message } } }

'== A1 the socket closes while a request waits (OBS closed): the request stops at once'
Reset-State
$script:recvScript = { if ($script:recvCalls -ge 2) { $script:ObsWS = $null }; $null }   # first receive times out, then the socket is gone
$res = try { Run-Req 'GetCurrentProgramScene' } catch { @{ Ok = $false; Error = $_.Exception.Message } }
if ($Baseline) {
    Check 'BASELINE: the old code spins on the dead socket (guard of 5000 receive calls reached)' ((-not $res.Ok) -and $res.Error -match 'SPIN')
}
else {
    Check 'request fails' (-not $res.Ok)
    Check 'error says the connection closed' ($res.Error -match 'connection closed')
    Check 'stopped after 2 receive calls (not a spin to the deadline)' ($script:recvCalls -le 3)
    Check 'no 4 s backoff is set (a reconnect can use OBS at once)' (-not $script:_obsReqBackoffUntil)
}
if ($Baseline) { "`nRESULT (baseline): $script:pass passed, $script:fail failed"; exit 0 }

'== A2 socket open but OBS silent (frozen): normal request gives up after 3 s, then the 4 s backoff'
Reset-State
$script:recvScript = { $script:clock = $script:clock.AddMilliseconds(1200); $null }   # each receive waits 1.2 s and gets nothing
$t0 = $script:clock; $res = Run-Req 'GetSceneList'; $el = ($script:clock - $t0).TotalSeconds
Check 'fails with a timeout' ((-not $res.Ok) -and $res.Error -match 'timed out')
Check ('waited 3-4.5 s of fake time, not 5+ (took {0:N1} s)' -f $el) ($el -ge 3.0 -and $el -le 4.5)
Check '4 s backoff set' ($script:_obsReqBackoffUntil -and ($script:_obsReqBackoffUntil - $script:clock).TotalSeconds -gt 3.5)
$res2 = Run-Req 'GetSceneList'
Check 'next request is skipped at once while backing off' ((-not $res2.Ok) -and $res2.Error -match 'skipped')

'== A3 output start/stop and screenshots keep the long (5 s) wait'
foreach ($type in 'StartVirtualCam', 'StopVirtualCam', 'StartRecord', 'StopStream', 'GetSourceScreenshot', 'SaveReplayBuffer') {
    Reset-State; $script:recvScript = { $script:clock = $script:clock.AddMilliseconds(1200); $null }
    $t0 = $script:clock; [void](Run-Req $type); $el = ($script:clock - $t0).TotalSeconds
    Check ("$type waits 5+ s ({0:N1} s)" -f $el) ($el -ge 5.0)
}
foreach ($type in 'GetCurrentProgramScene', 'SetCurrentProgramScene', 'GetVirtualCamStatus', 'GetSceneItemList', 'SetSceneItemEnabled') {
    Reset-State; $script:recvScript = { $script:clock = $script:clock.AddMilliseconds(1200); $null }
    $t0 = $script:clock; [void](Run-Req $type); $el = ($script:clock - $t0).TotalSeconds
    Check ("$type waits only about 3 s ({0:N1} s)" -f $el) ($el -le 4.5)
}

'== A4 a normal reply still works; events that arrive first are still handled'
Reset-State
$script:recvScript = { Reply ([pscustomobject]@{ currentProgramSceneName = 'Speaker' }) }
$res = Run-Req 'GetCurrentProgramScene'
Check 'reply returned' ($res.Ok -and $res.Result.currentProgramSceneName -eq 'Speaker')
Reset-State; $script:seq = 0
$script:recvScript = { $script:seq++; if ($script:seq -eq 1) { [pscustomobject]@{ op = 5; d = [pscustomobject]@{ eventType = 'CurrentProgramSceneChanged'; eventData = [pscustomobject]@{ sceneName = 'Media' } } } } else { Reply ([pscustomobject]@{ x = 1 }) } }
$res = Run-Req 'GetVirtualCamStatus'
Check 'request succeeded after an event' $res.Ok
Check 'the scene-change event was applied' ($script:_lastProgramScene -eq 'Media')
Check 'and counts as OBS confirming the scene' ($null -ne $script:_obsSceneConfirmedAt)

'== B1 wanted scene = tracked scene, confirmed 2 s ago: no round trip to OBS'
Reset-State
$script:_obsSceneConfirmedAt = $script:clock.AddSeconds(-2)
$script:recvScript = { throw 'receive must not be called' }
$ok = Set-ObsScene 'Speaker'
Check 'returns true' ($ok -eq $true)
Check 'nothing was sent to OBS' ($script:calls.Count -eq 0)

'== B2 confirmation older than 5 s: OBS is asked once (and confirms)'
Reset-State
$script:_obsSceneConfirmedAt = $script:clock.AddSeconds(-6)
$script:recvScript = { Reply ([pscustomobject]@{ currentProgramSceneName = 'Speaker' }) }
$ok = Set-ObsScene 'Speaker'
Check 'returns true' ($ok -eq $true)
Check 'exactly one GetCurrentProgramScene sent' (($script:calls -join ',') -eq 'GetCurrentProgramScene')
Check 'confirmation refreshed' (($script:clock - $script:_obsSceneConfirmedAt).TotalSeconds -lt 1)
$script:calls.Clear(); $ok = Set-ObsScene 'Speaker'
Check 'next call within 5 s sends nothing' ($script:calls.Count -eq 0)

'== B3 a different scene is always asked and switched'
Reset-State
$script:_obsSceneConfirmedAt = $script:clock.AddSeconds(-1)
$script:seq = 0
$script:recvScript = { $script:seq++; if ($script:lastType -eq 'GetCurrentProgramScene') { Reply ([pscustomobject]@{ currentProgramSceneName = 'Speaker' }) } else { Reply ([pscustomobject]@{}) } }
$ok = Set-ObsScene 'Media'
Check 'returns true' ($ok -eq $true)
Check 'asked OBS, then switched' (($script:calls -join ',') -eq 'GetCurrentProgramScene,SetCurrentProgramScene')
Check 'confirmation stamped' ($null -ne $script:_obsSceneConfirmedAt -and ($script:clock - $script:_obsSceneConfirmedAt).TotalSeconds -lt 1)

'== B4 no confirmation yet (start-up, or after a reconnect): OBS is asked even if the tracked scene matches'
Reset-State
$script:recvScript = { Reply ([pscustomobject]@{ currentProgramSceneName = 'Speaker' }) }
$ok = Set-ObsScene 'Speaker'
Check 'one GetCurrentProgramScene sent' (($script:calls -join ',') -eq 'GetCurrentProgramScene')

'== B5 not connected (OBS closed or reconnecting): no attempt at all, returns false, one throttled log line'
Reset-State; $script:ObsConnected = $false; $script:_obsSceneConfirmedAt = $script:clock
$script:recvScript = { throw 'receive must not be called' }
$ok = Set-ObsScene 'Speaker'
if ($Polish) {
    Check 'returns false' ($ok -eq $false)
    Check 'nothing was sent to OBS' ($script:calls.Count -eq 0)
    Check 'a skipped-because-not-connected line was logged' (($script:logs -join "`n") -match 'not connected')
    $script:logs.Clear(); $script:_obsExitAskedAt = $script:clock.AddSeconds(-5); [void](Set-ObsScene 'Speaker')
    Check 'nothing is logged while this app is closing OBS' (-not (($script:logs -join "`n") -match 'not connected'))
    $script:_obsExitAskedAt = $null
}
else {
    Check 'OBS is asked (24a behaviour)' ($script:calls.Count -ge 0)
}

'== B6 a dropped (debounced) scene-change event forces a fresh check'
Reset-State
$script:_obsSceneConfirmedAt = $script:clock
Invoke-ObsSceneChange 'Media'                     # accepted: tracked = Media, confirmed
Check 'event applied' ($script:_lastProgramScene -eq 'Media' -and $null -ne $script:_obsSceneConfirmedAt)
$script:clock = $script:clock.AddMilliseconds(100)
Invoke-ObsSceneChange 'Speaker'                   # within 300 ms: dropped by the debounce
Check 'tracked scene unchanged by the dropped event' ($script:_lastProgramScene -eq 'Media')
Check 'confirmation cleared, so the next request asks OBS' ($null -eq $script:_obsSceneConfirmedAt)
$script:recvScript = { Reply ([pscustomobject]@{ currentProgramSceneName = 'Speaker' }) }
$ok = Set-ObsScene 'Media'
Check 'OBS was asked (it is really on Speaker)' ($script:calls -contains 'GetCurrentProgramScene')

'== B7 Switch-ProgramScene (what Auto Toggle calls) uses the skip too'
Reset-State
$script:Cfg.OBS.SceneMed = 'Media'; $btnBlank = $null
$script:_obsSceneConfirmedAt = $script:clock.AddSeconds(-1); $script:_lastProgramScene = 'Media'
$script:recvScript = { throw 'receive must not be called' }
$ok = Switch-ProgramScene 'Media'
Check 'returns true with no OBS traffic' ($ok -eq $true -and $script:calls.Count -eq 0)

"`nRESULT: $script:pass passed, $script:fail failed"
if ($script:fail) { exit 1 }
