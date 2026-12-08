# Unit test of the conditional preview reconnect (v7.0.23d). Extracts the REAL functions from the working copy by AST and drives them with
# a fake MediaPlayer / OBS size / fake stop-task, so every branch is exercised without the app, OBS or LibVLC. Also verifies the real
# thread-pool Stop mechanism with a .NET object (must not block the caller and must run on another thread). Run under pwsh 7 and powershell 5.1.
param([string]$Script = 'C:\Users\mvpap\OneDrive\Documents\GitHub\JWL-Assistant\JWL+OBS Assistant v7.0.23d.ps1')
$tok = $null; $err = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Script, [ref]$tok, [ref]$err)
$script:realCode = @{}
foreach ($n in 'Reset-WpfShellCamFormatEpisode', 'Step-WpfShellCamFormatCheck', 'Complete-WpfShellCamReconnect', 'Get-ObsVirtualCamOutputSize', 'Start-WpfShellCamStopAsync') {
    $fn = $ast.FindAll({ param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq $n }, $true) | Select-Object -First 1
    if (-not $fn) { throw "function $n not found" }
    $script:realCode[$n] = $fn.Extent.Text
    Invoke-Expression $fn.Extent.Text
}
$script:fail = 0; $script:pass = 0
function Check([string]$what, [bool]$ok) { if ($ok) { $script:pass++; "  PASS  $what" } else { $script:fail++; "  FAIL  $what" } }
"host: PowerShell $($PSVersionTable.PSVersion)"

# ---- real thread-pool Stop mechanism (the real Start-WpfShellCamStopAsync against a plain .NET object) ----
Add-Type -TypeDefinition @'
using System; using System.Threading;
public class FakeVlcPlayer { public int StopThread = -1; public volatile bool Done = false;
  public void Stop() { StopThread = Thread.CurrentThread.ManagedThreadId; Thread.Sleep(400); Done = true; } }
'@
"0. real Start-WpfShellCamStopAsync (delegate + Task.Run) on a .NET object"
$fp = New-Object FakeVlcPlayer; $mainTid = [Threading.Thread]::CurrentThread.ManagedThreadId
$sw = [Diagnostics.Stopwatch]::StartNew(); $task = Start-WpfShellCamStopAsync $fp; $ms = $sw.ElapsedMilliseconds
Check "call returns immediately ($ms ms) while Stop takes 400 ms" ($ms -lt 150 -and -not $fp.Done)
Check 'returned object is a Task that is not yet complete' ($task -is [System.Threading.Tasks.Task] -and -not $task.IsCompleted)
$k = 0; while (-not $task.IsCompleted -and $k -lt 100) { Start-Sleep -Milliseconds 50; $k++ }
Check 'task completes and Stop actually ran' ($task.IsCompleted -and $fp.Done -and -not $task.IsFaulted)
Check "Stop ran on another thread (main $mainTid, stop $($fp.StopThread))" ($fp.StopThread -ne $mainTid -and $fp.StopThread -gt 0)

# ---- mocks for the logic tests ----
$script:logs = New-Object System.Collections.Generic.List[string]
function Log([string]$m) { $script:logs.Add($m) }
$script:calls = New-Object System.Collections.Generic.List[string]
function Stop-WpfShellCameraPreview { $script:calls.Add('FULL-STOP') }
function Start-WpfShellCameraPreview { $script:calls.Add('FULL-START') }
function New-WpfShellCamMedia([string]$DeviceName) { $script:calls.Add("MEDIA:$DeviceName"); [pscustomobject]@{ Disposed = $false } | Add-Member -MemberType ScriptMethod -Name Dispose -Value { $this.Disposed = $true } -PassThru }
$script:fakeTask = $null
function Start-WpfShellCamStopAsync($Player) { $script:calls.Add('STOP-ASYNC'); $script:fakeTask = [pscustomobject]@{ IsCompleted = $false; IsFaulted = $false; Exception = $null }; $script:fakeTask }
$script:rx = $null; $script:ob = $null
function Get-WpfShellCamReceivedSize { $script:rx }
$realGet = ${function:Get-ObsVirtualCamOutputSize}
function Get-ObsVirtualCamOutputSize { $script:ob }
$fakePlayer = New-Object psobject
$fakePlayer | Add-Member ScriptMethod Stop { $script:calls.Add('SYNC-STOP-ON-UI-THREAD') }
$fakePlayer | Add-Member ScriptMethod Play { $script:calls.Add('PLAY'); $true }
$fakePlayer | Add-Member NoteProperty Media $null
function New-State { Reset-WpfShellCamFormatEpisode; $script:_wpfShellCamStopTask = $null; $script:_wpfShellCamStopTaskAt = [DateTime]::MinValue; $script:_wpfShellCamActive = $true; $script:_wpfShellCamMediaPlayer = $fakePlayer; $script:_wpfShellCamName = 'OBS Virtual Camera'; $script:_wpfShellCamStartedAt = [DateTime]::UtcNow.AddMinutes(-5); $script:_wpfShellCamFmtErr = ''; $script:_profOn = $false; $script:logs.Clear(); $script:calls.Clear() }
function Size($w, $h) { [pscustomobject]@{ W = $w; H = $h; Stamp = (Get-Date) } }
function Tick { Step-WpfShellCamFormatCheck }
function AgeVc([double]$sec) { $script:_wpfShellCamVcOnSince = [DateTime]::UtcNow.AddSeconds(-$sec) }
function SkipWait { $script:_wpfShellCamFmtNextAt = [DateTime]::MinValue }
function FinishStop { $script:fakeTask.IsCompleted = $true; Complete-WpfShellCamReconnect }

"1. sizes match -> absolutely nothing"
New-State; $script:rx = Size 1916 1096; $script:ob = Size 1916 1096; AgeVc 5; Tick
Check 'no call at all, no log, episode done' ($script:calls.Count -eq 0 -and $script:logs.Count -eq 0 -and $script:_wpfShellCamFmtDone -and $script:_wpfShellCamFmtTries -eq 0)
$script:calls.Clear(); Tick; Tick
Check 'later ticks do nothing' ($script:calls.Count -eq 0 -and $script:logs.Count -eq 0)

"2. sizes match with the profiler flag on -> one 'nothing to do' line, still no action"
New-State; $script:_profOn = $true; $script:rx = Size 1276 730; $script:ob = Size 1276 730; AgeVc 5; Tick
Check 'one log line, no call' ($script:logs.Count -eq 1 -and $script:logs[0] -match 'nothing to do' -and $script:calls.Count -eq 0)

"3. camera ON for less than 2 s / no ON-episode -> wait"
New-State; $script:rx = Size 1916 1096; $script:ob = Size 1276 730; AgeVc 1.0; Tick
Check 'nothing happens yet' ($script:calls.Count -eq 0 -and $script:logs.Count -eq 0 -and -not $script:_wpfShellCamFmtDone)
New-State; $script:rx = Size 1916 1096; $script:ob = Size 1276 730; $script:_wpfShellCamVcOnSince = $null; Tick
Check 'no episode -> nothing' ($script:calls.Count -eq 0)

"4. mismatch -> asynchronous Stop, then new Media + Play on a later tick, then verified OK"
New-State; $script:rx = Size 1916 1096; $script:ob = Size 1276 730; AgeVc 5; $before = $script:_wpfShellCamStartedAt; Tick
Check 'ONLY the async stop was started (nothing blocking on the UI thread)' (($script:calls -join ',') -eq 'STOP-ASYNC')
Check 'a synchronous Stop was never called' (-not ($script:calls -contains 'SYNC-STOP-ON-UI-THREAD'))
Check 'log names both sizes, attempt 1 of 2' ($script:logs.Count -eq 1 -and $script:logs[0] -match '1916x1096' -and $script:logs[0] -match '1276x730' -and $script:logs[0] -match 'attempt 1 of 2')
Check 'stop task is pending in state' ($null -ne $script:_wpfShellCamStopTask)
Check 'watchdog grace re-armed' ($script:_wpfShellCamStartedAt -gt $before)
$script:calls.Clear(); Complete-WpfShellCamReconnect
Check 'while Stop is still running: nothing happens' ($script:calls.Count -eq 0 -and $null -ne $script:_wpfShellCamStopTask)
FinishStop
Check 'after Stop finished: new Media then Play on the same player' (($script:calls -join ',') -eq 'MEDIA:OBS Virtual Camera,PLAY')
Check 'task cleared, next check delayed >= 4 s' ($null -eq $script:_wpfShellCamStopTask -and $script:_wpfShellCamFmtNextAt -gt [DateTime]::UtcNow.AddSeconds(4))
$script:calls.Clear(); $script:logs.Clear(); Tick
Check 'tick before the delay does nothing' ($script:calls.Count -eq 0 -and $script:logs.Count -eq 0)
SkipWait; $script:rx = Size 1276 730; Tick
Check 'success logged with attempt count' ($script:logs.Count -eq 1 -and $script:logs[0] -match 'reconnect OK after 1 attempt')
$script:logs.Clear(); SkipWait; Tick; Tick
Check 'no repeated reconnect loop' ($script:calls.Count -eq 0 -and $script:logs.Count -eq 0 -and $script:_wpfShellCamFmtDone)

"5. mismatch that never clears -> exactly 2 reconnects, no full panel restart, then give up"
New-State; $script:rx = Size 1916 1096; $script:ob = Size 1276 730; AgeVc 5
Tick; FinishStop; SkipWait; Tick; FinishStop; SkipWait; Tick; SkipWait; Tick; SkipWait; Tick
Check 'exactly two async stops, two Media+Play' (@($script:calls | ? { $_ -eq 'STOP-ASYNC' }).Count -eq 2 -and @($script:calls | ? { $_ -eq 'PLAY' }).Count -eq 2 -and @($script:calls | ? { $_ -like 'MEDIA:*' }).Count -eq 2)
Check 'NO full preview-panel restart (contains the blocking Stop)' (-not ($script:calls -contains 'FULL-STOP') -and -not ($script:calls -contains 'FULL-START'))
Check 'gave up with one log line, episode done' ($script:_wpfShellCamFmtDone -and @($script:logs | ? { $_ -match 'giving up' }).Count -eq 1)
Check 'log shows attempts 1 and 2 of 2' ((($script:logs | ? { $_ -match 'attempt (\d) of 2' }) | % { [regex]::Match($_, 'attempt (\d) of 2').Groups[1].Value }) -join '' -eq '12')

"6. second reconnect fixes it -> OK after 2 attempts"
New-State; $script:rx = Size 1916 1096; $script:ob = Size 1276 730; AgeVc 5
Tick; FinishStop; SkipWait; Tick; FinishStop; SkipWait; $script:rx = Size 1276 730; $script:logs.Clear(); Tick
Check 'success logged after 2 attempts' ($script:logs.Count -eq 1 -and $script:logs[0] -match 'reconnect OK after 2 attempt')

"7. stop task never finishes -> abandoned after 15 s, no Play, no loop"
New-State; $script:rx = Size 1916 1096; $script:ob = Size 1276 730; AgeVc 5; Tick; $script:calls.Clear(); $script:logs.Clear()
$script:_wpfShellCamStopTaskAt = [DateTime]::UtcNow.AddSeconds(-16); Complete-WpfShellCamReconnect
Check 'abandon logged, task cleared, episode done, no media call' ($script:logs.Count -eq 1 -and $script:logs[0] -match '15 s' -and $null -eq $script:_wpfShellCamStopTask -and $script:_wpfShellCamFmtDone -and $script:calls.Count -eq 0)

"8. faulted stop task -> error logged, media still re-opened"
New-State; $script:rx = Size 1916 1096; $script:ob = Size 1276 730; AgeVc 5; Tick; $script:calls.Clear(); $script:logs.Clear()
$script:fakeTask.IsCompleted = $true; $script:fakeTask.IsFaulted = $true; $script:fakeTask.Exception = [pscustomobject]@{ InnerException = [pscustomobject]@{ Message = 'stop boom' } }
Complete-WpfShellCamReconnect
Check 'error logged and Media+Play still done' ($script:logs.Count -eq 1 -and $script:logs[0] -match 'stop boom' -and ($script:calls -join ',') -eq 'MEDIA:OBS Virtual Camera,PLAY')

"9. preview stopped in the meantime -> no Play on a dead player"
New-State; $script:rx = Size 1916 1096; $script:ob = Size 1276 730; AgeVc 5; Tick; $script:calls.Clear()
$script:_wpfShellCamActive = $false; FinishStop
Check 'no Media/Play when the preview is no longer active' ($script:calls.Count -eq 0 -and $null -eq $script:_wpfShellCamStopTask)

"10. no video size yet / OBS file unreadable -> retries, skips once, never reconnects"
New-State; $script:rx = $null; $script:ob = Size 1276 730; AgeVc 5
1..7 | % { Tick; SkipWait }
Check 'seven misses: still waiting, no log' ($script:logs.Count -eq 0 -and -not $script:_wpfShellCamFmtDone)
Tick
Check 'eighth miss: one skip log, done, no call' ($script:logs.Count -eq 1 -and $script:logs[0] -match 'skipped' -and $script:_wpfShellCamFmtDone -and $script:calls.Count -eq 0)
New-State; $script:rx = Size 1916 1096; $script:ob = $null; AgeVc 5; $script:_wpfShellCamFmtErr = 'boom'
1..8 | % { Tick; SkipWait }
Check 'unreadable OBS file: skip log includes the error' ($script:logs.Count -eq 1 -and $script:logs[0] -match 'unreadable' -and $script:logs[0] -match 'boom')

"11. new ON-episode after Virtual Camera OFF (reset) -> checked again"
New-State; $script:rx = Size 1916 1096; $script:ob = Size 1916 1096; AgeVc 5; Tick
Reset-WpfShellCamFormatEpisode
Check 'reset clears the episode' (-not $script:_wpfShellCamFmtDone -and $script:_wpfShellCamFmtTries -eq 0 -and $null -eq $script:_wpfShellCamVcOnSince)
$script:ob = Size 1276 730; AgeVc 5; Tick
Check 'second episode with a new size starts a reconnect' ($script:calls -contains 'STOP-ASYNC')

"12. real Get-ObsVirtualCamOutputSize reads the actual OBS file"
${function:Get-ObsVirtualCamOutputSize} = $realGet
$o = Get-ObsVirtualCamOutputSize
$file = Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'obs-virtualcam.txt'
if (Test-Path $file) { $txt = Get-Content $file -TotalCount 1; $m = [regex]::Match($txt, '^(\d+)x(\d+)x'); Check "parsed $($o.W)x$($o.H) equals file '$txt'" ($o -and $o.W -eq [int]$m.Groups[1].Value -and $o.H -eq [int]$m.Groups[2].Value) }
else { Check 'no OBS file -> returns $null' ($null -eq $o) }

"`nRESULT ($($PSVersionTable.PSVersion)): $($script:pass) passed, $($script:fail) failed"
exit $script:fail
