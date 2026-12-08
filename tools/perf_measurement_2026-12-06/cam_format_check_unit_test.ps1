# Unit test of the conditional preview reconnect (v7.0.23c). Extracts the REAL functions from the working copy by AST and drives them with
# a fake MediaPlayer / OBS size, so every branch of Step-WpfShellCamFormatCheck is exercised without the app, OBS or LibVLC.
param([string]$Script = 'C:\Users\mvpap\OneDrive\Documents\GitHub\JWL-Assistant\JWL+OBS Assistant v7.0.23c.ps1')
$tok = $null; $err = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Script, [ref]$tok, [ref]$err)
$names = 'Reset-WpfShellCamFormatEpisode', 'Step-WpfShellCamFormatCheck', 'Get-ObsVirtualCamOutputSize'
foreach ($n in $names) {
    $fn = $ast.FindAll({ param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq $n }, $true) | Select-Object -First 1
    if (-not $fn) { throw "function $n not found" }
    Invoke-Expression $fn.Extent.Text
}
$script:fail = 0; $script:pass = 0
function Check([string]$what, [bool]$ok) { if ($ok) { $script:pass++; "  PASS  $what" } else { $script:fail++; "  FAIL  $what" } }

# ---- mocks ----
$script:logs = New-Object System.Collections.Generic.List[string]
function Log([string]$m) { $script:logs.Add($m) }
$script:calls = New-Object System.Collections.Generic.List[string]
function Stop-WpfShellCameraPreview { $script:calls.Add('FULL-STOP') }
function Start-WpfShellCameraPreview { $script:calls.Add('FULL-START') }
function New-WpfShellCamMedia([string]$DeviceName) { $script:calls.Add("MEDIA:$DeviceName"); [pscustomobject]@{ Disposed = $false } | Add-Member -MemberType ScriptMethod -Name Dispose -Value { $this.Disposed = $true } -PassThru }
$script:rx = $null      # what the fake player "receives"
function Get-WpfShellCamReceivedSize { $script:rx }
$script:ob = $null      # what the fake OBS file says
function Get-ObsVirtualCamOutputSizeMock { $script:ob }
# the step function calls Get-ObsVirtualCamOutputSize: shadow it with the mock for the logic tests (the real one is tested separately below)
$realGet = ${function:Get-ObsVirtualCamOutputSize}
function Get-ObsVirtualCamOutputSize { Get-ObsVirtualCamOutputSizeMock }
$fakePlayer = New-Object psobject
$fakePlayer | Add-Member ScriptMethod Stop { $script:calls.Add('STOP') }
$fakePlayer | Add-Member ScriptMethod Play { $script:calls.Add('PLAY'); $true }
$fakePlayer | Add-Member NoteProperty Media $null
function New-State { Reset-WpfShellCamFormatEpisode; $script:_wpfShellCamMediaPlayer = $fakePlayer; $script:_wpfShellCamName = 'OBS Virtual Camera'; $script:_wpfShellCamStartedAt = [DateTime]::UtcNow.AddMinutes(-5); $script:_wpfShellCamFmtErr = ''; $script:_profOn = $false; $script:logs.Clear(); $script:calls.Clear() }
function Size($w, $h) { [pscustomobject]@{ W = $w; H = $h; Stamp = (Get-Date) } }
function Tick { Step-WpfShellCamFormatCheck }
function AgeVc([double]$sec) { $script:_wpfShellCamVcOnSince = [DateTime]::UtcNow.AddSeconds(-$sec) }
function SkipWait { $script:_wpfShellCamFmtNextAt = [DateTime]::MinValue }

"1. sizes match -> absolutely nothing"
New-State; $script:rx = Size 1916 1096; $script:ob = Size 1916 1096; AgeVc 5; Tick
Check 'no player call'               ($script:calls.Count -eq 0)
Check 'no log line'                  ($script:logs.Count -eq 0)
Check 'episode marked done'          ($script:_wpfShellCamFmtDone -eq $true)
Check 'no tries'                     ($script:_wpfShellCamFmtTries -eq 0)
$script:calls.Clear(); Tick; Tick
Check 'later ticks do nothing'       ($script:calls.Count -eq 0 -and $script:logs.Count -eq 0)

"2. sizes match with the profiler flag on -> one 'nothing to do' line, still no action"
New-State; $script:_profOn = $true; $script:rx = Size 1276 730; $script:ob = Size 1276 730; AgeVc 5; Tick
Check 'one log line, mentions nothing to do' ($script:logs.Count -eq 1 -and $script:logs[0] -match 'nothing to do')
Check 'no player call'               ($script:calls.Count -eq 0)

"3. camera ON for less than 2 s -> wait"
New-State; $script:rx = Size 1916 1096; $script:ob = Size 1276 730; AgeVc 1.0; Tick
Check 'nothing happens yet'          ($script:calls.Count -eq 0 -and $script:logs.Count -eq 0 -and -not $script:_wpfShellCamFmtDone)
New-State; $script:rx = Size 1916 1096; $script:ob = Size 1276 730; $script:_wpfShellCamVcOnSince = $null; Tick
Check 'no ON-episode yet -> nothing' ($script:calls.Count -eq 0)

"4. mismatch -> one soft reconnect on the same player, then verified OK"
New-State; $script:rx = Size 1916 1096; $script:ob = Size 1276 730; AgeVc 5; $before = $script:_wpfShellCamStartedAt; Tick
Check 'Stop, new Media, Play in this order'  (($script:calls -join ',') -eq 'STOP,MEDIA:OBS Virtual Camera,PLAY')
Check 'no full panel restart'                (-not ($script:calls -contains 'FULL-STOP'))
Check 'log names both sizes and attempt 1/3' ($script:logs.Count -eq 1 -and $script:logs[0] -match '1916x1096' -and $script:logs[0] -match '1276x730' -and $script:logs[0] -match 'attempt 1 of 3')
Check 'watchdog grace re-armed (StartedAt moved)' ($script:_wpfShellCamStartedAt -gt $before)
Check 'next check is delayed (>= 4 s ahead)' ($script:_wpfShellCamFmtNextAt -gt [DateTime]::UtcNow.AddSeconds(4))
$script:calls.Clear(); $script:logs.Clear(); Tick
Check 'tick before the delay does nothing'   ($script:calls.Count -eq 0 -and $script:logs.Count -eq 0)
SkipWait; $script:rx = Size 1276 730; Tick
Check 'after reconnect: success logged with attempt count' ($script:logs.Count -eq 1 -and $script:logs[0] -match 'reconnect OK after 1 attempt')
Check 'episode done, no further calls'       ($script:_wpfShellCamFmtDone -and $script:calls.Count -eq 0)
$script:logs.Clear(); SkipWait; Tick; Tick
Check 'no repeated reconnect loop'           ($script:calls.Count -eq 0 -and $script:logs.Count -eq 0)

"5. mismatch that never clears -> 2 soft, 1 full restart, then give up (no loop)"
New-State; $script:rx = Size 1916 1096; $script:ob = Size 1276 730; AgeVc 5
Tick; SkipWait; Tick; SkipWait; Tick; SkipWait; Tick; SkipWait; Tick; SkipWait; Tick
Check 'exactly two soft reconnects'          (@($script:calls | ? { $_ -eq 'STOP' }).Count -eq 2 -and @($script:calls | ? { $_ -eq 'PLAY' }).Count -eq 2)
Check 'exactly one full panel restart'       (@($script:calls | ? { $_ -eq 'FULL-STOP' }).Count -eq 1 -and @($script:calls | ? { $_ -eq 'FULL-START' }).Count -eq 1)
Check 'gave up with a log line, episode done' ($script:_wpfShellCamFmtDone -and ($script:logs | ? { $_ -match 'giving up' }).Count -eq 1)
Check 'tries stopped at 4'                   ($script:_wpfShellCamFmtTries -eq 4)
Check 'log has attempts 1, 2, 3 in order'    ((($script:logs | ? { $_ -match 'attempt (\d) of 3' }) | % { [regex]::Match($_, 'attempt (\d) of 3').Groups[1].Value }) -join '' -eq '123')

"6. full restart fixes it -> reported as OK after 3 attempts"
New-State; $script:rx = Size 1916 1096; $script:ob = Size 1276 730; AgeVc 5
Tick; SkipWait; Tick; SkipWait; Tick; SkipWait; $script:rx = Size 1276 730; $script:logs.Clear(); Tick
Check 'success logged after 3 attempts'      ($script:logs.Count -eq 1 -and $script:logs[0] -match 'reconnect OK after 3 attempt')

"7. no video size yet / OBS file unreadable -> retries, then skips once, never reconnects"
New-State; $script:rx = $null; $script:ob = Size 1276 730; AgeVc 5
1..7 | % { Tick; SkipWait }
Check 'seven misses: still waiting, no log'  ($script:logs.Count -eq 0 -and -not $script:_wpfShellCamFmtDone)
Tick
Check 'eighth miss: one skip log, done'      ($script:logs.Count -eq 1 -and $script:logs[0] -match 'skipped' -and $script:_wpfShellCamFmtDone)
Check 'no player call'                       ($script:calls.Count -eq 0)
New-State; $script:rx = Size 1916 1096; $script:ob = $null; AgeVc 5; $script:_wpfShellCamFmtErr = 'boom'
1..8 | % { Tick; SkipWait }
Check 'unreadable OBS file: skip log includes the error' ($script:logs.Count -eq 1 -and $script:logs[0] -match 'unreadable' -and $script:logs[0] -match 'boom')

"8. new ON-episode after Virtual Camera OFF (reset) -> checked again"
New-State; $script:rx = Size 1916 1096; $script:ob = Size 1916 1096; AgeVc 5; Tick
Check 'first episode done'                   ($script:_wpfShellCamFmtDone)
Reset-WpfShellCamFormatEpisode
Check 'reset clears the episode'             (-not $script:_wpfShellCamFmtDone -and $script:_wpfShellCamFmtTries -eq 0 -and $null -eq $script:_wpfShellCamVcOnSince)
$script:ob = Size 1276 730; AgeVc 5; Tick
Check 'second episode with a new size reconnects' (($script:calls -join ',') -match 'STOP,MEDIA,?.*PLAY' -or ($script:calls -contains 'PLAY'))

"9. real Get-ObsVirtualCamOutputSize reads the actual OBS file"
${function:Get-ObsVirtualCamOutputSize} = $realGet
$o = Get-ObsVirtualCamOutputSize
$file = Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'obs-virtualcam.txt'
if (Test-Path $file) {
    $txt = Get-Content $file -TotalCount 1; $m = [regex]::Match($txt, '^(\d+)x(\d+)x')
    Check "parsed $($o.W)x$($o.H) equals file '$txt'" ($o -and $o.W -eq [int]$m.Groups[1].Value -and $o.H -eq [int]$m.Groups[2].Value)
}
else { Check 'no OBS file -> returns $null' ($null -eq $o) }

"`nRESULT: $($script:pass) passed, $($script:fail) failed"
exit $script:fail
