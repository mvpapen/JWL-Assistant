param([string]$Script = 'C:\Users\mvpap\OneDrive\Documents\GitHub\JWL-Assistant\JWL+OBS Assistant v7.0.26n.ps1')

# Tests the fast path of the blind check (v7.0.26m): the app started Zoom itself, the cold-start check saw the meeting window loaded, and the
# app's first read afterwards is still an unreadable frame -> restart about 10 s after that first read, without a separate probe.
$t = $null; $e = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Script, [ref]$t, [ref]$e)
if ($e.Count) { throw "parse errors: $($e.Count)" }
$FD = [System.Management.Automation.Language.FunctionDefinitionAst]
$f = $ast.Find({ param($x) $x -is $FD -and $x.Name -eq 'Step-ZoomBlindCheck' }, $true); if (-not $f) { throw 'Step-ZoomBlindCheck not found' }
. ([scriptblock]::Create($f.Extent.Text))
$text = $ast.Extent.Text

$script:logs = New-Object System.Collections.Generic.List[string]
$script:restarts = 0; $script:probes = 0; $script:keys = 0
function Log($m) { $script:logs.Add([string]$m) }
function Write-ThrottledLog($k, $m, $s) { $script:logs.Add([string]$m) }
function Restart-AppForZoom { $script:restarts++; return $true }
function Send-ZoomParticipantsKey { $script:keys++ }
function Show-ZoomBlindNotice { }
function Start-ZoomBlindProbe { $script:probes++ }
function Read-ZoomProbe($File) { return $null }

# $unreadSecs: how long ago the app's first unreadable read was; the cold-start check opened $loadedBeforeSecs before that read
function Case([double]$unreadSecs, [bool]$loaded = $true, [bool]$everRead = $false, [bool]$found = $false, [bool]$relaunched = $false, [double]$gateAgeMin = 1) {
    $script:logs.Clear(); $script:restarts = 0; $script:probes = 0; $script:keys = 0
    $now = Get-Date
    $script:_zoomUnreadableSince = $now.AddSeconds(-$unreadSecs)
    $script:ZoomParticipantFound = $found
    $script:_zoomRelaunched = $relaunched
    $script:_zoomHealthStart = $now.AddMinutes(-$gateAgeMin)
    $script:_zoomColdGate = @{ Active = $false; Since = $now.AddMinutes(-$gateAgeMin); LoadedAt = $(if ($loaded) { $now.AddSeconds(-$unreadSecs - 1) } else { $null }); LoadedElements = 60 }
    $script:_autoJoinShared = @{ NoResend = $false }
    $script:_statusShared = @{ WinDiag = $false }
    $script:_zoomBlind = @{ Proc = $null; File = $null; StartedAt = $null; LastAt = [DateTime]::MinValue; Confirms = 0; Alerted = $false; EverRead = $everRead; PendingN = -1; PendingAt = [DateTime]::MinValue; FastAsked = $false }
}
$pass = 0; $fail = 0
function Check($name, $got, $want) { if ("$got" -eq "$want") { $script:pass++; "PASS  $name" } else { $script:fail++; "FAIL  $name  got=[$got] want=[$want]" } }

Case 2
Step-ZoomBlindCheck
Check '2 s after the first unreadable read: nothing yet'                   "$($script:restarts)/$($script:probes)/$($script:_statusShared.WinDiag)" '0/0/False'

Case 6
Step-ZoomBlindCheck
Check '6 s: the app diagnostic is requested'                               $script:_statusShared.WinDiag 'True'
Check '6 s: link resends are stopped'                                      $script:_autoJoinShared.NoResend 'True'
Check '6 s: not restarted yet, no probe'                                   "$($script:restarts)/$($script:probes)" '0/0'
Check '6 s: the log says it is confirming'                                 ($script:logs -join '|' -match 'had loaded \(60 elements\).*confirming') 'True'

Case 12
$script:_statusShared.WinDiag = $true
Step-ZoomBlindCheck
Step-ZoomBlindCheck
Check '12 s, app diagnostic line still missing: waits'                     $script:restarts 0
$script:_statusShared.WinDiag = $false
Step-ZoomBlindCheck
Check '12 s, diagnostic written: restarts'                                 $script:restarts 1
Check 'restart log names the cold-start check'                             ($script:logs -join '|' -match 'the cold-start check read it fine \(60 elements\)') 'True'
Check 'no separate probe was started'                                      $script:probes 0

Case 22
$script:_statusShared.WinDiag = $true
Step-ZoomBlindCheck
Check '22 s, diagnostic never written: restarts anyway'                    $script:restarts 1

Case 12
Step-ZoomBlindCheck
$script:_statusShared.WinDiag = $false   # the next scan wrote the app's line
Step-ZoomBlindCheck
Check '12 s, scan answered the diagnostic request: restarts'               $script:restarts 1

# cases that must NOT take the fast path
Case 5 $false
Step-ZoomBlindCheck
Check 'gate never loaded, 5 s unreadable on a cold start: no probe yet'    "$($script:restarts)/$($script:probes)" '0/0'
Case 12 $false
Step-ZoomBlindCheck
Check 'gate never loaded, 12 s on a cold start: the separate check starts' "$($script:restarts)/$($script:probes)" '0/1'
Case 12 $false $false $false $false 6
Step-ZoomBlindCheck
Check 'not a cold start (6 min): no probe before 45 s'                     "$($script:restarts)/$($script:probes)" '0/0'
Case 50 $false $false $false $false 6
Step-ZoomBlindCheck
Check 'not a cold start, 50 s unreadable: the old probe starts'            "$($script:restarts)/$($script:probes)" '0/1'
Case 20 $false
$script:_zoomBlind.LastAt = (Get-Date).AddSeconds(-10)
Step-ZoomBlindCheck
Check 'cold start: no second probe within 30 s of the last one'            "$($script:restarts)/$($script:probes)" '0/0'
Case 50 $false
$script:_zoomBlind.LastAt = (Get-Date).AddSeconds(-40)
Step-ZoomBlindCheck
Check 'cold start: a new probe after 30 s'                                 "$($script:restarts)/$($script:probes)" '0/1'

Case 12 $true $true
Step-ZoomBlindCheck
Check 'the app has read Zoom before: no fast restart'                      "$($script:restarts)/$($script:probes)" '0/0'

Case 12 $true $false $true
Step-ZoomBlindCheck
Check 'the app now finds you: nothing happens'                             "$($script:restarts)/$($script:probes)" '0/0'

# the unreadable read dates from before the gate opened (stale marker): not the fast path
$script:logs.Clear(); $script:restarts = 0; $script:probes = 0
Case 12
$script:_zoomColdGate.LoadedAt = (Get-Date).AddSeconds(-2)
Step-ZoomBlindCheck
Check 'unreadable marker older than the gate opening: no fast restart'     $script:restarts 0

# the restart rules still apply: the relaunched run never restarts again
Case 12 $true $false $false $true
Step-ZoomBlindCheck
$script:_statusShared.WinDiag = $false
Step-ZoomBlindCheck
Check 'already the automatic restart: no second restart'                   $script:restarts 0
Check 'already restarted: Alt+U is sent instead'                           $script:keys 1

# the gate records when it saw the loaded window
Check 'the gate stores the moment it saw the loaded window'                ($text -match '\$g\.LoadedAt = Get-Date; \$g\.LoadedElements = \[int\]\$pr\.Elements; Stop-ZoomColdGate') 'True'

"RESULT: $pass passed, $fail failed"
