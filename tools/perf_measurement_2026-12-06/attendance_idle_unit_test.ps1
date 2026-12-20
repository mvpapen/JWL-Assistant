param([string]$Script = 'C:\Users\mvpap\OneDrive\Documents\GitHub\JWL-Assistant\JWL+OBS Assistant v7.0.26h.ps1')

# Polls / Attendance reading speed (v7.0.26g): outside a live meeting there is one read every 5 minutes (never faster) while the Polls
# panel is in use. The real mode and pacing functions are taken from the script; the schedule and the timer are stand-ins.
$t = $null; $e = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Script, [ref]$t, [ref]$e)
if ($e.Count) { throw "parse errors: $($e.Count)" }
$FD = [System.Management.Automation.Language.FunctionDefinitionAst]
$AS = [System.Management.Automation.Language.AssignmentStatementAst]
function Get-Fn([string]$Name) { $f = $ast.Find({ param($n) $n -is $FD -and $n.Name -eq $Name }, $true); if (-not $f) { throw "function $Name not found" }; return $f }
foreach ($n in 'Get-ZoomAttendanceMode', 'Update-ZoomAttendanceMode', 'Set-ZoomAttendanceNextRead') { . ([scriptblock]::Create((Get-Fn $n).Extent.Text)) }
foreach ($a in $ast.FindAll({ param($n) $n -is $AS -and $n.Left.Extent.Text -eq '$script:_attendanceSchedule' -and $n.Parent -is [System.Management.Automation.Language.NamedBlockAst] }, $true)) { Invoke-Expression $a.Extent.Text }

# --- stand-ins
$script:logs = New-Object System.Collections.Generic.List[string]
$script:timerStarts = New-Object System.Collections.Generic.List[int]
$script:runningStart = $null
$script:nextMeeting = $null
$script:now = [datetime]'2026-12-14 19:40:00'        # a Monday evening
function Log($m) { $script:logs.Add([string]$m) }
function Get-RunningMeetingStart($now, $live) { return $script:runningStart }
function Get-NextMeeting($now) { return $script:nextMeeting }
function Start-AttendanceRefreshTimer { param([int]$IntervalMs = 60000) $script:timerStarts.Add($IntervalMs) }
function Reset([string]$mode) {
    $script:logs.Clear(); $script:timerStarts.Clear(); $script:_attendanceMode = 'ACTIVE'; $script:_pollsActivated = $true
    $script:_attendanceRefreshTimer = $null
    switch ($mode) {
        'IDLE'   { $script:runningStart = $null; $script:nextMeeting = (Get-Date).AddDays(4) }
        'ACTIVE' { $script:runningStart = (Get-Date).AddMinutes(-5); $script:nextMeeting = $null }
        'EASED'  { $script:runningStart = (Get-Date).AddMinutes(-40); $script:nextMeeting = $null }
    }
}
$pass = 0; $fail = 0
function Check($name, $got, $want) { if ("$got" -eq "$want") { $script:pass++; "PASS  $name" } else { $script:fail++; "FAIL  $name  got=[$got] want=[$want]" } }

Reset 'IDLE'
Check 'no live meeting is IDLE'                                       (Get-ZoomAttendanceMode) 'IDLE'
# --- IDLE with the Polls panel in use: every 5 minutes, never faster
Reset 'IDLE'
$r = Set-ZoomAttendanceNextRead 5000
Check 'IDLE, Polls in use: next read in 5 min (asked 5 s)'            $r 300000
Check 'IDLE, Polls in use: the refresh timer is started with 5 min'   ($script:timerStarts -join ',') 300000
Reset 'IDLE'
Check 'IDLE: the "no data" pause of 120 s is raised to 5 min'         (Set-ZoomAttendanceNextRead 120000) 300000
Reset 'IDLE'
Check 'IDLE: a slower pace is kept (10 min stays 10 min)'             (Set-ZoomAttendanceNextRead 600000) 600000
Reset 'IDLE'
[void](Set-ZoomAttendanceNextRead 5000)
Check 'IDLE: the mode change is logged with the new wording'          (@($script:logs | Where-Object { $_ -match 'one read every 5 min while Polls are open' }).Count) 1
# --- IDLE without Polls in use: no automatic reads, the timer is stopped
Reset 'IDLE'; $script:_pollsActivated = $false
Add-Type -AssemblyName System.Windows.Forms
$script:_attendanceRefreshTimer = New-Object System.Windows.Forms.Timer
$r = Set-ZoomAttendanceNextRead 5000
Check 'IDLE, no Polls: no automatic reads (0)'                        $r 0
Check 'IDLE, no Polls: the timer is not restarted'                    $script:timerStarts.Count 0
Check 'IDLE, no Polls: the old timer is removed'                      ($null -eq $script:_attendanceRefreshTimer) 'True'
# --- the live-meeting modes are unchanged
Reset 'ACTIVE'
Check 'live meeting minute 5 is ACTIVE'                               (Get-ZoomAttendanceMode) 'ACTIVE'
Check 'ACTIVE: the asked pace is kept (5 s)'                          (Set-ZoomAttendanceNextRead 5000) 5000
Reset 'EASED'
Check 'live meeting minute 40 is EASED'                               (Get-ZoomAttendanceMode) 'EASED'
Check 'EASED: raised to 5 min as before'                              (Set-ZoomAttendanceNextRead 5000) 300000
Reset 'ACTIVE'; $script:_pollsActivated = $false
Check 'ACTIVE does not depend on _pollsActivated (unchanged)'         (Set-ZoomAttendanceNextRead 5000) 5000

# --- the readout click still reads at once (unchanged path)
Check 'the Polls readout click still calls the delayed read'          ($ast.Extent.Text -match '(?s)\$pollsReadout\.Add_MouseLeftButtonUp.{0,200}Invoke-ZoomAttendanceReadDelayed -DelayMs 500') 'True'

# --- 26h: the "no data" log line says whether the poll panel was found (static checks on the code)
$txt = $ast.Extent.Text
Check 'read script records panel-not-found when only the whole window is read' ($txt -match "elseif \(\`$isFallbackPanel\) \{ 'panel-not-found' \}") 'True'
Check 'read script records no-meeting-window when no Zoom window exists'       ($txt -match "'no-meeting-window'") 'True'
Check 'the state is reset before each read'                                    ($txt -match "Timing = ''; \`$script:_attendanceShared\.PanelState = ''") 'True'
Check 'the no-data log names the missing panel'                                ($txt -match 'Polls panel not found in the Zoom window') 'True'
Check 'the old fixed "no votes" wording remains only as the default'           ([regex]::Matches($txt, 'no votes in the poll results').Count) 1

"RESULT: $pass passed, $fail failed"
