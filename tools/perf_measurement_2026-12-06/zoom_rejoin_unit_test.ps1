param([string]$Script = 'C:\Users\mvpap\OneDrive\Documents\GitHub\JWL-Assistant\JWL+OBS Assistant v7.0.25a.ps1')

# Runs the real Start-ZoomJoinOrRefresh from the app script with every collaborator replaced by a recorder.
$t = $null; $e = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Script, [ref]$t, [ref]$e)
$fd = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Start-ZoomJoinOrRefresh' }, $true)
if (-not $fd) { throw 'Start-ZoomJoinOrRefresh not found' }
. ([scriptblock]::Create($fd.Extent.Text))

$script:calls = [System.Collections.Generic.List[string]]::new()
$script:meetingOpen = $true
function Log { param($m) $script:calls.Add("log:" + ($m -replace '\s+', ' ').Substring(0, [Math]::Min(40, $m.Length))) }
function Get-Process { param($n, $ErrorAction) if ($script:meetingOpen) { [pscustomobject]@{ MainWindowTitle = 'Zoom Meeting' } } else { [pscustomobject]@{ MainWindowTitle = 'Zoom Workplace' } } }
function Reset-ZoomMeetingPanelState { $script:calls.Add('reset') }
function Start-ZoomStartup { param($s) $script:calls.Add('startup') }
function Start-ZoomJoinMeeting { $script:calls.Add('join') }
function Start-ZoomStatusRunspace { $script:calls.Add('status') }

$pass = 0; $fail = 0
function Check($name, $got, $want) { if ("$got" -eq "$want") { $script:pass++; "PASS  $name" } else { $script:fail++; "FAIL  $name  got=[$got] want=[$want]" } }
function Run($since, $found, $open = $true) {
    $script:calls.Clear(); $script:meetingOpen = $open
    $script:_zoomUnreadableSince = $since; $script:ZoomParticipantFound = $found
    Start-ZoomJoinOrRefresh
    return ($script:calls | Where-Object { $_ -notlike 'log:*' }) -join ','
}

Check 'unreadable 20 s, not found -> link sent again'  (Run (Get-Date).AddSeconds(-20) $false) 'reset,startup,join'
Check 'unreadable 20 s: marker cleared afterwards'      $script:_zoomUnreadableSince $null
Check 'unreadable only 5 s -> refresh only'            (Run (Get-Date).AddSeconds(-5) $false) 'status'
Check 'unreadable 15.5 s -> link sent again'           (Run (Get-Date).AddSeconds(-15.5) $false) 'reset,startup,join'
Check 'readable (no marker) -> refresh only'           (Run $null $false) 'status'
Check 'unreadable 30 s but participant found -> refresh only' (Run (Get-Date).AddSeconds(-30) $true) 'status'
Check 'no meeting window -> join via URL (unchanged)'  (Run $null $false $false) 'reset,startup,join'
Check 'no meeting window with stale marker -> join via URL' (Run (Get-Date).AddSeconds(-60) $false $false) 'reset,startup,join'
Check 'watchdog flag reset by the resend'              ($(Run (Get-Date).AddSeconds(-20) $false | Out-Null; $script:_joinWatchdogUsed)) 'False'

"RESULT: $pass passed, $fail failed"
