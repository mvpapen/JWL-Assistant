param([string]$Script = 'C:\Users\mvpap\OneDrive\Documents\GitHub\JWL-Assistant\JWL+OBS Assistant v7.0.26j.ps1')

# Tests that every Zoom scan load reading (Step-ZoomLoadReadout) is also written to the log, with the busy share, the level,
# the per-scan shares and the scans running at that moment. The real function is taken from the script.
$t = $null; $e = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Script, [ref]$t, [ref]$e)
if ($e.Count) { throw "parse errors: $($e.Count)" }
$FD = [System.Management.Automation.Language.FunctionDefinitionAst]
$f = $ast.Find({ param($n) $n -is $FD -and $n.Name -eq 'Step-ZoomLoadReadout' }, $true)
if (-not $f) { throw 'Step-ZoomLoadReadout not found' }
. ([scriptblock]::Create($f.Extent.Text))

$script:logs = New-Object System.Collections.Generic.List[string]
function Log($m) { $script:logs.Add([string]$m) }
$script:ShuttingDown = $false
$script:_zoomLoadLevels = @{ Yellow = 45; Red = 65 }
$script:_zoomLoadCum = @{ TotalMs = 0.0; IdleMs = 0.0; Scan = @{} }
$script:_zoomLoad = $null
$script:_zlPrev = $null

$pass = 0; $fail = 0
function Check($name, $got, $want) { if ("$got" -eq "$want") { $script:pass++; "PASS  $name" } else { $script:fail++; "FAIL  $name  got=[$got] want=[$want]" } }

Step-ZoomLoadReadout
Check 'first reading only sets the starting point (no log line)' $script:logs.Count 0

# 10 s with the status scan busy for 7 s, the hand scan for 1 s
$script:_zoomLoadCum.TotalMs = 10000; $script:_zoomLoadCum.IdleMs = 3000
$script:_zoomLoadCum.Scan['Status'] = 7000.0; $script:_zoomLoadCum.Scan['HandAlert'] = 1000.0
$script:_zoomLoad = @{ Active = @{ 'WaitingRoom' = (Get-Date) } }
Step-ZoomLoadReadout
Check 'a reading writes one log line'                  $script:logs.Count 1
Check 'line starts with the window length'             ($script:logs[0] -match '^Zoom scan load \(last 10 s\): 70% RED') 'True'
Check 'line names each scan with its share'            ($script:logs[0] -match 'HandAlert 10%, Status 70%') 'True'
Check 'line names the scans running now'               ($script:logs[0] -match 'running now: WaitingRoom$') 'True'
Check 'the status bar text is still set'               $script:_zoomLoadLiveText 'Zoom scans 70%'

# calm reading: nothing running, nothing finished
$script:_zoomLoadCum.TotalMs = 20000; $script:_zoomLoadCum.IdleMs = 13000
$script:_zoomLoad = @{ Active = @{} }
Step-ZoomLoadReadout
Check 'second line is written'                         $script:logs.Count 2
Check 'calm line: 0% GREEN, no scan finished, none running' ($script:logs[1] -match '^Zoom scan load \(last 10 s\): 0% GREEN \| no scan finished \| running now: none$') 'True'

# too short a reading (under 1 s) writes nothing
$script:_zoomLoadCum.TotalMs = 20500; $script:_zoomLoadCum.IdleMs = 13500
Step-ZoomLoadReadout
Check 'a reading under 1 s is skipped'                 $script:logs.Count 2

# yellow level
$script:_zoomLoadCum.TotalMs = 30500; $script:_zoomLoadCum.IdleMs = 18500
Step-ZoomLoadReadout
Check '50% is YELLOW'                                  ($script:logs[2] -match ': 50% YELLOW ') 'True'

"RESULT: $pass passed, $fail failed"
