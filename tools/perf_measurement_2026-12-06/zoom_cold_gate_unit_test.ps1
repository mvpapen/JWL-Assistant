param([string]$Script = 'C:\Users\mvpap\OneDrive\Documents\GitHub\JWL-Assistant\JWL+OBS Assistant v7.0.26n.ps1')

# Tests when the cold-start gate lets Zoom scans through (v7.0.26n): when the meeting window has loaded (60+ elements), when a meeting window has
# existed for 10 s, or after 30 s at the latest; and that every probe result is logged. The real functions come from the script.
$t = $null; $e = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Script, [ref]$t, [ref]$e)
if ($e.Count) { throw "parse errors: $($e.Count)" }
$FD = [System.Management.Automation.Language.FunctionDefinitionAst]
foreach ($n in 'Step-ZoomColdGate', 'Stop-ZoomColdGate') {
    $f = $ast.Find({ param($x) $x -is $FD -and $x.Name -eq $n }, $true); if (-not $f) { throw "$n not found" }
    . ([scriptblock]::Create($f.Extent.Text))
}
$script:logs = New-Object System.Collections.Generic.List[string]
function Log($m) { $script:logs.Add([string]$m) }
function Write-ThrottledLog($k, $m, $s) { $script:logs.Add([string]$m) }
$script:next = $null
function Read-ZoomProbe($File) { return $script:next }
function New-ZoomProbe { return @{ Proc = (New-Object psobject -Property @{ HasExited = $true }); File = 'x'; StartedAt = Get-Date } }

function Gate([double]$ageSecs) {
    $script:logs.Clear()
    $script:ShuttingDown = $false; $script:_zoomScansStopped = $false
    $script:_autoJoinShared = @{ Hold = $true }
    $script:_zoomColdGate = @{ Active = $true; Since = (Get-Date).AddSeconds(-$ageSecs); Proc = (New-Object psobject -Property @{ HasExited = $true }); File = 'x'; StartedAt = Get-Date; JoinSeen = $false; Timer = $null; LoadedAt = $null; LoadedElements = 0; MeetingSeenAt = $null }
}
$pass = 0; $fail = 0
function Check($name, $got, $want) { if ("$got" -eq "$want") { $script:pass++; "PASS  $name" } else { $script:fail++; "FAIL  $name  got=[$got] want=[$want]" } }

# a meeting window that loaded
Gate 8; $script:next = @{ Elements = 63; WinCount = 2; Join = $false; Windows = '' }
Step-ZoomColdGate
Check 'loaded window (63 elements): the gate opens'               $script:_zoomColdGate.Active 'False'
Check 'loaded: the moment and size are remembered'                "$($script:_zoomColdGate.LoadedElements)/$([bool]$script:_zoomColdGate.LoadedAt)" '63/True'
Check 'loaded: the join hold is released'                         $script:_autoJoinShared.Hold 'False'
Check 'every probe result is logged'                              ($script:logs -join '|' -match 'Zoom cold-start check: 8 s after Zoom was started - 2 meeting window\(s\), most elements in one: 63') 'True'

# a meeting window that exists but stays empty: 10 s after it was first seen
Gate 8; $script:next = @{ Elements = 5; WinCount = 1; Join = $false; Windows = '' }
Step-ZoomColdGate
Check 'window seen (5 elements): the gate stays closed at first'  $script:_zoomColdGate.Active 'True'
Check 'window seen: the time is noted'                            ([bool]$script:_zoomColdGate.MeetingSeenAt) 'True'
$script:_zoomColdGate.MeetingSeenAt = (Get-Date).AddSeconds(-11)
Step-ZoomColdGate
Check 'window has existed for 10 s: the gate opens'               $script:_zoomColdGate.Active 'False'
Check 'that release says why'                                     ($script:logs -join '|' -match 'a meeting window has existed for 10 s') 'True'
Check 'no loaded size is remembered for such a release'           ([bool]$script:_zoomColdGate.LoadedAt) 'False'

# no meeting window at all
Gate 12; $script:next = @{ Elements = 0; WinCount = 0; Join = $false; Windows = '' }
Step-ZoomColdGate
Check 'no window yet, 12 s: the gate stays closed'                $script:_zoomColdGate.Active 'True'
Gate 31; $script:next = @{ Elements = 0; WinCount = 0; Join = $false; Windows = '' }
Step-ZoomColdGate
Check 'no window after 30 s: released anyway'                     $script:_zoomColdGate.Active 'False'
Check 'that release says 30 s'                                    ($script:logs -join '|' -match 'no loaded meeting window after 30 s') 'True'

# a Join dialog
Gate 6; $script:next = @{ Elements = 0; WinCount = 0; Join = $true; Windows = '' }
Step-ZoomColdGate
Check 'Join dialog: the Join search is released'                  $script:_autoJoinShared.Hold 'False'
Check 'Join dialog: scans stay held back'                         $script:_zoomColdGate.Active 'True'

# the helper gave no answer
Gate 6; $script:next = $null
Step-ZoomColdGate
Check 'no answer from the helper is logged'                       ($script:logs -join '|' -match 'the helper gave no answer') 'True'

"RESULT: $pass passed, $fail failed"
