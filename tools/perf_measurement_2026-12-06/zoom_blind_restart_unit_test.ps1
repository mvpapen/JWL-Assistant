param([string]$Script = 'C:\Users\mvpap\OneDrive\Documents\GitHub\JWL-Assistant\JWL+OBS Assistant v7.0.26k.ps1')

# Tests when Step-ZoomBlindCheck restarts the app: only for a cold start (this run has never read Zoom, and at most 5 minutes since Zoom was
# started by the app or since the app started). The real function is taken from the script; the probe, the restart and the keys are stand-ins.
$t = $null; $e = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Script, [ref]$t, [ref]$e)
if ($e.Count) { throw "parse errors: $($e.Count)" }
$FD = [System.Management.Automation.Language.FunctionDefinitionAst]
$f = $ast.Find({ param($n) $n -is $FD -and $n.Name -eq 'Step-ZoomBlindCheck' }, $true)
if (-not $f) { throw 'Step-ZoomBlindCheck not found' }
. ([scriptblock]::Create($f.Extent.Text))

$script:logs = New-Object System.Collections.Generic.List[string]
$script:restarts = 0; $script:keys = 0; $script:notices = 0; $script:probeElements = 90
function Log($m) { $script:logs.Add([string]$m) }
function Write-ThrottledLog($k, $m, $s) { $script:logs.Add([string]$m) }
function Read-ZoomProbe($File) { return @{ Elements = $script:probeElements; Join = $false } }
function Restart-AppForZoom { $script:restarts++; return $true }
function Send-ZoomParticipantsKey { $script:keys++ }
function Show-ZoomBlindNotice { $script:notices++ }

function Run-Case([bool]$everRead, [double]$appAgeMin, $gateAgeMin, [bool]$relaunched) {
    $script:logs.Clear(); $script:restarts = 0; $script:keys = 0; $script:notices = 0
    $script:_zoomHealthStart = (Get-Date).AddMinutes(-$appAgeMin)
    $script:_zoomColdGate = @{ Active = $false; Since = $(if ($null -ne $gateAgeMin) { (Get-Date).AddMinutes(-[double]$gateAgeMin) } else { $null }) }
    $script:_zoomRelaunched = $relaunched
    $script:_autoJoinShared = @{ NoResend = $false }
    $fakeProc = New-Object psobject -Property @{ HasExited = $true }
    $script:_zoomBlind = @{ Proc = $fakeProc; File = 'x'; StartedAt = (Get-Date); LastAt = [DateTime]::MinValue; Confirms = 0; Alerted = $false; EverRead = $everRead }
    Step-ZoomBlindCheck
}

$pass = 0; $fail = 0
function Check($name, $got, $want) { if ("$got" -eq "$want") { $script:pass++; "PASS  $name" } else { $script:fail++; "FAIL  $name  got=[$got] want=[$want]" } }

Run-Case $false 1 $null $false
Check 'cold start, app 1 min old, never read: restarts'                   $script:restarts 1
Check 'cold start: no Alt+U or notice (the restart replaces them)'        "$($script:keys)/$($script:notices)" '0/0'
Check 'cold start: link resends are stopped'                              $script:_autoJoinShared.NoResend 'True'

Run-Case $false 4.5 $null $false
Check 'never read, app 4.5 min old: still restarts'                       $script:restarts 1
Run-Case $false 6 $null $false
Check 'never read, app 6 min old and Zoom already open: no restart'       $script:restarts 0
Check 'no restart: Alt+U sent once and the notice shown'                  "$($script:keys)/$($script:notices)" '1/1'
Check 'no restart: the log says it is not restarting and why'             ($script:logs -join '|' -match 'not restarting automatically \(more than 5 minutes') 'True'

Run-Case $false 30 2 $false
Check 'app 30 min old but Zoom started by the app 2 min ago: restarts'    $script:restarts 1
Run-Case $false 30 6 $false
Check 'Zoom started by the app 6 min ago: no restart'                     $script:restarts 0

Run-Case $true 1 $null $false
Check 'the app has read Zoom before: no restart even when young'          $script:restarts 0
Check 'read before: the log says so'                                      ($script:logs -join '|' -match 'has read Zoom before') 'True'
Check 'read before: Alt+U and notice still happen'                        "$($script:keys)/$($script:notices)" '1/1'

Run-Case $false 1 $null $true
Check 'this run is already the automatic restart: no second restart'      $script:restarts 0
Check 'already restarted: the log says so'                                ($script:logs -join '|' -match 'already the automatic restart') 'True'

$script:probeElements = 12
Run-Case $false 1 $null $false
Check 'helper also sees an empty window: nothing happens'                 "$($script:restarts)/$($script:keys)/$($script:notices)" '0/0/0'
$script:probeElements = 90

"RESULT: $pass passed, $fail failed"
