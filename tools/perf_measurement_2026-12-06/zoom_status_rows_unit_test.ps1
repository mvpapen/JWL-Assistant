param([string]$Script = 'C:\Users\mvpap\OneDrive\Documents\GitHub\JWL-Assistant\JWL+OBS Assistant v7.0.26c.ps1')

# Tests the Zoom status scan additions (v7.0.26c): the user's own Participants-list row (host / co-host / participant), the shared status
# parser, the gap gate, the pause after a long scan, and which callers skip that pause. Helper code is taken from the real script by AST.
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$t = $null; $e = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Script, [ref]$t, [ref]$e)
if ($e.Count) { throw "parse errors: $($e.Count)" }
$A = [System.Management.Automation.Language.AssignmentStatementAst]
$V = [System.Management.Automation.Language.VariableExpressionAst]

$wanted = 'partRowRx', 'meMarkRx', 'pickOwnRow', 'parseStatus', 'gapPassed', 'hNameProp', 'hListItem', 'readOwnRow', 'discoverList'
$stmts = $ast.FindAll({ param($n) $n -is $A -and $n.Left -is $V -and ($wanted -contains $n.Left.VariablePath.UserPath) }, $true) | Sort-Object { $_.Extent.StartOffset }
foreach ($w in $wanted) { if (-not ($stmts | Where-Object { $_.Left.VariablePath.UserPath -eq $w })) { throw "helper `$$w not found in the script" } }
foreach ($s in $stmts) { Invoke-Expression $s.Extent.Text }

$fd = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-ZoomStatusPauseMs' }, $true)
if (-not $fd) { throw 'Get-ZoomStatusPauseMs not found' }
. ([scriptblock]::Create($fd.Extent.Text))
# The pause depends on the meeting minute and the schedule: the minute is faked, the schedule and miss counter come from the script
$script:fakeMinute = -1
function Get-ZoomStatusMeetingMinute { return $script:fakeMinute }
foreach ($a in $ast.FindAll({ param($n) $n -is $A -and $n.Left.Extent.Text -in '$script:_statusSchedule', '$script:_statusMissStreak' }, $true)) { Invoke-Expression $a.Extent.Text }
function Get-Pause([int]$Minute, [double]$ScanMs, [bool]$Found, [bool]$Window = $true) { $script:fakeMinute = $Minute; return (Get-ZoomStatusPauseMs $ScanMs $Found $Window) }

$pass = 0; $fail = 0
function Check($name, $got, $want) { if ("$got" -eq "$want") { $script:pass++; "PASS  $name" } else { $script:fail++; "FAIL  $name  got=[$got] want=[$want]" } }

$dn = 'Pleasant Oaks Congregation'
$rowHost = 'Pleasant Oaks Congregation (Host, me), Computer audio muted, Video on, Press tab for more options'
$rowCoHost = 'Pleasant Oaks Congregation (Co-host, me), Computer audio unmuted, Video off, Press tab for more options'
$rowPlain = 'Pleasant Oaks Congregation (me), Computer audio muted, Video on, Press tab for more options'
$rowOther = 'Joyce Nikodem, Computer audio unmuted, Video off, Press tab for more options'
$rowBackup = 'Kingdom Hall Backup (Host), Computer audio muted, Video on, Press tab for more options'
$rowSameName = 'Pleasant Oaks Congregation, Computer audio muted, Video on, Press tab for more options'
$rowWaiting = 'Some Guest, Press Space to admit'
$rowChat = 'Pleasant Oaks Congregation: thank you for the meeting'

# --- which row is the user's
Check 'host row found'                               (& $pickOwnRow @($rowOther, $rowHost, $rowBackup) $dn) 1
Check 'co-host row found (after handing host over)'  (& $pickOwnRow @($rowBackup, $rowOther, $rowCoHost) $dn) 2
Check 'participant row "(me)" found'                 (& $pickOwnRow @($rowOther, $rowPlain) $dn) 1
Check 'a row with the (me) mark wins over a same-name row of another device' (& $pickOwnRow @($rowSameName, $rowHost) $dn) 1
Check '(me) row found even when the display name differs' (& $pickOwnRow @($rowOther, 'Michel von Papen (Co-host, me), Computer audio muted, Video on') $dn) 1
Check 'no (me) row: the row with the display name is used' (& $pickOwnRow @($rowOther, $rowSameName) $dn) 1
Check 'other participants only -> -1'                (& $pickOwnRow @($rowOther, $rowBackup) $dn) -1
Check 'waiting-room row is not the user'             (& $pickOwnRow @($rowWaiting, $rowOther) $dn) -1
Check 'a chat-like line with the name is not a row'  (& $pickOwnRow @($rowChat) $dn) -1
Check 'empty list -> -1'                             (& $pickOwnRow @() $dn) -1
Check 'blank names are skipped'                      (& $pickOwnRow @('', $null, $rowHost) $dn) 2

# --- mic and camera from a tile or row (same words)
$s = & $parseStatus $rowHost;   Check 'host row: muted, camera on'   "$($s.MicOn)/$($s.CameraOn)" 'False/True'
$s = & $parseStatus $rowCoHost; Check 'co-host row: unmuted, camera off' "$($s.MicOn)/$($s.CameraOn)" 'True/False'
$s = & $parseStatus 'Video content Pleasant Oaks Congregation(Host, me), Computer audio unmuted,Video on, Active speaker'
Check 'tile name: unmuted, camera on'                "$($s.MicOn)/$($s.CameraOn)" 'True/True'
$s = & $parseStatus 'Pleasant Oaks Congregation(Host, me)'; Check 'no audio words: mic unknown' ($null -eq $s.MicOn) 'True'

# --- gap gate
$now = [DateTime]::UtcNow.Ticks
Check 'gate: never done -> due'                      (& $gapPassed 0 $now 60) 'True'
Check 'gate: 59 s ago -> not due'                    (& $gapPassed ($now - 59 * 10000000L) $now 60) 'False'
Check 'gate: 60 s ago -> due'                        (& $gapPassed ($now - 60 * 10000000L) $now 60) 'True'

# --- pause after a scan that did not find the user (no live meeting: minute -1)
Check 'pause: found -> 0'                            (Get-Pause -1 8000 $true) 0
Check 'pause: quick scan, not found -> 0'            (Get-Pause -1 150 $false) 0
Check 'pause: 1.9 s, not found -> 0'                 (Get-Pause -1 1900 $false) 0
Check 'pause: 7 s, not found -> 21 s'                (Get-Pause -1 7000 $false) 21000
Check 'pause: 2 s, not found -> 6 s (at least 5 s)'  (Get-Pause -1 2000 $false) 6000
Check 'pause: 40 s, not found -> capped at 60 s'     (Get-Pause -1 40000 $false) 60000
Check 'minute 5 (before the back-off minute): 7 s miss -> 21 s' (Get-Pause 5 7000 $false) 21000
# --- from minute 13 of a live meeting every miss backs off and the pause doubles
$script:_statusMissStreak = 0
$seq = foreach ($i in 1..6) { Get-Pause 30 2300 $false }
Check 'minute 30: repeated misses double the pause (6.9 10 20 40 60 60 s)' ($seq -join ' ') '6900 10000 20000 40000 60000 60000'
Check 'a found scan resets the doubling'              ((Get-Pause 30 200 $true), (Get-Pause 30 2300 $false) -join ' ') '0 6900'
$script:_statusMissStreak = 0
Check 'minute 30: one quick miss still waits (window exists)' (Get-Pause 30 300 $false) 5000
Check 'minute 30: window gone (quick scan) -> no pause' (Get-Pause 30 150 $false $false) 0
# --- end of the live meeting (minute 100+): a miss waits at least 30 s, a found scan is never delayed
Check 'minute 105: found -> 0 (icons stay current)'   (Get-Pause 105 200 $true) 0
$script:_statusMissStreak = 0
Check 'minute 105: miss -> at least 30 s'             (Get-Pause 105 2300 $false) 30000
Check 'minute 110: slow miss keeps the larger pause'  (Get-Pause 110 15000 $false) 45000
Check 'minute 105: window gone (quick scan) -> no pause' (Get-Pause 105 150 $false $false) 0

# --- reading the user's row from a remembered list element (fake UI Automation objects)
function New-FakeList([string[]]$Names, [switch]$Throw) {
    $items = @(foreach ($n in $Names) { [pscustomobject]@{ Cached = [pscustomobject]@{ Name = $n } } })
    $coll = [pscustomobject]@{ Count = $items.Count }
    $coll | Add-Member -MemberType ScriptMethod -Name Item -Value ({ param($i) $items[$i] }.GetNewClosure())
    $list = [pscustomobject]@{}
    $thr = [bool]$Throw
    $list | Add-Member -MemberType ScriptMethod -Name FindAll -Value ({ param($scope, $cond) if ($thr) { throw 'element is gone' }; $coll }.GetNewClosure())
    return $list
}
Check 'cached list: own row returned'                (& $readOwnRow (New-FakeList @($rowOther, $rowCoHost)) $dn) $rowCoHost
Check 'cached list: own row missing -> $null'        ($null -eq (& $readOwnRow (New-FakeList @($rowOther, $rowBackup)) $dn)) 'True'
Check 'cached list: empty -> $null'                  ($null -eq (& $readOwnRow (New-FakeList @()) $dn)) 'True'
Check 'cached list: element gone (exception) -> $null' ($null -eq (& $readOwnRow (New-FakeList @($rowHost) -Throw) $dn)) 'True'

# --- wiring in the script text
$fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Start-ZoomStatusRunspace' }, $true)
$body = $fn.Extent.Text
Check 'Start-ZoomStatusRunspace takes -Force'        ($body -match 'param\(\[switch\]\$Force\)') 'True'
Check 'the pause is skipped by -Force'               ($body -match '-not \$Force -and \$script:_statusNextAt') 'True'
Check 'deep search is gated (not every scan)'        ($body -match "gapPassed \`$Sh\.DeepAt" -and $body -match 'deep-skipped') 'True'
Check 'element count only after the deep search'     ($body -match 'if \(\$deepRan\)') 'True'
Check 'cached list is read after a stale tile'       ($body -match "list-cached" -and $body -match 'readOwnRow \$Sh\.List') 'True'
Check 'Unreadable flag is returned'                  ($body -match 'Unreadable = \$unreadable') 'True'
Check 'SkipDeep (user found earlier, minute 13+) skips the desktop-wide search' ($body -match '-not \$Sh\.SkipDeep') 'True'
Check 'the scan result handler passes WindowExists to the pause' ($ast.Extent.Text -match 'Get-ZoomStatusPauseMs \$scanMs .*WindowExists') 'True'
Check 'readable window without tile does not arm the rejoin' ($body -match 'unreadable -eq \$false' -and $body -match 'ZoomOwnTileHidden') 'True'

$callers = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Start-ZoomStatusRunspace' }, $true)
$forced = @($callers | Where-Object { $_.Extent.Text -match '-Force' }).Count
$plain = @($callers | Where-Object { $_.Extent.Text -notmatch '-Force' }).Count
Check 'callers that skip the pause (join, refresh, auto-start)' $forced 4
Check 'callers that keep the pause (timer tick, periodic refresh)' $plain 2

"RESULT: $pass passed, $fail failed"
