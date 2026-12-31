# =============================================================================
# JWL Assistant - Zoom module (v7.1.0 split, stage 1)
# =============================================================================
# Everything the app does with Zoom: the Zoom helper adapter (ZoomHelper\JWL-ZoomHelper.ps1), the status read, the Participants / Polls /
# Attendance steps, Auto Hand Alert, Auto-Admit and the Zoom join. Loaded by the main script with
#     . (Join-Path $PSScriptRoot 'Zoom\JWL-Zoom.ps1')
# so it runs in the main script's scope: every $script: variable and function works exactly as before. Build.ps1 inlines this file
# before ps2exe compiles the app. Generated from the main script by tools\Split-ZoomModule.ps1 (code moved as it was, nothing edited).
# Do not rely on $PSScriptRoot / $MyInvocation in here: they describe this file, not the main script.
# =============================================================================

# ##INDEX-BEGIN (written by tools\Update-Index.ps1 - do not edit by hand; search for a [TAG] to jump to a section)
# ##
# ## [ZOOM-HELPER] Zoom helper adapter
# ##     Runs ZoomHelper\JWL-ZoomHelper.ps1 (a separate process) and sends the mic / camera presses through it; fallbacks when it fails.
# ##     Functions: Get-ZoomHelperPaths, Test-ZoomHelperEnabled, Stop-ZoomHelperProcess, Test-ZoomHelperRetryOver, Test-ZoomHelperStatusEnabled
# ##                Test-ZoomHelperWaitingEnabled, Test-ZoomHelperAttendanceEnabled, Test-ZoomHelperHandEnabled, Test-ZoomHelperPressEnabled
# ##                Send-ZoomKeysDirect, Stop-ZoomPressRunspace, Complete-ZoomPress, Step-ZoomPress, Send-ZoomToggleKey
# ##
# ## [ZOOM-PACING] Scan pacing, load and health
# ##     How often each Zoom scan may run, pausing scans, the scan load readout and the Zoom health events.
# ##     Functions: Get-ZoomScansRunning, Suspend-ZoomScans, Switch-ZoomScanPause, Test-ZoomInputBusy, Test-ZoomAttendanceYield, Stop-ZoomScanners
# ##                Get-ZoomScanPauseMs, Get-ZoomStatusPauseMs, Get-ZoomStatusMeetingMinute, Test-ZoomWaitingRoomEased, Get-ZoomWaitingRoomPauseMs
# ##                Reset-ZoomWaitingRoomPacing, Get-ZoomLoadCoverage, Register-ZoomScanLoad, Test-ZoomMicChangeExplained, Add-ZoomHealthEvent
# ##                Get-ZoomHealthWarn, Step-ZoomLoadReadout
# ##
# ## [ZOOM-HANDALERT] Hand Alert and Auto Hand Alert
# ##     The yellow hand overlay, its monitor / position / timer, and the scan that raises it when someone raises a hand.
# ##     Functions: Initialize-HandAlertWpf, Set-HandAlertMonitorChoice, Test-HandAlertMonitor, Get-HandAlertPosition, Get-HandAlertUpSeconds
# ##                Get-HandAlertScreen, New-HandAlertWindow, Show-HandAlertOverlay, Hide-HandAlertOverlay, Switch-HandAlertOverlay
# ##                Test-AutoHandAlertEnabled, Get-HandScanMode, Update-HandScanMode, Switch-HandScanOverride, Set-HandScanOverride
# ##                Get-HandScanChoices, New-HandScanDotBitmap, Show-HandScanModeMenu, Stop-AutoHandScanRunspace, Start-AutoHandScan
# ##                Complete-AutoHandScan, Start-AutoHandAlertMonitor, Stop-AutoHandAlertMonitor
# ##
# ## [ZOOM-ADMIT] Waiting room and Auto-Admit
# ##     The waiting room scan, the list of known guests, admitting them, the Admit button and its prompts.
# ##     Functions: Get-ZoomAutoAdmitListPath, Get-ZoomAdmissionLogPath, Get-NormalizedZoomName, Import-ZoomAutoAdmitList, Save-ZoomAutoAdmitList
# ##                Add-ZoomAutoAdmitEntry, Test-ZoomAutoAdmitKnown, Add-ZoomAdmissionLogEntry, Show-ZoomAddToAutoAdmitPrompt
# ##                Stop-ZoomAutoAdmitForNow, Show-ZoomAutoAdmitManagerDialog, Start-AdmitHeartbeat, Stop-AdmitHeartbeat
# ##                Update-ZoomAdmitButtonVisual, Start-WaitingRoomRunspace, Start-WaitingRoomMonitoring, Stop-WaitingRoomMonitoring
# ##
# ## [ZOOM-POLLS] Polls and Attendance
# ##     Launching the poll, reading the votes under the Polls button, the read timing and modes.
# ##     Functions: Set-ZoomPollsWindow, Start-ZoomFirstPoll, Start-PollsRunspace, Start-ZoomAutoPolls, Start-AttendanceRunspace
# ##                Invoke-ZoomAttendanceReadDelayed, Request-ZoomAttendanceRetry, Get-ZoomAttendanceMode, Update-ZoomAttendanceMode
# ##                Set-ZoomAttendanceNextRead, Start-AttendanceRefreshTimer, Stop-AttendanceRefreshTimer, Get-ZoomPollAttendance
# ##
# ## [ZOOM-PANELS] Participants panel and meeting panels
# ##     Opening the Participants panel and the Polls panel in order, and the per-meeting state they share.
# ##     Functions: Start-ParticipantsPanelRunspace, Reset-ZoomMeetingPanelState, Start-ZoomPanelsSequence
# ##
# ## [ZOOM-FOCUS] Focus Mode and meeting info
# ##     Zoom Focus Mode state, its button and toggle, and meeting participant info.
# ##     Functions: Get-ZoomFocusModeState, Get-ZoomMeetingParticipantInfo, Update-ZoomFocusButtonVisual, Switch-ZoomFocusMode
# ##
# ## [ZOOM-KEYS] Mic, camera and mute keys
# ##     Unmute, camera on, Mute All, giving Zoom the focus, the key check, and the Alt+U fallback.
# ##     Functions: Enable-ZoomAudioIfMuted, Show-ZoomAutoToggleWarning, Register-ZoomKeyVerify, Step-ZoomKeyVerify, Set-ZoomWindowFocus
# ##                Set-ZoomMuteAll, Enable-ZoomCamera, Send-ZoomParticipantsKey
# ##
# ## [ZOOM-PROJECT] Zoom on the projector monitor
# ##     Moving Zoom to the projector / back (phases, target rectangle) and the Zoom toggle menu.
# ##     Functions: Get-ZoomTargetRect, Show-ZoomOnMonitor, Hide-ZoomFromMonitor, Restore-ZoomFromMonitor, Get-ZoomProjectorScreens
# ##                Get-ZoomProjectorScreen, Invoke-ZoomPhaseOff, Invoke-ZoomPhaseOn, Stop-AutoToggleForZoomToggle, Test-ZoomToggleLocked
# ##                Invoke-ZoomToggleToMonitor, Show-ZoomToggleMenu
# ##
# ## [ZOOM-STATUS] Status read, cold start and buttons
# ##     Finding Zoom, the cold-start gate, the status scan (mic / camera / in meeting), the Zoom button icons and the status timer.
# ##     Functions: Test-ZoomInstalled, Start-ZoomProcess, Get-ZoomUIAutomationRoot, New-ZoomProbe, Read-ZoomProbe, Start-ZoomColdGate
# ##                Stop-ZoomColdGate, Step-ZoomColdGate, Start-ZoomStatusRunspace, Update-ZoomStatusIcons, Update-ZoomStatusTooltips
# ##                Update-ZoomJoinButtonVisual, Start-ZoomStatusMonitoring, Stop-ZoomStatusMonitoring
# ##
# ## [ZOOM-JOIN] Joining the meeting
# ##     Join / refresh, the join watchdog and the link launch.
# ##     Functions: Start-ZoomJoinWatchdog, Start-ZoomJoinMeeting, Start-ZoomJoinOrRefresh
# ##
# ## [ZOOM-OTHER] Other Zoom functions
# ##     Reminder pop-up, audio-activity check and anything else about Zoom.
# ##     Functions: Show-ZoomReminderPopup, Test-ZoomAudioActive
# ##
# ##     [ZOOM-STATE]  the start-up variables of this area (blocks labelled 'moved from the main script')
# ##INDEX-END (131 functions in 12 sections)

# ##==========================================================================
# ## [ZOOM-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.0.27p, line 682): $script:ZoomMicStatus ... $script:ZoomCameraStatus (2 items) ----
# Zoom status tracking
$script:ZoomMicStatus = $null    # null=unknown, $true=on, $false=off
$script:ZoomCameraStatus = $null # null=unknown, $true=on, $false=off

# ##==========================================================================
# ## [ZOOM-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.0.27p, line 686): $script:ZoomStatusTimer ... $script:ZoomCamLocked (4 items) ----
$script:ZoomStatusTimer = $null  # Timer for checking Zoom status
$script:ZoomParticipantFound = $false
$script:ZoomMicLocked = $false       # True while Auto Toggle is active and mic button is locked
$script:ZoomCamLocked = $false       # True while Auto Toggle is active and camera button is locked

# ##==========================================================================
# ## [ZOOM-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.0.27p, line 692): $script:_participantsAutoOpened ... $script:ZoomFocusModeStoppedAt (5 items) ----
$script:_participantsAutoOpened = $false  # Guard: open Participants panel only once per meeting
$script:ZoomInMeeting = $false   # Track whether a Zoom Meeting window/participant is active
$script:ZoomFocusModeOn = $false # Track Focus Mode state (our best guess)
$script:ZoomFocusStatusTimer = $null # Timer for polling Focus Mode state after manual toggle
$script:ZoomFocusModeStoppedAt = $null # Timestamp of last Focus Mode stop (Zoom needs ~60s before re-enabling)

# ##==========================================================================
# ## [ZOOM-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.0.27p, line 698): $script:_zoomStatusRS ... $script:_statusScanStartedAt (2 items) ----
$script:_zoomStatusRS = $null        # Persistent STA runspace for Zoom UIA scans (created once, reused)
$script:_statusScanStartedAt = $null # Timestamp of the in-flight status scan; used to detect a stuck runspace

# ##==========================================================================
# ## [ZOOM-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.0.27p, line 701): $script:_pollsStartTimer ... $script:_zoomNotFoundStreak (6 items) ----
$script:_pollsStartTimer = $null      # One-shot timer that fires Start-ZoomFirstPoll off the join-timer tick
$script:_pollsActivated = $false      # True once Polls have been started (manually or auto)
$script:_pollsAutoFailCount = 0       # Failed automatic Polls attempts this meeting (limits retries)
$script:_participantsFailCount = 0    # Failed automatic Participants-panel attempts this meeting (limits retries)
$script:_panelsPollsPending = $false  # Polls wait for the Participants step to finish first
$script:_zoomNotFoundStreak = 0       # Consecutive not-found cycles; resets _pollsActivated only after 2+

# ##==========================================================================
# ## [ZOOM-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.0.27p, line 774): $script:ZoomAttendanceCount ... $script:_pollsPollTimer (12 items) ----
$script:ZoomAttendanceCount = $null   # Last read attendance: [pscustomobject]@{Answered=N; Total=M}
$script:_attendanceRefreshTimer = $null  # Repeating timer: re-reads attendance every 5 min
$script:_attendanceOneShotTimer = $null  # One-shot timer for initial attendance read
$script:_attendanceRunspace = $null  # Background runspace for non-blocking UI-Automation read
$script:_attendancePS = $null  # PowerShell instance running inside the runspace
$script:_attendanceAsyncResult = $null  # BeginInvoke handle
$script:_attendancePollTimer = $null  # 200ms UI-thread timer that checks runspace completion
$script:_attendanceScanStartedAt = $null  # When the in-flight scan began (stuck-runspace recovery)
$script:_pollsRunspace = $null  # Background runspace for open-panel + start-poll sequence
$script:_pollsPS = $null
$script:_pollsAsyncResult = $null
$script:_pollsPollTimer = $null  # 200ms completion-check timer for polls runspace

# ##==========================================================================
# ## [ZOOM-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.0.27p, line 792): $script:WaitingRoomMonitorTimer ... $script:_handModeWhy (37 items) ----
# Zoom Auto-Admit (Waiting Room) state. MUST stay in a background runspace, never the UI
# thread - a real scan on this system has measured up to 70+ seconds, which would freeze
# the whole app if run synchronously (confirmed - this was tried and caused a hard freeze).
$script:WaitingRoomMonitorTimer = $null  # Always-on timer (ticks every 3s, self-gates on config+meeting state)
$script:_waitingRoomRS = $null           # Persistent STA runspace; closed+recreated if a scan gets truly stuck
$script:_waitingRoomPS = $null
$script:_waitingRoomAsyncResult = $null
$script:_waitingRoomPollTimer = $null    # 200ms completion-check timer for the waiting-room runspace
$script:_waitingRoomScanStartedAt = $null  # When the in-flight scan began (for the stuck-runspace recovery)
$script:ZoomAutoAdmitList = @()          # Master list: [{ Name; NormalizedName; AutoAdmit }]
$script:_zoomAutoAdmitManagerListView = $null  # Set while the Manager dialog is open, for live-refresh
$script:_waitingRoomPrevNames = @{}      # NormalizedName -> display Name seen waiting last scan (disappearance detection)
$script:_waitingRoomLastAttempt = @{}    # NormalizedName -> [DateTime] of last admit attempt (throttles repeat SendKeys/focus-steal)
$script:_waitingRoomAdmitCooldownMs = 20000  # min gap between repeat admit attempts for the same still-waiting person
$script:_waitingRoomPromptedNames = New-Object System.Collections.Generic.HashSet[string]  # already prompted this run
$script:_waitingRoomHasUnknownWaiting = $false  # true while an unrecognized guest is known to be waiting - keeps the Admit button orange across scan cycles
$script:_waitingRoomNextAt = [DateTime]::MinValue  # earliest start of the next Waiting Room scan (pause after a scan, see Get-ZoomScanPauseMs)
$script:_waitingRoomLastActiveAt = $null   # when a guest was last seen waiting / admitted: the short pause applies for WaitingRoomBusySec after it
$script:_waitingRoomScanIntervalMs = 0     # start-to-start time of the last two Waiting Room scans (worst-case wait before a guest is looked at)
$script:_waitingRoomMode = 'NORMAL'        # NORMAL / EASED (see Get-ZoomWaitingRoomPauseMs); logged when it changes
$script:_waitingRoomFirstSeen = @{}        # NormalizedName -> [DateTime] the guest was first seen waiting (admission delay measurement)
$script:_waitingRoomAdmitStats = @{ N = 0; TotalMs = 0; MaxMs = 0 }  # first seen -> admitted, reported in the scan load summary
# Status scan (mic/camera icons) in a live meeting, minutes after the scheduled start (see Get-ZoomStatusPauseMs): from BackoffFromMinute a scan that
# finds neither the tile nor the Participants row backs off (doubling pause, max 60 s) and skips the desktop-wide fallback once the user was found
# earlier; from SlowFromMinute such a scan waits at least SlowSeconds. A scan that finds the user is never delayed.
$script:_statusSchedule = @{ BackoffFromMinute = 13; SlowFromMinute = 100; SlowSeconds = 30 }
# Cold Zoom start (the app starts Zoom itself): a new Zoom shows an empty window frame for up to a minute or more. If the app reads it then, its
# UI Automation view of that window stays an empty frame for good (seen 2026-12-15: the app saw 5-9 elements while a new process saw 68-104).
# So until a short-lived helper process sees the meeting window loaded (see Step-ZoomColdGate) no scan, Auto Polls or Join-button search touches Zoom.
$script:_zoomColdGate = @{ Active = $false; Since = $null; Proc = $null; File = $null; StartedAt = $null; JoinSeen = $false; Timer = $null; LoadedAt = $null; LoadedElements = 0; MeetingSeenAt = $null }
$script:_statusMissStreak = 0              # status scans in a row that did not find the user although the meeting window exists
$script:_statusLastFoundAt = $null         # when the user was last found by a status scan (this app run)
$script:_statusNextAt = $null              # earliest start of the next Zoom status scan after a long scan that did not find the user (see Get-ZoomStatusPauseMs)
$script:_autoHandLastScanMs = 0            # duration of the last Auto Hand Alert scan (sets the pause before the next one)
$script:_attendanceNoDataStreak = 0        # Attendance reads in a row without poll data (the pause between reads grows with it)
$script:_zoomLoad = $null                  # scan load measurement (see Register-ZoomScanLoad)
$script:_zoomLoadSummarySec = 300          # how often the scan load summary is logged
$script:_zoomLoadCum = @{ TotalMs = 0.0; IdleMs = 0.0; Scan = @{} }   # running totals of the scan load (see Register-ZoomScanLoad, Step-ZoomLoadReadout)
$script:_zoomScansStopped = $false         # set when the app is closing: no Zoom scan starts any more (see Stop-ZoomScanners)
$script:_attendanceYieldSince = $null      # since when Attendance is held back by a slow Waiting Room / Hand scan (see Test-ZoomAttendanceYield)
# Pacing of the background Zoom scans: pause = Factor x last scan time, between Min and Max (see Get-ZoomScanPauseMs).
# Waiting Room: the short pause (Min) is kept for WaitingRoomBusySec after a guest was seen, so admitting stays as quick as before.
$script:_zoomPace = @{
    WaitingRoomFactor = 0.5; WaitingRoomMinMs = 3000; WaitingRoomMaxMs = 10000; WaitingRoomBusySec = 120
    # Waiting Room EASED mode: from this minute of a LIVE meeting (just before the Auto Hand scan gets busy) the pause is at least EasedMs, so Zoom is
    # not asked too often by all scans. A guest seen waiting or admitted brings back the short pause for WaitingRoomBusySec.
    WaitingRoomEaseFromMinute = 13; WaitingRoomEasedMs = 8000
    HandFactor        = 0.5; HandMinMs = 1000; HandMaxMs = 8000
    NoDataRampMs      = @(0, 0, 0, 90000, 90000, 90000, 120000)   # extra minimum pause after Nth read in a row without data (index capped)
}
# Auto Hand Alert scan speed during a live meeting (see Get-HandScanMode). Minutes after the scheduled start, both ends inclusive;
# FAST inside the range; outside it the scan is PAUSED (grey: no automatic scan at all) while the meeting is live. LiveMinutes: how long
# after the start a meeting still counts as live. With NO live meeting the scan runs SLOW (red, one scan per SlowSeconds) for testing.
# Also = extra FAST ranges after the first one (same rules). Weekday: a second range from minute 60 for 35 minutes (60..94); the live meeting itself ends at LiveMinutes.
$script:_handSchedule = @{
    SlowSeconds = 10; LiveMinutes = 120
    Weekday     = @{ FastFrom = 15; FastTo = 26; Also = @(@{ FastFrom = 60; FastTo = 94 }) }    # Mon-Fri
    Weekend     = @{ FastFrom = 45; FastTo = 109 }   # Sat-Sun
}
$script:_handForceMode = ''                 # manual choice from the A dot: '' = follow the meeting schedule, or 'FAST' / 'SLOW' / 'IDLE' forced (never saved; ends with Auto Hand Alert)
$script:_handScanMode = 'FAST'          # last mode: FAST / SLOW / IDLE / OFF (drives the colour of the A dot)
$script:_handModeAt = [DateTime]::MinValue
$script:_handModeWhy = ''

# ##==========================================================================
# ## [ZOOM-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.0.27p, line 856): $script:_attendanceSchedule ... $script:_attendanceOpenNow (5 items) ----
# Attendance (poll count) reading speed (see Get-ZoomAttendanceMode). The count matters from when the poll opens (before the meeting) until
# ActiveToMinute minutes after the scheduled start; later it only needs a refresh now and then (late answers); outside a live meeting there is
# one read every EasedSeconds while the Polls panel is in use (a click on the Polls readout still reads at once). Weekday and weekend meetings use the same minutes.
# EarlyMinutes: how long before the start a meeting counts as "about to begin" (the poll is opened ahead of the start).
$script:_attendanceSchedule = @{ ActiveToMinute = 12; EasedSeconds = 300; LiveMinutes = 120; EarlyMinutes = 30 }
$script:_attendanceMode = 'ACTIVE'      # last mode: ACTIVE / EASED / IDLE
$script:_attendanceModeWhy = ''
$script:_attendanceLastOpenAt = $null   # when a hidden Polls window was last opened to be read (at most once per 5 min, see Start-AttendanceRunspace)
$script:_attendanceOpenNow = $false

# ##==========================================================================
# ## [ZOOM-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.0.27p, line 875): $script:HandOverlayWindow ... $script:_autoHandDiagLogged (14 items) ----
# Hand Alert overlay state
$script:HandOverlayWindow = $null
$script:HandOverlayTimer = $null
$script:HandOverlayVisible = $false
$script:HandAlertWpfLoaded = $false
$script:HandAlertButtonTimer = $null
$script:_autoHandTimer = $null          # Auto Hand Alert: drives the background participant-list scan
$script:_autoHandRS = $null
$script:_autoHandPS = $null
$script:_autoHandAsync = $null
$script:_autoHandScanStartedAt = $null
$script:_autoHandNextAt = [DateTime]::MinValue
$script:_autoHandPrev = @{}             # normalized names that had a raised hand in the previous scan
$script:_autoHandShown = $false         # the visible overlay was opened by Auto Hand Alert (so it may close it early)
$script:_autoHandDiagLogged = $false

# ##==========================================================================
# ## [ZOOM-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.0.27p, line 895): $script:_zoomJoinInProgress ... $script:_zoomAlertFlashFrame (3 items) ----
$script:_zoomJoinInProgress = $false  # Guard: prevent concurrent join attempts
$script:_zoomAlertFlashTimer = $null  # Flashes mic/cam buttons when AT active but they are off
$script:_zoomAlertFlashFrame = 0

# ---- moved from the main script (v7.0.27p, line 940): Initialize-HandAlertWpf ... $script:_handScanMenuClassic (19 items) ----
# ##==========================================================================
# ## [ZOOM-HANDALERT] Hand Alert and Auto Hand Alert - The yellow hand overlay, its monitor / position / timer, and the scan that raises it when someone raises a hand.
# ##==========================================================================

function Initialize-HandAlertWpf {
    if ($script:HandAlertWpfLoaded) { return }
    try {
        Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
        $script:HandAlertWpfLoaded = $true
    }
    catch {
        try { Log "Hand Alert: failed to load WPF assemblies: $_" } catch {}
    }
}

function Set-HandAlertMonitorChoice([int]$index) {
    # Saves the monitor chosen in Settings by number AND device name. Get-HandAlertScreen prefers the device name
    # (so the alert survives Windows renumbering the displays); before, only the number was saved and the old
    # name kept pulling the alert back to the previously used monitor.
    if ($index -lt 0) { return }
    $script:Cfg.Zoom.HandAlertMonitor = $index
    try {
        if ($script:_handMonDevs -and $index -lt @($script:_handMonDevs).Count) {
            $script:Cfg.Zoom.HandAlertMonitorName = [string]$script:_handMonDevs[$index]
        }
        else { $script:Cfg.Zoom.HandAlertMonitorName = '' }
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Set-HandAlertMonitorChoice #1' "Zoom: ignored error in Set-HandAlertMonitorChoice #1 - $($_.Exception.Message)" 300 } }
}

function Test-HandAlertMonitor {
    # Settings test: shows the Hand Alert on the selected monitor for 3 seconds (any alert already showing is replaced)
    try {
        if ($script:HandOverlayTimer) { try { $script:HandOverlayTimer.Stop() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Test-HandAlertMonitor #1' "Zoom: ignored error in Test-HandAlertMonitor #1 - $($_.Exception.Message)" 300 } }; $script:HandOverlayTimer = $null }
        if ($script:HandAlertButtonTimer) { try { $script:HandAlertButtonTimer.Stop(); $script:HandAlertButtonTimer.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Test-HandAlertMonitor #2' "Zoom: ignored error in Test-HandAlertMonitor #2 - $($_.Exception.Message)" 300 } }; $script:HandAlertButtonTimer = $null }
        if ($script:HandOverlayWindow) { try { $script:HandOverlayWindow.Close() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Test-HandAlertMonitor #3' "Zoom: ignored error in Test-HandAlertMonitor #3 - $($_.Exception.Message)" 300 } } }
        $script:HandOverlayWindow = $null
        $script:HandOverlayVisible = $false
        try { if ($btnHandAlert) { $btnHandAlert.BackColor = [Drawing.Color]::FromArgb(64, 64, 64) } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Test-HandAlertMonitor #4' "Zoom: ignored error in Test-HandAlertMonitor #4 - $($_.Exception.Message)" 300 } }
        Log "Hand Alert: test on monitor $([int]$script:Cfg.Zoom.HandAlertMonitor + 1) ($([string]$script:Cfg.Zoom.HandAlertMonitorName))"
        Show-HandAlertOverlay
        # The test always closes after 3 s, also when Up/time is off (then the overlay has no timer of its own)
        $t = $script:HandOverlayTimer
        if (-not $t) {
            $t = New-Object System.Windows.Threading.DispatcherTimer
            $t.Add_Tick({ param($src, $e)
                    try { $src.Stop() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Test-HandAlertMonitor (t Tick) #1' "Zoom: ignored error in Test-HandAlertMonitor (t Tick) #1 - $($_.Exception.Message)" 300 } }
                    Hide-HandAlertOverlay
                })
            $script:HandOverlayTimer = $t
        }
        $t.Stop(); $t.Interval = [TimeSpan]::FromSeconds(3); $t.Start()
    }
    catch { Log "Hand Alert test failed: $_" }
}

function Get-HandAlertPosition {
    # Where the hand shows on the Hand Alert monitor: Left (default) / Center / Right
    try {
        $p = [string]$script:Cfg.Zoom.HandAlertPosition
        if ($p -in @('Left', 'Center', 'Right')) { return $p }
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Get-HandAlertPosition #1' "Zoom: ignored error in Get-HandAlertPosition #1 - $($_.Exception.Message)" 300 } }
    return 'Left'
}

function Get-HandAlertUpSeconds {
    # Up/time from Settings: seconds the Hand Alert stays up (10-180, default 60); 0 = no timer, stays until clicked
    try {
        if ($script:Cfg.Zoom.Contains('HandAlertTimed') -and -not [bool]$script:Cfg.Zoom.HandAlertTimed) { return 0 }
        $s = 60
        if ($script:Cfg.Zoom.Contains('HandAlertSeconds')) { $s = [int]$script:Cfg.Zoom.HandAlertSeconds }
        return [math]::Max(10, [math]::Min(180, $s))
    }
    catch { return 60 }
}

function Get-HandAlertScreen {
    try {
        # Force log the config value first
        $configVal = "NOT_FOUND"
        $configName = ""
        if ($script:Cfg -and $script:Cfg.Zoom) {
            if ($script:Cfg.Zoom.Contains('HandAlertMonitor')) { $configVal = $script:Cfg.Zoom.HandAlertMonitor }
            if ($script:Cfg.Zoom.Contains('HandAlertMonitorName')) { $configName = [string]$script:Cfg.Zoom.HandAlertMonitorName }
        }
        Log "HAND ALERT DEBUG: Config HandAlertMonitor = $configVal (last known device='$configName')"

        # Use the Win32 per-monitor enumeration (RoiScreen) instead of System.Windows.Forms.Screen:
        # it reports each monitor's OWN DPI, whereas WinForms' Screen DPI reflects only the calling
        # thread's current DPI-awareness context (effectively always the primary monitor's scale).
        # That mismatch is what could make the overlay land on/size for the wrong monitor when
        # monitors run at different Windows display-scaling percentages.
        $monitors = [RoiScreen]::Monitors()
        Log "HAND ALERT DEBUG: Found $($monitors.Count) screens total"

        # Ensure primary monitor is always index 0, others after (matches the Settings combo box order)
        $monitors = $monitors | Sort-Object @{ Expression = { -not $_.Primary } }, Name

        # Log all screens BEFORE selection
        for ($i = 0; $i -lt $monitors.Count; $i++) {
            $s = $monitors[$i]
            Log "HAND ALERT DEBUG: Screen[$i]: $($s.Name) $($s.Bounds.Width)x$($s.Bounds.Height) at $($s.Bounds.Left),$($s.Bounds.Top) Primary=$($s.Primary) dpi=$($s.Dpi)"
        }

        if (-not $monitors -or $monitors.Count -eq 0) {
            Log "HAND ALERT DEBUG: No screens found, using primary fallback"
            $pb = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
            return [PSCustomObject]@{ Bounds = $pb; DpiScale = 1.0; Name = ''; Primary = $true }
        }

        $index = 0
        if ($script:Cfg -and $script:Cfg.Zoom -and $script:Cfg.Zoom.Contains('HandAlertMonitor')) {
            $index = [int]$script:Cfg.Zoom.HandAlertMonitor
        }
        Log "HAND ALERT DEBUG: Using index $index (before bounds check)"

        if ($index -lt 0 -or $index -ge $monitors.Count) {
            Log "HAND ALERT DEBUG: Index $index out of bounds, resetting to 0"
            $index = 0
        }

        # Self-heal against monitor re-ordering/renumbering (e.g. after unplugging a display or a
        # driver update): if we recorded which physical monitor was selected last time (by its
        # stable Win32 device name), prefer that monitor even if its index shifted.
        if ($configName) {
            $byName = -1
            for ($i = 0; $i -lt $monitors.Count; $i++) { if ($monitors[$i].Name -eq $configName) { $byName = $i; break } }
            if ($byName -ge 0 -and $byName -ne $index) {
                Log "HAND ALERT DEBUG: Configured index $index no longer matches last known device '$configName'; re-matched to index $byName"
                $index = $byName
            }
            elseif ($byName -lt 0) {
                Log "HAND ALERT DEBUG: Last known device '$configName' not found among current screens; falling back to index $index"
            }
        }

        $m = $monitors[$index]
        # Remember which physical monitor this index resolved to, so a future run can self-heal
        # if Windows re-orders/renumbers displays.
        try { if ($script:Cfg -and $script:Cfg.Zoom) { $script:Cfg.Zoom.HandAlertMonitorName = $m.Name } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Get-HandAlertScreen #1' "Zoom: ignored error in Get-HandAlertScreen #1 - $($_.Exception.Message)" 300 } }

        Log "HAND ALERT DEBUG: Selected screen: $($m.Name) bounds=$($m.Bounds.Left),$($m.Bounds.Top),$($m.Bounds.Width),$($m.Bounds.Height) dpi=$($m.Dpi)"

        return [PSCustomObject]@{
            Bounds   = $m.Bounds
            DpiScale = [double]$m.Dpi / 96.0
            Name     = $m.Name
            Primary  = $m.Primary
        }
    }
    catch {
        Log "HAND ALERT DEBUG: Exception in Get-HandAlertScreen: $($_.Exception.Message)"
        $pb = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
        return [PSCustomObject]@{ Bounds = $pb; DpiScale = 1.0; Name = ''; Primary = $true }
    }
}

function New-HandAlertWindow($screen) {
    Initialize-HandAlertWpf
    if (-not $script:HandAlertWpfLoaded) { return $null }

    $xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None"
        ResizeMode="NoResize"
        AllowsTransparency="True"
        Background="Transparent"
        ShowInTaskbar="False"
        Topmost="True"
        WindowStartupLocation="Manual">
    <Grid Background="Transparent" IsHitTestVisible="False">
        <!-- Solid yellow raised hand with a black outline, black finger lines and a black palm mark (readable on any background) -->
        <Viewbox Height="760" Stretch="Uniform" Margin="__HANDMARGIN__" HorizontalAlignment="__HANDALIGN__" VerticalAlignment="Center">
            <Canvas Width="230" Height="310">
                <Canvas.Resources>
                    <GeometryGroup x:Key="HandShape" FillRule="Nonzero">
                        <RectangleGeometry Rect="60,30,38,200" RadiusX="19" RadiusY="19"/>
                        <RectangleGeometry Rect="98,5,40,225" RadiusX="20" RadiusY="20"/>
                        <RectangleGeometry Rect="138,25,38,205" RadiusX="19" RadiusY="19"/>
                        <RectangleGeometry Rect="176,70,34,160" RadiusX="17" RadiusY="17"/>
                        <RectangleGeometry Rect="60,150,150,150" RadiusX="55" RadiusY="55"/>
                        <RectangleGeometry Rect="72,130,36,130" RadiusX="18" RadiusY="18">
                            <RectangleGeometry.Transform>
                                <RotateTransform Angle="-35" CenterX="90" CenterY="250"/>
                            </RectangleGeometry.Transform>
                        </RectangleGeometry>
                    </GeometryGroup>
                </Canvas.Resources>
                <Path Data="{StaticResource HandShape}" Fill="Black" Stroke="Black" StrokeThickness="18" StrokeLineJoin="Round"/>
                <Path Data="{StaticResource HandShape}" Fill="Yellow"/>
                <Path Data="M 98,40 L 98,172 M 138,40 L 138,172 M 176,78 L 176,172" Stroke="Black" StrokeThickness="7" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                <Path Data="M 92,205 Q 104,250 152,266" Stroke="Black" StrokeThickness="7" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Fill="Transparent"/>
            </Canvas>
        </Viewbox>
    </Grid>
</Window>
"@
    $handPos = Get-HandAlertPosition
    $handMargin = switch ($handPos) { 'Left' { '40,0,0,0' } 'Right' { '0,0,40,0' } default { '0' } }
    $xaml = $xaml.Replace('__HANDALIGN__', $handPos).Replace('__HANDMARGIN__', $handMargin)

    $xml = [xml]$xaml
    $reader = New-Object System.Xml.XmlNodeReader $xml
    $window = [System.Windows.Markup.XamlReader]::Load($reader)

    $bounds = $screen.Bounds
    # WPF window coordinates are logical DIPs; Screen.Bounds returns physical pixels on a
    # DPI-aware process (pwsh.exe). Divide by the DPI scale so the overlay fills the screen
    # correctly at any Windows display scaling (100%, 125%, 150%, etc.).
    # Prefer the TARGET monitor's own DPI (set by Get-HandAlertScreen via RoiScreen) over the
    # process/primary-monitor DPI, since those can differ on a mixed-DPI multi-monitor setup.
    $dpi = Get-DpiScaleFactor
    if ($screen -and ($screen.PSObject.Properties.Name -contains 'DpiScale') -and [double]$screen.DpiScale -gt 0) {
        $dpi = [double]$screen.DpiScale
    }
    $window.Left = $bounds.Left / $dpi
    $window.Top = $bounds.Top / $dpi
    $window.Width = $bounds.Width / $dpi
    $window.Height = $bounds.Height / $dpi

    # Safety clamp: if the computed bounds ever land entirely outside the combined virtual
    # desktop (e.g. a stale DPI value captured right after a display-scaling change that hasn't
    # fully applied yet), fall back to the primary screen instead of showing an invisible/off-screen alert.
    try {
        $vs = [RoiScreen]::VirtualScreen()
        $vsLeft = $vs.Left / $dpi; $vsTop = $vs.Top / $dpi
        $vsRight = $vs.Right / $dpi; $vsBottom = $vs.Bottom / $dpi
        $winRight = $window.Left + $window.Width
        $winBottom = $window.Top + $window.Height
        $offscreen = ($window.Width -le 0 -or $window.Height -le 0 -or
            $winRight -le $vsLeft -or $window.Left -ge $vsRight -or
            $winBottom -le $vsTop -or $window.Top -ge $vsBottom)
        if ($offscreen) {
            Log "HAND ALERT DEBUG: Computed bounds $($window.Left),$($window.Top) $($window.Width)x$($window.Height) fall entirely outside the virtual desktop $($vsLeft),$($vsTop)-$($vsRight),$($vsBottom); clamping to primary screen"
            $prim = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
            $window.Left = $prim.Left / $dpi
            $window.Top = $prim.Top / $dpi
            $window.Width = $prim.Width / $dpi
            $window.Height = $prim.Height / $dpi
        }
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch New-HandAlertWindow #1' "Zoom: ignored error in New-HandAlertWindow #1 - $($_.Exception.Message)" 300 } }

    try {
        Log "HAND ALERT DEBUG: New-HandAlertWindow physical bounds=$($bounds.Left),$($bounds.Top) $($bounds.Width)x$($bounds.Height) dpi=$dpi  WPF logical=$($window.Left),$($window.Top) $($window.Width)x$($window.Height)"
    }
    catch {}

    return $window
}

function Show-HandAlertOverlay {
    if ($script:HandOverlayVisible) { return }

    $screen = Get-HandAlertScreen
    $window = New-HandAlertWindow -screen $screen
    if (-not $window) { return }

    $script:HandOverlayWindow = $window
    $script:HandOverlayVisible = $true

    # Start transparent and fade in
    $window.Opacity = 0.0
    $window.Show()
    
    # Double-check window actually ended up on the right screen
    try {
        $actualLeft = $window.Left
        $actualTop = $window.Top
        $_dpi2 = Get-DpiScaleFactor
        if ($screen -and ($screen.PSObject.Properties.Name -contains 'DpiScale') -and [double]$screen.DpiScale -gt 0) {
            $_dpi2 = [double]$screen.DpiScale
        }
        $expectedLeft = $screen.Bounds.Left / $_dpi2
        $expectedTop = $screen.Bounds.Top / $_dpi2
        if ([Math]::Abs($actualLeft - $expectedLeft) -gt 10 -or [Math]::Abs($actualTop - $expectedTop) -gt 10) {
            Log ("Hand Alert: Window positioned wrong! Expected {0},{1} but got {2},{3} - forcing reposition" -f $expectedLeft, $expectedTop, $actualLeft, $actualTop)
            $window.Left = $expectedLeft
            $window.Top = $expectedTop
        }
        else {
            Log ("Hand Alert: Window positioned correctly at {0},{1}" -f $actualLeft, $actualTop)
        }
    }
    catch {
        Log ("Hand Alert: Could not verify window position")
    }

    # Make the window click-through at OS level
    try {
        $helper = New-Object System.Windows.Interop.WindowInteropHelper $window
        $hwnd = $helper.Handle
        if ($hwnd -ne [IntPtr]::Zero) {
            $style = [Win32]::GetWindowLong($hwnd, [Win32]::GWL_EXSTYLE)
            $style = $style -bor [Win32]::WS_EX_TRANSPARENT -bor [Win32]::WS_EX_LAYERED
            [void][Win32]::SetWindowLong($hwnd, [Win32]::GWL_EXSTYLE, $style)
        }
    }
    catch {
        try { Log "Hand Alert: failed to set click-through style: $_" } catch {}
    }

    $fadeIn = New-Object System.Windows.Media.Animation.DoubleAnimation
    $fadeIn.From = 0.0
    $fadeIn.To = 1.0
    $fadeIn.Duration = [System.Windows.Duration]::op_Implicit([TimeSpan]::FromMilliseconds(400))
    
    # Add completion handler to start blinking after fade-in
    $fadeIn.Add_Completed({
            # Start blinking animation - pulse between full and 30% opacity
            $blink = New-Object System.Windows.Media.Animation.DoubleAnimation
            $blink.From = 1.0
            $blink.To = 0.3
            $blink.Duration = [System.Windows.Duration]::op_Implicit([TimeSpan]::FromMilliseconds(800))
            $blink.AutoReverse = $true
            $blink.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
            $script:HandOverlayWindow.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $blink)
        })
    
    $window.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fadeIn)

    # Auto-timeout after the Up/time from Settings;     with Up/time off there is no time limit (it closes on the button or when the raised hand is lowered)
    if ($script:HandOverlayTimer) { $script:HandOverlayTimer.Stop(); $script:HandOverlayTimer = $null }
    $upSecs = Get-HandAlertUpSeconds
    if ($upSecs -gt 0) {
        $timer = New-Object System.Windows.Threading.DispatcherTimer
        $timer.Interval = [TimeSpan]::FromSeconds($upSecs)
        $timer.Add_Tick({ param($src, $e)
                try { $src.Stop() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-HandAlertOverlay (timer Tick) #1' "Zoom: ignored error in Show-HandAlertOverlay (timer Tick) #1 - $($_.Exception.Message)" 300 } }
                Hide-HandAlertOverlay
            })
        $script:HandOverlayTimer = $timer
        $timer.Start()
    }

    # Start flashing the Hand Alert button
    try {
        if ($script:HandAlertButtonTimer) { try { $script:HandAlertButtonTimer.Stop(); $script:HandAlertButtonTimer.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-HandAlertOverlay #1' "Zoom: ignored error in Show-HandAlertOverlay #1 - $($_.Exception.Message)" 300 } }; $script:HandAlertButtonTimer = $null }
        $flashTimer = New-Object System.Windows.Forms.Timer
        $flashTimer.Interval = 400
        # Flash phase lives in script scope: a function-local $state is not visible inside the timer's
        # Tick handler (it always read as empty), so the button never actually alternated.
        $script:_handFlashState = $false
        $flashTimer.Add_Tick({
                if (-not $btnHandAlert) { return }
                $script:HandOverlayVisible = $true
                $global:__dummy = $null  # keep closure
                $script:__lastHandFlash = $script:_handFlashState
                if ($script:_handFlashState) {
                    $btnHandAlert.BackColor = [Drawing.Color]::FromArgb(64, 64, 64)
                }
                else {
                    $btnHandAlert.BackColor = [Drawing.Color]::FromArgb(255, 255, 0)
                }
                $script:_handFlashState = -not $script:_handFlashState
            })
        $script:HandAlertButtonTimer = $flashTimer
        $flashTimer.Start()
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-HandAlertOverlay #2' "Zoom: ignored error in Show-HandAlertOverlay #2 - $($_.Exception.Message)" 300 } }
}

function Hide-HandAlertOverlay {
    $script:_autoHandShown = $false
    if (-not $script:HandOverlayVisible -or -not $script:HandOverlayWindow) { return }

    if ($script:HandOverlayTimer) { $script:HandOverlayTimer.Stop(); $script:HandOverlayTimer = $null }

    if ($script:HandAlertButtonTimer) {
        try { $script:HandAlertButtonTimer.Stop(); $script:HandAlertButtonTimer.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Hide-HandAlertOverlay #1' "Zoom: ignored error in Hide-HandAlertOverlay #1 - $($_.Exception.Message)" 300 } }
        $script:HandAlertButtonTimer = $null
    }

    if ($btnHandAlert) {
        try {
            $btnHandAlert.BackColor = [Drawing.Color]::FromArgb(64, 64, 64)
        }
        catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Hide-HandAlertOverlay #2' "Zoom: ignored error in Hide-HandAlertOverlay #2 - $($_.Exception.Message)" 300 } }
    }

    $window = $script:HandOverlayWindow

    $fadeOut = New-Object System.Windows.Media.Animation.DoubleAnimation
    $fadeOut.From = $window.Opacity
    $fadeOut.To = 0.0
    $fadeOut.Duration = [System.Windows.Duration]::op_Implicit([TimeSpan]::FromMilliseconds(400))
    $fadeOut.Add_Completed({
            try { $script:HandOverlayWindow.Close() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Hide-HandAlertOverlay (fadeOut Completed) #1' "Zoom: ignored error in Hide-HandAlertOverlay (fadeOut Completed) #1 - $($_.Exception.Message)" 300 } }
            $script:HandOverlayWindow = $null
            $script:HandOverlayVisible = $false
        })
    $window.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fadeOut)
}

function Switch-HandAlertOverlay {
    # Re-entrancy guard: prevents overlapping Show/Hide calls if the hotkey or button fires twice
    # in quick succession (e.g. key-repeat) before the first invocation's synchronous work finishes.
    if ($script:HandAlertToggleBusy) {
        Log "Hand Alert: toggle ignored - already processing a previous toggle"
        return
    }
    $script:HandAlertToggleBusy = $true
    try {
        try {
            $idx = 0
            if ($script:Cfg -and $script:Cfg.Zoom -and $script:Cfg.Zoom.Contains('HandAlertMonitor')) {
                $idx = [int]$script:Cfg.Zoom.HandAlertMonitor
            }
            $scrCount = [System.Windows.Forms.Screen]::AllScreens.Count
            Log ("Hand Alert: toggle requested (selected index={0}, screens={1})" -f $idx, $scrCount)
        }
        catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Switch-HandAlertOverlay #1' "Zoom: ignored error in Switch-HandAlertOverlay #1 - $($_.Exception.Message)" 300 } }

        if ($script:HandOverlayVisible) { Hide-HandAlertOverlay }
        else { Show-HandAlertOverlay }
    }
    finally {
        $script:HandAlertToggleBusy = $false
    }
}

# ===== Auto Hand Alert =====
# Watches the Zoom Participants list (UI Automation, background STA runspace) and raises the normal
# Hand Alert overlay when a participant newly raises a hand. The overlay's own Up/time timer turns it off.
function Test-AutoHandAlertEnabled {
    try { return [bool]$script:Cfg.Zoom.AutoHandAlert } catch { return $false }
}

# Auto Hand Alert scan speed. The Auto Hand Alert setting is the master switch (OFF = nothing scans). When it is on:
#   FAST (green) = the normal pace (about every 1.75 s)
#   IDLE (grey)  = PAUSED: no automatic scan at all (a live meeting, outside its FAST minutes)
#   SLOW (red)   = one scan per _handSchedule.SlowSeconds (no live meeting: for testing outside meeting hours)
# Order: manual choice (the A dot: FAST, SLOW or PAUSED) > a hand is up > no readable schedule (FAST: never silently stop) > no live
# meeting (SLOW) > the minutes since the scheduled start (weekday / weekend table in $script:_handSchedule): FAST inside, IDLE outside.
# "Live" = now is between a scheduled start and start + LiveMinutes (Get-RunningMeetingStart). Any error means FAST.
function Get-HandScanMode {
    param([datetime]$Now = (Get-Date))
    $script:_handModeWhy = ''
    try {
        if (-not (Test-AutoHandAlertEnabled)) { return 'OFF' }
        if ($script:_handForceMode) { $script:_handModeWhy = 'manual choice'; return [string]$script:_handForceMode }
        if ($script:_autoHandShown -or ($script:_autoHandPrev -and $script:_autoHandPrev.Count -gt 0)) { $script:_handModeWhy = 'a hand is up'; return 'FAST' }
        if (-not (Get-NextMeeting $Now)) { $script:_handModeWhy = 'no readable meeting schedule'; return 'FAST' }
        $start = Get-RunningMeetingStart $Now ([int]$script:_handSchedule.LiveMinutes)
        if (-not $start) { $script:_handModeWhy = 'no live meeting - slow test scanning'; return 'SLOW' }
        $min = [int][Math]::Floor(($Now - $start).TotalMinutes)
        $isWeekend = ($start.DayOfWeek -eq [DayOfWeek]::Saturday -or $start.DayOfWeek -eq [DayOfWeek]::Sunday)
        $w = if ($isWeekend) { $script:_handSchedule.Weekend } else { $script:_handSchedule.Weekday }
        $script:_handModeWhy = "minute $min of the $(if ($isWeekend) { 'weekend' } else { 'weekday' }) meeting"
        if ($min -ge [int]$w.FastFrom -and $min -le [int]$w.FastTo) { return 'FAST' }
        foreach ($r in @($w.Also)) { if ($r -and $min -ge [int]$r.FastFrom -and $min -le [int]$r.FastTo) { return 'FAST' } }
        return 'IDLE'
    }
    catch { $script:_handModeWhy = 'schedule check failed'; return 'FAST' }
}

# Evaluated from the existing 500 ms Auto Hand Alert tick, at most every 5 s (or at once after _handModeAt is reset).
# A change of mode is logged once and repaints the A dot on the Hand Alert button.
function Update-HandScanMode {
    $now = Get-Date
    if (($now - $script:_handModeAt).TotalSeconds -lt 5) { return $script:_handScanMode }
    $script:_handModeAt = $now
    $m = Get-HandScanMode $now
    if ($m -ne $script:_handScanMode) {
        $script:_handScanMode = $m
        if ($m -ne 'OFF') { Log "Auto Hand Alert: $(if ($m -eq 'IDLE') { 'PAUSED - no automatic scanning' } else { "$m scanning" }) ($($script:_handModeWhy))" }
        try { if ($btnHandAlert) { $btnHandAlert.Invalidate() } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Update-HandScanMode #1' "Zoom: ignored error in Update-HandScanMode #1 - $($_.Exception.Message)" 300 } }
    }
    return $m
}

# The A dot on the Hand Alert button. Left click = force FAST scanning (also outside meetings, e.g. for testing); click again = back to the schedule.
# Right click = a menu (Show-HandScanModeMenu) to choose the scan speed yourself: green A (FAST), red A (SLOW), grey A (PAUSED, no scanning),
# or back to the meeting schedule. The choice is never saved: it ends when Auto Hand Alert is switched off or the app closes.
function Switch-HandScanOverride {
    if (-not (Test-AutoHandAlertEnabled)) { return }
    Set-HandScanOverride $(if ($script:_handForceMode) { '' } else { 'FAST' })
}

# $Mode: '' = follow the meeting schedule, 'FAST' (green A), 'SLOW' (red A) or 'IDLE' (grey A = PAUSED, no automatic scan)
function Set-HandScanOverride([string]$Mode) {
    if (-not (Test-AutoHandAlertEnabled)) { return }
    if ($Mode -notin '', 'FAST', 'SLOW', 'IDLE') { return }
    $script:_handForceMode = $Mode
    $what = switch ($Mode) {
        'FAST' { 'FAST (green A) - fast scanning until you change it' }
        'SLOW' { "SLOW (red A) - one scan every $([int]$script:_handSchedule.SlowSeconds) s until you change it" }
        'IDLE' { 'PAUSED (grey A) - no scanning until you change it' }
        default { 'OFF - back to the meeting schedule' }
    }
    Log "Auto Hand Alert: manual choice $what"
    $script:_handModeAt = [DateTime]::MinValue
    [void](Update-HandScanMode)
    try { if ($btnHandAlert) { $btnHandAlert.Invalidate() } } catch { Write-ThrottledLog 'HandDotRepaint' "Auto Hand Alert: could not repaint the A dot - $_" 60 }
}

# The four choices of the A dot menu: green / red / grey A and the automatic schedule (Mode '')
function Get-HandScanChoices {
    return @(
        @{ Mode = 'FAST'; Text = 'Green A - FAST scanning'; Rgb = @(0, 170, 60) },
        @{ Mode = 'SLOW'; Text = "Red A - SLOW scanning (one scan every $([int]$script:_handSchedule.SlowSeconds) s)"; Rgb = @(224, 32, 32) },
        @{ Mode = 'IDLE'; Text = 'Grey A - PAUSED (no scanning)'; Rgb = @(128, 128, 128) },
        @{ Mode = ''; Text = 'Follow the meeting schedule (automatic)'; Rgb = $null }
    )
}

# Small round "A" picture for the classic window's menu
function New-HandScanDotBitmap([int[]]$Rgb) {
    $bmp = New-Object System.Drawing.Bitmap 16, 16
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
        $br = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb($Rgb[0], $Rgb[1], $Rgb[2]))
        $g.FillEllipse($br, 0, 0, 15, 15)
        $br.Dispose()
        $fnt = New-Object System.Drawing.Font('Segoe UI', 7.5, [System.Drawing.FontStyle]::Bold)
        $sf = New-Object System.Drawing.StringFormat
        $sf.Alignment = [System.Drawing.StringAlignment]::Center
        $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
        $g.DrawString('A', $fnt, [System.Drawing.Brushes]::White, [System.Drawing.RectangleF]::new(0, 0, 16, 16), $sf)
        $fnt.Dispose(); $sf.Dispose()
    }
    finally { $g.Dispose() }
    return $bmp
}

# Right click on the A dot: choose the scan speed. In the new UI a WPF menu in the shell's own style opens at the mouse pointer;
# -Classic (the classic window's hand button) opens a normal context menu at the pointer. The menu is returned (callers ignore it; tests read it).
function Show-HandScanModeMenu([switch]$Classic) {
    if (-not (Test-AutoHandAlertEnabled)) { return }
    $cur = [string]$script:_handForceMode
    $choices = Get-HandScanChoices
    $dot = $null
    if (-not $Classic -and $script:_wpfShellWindow) { $dot = $script:_wpfShellWindow.FindName('HandAutoDot') }
    if ($dot) {
        $menu = New-Object System.Windows.Controls.ContextMenu
        $menuItemStyle = $null
        try { $menu.Style = $script:_wpfShellWindow.FindResource('ScenePickerMenuStyle'); $menuItemStyle = $script:_wpfShellWindow.FindResource('ScenePickerMenuItemStyle') } catch { $menuItemStyle = $null }
        foreach ($c in $choices) {
            if ($c.Mode -eq '') { [void]$menu.Items.Add((New-Object System.Windows.Controls.Separator)) }
            $mi = New-Object System.Windows.Controls.MenuItem
            if ($menuItemStyle) { $mi.Style = $menuItemStyle }
            $row = New-Object System.Windows.Controls.StackPanel
            $row.Orientation = [System.Windows.Controls.Orientation]::Horizontal
            $badge = New-Object System.Windows.Controls.Grid
            $badge.Width = 18; $badge.Height = 18
            $badge.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
            if ($c.Rgb) {
                $el = New-Object System.Windows.Shapes.Ellipse
                $el.Fill = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromRgb($c.Rgb[0], $c.Rgb[1], $c.Rgb[2]))
                $el.Stroke = [System.Windows.Media.Brushes]::White
                $el.StrokeThickness = 1
                $letter = New-Object System.Windows.Controls.TextBlock
                $letter.Text = 'A'; $letter.FontSize = 11; $letter.FontWeight = [System.Windows.FontWeights]::Bold
                $letter.Foreground = [System.Windows.Media.Brushes]::White
                $letter.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
                $letter.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
                [void]$badge.Children.Add($el); [void]$badge.Children.Add($letter)
            }
            $label = New-Object System.Windows.Controls.TextBlock
            $isCur = ($c.Mode -eq $cur)
            $label.Text = if ($isCur) { "$($c.Text)   $([char]0x2714)" } else { [string]$c.Text }
            $label.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
            if ($isCur) { $label.FontWeight = [System.Windows.FontWeights]::Bold }
            [void]$row.Children.Add($badge); [void]$row.Children.Add($label)
            $mi.Header = $row
            $mi.Tag = [string]$c.Mode
            $mi.Add_Click({
                    param($clickSender, $clickArgs)
                    try { Set-HandScanOverride ([string]$clickSender.Tag); Update-WpfShellRow3Buttons } catch { Log "Auto Hand Alert: scan speed menu failed: $_" }
                })
            [void]$menu.Items.Add($mi)
        }
        # Not assigned to the dot (that would also open it by itself on every right click): opened at the pointer
        $menu.PlacementTarget = $dot
        $menu.Placement = [System.Windows.Controls.Primitives.PlacementMode]::MousePoint
        $menu.IsOpen = $true
        return $menu
    }
    if ($script:_handScanMenuClassic) { try { $script:_handScanMenuClassic.Dispose() } catch { $script:_handScanMenuClassic = $null } }
    $cms = New-Object System.Windows.Forms.ContextMenuStrip
    foreach ($c in $choices) {
        if ($c.Mode -eq '') { [void]$cms.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) }
        $item = New-Object System.Windows.Forms.ToolStripMenuItem ([string]$c.Text)
        if ($c.Rgb) { $item.Image = New-HandScanDotBitmap ([int[]]$c.Rgb) }
        $item.Checked = ($c.Mode -eq $cur)
        $item.Tag = [string]$c.Mode
        $item.Add_Click({
                param($clickSender, $clickArgs)
                try { Set-HandScanOverride ([string]$clickSender.Tag) } catch { Log "Auto Hand Alert: scan speed menu failed: $_" }
            })
        [void]$cms.Items.Add($item)
    }
    $script:_handScanMenuClassic = $cms
    $cms.Show([System.Windows.Forms.Cursor]::Position)
    return $cms
}
$script:_handScanMenuClassic = $null

# ---- moved from the main script (v7.0.27p, line 1570): Stop-AutoHandScanRunspace ... Stop-AutoHandAlertMonitor (34 items) ----
function Stop-AutoHandScanRunspace {
    $ps = $script:_autoHandPS
    $rs = $script:_autoHandRS
    $script:_autoHandPS = $null
    $script:_autoHandRS = $null
    $script:_autoHandAsync = $null
    $script:_autoHandScanStartedAt = $null
    # Never block the UI thread here: a scan can be wedged inside a native UI Automation call, and a
    # synchronous Dispose()/Close() would wait for that call and freeze the whole app.
    try { if ($ps) { [void]$ps.BeginStop($null, $null) } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-AutoHandScanRunspace #1' "Zoom: ignored error in Stop-AutoHandScanRunspace #1 - $($_.Exception.Message)" 300 } }
    try { if ($rs) { $rs.CloseAsync() } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-AutoHandScanRunspace #2' "Zoom: ignored error in Stop-AutoHandScanRunspace #2 - $($_.Exception.Message)" 300 } }
    Stop-ZoomHelperProcess
}

# ----- Zoom helper (ZoomHelper\JWL-ZoomHelper.ps1): reads Zoom in a process of its own, see the v7.0.27c notes -----
$script:_zoomHelperPids = @{ Hand = 0; Status = 0; WaitingRoom = 0; Attendance = 0; Press = 0 }   # each scan runspace runs a helper process of its own
$script:_zoomHelperStatusFails = 0
$script:_zoomHelperStatusRetryAt = $null
$script:_zoomHelperWaitFails = 0
$script:_zoomHelperWaitRetryAt = $null
$script:_zoomHelperAttFails = 0
$script:_zoomHelperAttRetryAt = $null
$script:_zoomHelperPressFails = 0
$script:_zoomHelperPressRetryAt = $null
$script:_zoomHelperHandFails = 0
$script:_zoomHelperHandRetryAt = $null
$script:_autoHandUsedHelper = $false   # the scan now running (or last run) went through the helper
$script:_zoomPress = @{ RS = $null; PS = $null; AR = $null; Current = $null; StartedAt = $null; Timer = $null; Queue = (New-Object System.Collections.ArrayList) }
$script:_pollsWindowHidden = $false   # the Zoom Polls window is minimized by this app (the eye on the Polls button shows it with a red slash)
# ##==========================================================================
# ## [ZOOM-HELPER] Zoom helper adapter - Runs ZoomHelper\JWL-ZoomHelper.ps1 (a separate process) and sends the mic / camera presses through it; fallbacks when it fails.
# ##==========================================================================

function Get-ZoomHelperPaths {
    $dir = $null
    try { if ($scriptPath) { $dir = Join-Path (Split-Path -Path $scriptPath) 'ZoomHelper' } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Get-ZoomHelperPaths #1' "Zoom: ignored error in Get-ZoomHelperPaths #1 - $($_.Exception.Message)" 300 } }
    if (-not $dir) { return $null }
    return @{ Client = (Join-Path $dir 'JWL-ZoomHelperClient.ps1'); Helper = (Join-Path $dir 'JWL-ZoomHelper.ps1') }
}
# On when the setting is on and both helper files are there (otherwise the app's own reader is used, with one line in the log)
function Test-ZoomHelperEnabled {
    try {
        if (-not ($script:Cfg.Zoom.Contains('UseZoomHelper') -and [bool]$script:Cfg.Zoom.UseZoomHelper)) { return $false }
        $p = Get-ZoomHelperPaths
        if ($p -and (Test-Path -LiteralPath $p.Client) -and (Test-Path -LiteralPath $p.Helper)) { return $true }
        Write-ThrottledLog 'ZoomHelperMissing' 'Zoom helper: the setting is on but the ZoomHelper folder (JWL-ZoomHelper.ps1, JWL-ZoomHelperClient.ps1) is not next to the app - using the built-in reader' 600
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Test-ZoomHelperEnabled #1' "Zoom: ignored error in Test-ZoomHelperEnabled #1 - $($_.Exception.Message)" 300 } }
    return $false
}
# The helper process belongs to a scan runspace, which cannot be asked to stop it while a call is stuck: it is ended from here.
function Stop-ZoomHelperProcess([string]$Which = 'Hand') {
    $id = [int]$script:_zoomHelperPids[$Which]
    $script:_zoomHelperPids[$Which] = 0
    if ($id -le 0) { return }
    try {
        $p = Get-Process -Id $id -ErrorAction Stop
        if ($p.ProcessName -eq 'powershell') { $p.Kill() }
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-ZoomHelperProcess #1' "Zoom: ignored error in Stop-ZoomHelperProcess #1 - $($_.Exception.Message)" 300 } }
}
# True when the Zoom status read (mic, camera, "am I in the meeting") goes through the helper. After 3 failed helper reads in a row the
# built-in reader takes over for 5 minutes, so a helper that cannot run never leaves the app without any Zoom status.
# Each Test-ZoomHelper*Enabled below ends its 5 minutes through Test-ZoomHelperRetryOver, which logs it (once) and clears the wait.
function Test-ZoomHelperRetryOver([string]$Name, [string]$Label) {
    $at = Get-Variable -Name $Name -Scope Script -ValueOnly -ErrorAction SilentlyContinue
    if (-not $at) { return $true }
    if ((Get-Date) -lt $at) { return $false }
    Set-Variable -Name $Name -Scope Script -Value $null
    Log "Zoom helper ($Label): the 5 minutes are over - the helper is tried again"
    return $true
}
function Test-ZoomHelperStatusEnabled {
    if (-not (Test-ZoomHelperEnabled)) { return $false }
    return (Test-ZoomHelperRetryOver '_zoomHelperStatusRetryAt' 'status')
}
# True when the waiting-room scan (and Auto-Admit) goes through the helper; like the status read, with a 5 minute fallback to the built-in
# reader after 3 failed helper reads in a row.
function Test-ZoomHelperWaitingEnabled {
    if (-not (Test-ZoomHelperEnabled)) { return $false }
    return (Test-ZoomHelperRetryOver '_zoomHelperWaitRetryAt' 'waiting room')
}
# True when the Attendance read (the poll vote count) goes through the helper; like the status read, with a 5 minute fallback to the built-in
# reader after 3 failed helper reads in a row.
function Test-ZoomHelperAttendanceEnabled {
    if (-not (Test-ZoomHelperEnabled)) { return $false }
    return (Test-ZoomHelperRetryOver '_zoomHelperAttRetryAt' 'attendance')
}
# True when the Auto Hand Alert scan goes through the helper; like the status read, with a 5 minute fallback to the built-in reader after 3 failed
# helper reads in a row (a helper that cannot start would otherwise launch a failing powershell.exe every 1-8 s).
function Test-ZoomHelperHandEnabled {
    if (-not (Test-ZoomHelperEnabled)) { return $false }
    return (Test-ZoomHelperRetryOver '_zoomHelperHandRetryAt' 'hand')
}

# ----- Zoom helper: the microphone and camera buttons -----
# The buttons, Auto Toggle's unmute / camera on, and the key check all send "a toggle of the microphone / camera" through Send-ZoomToggleKey.
# With the helper on, the helper presses Zoom's own toolbar button (no key, no window brought forward by this app, and it works when the app's
# own reader is blind); the press runs in a runspace of its own so the UI never waits for it. When the helper cannot press it (no meeting, the
# button not found, a Zoom whose shortcuts were changed) the old way is used for that press: activate Zoom and send Alt+A / Alt+V.
function Test-ZoomHelperPressEnabled {
    if (-not (Test-ZoomHelperEnabled)) { return $false }
    return (Test-ZoomHelperRetryOver '_zoomHelperPressRetryAt' 'press')
}
function Send-ZoomKeysDirect([string]$What) {
    $key = if ($What -eq 'Mic') { '%a' } else { '%v' }
    if (-not (Set-ZoomWindowFocus)) { return $false }
    Start-Sleep -Milliseconds 120
    [System.Windows.Forms.SendKeys]::Send($key)
    return $true
}
$script:ZoomHelperPressScript = {
    param([string]$ClientPath, [string]$HelperPath, [string]$What, [string]$Want, [string]$DisplayName)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
            # Loaded from text, not dot-sourced as a file: the EXE's runspaces follow the machine's execution policy, which blocks .ps1 files
            if (-not (Get-Command Invoke-JwlZoomHelper -ErrorAction SilentlyContinue)) { . ([scriptblock]::Create([System.IO.File]::ReadAllText($ClientPath))) }
        $startMs = 0
        if (-not (Test-JwlZoomHelperRunning)) {
            $s = Start-JwlZoomHelper -ScriptPath $HelperPath
            if (-not $s.ok) { return @{ Ok = $false; Error = "the Zoom helper did not start ($($s.error) $($s.detail))"; ElapsedMs = $sw.ElapsedMilliseconds } }
            $startMs = [int]$s.ms
        }
        $helperPid = 0
        try { $helperPid = [int]$global:JwlZoomHelper.Proc.Id } catch {}
        $p = @{ what = $What }
        if ($Want) { $p.want = $Want }
        if ($DisplayName) { $p.name = $DisplayName }
        if ($What -eq 'polls') {
            # The Polls window (hide = Windows minimize, show = restore without taking the focus; both keep it readable)
            $r = Invoke-JwlZoomHelper -Type 'polls-window' -Params @{ action = $Want; open = ($Want -eq 'show') } -TimeoutSec 20 -Retry 0
        }
        else { $r = Invoke-JwlZoomHelper -Type 'press-button' -Params $p -TimeoutSec 12 -Retry 0 }
        Receive-JwlZoomHelperLog
        $log = @($global:JwlZoomHelper.LogLines)
        $global:JwlZoomHelper.LogLines.Clear()
        return @{ Ok = [bool]$r.ok; Error = [string]$r.error; Detail = [string]$r.detail; Already = [bool]$r.already; Button = [string]$r.button
            Hidden = [bool]$r.hidden; Found = [bool]$r.found
            HelperPid = $helperPid; HelperLog = $log; HelperStartMs = $startMs; ElapsedMs = $sw.ElapsedMilliseconds }
    }
    catch { return @{ Ok = $false; Error = "$_"; ElapsedMs = $sw.ElapsedMilliseconds } }
}
function Stop-ZoomPressRunspace {
    $z = $script:_zoomPress
    try { if ($z.Timer) { $z.Timer.Stop(); $z.Timer.Dispose() } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-ZoomPressRunspace #1' "Zoom: ignored error in Stop-ZoomPressRunspace #1 - $($_.Exception.Message)" 300 } }
    $z.Timer = $null
    try { Stop-RunspaceAsync $z.PS $z.RS } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-ZoomPressRunspace #2' "Zoom: ignored error in Stop-ZoomPressRunspace #2 - $($_.Exception.Message)" 300 } }
    $z.PS = $null; $z.AR = $null; $z.RS = $null; $z.Current = $null
    try { $z.Queue.Clear() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-ZoomPressRunspace #3' "Zoom: ignored error in Stop-ZoomPressRunspace #3 - $($_.Exception.Message)" 300 } }
    Stop-ZoomHelperProcess 'Press'
}
# Collects the finished press; one that did not work is done the old way (the key), so a button click is never lost.
function Complete-ZoomPress {
    $z = $script:_zoomPress
    $item = $z.Current
    $res = $null
    try { $out = $z.PS.EndInvoke($z.AR); if ($out -and $out.Count -gt 0) { $res = $out[0] } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Complete-ZoomPress #1' "Zoom: ignored error in Complete-ZoomPress #1 - $($_.Exception.Message)" 300 } }
    try { $z.PS.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Complete-ZoomPress #2' "Zoom: ignored error in Complete-ZoomPress #2 - $($_.Exception.Message)" 300 } }
    $z.PS = $null; $z.AR = $null; $z.Current = $null
    if (-not $item) { return }
    if ($res) {
        try { if ($res['HelperPid']) { $script:_zoomHelperPids.Press = [int]$res['HelperPid'] } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Complete-ZoomPress #3' "Zoom: ignored error in Complete-ZoomPress #3 - $($_.Exception.Message)" 300 } }
        if ($res['HelperStartMs']) { Log "Zoom helper (press): started in $($res['HelperStartMs']) ms" }
        foreach ($hl in @($res['HelperLog'])) { if ($hl) { Log "Zoom helper (press): $hl" } }
    }
    if ($item.What -eq 'Polls') {
        # The Polls window: no keyboard shortcut to fall back on. The eye on the Polls button follows what the helper found.
        if ($res -and $res['Ok']) {
            $script:_pollsWindowHidden = [bool]$res['Hidden']
            Log "Zoom Polls: window $(if ($script:_pollsWindowHidden) { 'minimized (hidden, still read by the scans)' } else { 'shown' }) ($($item.Want), $($res['ElapsedMs']) ms)"
        }
        else {
            $why = if ($res -and $res['Error']) { "$($res['Error']) $($res['Detail'])".Trim() } else { 'no answer' }
            Log "Zoom Polls: could not $($item.Want) the Polls window ($why)"
        }
        return
    }
    if ($res -and $res['Ok']) {
        $script:_zoomHelperPressFails = 0
        if ($res['Already']) { Log "Zoom helper (press): $($item.What) is already as wanted - nothing pressed" }
        else { Log "Zoom helper (press): $($item.What) toolbar button pressed in $($res['ElapsedMs']) ms" }
        return
    }
    $why = if ($res -and $res['Error']) { "$($res['Error']) $($res['Detail'])".Trim() } else { 'no answer' }
    Log "Zoom helper (press): $($item.What) button not pressed ($why) - using the keyboard shortcut instead"
    $script:_zoomHelperPressFails = 1 + [int]$script:_zoomHelperPressFails
    if ($script:_zoomHelperPressFails -ge 3) {
        $script:_zoomHelperPressFails = 0
        $script:_zoomHelperPressRetryAt = (Get-Date).AddMinutes(5)
        Log 'Zoom helper (press): 3 failed presses in a row - the keyboard shortcut is used for the next 5 minutes'
    }
    if (-not (Send-ZoomKeysDirect $item.What)) { Log "Zoom $($item.What) toggle failed: could not activate the Zoom window." }
}
function Step-ZoomPress {
    try {
        $z = $script:_zoomPress
        if ($z.AR) {
            if ($z.AR.IsCompleted) { Complete-ZoomPress }
            elseif (((Get-Date) - $z.StartedAt).TotalSeconds -gt 20) {
                $stuck = $z.Current
                Log 'Zoom helper (press): no answer in 20 s - stopping it'
                Stop-ZoomPressRunspace
                if ($stuck -and $stuck.What -ne 'Polls') { [void](Send-ZoomKeysDirect $stuck.What) }
                $z = $script:_zoomPress
            }
        }
        if (-not $z.AR -and $z.Queue.Count -gt 0) {
            $item = $z.Queue[0]; $z.Queue.RemoveAt(0)
            if (-not $z.RS -or $z.RS.RunspaceStateInfo.State -ne 'Opened') {
                $z.RS = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
                $z.RS.ApartmentState = 'STA'; $z.RS.ThreadOptions = 'ReuseThread'; $z.RS.Open()
            }
            $zp = Get-ZoomHelperPaths
            $what = if ($item.What -eq 'Mic') { 'mic' } elseif ($item.What -eq 'Polls') { 'polls' } else { 'camera' }
            $ps = [System.Management.Automation.PowerShell]::Create()
            $ps.Runspace = $z.RS
            $dn = ''; try { $dn = [string]$script:Cfg.Zoom.JoinDisplayName } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Step-ZoomPress #1' "Zoom: ignored error in Step-ZoomPress #1 - $($_.Exception.Message)" 300 } }
            [void]$ps.AddScript($script:ZoomHelperPressScript).AddArgument($zp.Client).AddArgument($zp.Helper).AddArgument($what).AddArgument([string]$item.Want).AddArgument($dn)
            $z.PS = $ps; $z.Current = $item; $z.StartedAt = Get-Date
            $z.AR = $ps.BeginInvoke()
        }
        $busy = [bool]($z.AR -or $z.Queue.Count -gt 0)
        if ($busy -and -not $z.Timer) {
            $z.Timer = New-Object System.Windows.Forms.Timer
            $z.Timer.Interval = 100
            $z.Timer.Add_Tick({ try { Step-ZoomPress } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Step-ZoomPress (z.Timer Tick) #1' "Zoom: ignored error in Step-ZoomPress (z.Timer Tick) #1 - $($_.Exception.Message)" 300 } } })
            $z.Timer.Start()
        }
        elseif (-not $busy -and $z.Timer) {
            $z.Timer.Stop(); $z.Timer.Dispose(); $z.Timer = $null
        }
    }
    catch { try { Log "Zoom helper (press) error: $_" } catch {} }
}
# One toggle of the microphone ('Mic') or camera ('Cam'). $Want = 'on' presses only when Zoom says it is not on yet (helper only).
# Returns $true when the press was started (helper: it finishes in the background) or the key was sent.
function Send-ZoomToggleKey([string]$What, [string]$Want = '') {
    if (-not (Test-ZoomHelperPressEnabled)) { return (Send-ZoomKeysDirect $What) }
    [void]$script:_zoomPress.Queue.Add(@{ What = $What; Want = $Want })
    Step-ZoomPress
    return $true
}
# ##==========================================================================
# ## [ZOOM-POLLS] Polls and Attendance - Launching the poll, reading the votes under the Polls button, the read timing and modes.
# ##==========================================================================

# Hides ('hide') or shows ('show') the Zoom Polls window through the helper: a Windows minimize / restore, so the scans can still read it. Used by
# the eye on the Polls button. Needs the Helper (there is no other way to do it); returns $false when it is off.
function Set-ZoomPollsWindow([string]$Action) {
    if (-not (Test-ZoomHelperEnabled)) { Log 'Zoom Polls: hiding / showing the Polls window needs the Zoom helper (Settings > Zoom > Helper)'; return $false }
    [void]$script:_zoomPress.Queue.Add(@{ What = 'Polls'; Want = $Action })
    Step-ZoomPress
    return $true
}
# What the Attendance runspace runs instead of the built-in read when the helper is on. Same result as the built-in read (an object with
# AttendanceAnswer, Responded and Total, or $null); what the helper reported goes into the shared table $Sh for the completion handler.
$script:ZoomHelperAttendanceScript = {
    param([string]$ClientPath, [string]$HelperPath, $Sh, [bool]$Open)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $mark = { param([string]$n) try { $Sh.Step = $n; $Sh.Timing = "$($Sh.Timing)$n@$($sw.ElapsedMilliseconds) " } catch {} }
    try {
        & $mark 'helper-init'
        if (-not (Get-Command Invoke-JwlZoomHelper -ErrorAction SilentlyContinue)) { . ([scriptblock]::Create([System.IO.File]::ReadAllText($ClientPath))) }
        if (-not (Test-JwlZoomHelperRunning)) {
            $s = Start-JwlZoomHelper -ScriptPath $HelperPath
            if (-not $s.ok) { $Sh.HelperError = "the Zoom helper did not start ($($s.error) $($s.detail))"; $Sh.PanelState = 'helper-error'; return $null }
            $Sh.HelperStartMs = [int]$s.ms
        }
        try { $Sh.HelperPid = [int]$global:JwlZoomHelper.Proc.Id } catch {}
        & $mark 'helper-read'
        $r = Invoke-JwlZoomHelper -Type 'poll-attendance' -Params @{ open = $Open } -TimeoutSec 40 -Retry 0
        Receive-JwlZoomHelperLog
        $Sh.HelperLog = @($global:JwlZoomHelper.LogLines)
        $global:JwlZoomHelper.LogLines.Clear()
        try { $Sh.HelperMs = [int]$r.elapsedMs } catch {}
        & $mark 'helper-done'
        if ($r.ok) {
            if ($r.PSObject.Properties['recovered'] -and $r.recovered) { $Sh.HelperRecovered = $true }
            if ($r.PSObject.Properties['opened'] -and $r.opened) { $Sh.HelperOpened = $true; $Sh.HelperClosed = [bool]($r.PSObject.Properties['closed'] -and $r.closed) }
            if ($r.found) {
                $Sh.PanelState = 'panel-found'
                return [pscustomobject]@{ AttendanceAnswer = [string]$r.attendance; Responded = [int]$r.responded; Total = [int]$r.total }
            }
            $Sh.PanelState = [string]$r.state
            return $null
        }
        if ($r.error -eq 'meeting-not-found') { $Sh.PanelState = 'no-meeting-window'; return $null }
        if ($r.error -eq 'unreadable') {
            # Still empty after the helper recreated its connection: end this helper, the next read starts a fresh one
            Stop-JwlZoomHelper
            $Sh.PanelState = 'helper-unreadable'
            return $null
        }
        $Sh.HelperError = "the Zoom helper answered '$($r.error)' $($r.detail)"
        $Sh.PanelState = 'helper-error'
        return $null
    }
    catch { $Sh.HelperError = "$_"; $Sh.PanelState = 'helper-error'; return $null }
}
# What the waiting-room runspace runs instead of the built-in scan when the helper is on. Same result shape as the built-in scan.
# The helper reads the waiting room and admits the known guests itself: Admit button in the guest's own row, else the row is selected and
# Space is pressed, only while the row really has the keyboard focus.
$script:ZoomHelperWaitingScript = {
    param([string]$ClientPath, [string]$HelperPath, $KnownList, $AttemptSnapshot, [int]$CooldownMs)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
            if (-not (Get-Command Invoke-JwlZoomHelper -ErrorAction SilentlyContinue)) { . ([scriptblock]::Create([System.IO.File]::ReadAllText($ClientPath))) }
        $startMs = 0
        if (-not (Test-JwlZoomHelperRunning)) {
            $s = Start-JwlZoomHelper -ScriptPath $HelperPath
            if (-not $s.ok) { return @{ WindowFound = $false; HelperError = $true; UsedHelper = $true; Error = "the Zoom helper did not start ($($s.error) $($s.detail))"; ElapsedMs = $sw.ElapsedMilliseconds } }
            $startMs = [int]$s.ms
        }
        $helperPid = 0
        try { $helperPid = [int]$global:JwlZoomHelper.Proc.Id } catch {}
        $admit = @($KnownList | Where-Object { $_.AutoAdmit } | ForEach-Object { [string]$_.NormalizedName })
        $cool = @($AttemptSnapshot | Where-Object { $_.LastAttempt -and (((Get-Date) - $_.LastAttempt).TotalMilliseconds -lt $CooldownMs) } | ForEach-Object { [string]$_.NormalizedName })
        $r = Invoke-JwlZoomHelper -Type 'waiting-room' -Params @{ admit = $admit; cooldown = $cool } -TimeoutSec 45 -Retry 0
        Receive-JwlZoomHelperLog
        $log = @($global:JwlZoomHelper.LogLines)
        $global:JwlZoomHelper.LogLines.Clear()
        $common = @{ ElapsedMs = $sw.ElapsedMilliseconds; HelperPid = $helperPid; HelperLog = $log; HelperStartMs = $startMs; UsedHelper = $true; HelperMs = [int]$r.elapsedMs }
        if ($r.ok) {
            $failures = @($r.failures | Where-Object { $_ } | ForEach-Object { @{ Name = [string]$_.name; Error = [string]$_.error } })
            return $common + @{
                WindowFound = $true; Headers = @($r.headers); StillWaiting = @($r.waiting); AutoAdmitted = @($r.admitted)
                AdmitFailures = $failures; Attempted = @($r.attempted); TotalListItems = [int]$r.rows; Fast = [bool]$r.fast
                Steps = 'helper'; CacheWhy = ''; HelperRecovered = [bool]$r.recovered
            }
        }
        if ($r.error -eq 'meeting-not-found') { return $common + @{ WindowFound = $false } }
        if ($r.error -eq 'unreadable') {
            Stop-JwlZoomHelper
            return $common + @{ WindowFound = $false; Error = 'the Zoom window is unreadable even after a reset - a fresh helper starts next' }
        }
        return $common + @{ WindowFound = $false; HelperError = $true; Error = "the Zoom helper answered '$($r.error)' $($r.detail)" }
    }
    catch { return @{ WindowFound = $false; HelperError = $true; UsedHelper = $true; Error = "$_"; ElapsedMs = $sw.ElapsedMilliseconds } }
}

# What the status runspace runs instead of the built-in status scan when the helper is on. Same result shape as the built-in scan.
$script:ZoomHelperStatusScript = {
    param([string]$ClientPath, [string]$HelperPath, [string]$DisplayName, $Sh)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $mark = { param([string]$n) try { $Sh.Step = $n; $Sh.Timing = "$($Sh.Timing)$n@$($sw.ElapsedMilliseconds) " } catch {} }
    try {
        & $mark 'helper-init'
        if (-not (Get-Command Invoke-JwlZoomHelper -ErrorAction SilentlyContinue)) { . ([scriptblock]::Create([System.IO.File]::ReadAllText($ClientPath))) }
        $startMs = 0
        if (-not (Test-JwlZoomHelperRunning)) {
            $s = Start-JwlZoomHelper -ScriptPath $HelperPath
            if (-not $s.ok) { return @{ Found = $false; WindowExists = $true; HelperError = $true; UsedHelper = $true; Reason = "the Zoom helper did not start ($($s.error) $($s.detail))" } }
            $startMs = [int]$s.ms
        }
        $helperPid = 0
        try { $helperPid = [int]$global:JwlZoomHelper.Proc.Id } catch {}
        & $mark 'helper-read'
        $r = Invoke-JwlZoomHelper -Type 'own-status' -Params @{ name = $DisplayName } -TimeoutSec 20 -Retry 0
        Receive-JwlZoomHelperLog
        $log = @($global:JwlZoomHelper.LogLines)
        $global:JwlZoomHelper.LogLines.Clear()
        $common = @{ HelperPid = $helperPid; HelperLog = $log; HelperStartMs = $startMs; UsedHelper = $true; HelperMs = [int]$r.elapsedMs }
        if ($r.ok -and $r.found) {
            return $common + @{ Found = $true; MicOn = $r.micOn; CameraOn = [bool]$r.cameraOn; StatusText = [string]$r.text; Via = 'helper'; HelperRecovered = [bool]$r.recovered }
        }
        if ($r.ok) {
            # A window that stays empty after the helper's own reset: end this helper, the next scan starts a fresh process
            if ($r.blind) { Stop-JwlZoomHelper }
            return $common + @{ Found = $false; WindowExists = $true; Unreadable = [bool]$r.unreadable; Reason = "no_participant (helper, $($r.elements) elements)" }
        }
        if ($r.error -eq 'meeting-not-found') { return $common + @{ Found = $false; WindowExists = $false; Reason = 'no_window' } }
        return $common + @{ Found = $false; WindowExists = $true; HelperError = $true; Reason = "the Zoom helper answered '$($r.error)' $($r.detail)" }
    }
    catch { return @{ Found = $false; WindowExists = $true; HelperError = $true; UsedHelper = $true; Reason = "error:$_" } }
}
# What the scan runspace runs instead of the built-in reader when the helper is on. Same result shape as the built-in scan.
$script:ZoomHelperHandScript = {
    param([string]$ClientPath, [string]$HelperPath, [bool]$WantDiag)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
            if (-not (Get-Command Invoke-JwlZoomHelper -ErrorAction SilentlyContinue)) { . ([scriptblock]::Create([System.IO.File]::ReadAllText($ClientPath))) }
        $startMs = 0
        if (-not (Test-JwlZoomHelperRunning)) {
            $s = Start-JwlZoomHelper -ScriptPath $HelperPath
            if (-not $s.ok) { return @{ WindowFound = $false; HelperError = $true; Error = "the Zoom helper did not start ($($s.error) $($s.detail))"; ElapsedMs = $sw.ElapsedMilliseconds } }
            $startMs = [int]$s.ms
        }
        $helperPid = 0
        try { $helperPid = [int]$global:JwlZoomHelper.Proc.Id } catch {}
        $r = Invoke-JwlZoomHelper -Type participants -TimeoutSec 20 -Retry 0
        Receive-JwlZoomHelperLog
        $log = @($global:JwlZoomHelper.LogLines)
        $global:JwlZoomHelper.LogLines.Clear()
        $common = @{ ElapsedMs = $sw.ElapsedMilliseconds; HelperPid = $helperPid; HelperLog = $log; HelperStartMs = $startMs; HelperMs = [int]$r.elapsedMs }
        if ($r.ok) {
            $rows = @($r.participants)
            $hands = New-Object System.Collections.Generic.List[string]
            $sample = New-Object System.Collections.Generic.List[string]
            foreach ($p in $rows) {
                if ($WantDiag -and $sample.Count -lt 3) { $sample.Add('<name>' + $(if ($p.details) { ', ' + $p.details } else { '' })) }
                if ($p.section -eq 'meeting' -and -not $p.me -and $p.handRaised) { $hands.Add([string]$p.name) }
            }
            return $common + @{ WindowFound = $true; Hands = @($hands); Sample = @($sample); TotalListItems = $rows.Count; Fast = [bool]$r.fast; HelperRecovered = [bool]$r.recovered }
        }
        if ($r.error -eq 'meeting-not-found') { return $common + @{ WindowFound = $false } }
        if ($r.error -eq 'unreadable') {
            # Still empty after the helper recreated its connection: end this helper, the next scan starts a fresh one
            Stop-JwlZoomHelper
            return $common + @{ WindowFound = $false; Error = 'the Zoom window is unreadable even after a reset - a fresh helper starts next' }
        }
        return $common + @{ WindowFound = $false; HelperError = $true; Error = "the Zoom helper answered '$($r.error)' $($r.detail)" }
    }
    catch { return @{ WindowFound = $false; HelperError = $true; Error = "$_"; ElapsedMs = $sw.ElapsedMilliseconds } }
}

# What the Participants-panel runspace runs instead of the built-in opener when the helper is on. Answers with the same words as the built-in one.
$script:ZoomHelperPanelScript = {
    param([string]$HelperPath, [int]$DelayMs)
    try {
        if ($DelayMs -gt 0) { Start-Sleep -Milliseconds $DelayMs }
        $req = '{"type":"open-participants","id":1,"timeoutMs":15000}'
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $HelperPath + '" -Request "' + $req.Replace('"', '\"') + '"'
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
        $p = [System.Diagnostics.Process]::Start($psi)
        $out = $p.StandardOutput.ReadToEndAsync(); $err = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit(40000)) { try { $p.Kill() } catch {}; return 'error:the Zoom helper did not answer in 40 s' }
        $line = @($out.Result -split "`r?`n" | Where-Object { $_.Trim().StartsWith('{') }) | Select-Object -Last 1
        if (-not $line) { return "error:the Zoom helper gave no answer $($err.Result)" }
        $r = $line | ConvertFrom-Json
        if ($r.ok) { if ($r.alreadyOpen) { return 'already_open' } else { return 'opened' } }
        switch ([string]$r.error) {
            'meeting-not-found' { return 'no_zoom_window' }
            'participants-button-not-found' { return 'no_participants_button' }
            'participants-panel-not-opened' { return 'unverified' }
            'participants-button-not-invokable' { return 'no_invoke' }
            default { return "error:$($r.error) $($r.detail)" }
        }
    }
    catch { return "error:$_" }
}

# What the Polls runspace runs instead of the built-in launcher when the helper is on. Answers with the same words as the built-in one.
$script:ZoomHelperPollsScript = {
    param([string]$HelperPath, [int]$DelayMs, [bool]$Hide = $false)
    try {
        if ($DelayMs -gt 0) { Start-Sleep -Milliseconds $DelayMs }
        $req = '{"type":"launch-poll","id":1,"timeoutMs":30000' + $(if ($Hide) { ',"hide":true' } else { '' }) + '}'
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $HelperPath + '" -Request "' + $req.Replace('"', '\"') + '"'
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
        $p = [System.Diagnostics.Process]::Start($psi)
        $out = $p.StandardOutput.ReadToEndAsync(); $err = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit(60000)) { try { $p.Kill() } catch {}; return 'error:the Zoom helper did not answer in 60 s' }
        $line = @($out.Result -split "`r?`n" | Where-Object { $_.Trim().StartsWith('{') }) | Select-Object -Last 1
        if (-not $line) { return "error:the Zoom helper gave no answer $($err.Result)" }
        $r = $line | ConvertFrom-Json
        if ($r.ok) { if ($r.alreadyRunning) { return 'already_running' } else { return 'launched' } }
        switch ([string]$r.error) {
            'meeting-not-found' { return 'no_zoom_window' }
            'polls-button-not-found' { return 'no_polls_button' }
            'polls-button-not-invokable' { return 'no_invoke' }
            'launch-button-not-found' { return "no_launch_btn|$($r.detail)" }
            default { return "error:$($r.error) $($r.detail)" }
        }
    }
    catch { return "error:$_" }
}

# ##==========================================================================
# ## [ZOOM-HANDALERT] Hand Alert and Auto Hand Alert (continued)
# ##==========================================================================

function Start-AutoHandScan {
    $handScript = {
        param([bool]$WantDiag)
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        try {
            Add-Type -AssemblyName UIAutomationClient -ErrorAction SilentlyContinue
            Add-Type -AssemblyName UIAutomationTypes  -ErrorAction SilentlyContinue

            $root = [System.Windows.Automation.AutomationElement]::RootElement
            $nameProp = [System.Windows.Automation.AutomationElement]::NameProperty
            $typeProp = [System.Windows.Automation.AutomationElement]::ControlTypeProperty

            $listItemCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, [System.Windows.Automation.ControlType]::ListItem)
            $childScope = [System.Windows.Automation.TreeScope]::Children
            $isWaitRow = { param($nm) ($nm -match 'Press Space to admit' -or $nm -match '^Waiting [Rr]oom \(\d+\)') }
            # A participants-list row says who it is and what it does ("<name>, (Host, me), Computer audio muted, Video off, Press tab for
            # more options"). Other lists in the Zoom window (poll answers, chat, the speaker / microphone drop-downs whose entries say "USB Audio
            # Device") have no such text, so they never count as the participants list. A bare "audio" must NOT match: the device drop-downs hit it.
            $isPartRow = { param($nm) ($nm -match '(?i)(computer|phone|telephone|dial[- ]?in) audio|audio (muted|unmuted|on|off)|video (on|off)|press tab for more options|press space to admit|^waiting room \(\d+\)') }

            $findZoom = {
                # The real meeting window first (with several 'Zoom Meeting' windows, the visible one with the toolbar);
                # Win32 FindWindow (first window with that title) is only the fallback
                $nCond = New-Object System.Windows.Automation.PropertyCondition($nameProp, 'Zoom Meeting')
                $tCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, [System.Windows.Automation.ControlType]::Window)
                $zCond = New-Object System.Windows.Automation.AndCondition($nCond, $tCond)
                $zw = $null
                try { $zw = (& { param($r, $c) $all = $r.FindAll([System.Windows.Automation.TreeScope]::Children, $c); if (-not $all -or $all.Count -eq 0) { return $null }; if ($all.Count -eq 1) { return $all.Item(0) }; $mt = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'Meeting tools'); $best = $null; $bestA = -1.0; for ($i = 0; $i -lt $all.Count; $i++) { $w = $all.Item($i); try { if ($w.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $mt)) { return $w }; if ($w.Current.IsOffscreen) { continue }; $br = $w.Current.BoundingRectangle; $a = [double]$br.Width * [double]$br.Height; if ($a -gt $bestA) { $best = $w; $bestA = $a } } catch {} }; if ($best) { return $best }; return $all.Item(0) } $root $zCond) } catch {}
                if (-not $zw) {
                    try {
                        if (-not ('JwlHandScan.Win' -as [type])) {
                            Add-Type -Namespace JwlHandScan -Name Win -MemberDefinition '[System.Runtime.InteropServices.DllImport("user32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)] public static extern System.IntPtr FindWindow(string cls, string title);'
                        }
                        $zoomHwnd = [JwlHandScan.Win]::FindWindow($null, 'Zoom Meeting')
                        if ($zoomHwnd -ne [System.IntPtr]::Zero) { $zw = [System.Windows.Automation.AutomationElement]::FromHandle($zoomHwnd) }
                    }
                    catch {}
                }
                return $zw
            }

            # Searching the whole Zoom window for list rows is the slow part (seconds, and tens of seconds while Zoom is busy). The runspace
            # is persistent, so the participants list element found by a full search is remembered and later scans only read its direct
            # rows. A full search is repeated ONLY when the remembered list stops answering (no periodic full search: with the polls panel
            # open it can take a minute and then every other scan queues up behind it).
            $useCached = [bool]$global:_jwlHandList

            # Cache the Name property with the search so each row is not a separate cross-process call.
            $cr = New-Object System.Windows.Automation.CacheRequest
            $cr.Add($nameProp)
            $names = New-Object System.Collections.Generic.List[string]
            $fast = $false
            $act = $cr.Activate()
            try {
                $items = $null
                if ($useCached) {
                    try {
                        $items = $global:_jwlHandList.FindAll($childScope, $listItemCond)
                        if ($items.Count -eq 0) { $items = $null }
                        else {
                            # Answering but no longer a participants list (rebuilt panel): search again
                            $anyPart = $false
                            for ($i = 0; $i -lt $items.Count -and -not $anyPart; $i++) {
                                $pn = ''
                                try { $pn = $items.Item($i).Cached.Name } catch {}
                                if ($pn -and (& $isPartRow $pn)) { $anyPart = $true }
                            }
                            if (-not $anyPart) { $items = $null }
                        }
                    }
                    catch { $items = $null }
                    if ($items) { $fast = $true } else { $global:_jwlHandList = $null }
                }
                if (-not $items) {
                    $zoomWin = & $findZoom
                    if (-not $zoomWin) { return @{ WindowFound = $false; ElapsedMs = $sw.ElapsedMilliseconds } }
                    $items = $zoomWin.FindAll([System.Windows.Automation.TreeScope]::Subtree, $listItemCond)
                    $global:_jwlHandList = $null
                    $expected = 0; $firstRow = $null
                    for ($i = 0; $i -lt $items.Count; $i++) {
                        $n = ''
                        try { $n = $items.Item($i).Cached.Name } catch {}
                        if ($n -and (& $isPartRow $n) -and -not (& $isWaitRow $n)) { $expected++; if (-not $firstRow) { $firstRow = $items.Item($i) } }
                    }
                    if ($firstRow) {
                        # Remember the list only when its direct rows hold exactly the participant rows found by the full search.
                        try {
                            $parent = [System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($firstRow)
                            if ($parent) {
                                $direct = $parent.FindAll($childScope, $listItemCond)
                                $got = 0
                                for ($j = 0; $j -lt $direct.Count; $j++) {
                                    $dn = ''
                                    try { $dn = $direct.Item($j).Cached.Name } catch {}
                                    if ($dn -and (& $isPartRow $dn) -and -not (& $isWaitRow $dn)) { $got++ }
                                }
                                if ($got -eq $expected) { $global:_jwlHandList = $parent }
                            }
                        }
                        catch {}
                    }
                }
                for ($i = 0; $i -lt $items.Count; $i++) {
                    $n = ''
                    try { $n = $items.Item($i).Cached.Name } catch { try { $n = $items.Item($i).Current.Name } catch {} }
                    if (-not [string]::IsNullOrWhiteSpace($n)) { $names.Add($n) }
                }
            }
            finally { $act.Dispose() }

            $hands = New-Object System.Collections.Generic.List[string]
            $sample = New-Object System.Collections.Generic.List[string]
            foreach ($n in $names) {
                # Waiting-room rows are handled by Auto-Admit.
                if ($n -match 'Press Space to admit' -or $n -match '^Waiting [Rr]oom \(\d+\)') { continue }
                # Row text is "Person name, status, status..." - keep only the status part in diagnostics.
                $comma = $n.IndexOf(',')
                $statusPart = if ($comma -ge 0) { $n.Substring($comma) } else { '' }
                if ($WantDiag -and $sample.Count -lt 3) { $sample.Add('<name>' + $statusPart) }
                if ($n -match '\((?:[^)]*,\s*)?me\)') { continue }   # the host's own row
                if ($n -match '(?i)raised hand|hand raised|raise[sd]? (?:their|his|her) hand|lower hand|\u270B') {
                    $hands.Add($(if ($comma -gt 0) { $n.Substring(0, $comma).Trim() } else { $n.Trim() }))
                }
            }

            return @{
                WindowFound    = $true
                Hands          = @($hands)
                Sample         = @($sample)
                TotalListItems = $names.Count
                Fast           = $fast
                ElapsedMs      = $sw.ElapsedMilliseconds
            }
        }
        catch { return @{ WindowFound = $false; Error = "$_"; ElapsedMs = $sw.ElapsedMilliseconds } }
    }

    $rs = $script:_autoHandRS
    if (-not $rs -or $rs.RunspaceStateInfo.State -ne 'Opened') {
        $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
        $rs.ApartmentState = 'STA'
        $rs.ThreadOptions = 'ReuseThread'
        $rs.Open()
        $script:_autoHandRS = $rs
    }
    $ps = [System.Management.Automation.PowerShell]::Create()
    $ps.Runspace = $rs
    $script:_autoHandUsedHelper = [bool](Test-ZoomHelperHandEnabled)
    if ($script:_autoHandUsedHelper) {
        $zp = Get-ZoomHelperPaths
        [void]$ps.AddScript($script:ZoomHelperHandScript).AddArgument($zp.Client).AddArgument($zp.Helper).AddArgument((-not $script:_autoHandDiagLogged))
    }
    else { [void]$ps.AddScript($handScript).AddArgument((-not $script:_autoHandDiagLogged)) }
    $script:_autoHandPS = $ps
    $script:_autoHandScanStartedAt = Get-Date
    $script:_autoHandAsync = $ps.BeginInvoke()
    Register-ZoomScanLoad 'HandAlert' 'start'
}

function Complete-AutoHandScan {
    $result = $null
    try {
        $out = $script:_autoHandPS.EndInvoke($script:_autoHandAsync)
        if ($out -and $out.Count -gt 0) { $result = $out[0] }
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Complete-AutoHandScan #1' "Zoom: ignored error in Complete-AutoHandScan #1 - $($_.Exception.Message)" 300 } }
    try { $script:_autoHandPS.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Complete-AutoHandScan #2' "Zoom: ignored error in Complete-AutoHandScan #2 - $($_.Exception.Message)" 300 } }
    $script:_autoHandPS = $null
    $script:_autoHandAsync = $null
    # The duration sets the pause before the next scan (see the monitor timer)
    $handScanMs = if ($script:_autoHandScanStartedAt) { [int]((Get-Date) - $script:_autoHandScanStartedAt).TotalMilliseconds } else { 0 }
    $script:_autoHandLastScanMs = $handScanMs
    Register-ZoomScanLoad 'HandAlert' 'end' $handScanMs $(if ($result -and $result['HelperMs']) { [int]$result['HelperMs'] } else { 0 })
    $script:_autoHandScanStartedAt = $null
    if ($result) {
        try { if ($result['HelperPid']) { $script:_zoomHelperPids.Hand = [int]$result['HelperPid'] } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Complete-AutoHandScan #3' "Zoom: ignored error in Complete-AutoHandScan #3 - $($_.Exception.Message)" 300 } }
        if ($result['HelperStartMs']) { Log "Zoom helper: started in $($result['HelperStartMs']) ms" }
        foreach ($hl in @($result['HelperLog'])) { if ($hl) { Log "Zoom helper: $hl" } }
        if ($result['HelperRecovered']) { Log 'Zoom helper: the Zoom window was unreadable and is readable again after the helper recreated its UI Automation connection' }
    }
    if ($script:_autoHandUsedHelper) {
        # Only a helper that failed (did not start, error, timeout) counts; an answer of "no meeting" or "unreadable" is a working helper
        if (-not $result -or $result['HelperError']) {
            $script:_zoomHelperHandFails = 1 + [int]$script:_zoomHelperHandFails
            if ($script:_zoomHelperHandFails -ge 3) {
                $script:_zoomHelperHandFails = 0
                $script:_zoomHelperHandRetryAt = (Get-Date).AddMinutes(5)
                Stop-ZoomHelperProcess 'Hand'
                Log 'Zoom helper (hand): 3 failed reads in a row - the built-in reader is used for the next 5 minutes'
            }
        }
        else { $script:_zoomHelperHandFails = 0 }
    }
    if ($result -and $result['WindowFound']) {
        Write-ThrottledLog 'AutoHandScanTiming' "Auto Hand Alert: scan took ${handScanMs}ms ($($result['TotalListItems']) list rows read$(if ($result['Fast']) { ', fast' }))" 60
    }
    if (-not $result -or -not $result['WindowFound']) {
        $err = if ($result -and $result['Error']) { $result['Error'] } else { 'zoom_window_not_found' }
        Write-ThrottledLog 'AutoHandScan' "Auto Hand Alert: no result ($err)" 30
        # No Zoom meeting window at all (helper mode has no separate "in a meeting" gate): forget the hands, so a hand still up in the next meeting alerts again
        if ($err -eq 'zoom_window_not_found' -and (Test-ZoomHelperEnabled)) { $script:_autoHandPrev = @{} }
        return
    }

    if (-not $script:_autoHandDiagLogged) {
        $script:_autoHandDiagLogged = $true
        Log "Auto Hand Alert: first scan read $($result['TotalListItems']) list rows in $($result['ElapsedMs']) ms"
        foreach ($s in @($result['Sample'])) { Log "Auto Hand Alert: sample row format = '$s'" }
        if ([int]$result['TotalListItems'] -eq 0) { Log 'Auto Hand Alert: no participant rows found - is the Zoom Participants panel open?' }
    }

    $current = @{}
    foreach ($h in @($result['Hands'])) { $current[(Get-NormalizedZoomName $h)] = $h }
    $newNames = @()
    foreach ($k in $current.Keys) { if (-not $script:_autoHandPrev.ContainsKey($k)) { $newNames += $current[$k] } }
    $script:_autoHandPrev = $current

    if ($newNames.Count -gt 0) {
        foreach ($n in $newNames) { Log "Auto Hand Alert: raised hand detected - '$n'" }
        if (-not $script:HandOverlayVisible) {
            Show-HandAlertOverlay
            $script:_autoHandShown = $true
        }
        elseif ($script:HandOverlayTimer) {
            # Alert already up: a new hand gives it a fresh Up/time.
            try { $script:HandOverlayTimer.Stop(); $script:HandOverlayTimer.Start() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Complete-AutoHandScan #4' "Zoom: ignored error in Complete-AutoHandScan #4 - $($_.Exception.Message)" 300 } }
            Log 'Auto Hand Alert: new hand while the alert is up - timer restarted'
        }
    }
    elseif ($current.Count -eq 0 -and $script:HandOverlayVisible -and $script:_autoHandShown -and [int]$result['TotalListItems'] -gt 0) {
        # Every hand is down again: close the alert that Auto Hand Alert opened, whatever the Up/time setting is (Up/time off only
        # removes the time limit). It is only trusted when the participant rows were really read: with the Participants panel closed
        # (e.g. Polls open instead) the scan sees 0 rows, which says nothing about the hands.
        Log 'Auto Hand Alert: all hands lowered - closing the alert'
        Hide-HandAlertOverlay
    }
}

function Start-AutoHandAlertMonitor {
    if (-not (Test-AutoHandAlertEnabled)) { return }
    if ($script:_autoHandTimer -and -not $script:_autoHandTimer.IsDisposed -and $script:_autoHandTimer.Enabled) { return }
    $script:_autoHandDiagLogged = $false
    $script:_autoHandPrev = @{}
    $script:_autoHandNextAt = [DateTime]::MinValue
    $script:_handModeAt = [DateTime]::MinValue
    $script:_autoHandTimer = New-Object System.Windows.Forms.Timer
    $script:_autoHandTimer.Interval = 500
    $script:_autoHandTimer.Add_Tick({
            try {
                if ($script:ShuttingDown -or -not (Test-AutoHandAlertEnabled)) { Stop-AutoHandAlertMonitor; return }
                if ($script:_autoHandAsync) {
                    if ($script:_autoHandAsync.IsCompleted) {
                        Complete-AutoHandScan
                        # Pause before the next scan in proportion to how long this one took (1 s when Zoom answers quickly)
                        $hp = $script:_zoomPace
                        $handPauseMs = Get-ZoomScanPauseMs $script:_autoHandLastScanMs $hp.HandFactor $hp.HandMinMs $hp.HandMaxMs
                        # SLOW mode (see Get-HandScanMode): a longer pause. Re-evaluated now, so a hand just seen means FAST at once.
                        $script:_handModeAt = [DateTime]::MinValue
                        if ((Update-HandScanMode) -eq 'SLOW') { $handPauseMs = [Math]::Max($handPauseMs, 1000 * [int]$script:_handSchedule.SlowSeconds) }
                        $script:_autoHandNextAt = (Get-Date).AddMilliseconds($handPauseMs)
                    }
                    elseif ($script:_autoHandScanStartedAt -and ((Get-Date) - $script:_autoHandScanStartedAt).TotalSeconds -gt 90) {
                        Log 'Auto Hand Alert: scan stuck for 90 s - abandoning it and starting a fresh one'
                        Register-ZoomScanLoad 'HandAlert' 'kill'
                        Suspend-ZoomScans 15   # Zoom may still be answering the abandoned request: leave it alone for a moment
                        Stop-AutoHandScanRunspace
                    }
                    return
                }
                $handMode = Update-HandScanMode
                # PAUSED (grey): a live meeting outside its FAST minutes. No automatic scan at all (no hand can be pending: the list is cleared like below)
                if ($handMode -eq 'IDLE') { $script:_autoHandPrev = @{}; return }
                # Back to FAST (schedule or the A override) while a SLOW pause is still running: scan now, do not wait it out
                if ($handMode -eq 'FAST' -and $script:_autoHandNextAt -gt (Get-Date).AddMilliseconds($script:_zoomPace.HandMaxMs)) { $script:_autoHandNextAt = Get-Date }
                if ((Get-Date) -lt $script:_autoHandNextAt) { return }
                # Keep the UI thread free of cross-process UI Automation traffic while the Settings dialog is being built.
                if ($script:_settingsDialogBusy -or (Test-ZoomInputBusy)) { return }
                # With the Zoom helper on, none of these app-side gates apply: the helper reads Zoom in its own process, and a scan with no
                # Zoom meeting window is answered at once without touching Zoom
                if (-not (Test-ZoomHelperHandEnabled)) {
                    if (-not $script:ZoomInMeeting) { $script:_autoHandPrev = @{}; return }
                    if (-not $script:UIAutomationAvailable) { return }
                    # Right after the app starts the first status scan walks Zoom's whole window tree: let it finish alone first
                    if (((Get-Date) - $script:_zoomHealthStart).TotalSeconds -lt 45) { return }
                }
                Start-AutoHandScan
            }
            catch { Write-ThrottledLog 'AutoHandTick' "Auto Hand Alert: tick error - $_" 30 }
        })
    $script:_autoHandTimer.Start()
    Log 'Auto Hand Alert: monitor started'
}

function Stop-AutoHandAlertMonitor {
    try { if ($script:_autoHandTimer) { $script:_autoHandTimer.Stop(); $script:_autoHandTimer.Dispose() } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-AutoHandAlertMonitor #1' "Zoom: ignored error in Stop-AutoHandAlertMonitor #1 - $($_.Exception.Message)" 300 } }
    $script:_autoHandTimer = $null
    Stop-AutoHandScanRunspace
    $script:_autoHandPrev = @{}
    # Master toggle off: the manual choice ends with it (it must never outlive Auto Hand Alert)
    $script:_handForceMode = ''
    $script:_handScanMode = 'FAST'
    $script:_handModeAt = [DateTime]::MinValue
}

# ---- moved from the main script (v7.0.27p, line 7921): Get-ZoomTargetRect ... Get-ZoomProjectorScreen (6 items) ----
# ##==========================================================================
# ## [ZOOM-PROJECT] Zoom on the projector monitor - Moving Zoom to the projector / back (phases, target rectangle) and the Zoom toggle menu.
# ##==========================================================================

# ── Projector-Switch helper functions ─────────────────────────────────────────
function Get-ZoomTargetRect([IntPtr]$hw, [System.Windows.Forms.Screen]$scr) {
    $m = [PSw34+RECT]@{ Left = $scr.Bounds.Left; Top = $scr.Bounds.Top; Right = $scr.Bounds.Right; Bottom = $scr.Bounds.Bottom }
    $cr = New-Object PSw34+RECT; $wr = New-Object PSw34+RECT
    [PSw34]::GetClientRect($hw, [ref]$cr) | Out-Null
    [PSw34]::GetWindowRect($hw, [ref]$wr) | Out-Null
    $xB = [int](($wr.Right - $wr.Left - ($cr.Right - $cr.Left)) / 2)
    $yB = [int](($wr.Bottom - $wr.Top - ($cr.Bottom - $cr.Top)) / 2)
    return [PSw34+RECT]@{ Left = $m.Left - $xB; Top = $m.Top - $yB; Right = $m.Right + $xB * 2; Bottom = $m.Bottom + $yB * 2 }
}
function Show-ZoomOnMonitor([IntPtr]$hw, [PSw34+RECT]$tr) {
    $w = $tr.Right - $tr.Left; $h = $tr.Bottom - $tr.Top
    $v = 1; [PSw34]::DwmSetWindowAttribute($hw, [PSw34]::DWMWA_TRANSITIONS_FORCEDISABLED, [ref]$v, 4) | Out-Null
    if ([PSw34]::IsIconic($hw)) {
        [PSw34]::ShowWindowAsync($hw, [PSw34]::SW_RESTORE) | Out-Null
        $t = 0; while ([PSw34]::IsIconic($hw) -and $t -lt 500) { Start-Sleep -Milliseconds 10; $t += 10 }
    }
    $v = 1; [PSw34]::DwmSetWindowAttribute($hw, [PSw34]::DWMWA_CLOAK, [ref]$v, 4) | Out-Null
    [PSw34]::SetWindowPos($hw, [PSw34]::HWND_TOPMOST, $tr.Left, $tr.Top, $w, $h,
        ([PSw34]::SWP_NOCOPYBITS -bor [PSw34]::SWP_NOSENDCHANGING -bor [PSw34]::SWP_NOACTIVATE)) | Out-Null
    $exStyle = [PSw34]::GetWindowLongPtr($hw, [PSw34]::GWL_EXSTYLE).ToInt64()
    $hadLayered = ($exStyle -band [PSw34]::WS_EX_LAYERED) -ne 0
    if (-not $hadLayered) { [PSw34]::SetWindowLongPtr($hw, [PSw34]::GWL_EXSTYLE, [IntPtr]($exStyle -bor [PSw34]::WS_EX_LAYERED)) | Out-Null }
    [PSw34]::SetLayeredWindowAttributes($hw, 0, 0, [PSw34]::LWA_ALPHA) | Out-Null
    $v = 0; [PSw34]::DwmSetWindowAttribute($hw, [PSw34]::DWMWA_CLOAK, [ref]$v, 4) | Out-Null
    [PSw34]::ShowWindow($hw, [PSw34]::SW_SHOW) | Out-Null
    [PSw34]::ForceSetForeground($hw)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    do {
        $alpha = [byte][Math]::Min(255, [long](($sw.ElapsedMilliseconds * 255) / 300))
        [PSw34]::SetLayeredWindowAttributes($hw, 0, $alpha, [PSw34]::LWA_ALPHA) | Out-Null
        if ($alpha -lt 255) { Start-Sleep -Milliseconds 10 }
    } while ($alpha -lt 255)
    if (-not $hadLayered) {
        [PSw34]::SetLayeredWindowAttributes($hw, 0, 255, [PSw34]::LWA_ALPHA) | Out-Null
        [PSw34]::SetWindowLongPtr($hw, [PSw34]::GWL_EXSTYLE, [IntPtr]$exStyle) | Out-Null
    }
    [PSw34]::RedrawWindow($hw, [IntPtr]::Zero, [IntPtr]::Zero, 0x0185) | Out-Null
    $v = 0; [PSw34]::DwmSetWindowAttribute($hw, [PSw34]::DWMWA_TRANSITIONS_FORCEDISABLED, [ref]$v, 4) | Out-Null
}
function Hide-ZoomFromMonitor([IntPtr]$hw) {
    if ($script:PS_wasMin) {
        $p = [System.Windows.Forms.Screen]::PrimaryScreen
        [PSw34]::SetWindowPos($hw, [PSw34]::HWND_NOTOPMOST, $p.Bounds.Left + 10, $p.Bounds.Top + 10, 450, 300,
            ([PSw34]::SWP_NOCOPYBITS -bor [PSw34]::SWP_NOSENDCHANGING)) | Out-Null
        [PSw34]::ShowWindowAsync($hw, [PSw34]::SW_MINIMIZE) | Out-Null
        $script:PS_wasMin = $false
    }
    else {
        $r = if ($script:PS_origRect) { $script:PS_origRect } else {
            $p = [System.Windows.Forms.Screen]::PrimaryScreen
            [PSw34+RECT]@{ Left = $p.Bounds.Left + 10; Top = $p.Bounds.Top + 10; Right = $p.Bounds.Left + 460; Bottom = $p.Bounds.Top + 310 }
        }
        [PSw34]::SetWindowPos($hw, [IntPtr]1, $r.Left, $r.Top, ($r.Right - $r.Left), ($r.Bottom - $r.Top),
            ([PSw34]::SWP_NOCOPYBITS -bor [PSw34]::SWP_NOSENDCHANGING -bor [PSw34]::SWP_SHOWWINDOW)) | Out-Null
    }
    $mainHw = [PSw34]::FindZoomMainWindow()
    if ($mainHw -ne [IntPtr]::Zero) {
        [PSw34]::SetWindowPos($mainHw, [PSw34]::HWND_NOTOPMOST, 0, 0, 0, 0,
            ([PSw34]::SWP_NOMOVE -bor [PSw34]::SWP_NOSIZE -bor [PSw34]::SWP_SHOWWINDOW)) | Out-Null
        [PSw34]::SetForegroundWindow($mainHw) | Out-Null
    }
}
function Restore-ZoomFromMonitor {
    # Moves the Zoom meeting window back off the projector and VERIFIES it really left. A Zoom window left
    # on the projector monitor can be captured by OBS and fed back into Zoom through the virtual camera
    # (the "hall of mirrors" effect), so this retries, drops a bad remembered position, and falls back to
    # the primary monitor. Returns $false only when the window is still on the projector after all retries.
    $scr = $null
    try { $scr = Get-ZoomProjectorScreen } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Restore-ZoomFromMonitor #1' "Zoom: ignored error in Restore-ZoomFromMonitor #1 - $($_.Exception.Message)" 300 } }
    $onProjector = {
        param($hwnd)
        $r = New-Object PSw34+RECT
        if (-not [PSw34]::GetWindowRect($hwnd, [ref]$r)) { return $false }
        if (-not $scr -or $scr.Primary) { return $false }   # projector == primary: nothing to compare against
        return $scr.Bounds.Contains([int](($r.Left + $r.Right) / 2), [int](($r.Top + $r.Bottom) / 2))
    }
    # The remembered original position must itself be off the projector, otherwise use the primary fallback.
    try {
        if ($script:PS_origRect -and $scr -and -not $scr.Primary) {
            $o = $script:PS_origRect
            if ($scr.Bounds.Contains([int](($o.Left + $o.Right) / 2), [int](($o.Top + $o.Bottom) / 2))) {
                Log 'Toggle Zoom: remembered Zoom position was on the projector - using the primary monitor instead.'
                $script:PS_origRect = $null; $script:PS_wasMin = $false
            }
        }
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Restore-ZoomFromMonitor #2' "Zoom: ignored error in Restore-ZoomFromMonitor #2 - $($_.Exception.Message)" 300 } }
    $hw = [IntPtr]::Zero
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt 4000) {
        $hw = [PSw34]::FindZoomMediaWindow()
        if ($hw -ne [IntPtr]::Zero) { break }
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 150
    }
    if ($hw -eq [IntPtr]::Zero) {
        Log 'Toggle Zoom: no Zoom meeting window found to move back (meeting closed?).'
        return $true
    }
    for ($i = 1; $i -le 3; $i++) {
        Hide-ZoomFromMonitor $hw
        # SetWindowPos is synchronous, so check right away and only wait if the window hasn't left yet.
        if (-not (& $onProjector $hw)) { return $true }
        Start-Sleep -Milliseconds 300
        [System.Windows.Forms.Application]::DoEvents()
        if (-not (& $onProjector $hw)) { return $true }
        Log "Toggle Zoom: Zoom window still on the projector after attempt $i - retrying."
        $script:PS_origRect = $null; $script:PS_wasMin = $false
    }
    return $false
}
function Get-ZoomProjectorScreens {
    # Monitor/DPI services consolidation (Phase 1): the "primary monitor sorts last" list order
    # used for Zoom-projector-monitor selection was duplicated verbatim here and in the Zoom tray
    # context-menu monitor list - now both read from this single function.
    return [System.Windows.Forms.Screen]::AllScreens | Sort-Object { if ($_.Primary) { 1 } else { 0 } }
}
function Get-ZoomProjectorScreen {
    $idx = 0
    if ($script:Cfg.Zoom.Contains('ZoomProjectorMonitor')) { $idx = [int]$script:Cfg.Zoom.ZoomProjectorMonitor }
    $screens = Get-ZoomProjectorScreens
    if ($idx -ge 0 -and $idx -lt $screens.Count) { return $screens[$idx] }
    return $screens[0]
}

# ---- moved from the main script (v7.0.27p, line 8050): Invoke-ZoomPhaseOff ... Invoke-ZoomPhaseOn (2 items) ----
function Invoke-ZoomPhaseOff {
    $el = Get-JwlSecondDisplayToggle
    $script:PS_jwlToggleEl = $null
    if (-not $el) { return $false }
    try {
        $tp = $el.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern)
        if ($tp.Current.ToggleState -ne [System.Windows.Automation.ToggleState]::On) {
            $script:PS_jwlToggleEl = $el; return $true
        }
        $tp.Toggle()
        $script:PS_jwlToggleEl = $el
        return $true
    }
    catch { Close-JwlSettingsIfWeOpened; return $false }
}
function Invoke-ZoomPhaseOn {
    $el = $script:PS_jwlToggleEl
    if (-not $el) { $el = Find-JwlToggleFromRoot }
    if ($el) {
        try {
            $tp = $el.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern)
            if ($tp.Current.ToggleState -ne [System.Windows.Automation.ToggleState]::On) { $tp.Toggle() }
            Start-Sleep -Milliseconds 100
        }
        catch {
            $el2 = Find-JwlToggleFromRoot
            if ($el2) {
                try {
                    $tp2 = $el2.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern)
                    if ($tp2.Current.ToggleState -ne [System.Windows.Automation.ToggleState]::On) { $tp2.Toggle() }
                    Start-Sleep -Milliseconds 100
                }
                catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Invoke-ZoomPhaseOn #1' "Zoom: ignored error in Invoke-ZoomPhaseOn #1 - $($_.Exception.Message)" 300 } }
            }
        }
    }
    Close-JwlSettingsIfWeOpened
    $script:PS_jwlToggleEl = $null
}

# ---- moved from the main script (v7.0.27p, line 17557): Enable-ZoomAudioIfMuted ----
# ##==========================================================================
# ## [ZOOM-KEYS] Mic, camera and mute keys - Unmute, camera on, Mute All, giving Zoom the focus, the key check, and the Alt+U fallback.
# ##==========================================================================

function Enable-ZoomAudioIfMuted {
    # Only unmute if our local state says mic is currently muted (red)
    if ($script:ZoomMicStatus -ne $false) {
        Log "Zoom Unmute: Mic is not known as muted (state=$($script:ZoomMicStatus)); skipping auto-unmute."
        return $false
    }

    try {
        # Pause the background Zoom scans and do NOT wait for Zoom to finish processing the key (SendWait does, and with
        # Zoom busy answering UI Automation scans that wait took ~30 s while the mic had already switched).
        Suspend-ZoomScans 10
        # With the helper on, its button press only goes ahead while Zoom still shows the microphone as muted
        if (-not (Send-ZoomToggleKey 'Mic' 'on')) { Log "Zoom Unmute: could not activate Zoom window."; return $false }
        Log "Zoom Unmute: unmute requested (Zoom's mute button through the helper, else ALT+A)."

        # Update local state and icons to show unmuted (green)
        $script:ZoomMicStatus = $true
        $script:_lastManualToggleTime = Get-Date  # block UIA poll from overwriting for 3s
        Register-ZoomKeyVerify 'Mic'
        $status = @{ MicOn = $true; CameraOn = $script:ZoomCameraStatus; Found = $true }
        try { Update-ZoomStatusIcons $status } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Enable-ZoomAudioIfMuted #1' "Zoom: ignored error in Enable-ZoomAudioIfMuted #1 - $($_.Exception.Message)" 300 } }
        return $true
    }
    catch {
        Log "Zoom Unmute sendkeys error: $_"
        return $false
    }
}

# ---- moved from the main script (v7.0.27p, line 18057): Show-ZoomAutoToggleWarning ----
function Show-ZoomAutoToggleWarning {
    param([switch]$Silent)  # When $Silent, fix state quietly without showing a dialog
    try {
        # Guard FIRST — set before any early returns so re-entrancy is impossible
        if ($script:_zoomWarningShownThisToggle) { return }
        $script:_zoomWarningShownThisToggle = $true

        # Only act if we have a Zoom participant and know current mic/camera state
        if (-not $script:ZoomParticipantFound) { return }

        $micOff = ($script:ZoomMicStatus -eq $false)
        $camOff = ($script:ZoomCameraStatus -eq $false)

        if (-not ($micOff -or $camOff)) { return }

        if ($Silent) {
            # Auto-start path: fix state silently, no dialog blocking the countdown
            Log "Auto Toggle: Zoom mic muted=$micOff, camera off=$camOff — correcting silently"
            if ($micOff) {
                try {
                    [void](Enable-ZoomAudioIfMuted)
                    $script:ZoomMicStatus = $true
                    $status = @{ MicOn = $true; CameraOn = $script:ZoomCameraStatus; Found = $true }
                    try { Update-ZoomStatusIcons $status } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-ZoomAutoToggleWarning #1' "Zoom: ignored error in Show-ZoomAutoToggleWarning #1 - $($_.Exception.Message)" 300 } }
                }
                catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-ZoomAutoToggleWarning #2' "Zoom: ignored error in Show-ZoomAutoToggleWarning #2 - $($_.Exception.Message)" 300 } }
            }
            if ($camOff) {
                try {
                    if (Enable-ZoomCamera) {
                        $script:ZoomCameraStatus = $true
                        $status = @{ MicOn = $script:ZoomMicStatus; CameraOn = $true; Found = $true }
                        try { Update-ZoomStatusIcons $status } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-ZoomAutoToggleWarning #3' "Zoom: ignored error in Show-ZoomAutoToggleWarning #3 - $($_.Exception.Message)" 300 } }
                    }
                }
                catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-ZoomAutoToggleWarning #4' "Zoom: ignored error in Show-ZoomAutoToggleWarning #4 - $($_.Exception.Message)" 300 } }
            }
            return
        }

        $msg = "Check Zoom Mic and Zoom Camera!`r`n`r`n" +
        "Zoom Mic is currently " + ($(if ($micOff) { 'MUTED' } else { 'ON' })) +
        " and Zoom Camera is " + ($(if ($camOff) { 'OFF' } else { 'ON' })) + ".`r`n`r`n" +
        "Auto mode will still run. Do you want to unmute mic and turn camera on now?`r`n`r`n" +
        "Yes = Unmute/turn camera on now`r`n" +
        "No  = Keep current Zoom state (for pre-meeting checks)."

        $res = Show-AppMessageBox $msg "Zoom Auto Toggle" ([System.Windows.Forms.MessageBoxButtons]::YesNo) ([System.Windows.Forms.MessageBoxIcon]::Warning)

        if ($res -eq [System.Windows.Forms.DialogResult]::Yes) {
            if ($micOff) {
                try {
                    [void](Enable-ZoomAudioIfMuted)
                    $script:ZoomMicStatus = $true
                    $status = @{ MicOn = $true; CameraOn = $script:ZoomCameraStatus; Found = $true }
                    try { Update-ZoomStatusIcons $status } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-ZoomAutoToggleWarning #5' "Zoom: ignored error in Show-ZoomAutoToggleWarning #5 - $($_.Exception.Message)" 300 } }
                }
                catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-ZoomAutoToggleWarning #6' "Zoom: ignored error in Show-ZoomAutoToggleWarning #6 - $($_.Exception.Message)" 300 } }
            }
            if ($camOff) {
                try {
                    if (Enable-ZoomCamera) {
                        $script:ZoomCameraStatus = $true
                        $status = @{ MicOn = $script:ZoomMicStatus; CameraOn = $true; Found = $true }
                        try { Update-ZoomStatusIcons $status } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-ZoomAutoToggleWarning #7' "Zoom: ignored error in Show-ZoomAutoToggleWarning #7 - $($_.Exception.Message)" 300 } }
                    }
                }
                catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-ZoomAutoToggleWarning #8' "Zoom: ignored error in Show-ZoomAutoToggleWarning #8 - $($_.Exception.Message)" 300 } }
            }
        }
    }
    catch {
        Log "Zoom Auto Toggle warning error: $_"
    }
}

# ---- moved from the main script (v7.0.27p, line 19828): Stop-AutoToggleForZoomToggle ... Show-ZoomToggleMenu (4 items) ----
# ##==========================================================================
# ## [ZOOM-PROJECT] Zoom on the projector monitor (continued)
# ##==========================================================================

# Auto Toggle (the OCR toggler) switches OBS to the Media scene when the year text disappears. When Zoom is shown on the main hall screen,
# Zoom already shows the speaker, so the year text would "disappear" and OBS would loop between scenes. Therefore Auto Toggle is stopped
# when Zoom is moved: at once, without a question or a dialog (no waiting).
function Stop-AutoToggleForZoomToggle {
    if (-not $script:running) { return }
    Log 'Toggle Zoom: Auto Toggle was running - stopped it first'
    Stop-AutoToggle
}

# Projecting Zoom while OBS Program is on the Media scene gives an endless "infinity" picture on the projector, so Toggle Zoom is locked then.
# Only the project direction is locked: when Zoom is already on the projector the button must stay usable to bring it back.
function Test-ZoomToggleLocked {
    try {
        if ($script:PS_projected) { return $false }
        if (-not $script:ObsConnected) { return $false }
        return [string]::Equals([string]$script:_lastProgramScene, [string]$script:Cfg.OBS.SceneMed, [StringComparison]::InvariantCultureIgnoreCase)
    }
    catch { return $false }
}

# ##==========================================================================
# ## [ZOOM-PACING] Scan pacing, load and health - How often each Zoom scan may run, pausing scans, the scan load readout and the Zoom health events.
# ##==========================================================================

# Names of the background Zoom scans that are running right now (for the Toggle Zoom log line)
function Get-ZoomScansRunning {
    $n = @()
    try {
        if ($script:_statusAsyncResult -and -not $script:_statusAsyncResult.IsCompleted) { $n += 'Status' }
        if ($script:_autoHandAsync -and -not $script:_autoHandAsync.IsCompleted) { $n += 'HandAlert' }
        if ($script:_waitingRoomAsyncResult -and -not $script:_waitingRoomAsyncResult.IsCompleted) { $n += 'WaitingRoom' }
        if ($script:_attendanceAsyncResult -and -not $script:_attendanceAsyncResult.IsCompleted) { $n += 'Attendance' }
    }
    catch { Write-ThrottledLog 'ZoomScansRunning' "Toggle Zoom: could not read which Zoom scans are running - $_" 60 }
    return ($n -join ', ')
}

# ##==========================================================================
# ## [ZOOM-PROJECT] Zoom on the projector monitor (continued)
# ##==========================================================================

# Moves the Zoom meeting window to the projector monitor, or back (un-project) when it is already there. Used by the button's left click
# and by the first item of the right-click menu. Moving a window waits for Zoom's own UI thread, which is slow to answer while the app's
# background scans are querying Zoom (seen at the start of a meeting: a restore took 5-6 s): so no new background Zoom scan starts for
# 8 s, and the log line at the end says how long the move took and which scans were still running.
function Invoke-ZoomToggleToMonitor {
    if ($script:_zoomToggleBusy) { return }   # re-entrancy guard: a double click, or the un-project path pumps messages while it waits
    if (Test-ZoomToggleLocked) {
        try { $script:sbLeft.Text = 'Toggle Zoom is locked while the Media scene is live - end the video first.' } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Invoke-ZoomToggleToMonitor #1' "Zoom: ignored error in Invoke-ZoomToggleToMonitor #1 - $($_.Exception.Message)" 300 } }
        Write-ThrottledLog 'ZoomToggleLocked' 'Toggle Zoom: not done - OBS Program is on the Media scene (Zoom on the projector would make an infinity picture)' 30
        return
    }
    if (-not $script:PSw34Loaded) {
        [System.Windows.Forms.MessageBox]::Show($script:form, 'PSw34 helper failed to load at startup. Check the log for Add-Type errors.', 'Toggle Zoom', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return
    }
    $script:btnZoomToggle.Enabled = $false
    $script:form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    $script:_zoomToggleBusy = $true
    $swToggle = [System.Diagnostics.Stopwatch]::StartNew()
    $swMove = $null; $swJwl = $null; $mode = ''; $scansRunning = ''
    try {
        if ($script:PS_projected) {
            $mode = 'restore'
            $scansRunning = Get-ZoomScansRunning
            Suspend-ZoomScans 8
            Stop-AutoToggleForZoomToggle
            $script:btnZoomToggle.BackColor = [Drawing.Color]::FromArgb(30, 100, 30)
            $script:btnZoomToggle.FlatAppearance.BorderColor = [Drawing.Color]::FromArgb(60, 160, 60)
            $script:btnZoomToggle.Invalidate()
            $swJwl = [System.Diagnostics.Stopwatch]::StartNew()
            if (-not $script:JwlMediaFixActive) {
                # Normal path: Re-Sync JWL display (PhaseOff → wait → PhaseOn)
                Invoke-ZoomPhaseOff | Out-Null
                # Wait 1900ms for JWL to process the display-off, but pump the message queue
                # so timers and repaints can still fire during the wait (avoids hourglass freeze).
                # Flash the button orange so the user sees something is happening.
                $script:_psWaitSw = [System.Diagnostics.Stopwatch]::StartNew()
                $script:_psFlashState = $false
                $script:_psLastFlash = -400  # force immediate first flash
                while ($script:_psWaitSw.ElapsedMilliseconds -lt 1900) {
                    if (($script:_psWaitSw.ElapsedMilliseconds - $script:_psLastFlash) -ge 300) {
                        $script:_psFlashState = -not $script:_psFlashState
                        $script:_psLastFlash = $script:_psWaitSw.ElapsedMilliseconds
                        $script:btnZoomToggle.BackColor = if ($script:_psFlashState) {
                            [Drawing.Color]::FromArgb(200, 100, 0)   # orange ON
                        }
                        else {
                            [Drawing.Color]::FromArgb(60, 60, 60)    # dim OFF
                        }
                        $script:btnZoomToggle.Refresh()
                    }
                    [System.Windows.Forms.Application]::DoEvents()
                    Start-Sleep -Milliseconds 30
                }
                # Restore button to green (un-projected) before finishing
                $script:btnZoomToggle.BackColor = [Drawing.Color]::FromArgb(30, 100, 30)
                $script:btnZoomToggle.FlatAppearance.BorderColor = [Drawing.Color]::FromArgb(60, 160, 60)
            }
            $swJwl.Stop()
            # Always move the Zoom window back regardless of JWL Media Fix state (verified, with retries)
            $swMove = [System.Diagnostics.Stopwatch]::StartNew()
            $zoomRestored = Restore-ZoomFromMonitor
            $swMove.Stop()
            if (-not $zoomRestored) {
                Log 'Toggle Zoom: could not move the Zoom window off the projector - leaving the JWL display OFF to avoid a video feedback loop.'
                try { $script:sbLeft.Text = 'Toggle Zoom: could not move Zoom back - click Toggle Zoom again.' } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Invoke-ZoomToggleToMonitor #2' "Zoom: ignored error in Invoke-ZoomToggleToMonitor #2 - $($_.Exception.Message)" 300 } }
            }
            if (-not $script:JwlMediaFixActive -and $zoomRestored) {
                # JWL Media Fix is not active — re-sync JWL display back ON
                Invoke-ZoomPhaseOn
            }
            $mainHw = [PSw34]::FindZoomMainWindow()
            if ($mainHw -ne [IntPtr]::Zero) { [PSw34]::ForceSetForeground($mainHw) }
            $script:PS_projected = -not $zoomRestored
            if ($script:Cfg.Zoom.AutoStartAutoToggleAfterUnproject -and -not $script:running) {
                try { Start-AutoToggle -Silent } catch { Log "Auto Toggle: failed to auto-start after un-project - $_" }
            }
        }
        else {
            $scr = Get-ZoomProjectorScreen
            $hw = [PSw34]::FindZoomMediaWindow()
            if ($hw -eq [IntPtr]::Zero) {
                [System.Windows.Forms.MessageBox]::Show(
                    $script:form,
                    "Zoom meeting window not found.`nJoin a Zoom meeting first.",
                    'Toggle Zoom', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                return
            }
            Stop-AutoToggleForZoomToggle
            $mode = 'project'
            $scansRunning = Get-ZoomScansRunning
            Suspend-ZoomScans 8
            $tr = Get-ZoomTargetRect $hw $scr
            $cr = New-Object PSw34+RECT
            [PSw34]::GetWindowRect($hw, [ref]$cr) | Out-Null
            if ([PSw34]::EqualRect($tr, $cr)) {
                $mode = 'hide'
                $swMove = [System.Diagnostics.Stopwatch]::StartNew()
                Hide-ZoomFromMonitor $hw
                $swMove.Stop()
                $script:PS_projected = $false
            }
            else {
                $script:PS_wasMin = [PSw34]::IsIconic($hw)
                # Only remember where Zoom was if that is NOT already the projector (Zoom reopens where it was
                # last left, so it can start out on the projector - restoring there would be a no-op).
                $script:PS_origRect = $cr
                try {
                    if (-not $scr.Primary -and $scr.Bounds.Contains([int](($cr.Left + $cr.Right) / 2), [int](($cr.Top + $cr.Bottom) / 2))) { $script:PS_origRect = $null; $script:PS_wasMin = $false }
                }
                catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Invoke-ZoomToggleToMonitor #3' "Zoom: ignored error in Invoke-ZoomToggleToMonitor #3 - $($_.Exception.Message)" 300 } }
                $swMove = [System.Diagnostics.Stopwatch]::StartNew()
                Show-ZoomOnMonitor $hw $tr
                $swMove.Stop()
                $script:PS_projected = $true
                $script:btnZoomToggle.BackColor = [Drawing.Color]::FromArgb(140, 60, 10)
                $script:btnZoomToggle.FlatAppearance.BorderColor = [Drawing.Color]::FromArgb(220, 100, 40)
            }
        }
        $script:btnZoomToggle.Invalidate()
    }
    catch {
        [System.Windows.Forms.MessageBox]::Show($script:form, "Toggle Zoom error:`n$_", 'Toggle Zoom', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
    }
    finally {
        $script:_zoomToggleBusy = $false
        $script:btnZoomToggle.Enabled = $true
        $script:form.Cursor = [System.Windows.Forms.Cursors]::Default
        if ($mode) {
            $moveMs = if ($swMove) { [int]$swMove.ElapsedMilliseconds } else { 0 }
            $jwlText = if ($swJwl) { ", JWL display re-sync $([int]$swJwl.ElapsedMilliseconds) ms" } else { '' }
            $busyText = if ($scansRunning) { $scansRunning } else { 'none' }
            Log "Toggle Zoom: $mode took $([int]$swToggle.ElapsedMilliseconds) ms (Zoom window move $moveMs ms$jwlText) | Zoom scans paused for 8 s; running when it started: $busyText"
            if ($moveMs -ge 1500) { Log "Toggle Zoom: Zoom was slow to answer the window move ($moveMs ms) - it was probably busy with: $busyText" }
        }
    }
}

# Right click on the button: the Toggle Zoom menu (JWL Media Fix status, toggle / restore, auto-start after un-project, projector monitor)
function Show-ZoomToggleMenu {
        $cms = New-Object System.Windows.Forms.ContextMenuStrip
        $cms.BackColor = [Drawing.Color]::FromArgb(45, 45, 45)
        $cms.ForeColor = [Drawing.Color]::White
        $cms.RenderMode = [System.Windows.Forms.ToolStripRenderMode]::System

        # JWL Media Fix status line
        Test-JwlMediaFix | Out-Null
        $jwlMfText = if ($script:JwlMediaFixActive) { "🛡  JWL Media Fix: ACTIVE (managing 2nd display)" } else { "○  JWL Media Fix: not detected" }
        $miJwlMfStatus = New-Object System.Windows.Forms.ToolStripMenuItem($jwlMfText)
        $miJwlMfStatus.ForeColor = if ($script:JwlMediaFixActive) { [Drawing.Color]::FromArgb(255, 200, 50) } else { [Drawing.Color]::FromArgb(130, 130, 130) }
        $miJwlMfStatus.Enabled = $false
        $cms.Items.Add($miJwlMfStatus) | Out-Null
        $cms.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null

        # Reminder (enabled so ForeColor is visible, click closes menu)
        $miReminder1 = New-Object System.Windows.Forms.ToolStripMenuItem("⚠  You need to Spotlight one or more Attendees!")
        $miReminder1.ForeColor = [Drawing.Color]::FromArgb(255, 40, 40)
        $miReminder1.Add_Click({ $cms.Close() })
        $cms.Items.Add($miReminder1) | Out-Null
        $cms.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null

        # Toggle action (the same as a left click on the button: Auto Toggle is stopped by it, without asking)
        $toggleLabel = if ($script:PS_projected) { "▶  Restore Zoom (un-project)" } else { "▶  Toggle Zoom to Monitor" }
        $miToggle = New-Object System.Windows.Forms.ToolStripMenuItem($toggleLabel)
        $miToggle.ForeColor = [Drawing.Color]::FromArgb(100, 200, 255)
        $miToggle.Add_Click({ Invoke-ZoomToggleToMonitor })
        $cms.Items.Add($miToggle) | Out-Null

        # Auto-start Auto Toggle after un-project - checkable item, same ✓-prefix pattern as
        # Monitor Selection below (native checkmarks don't honour custom ForeColor).
        $autoStartChecked = [bool]$script:Cfg.Zoom.AutoStartAutoToggleAfterUnproject
        $miAutoStartToggle = New-Object System.Windows.Forms.ToolStripMenuItem($(if ($autoStartChecked) { "✓  Auto-start Auto Toggle after un-project" } else { "    Auto-start Auto Toggle after un-project" }))
        $miAutoStartToggle.ForeColor = if ($autoStartChecked) { [Drawing.Color]::FromArgb(80, 220, 80) } else { [Drawing.Color]::White }
        $miAutoStartToggle.Add_Click({
                $newVal = -not [bool]$script:Cfg.Zoom.AutoStartAutoToggleAfterUnproject
                $script:Cfg.Zoom.AutoStartAutoToggleAfterUnproject = $newVal
                Save-Settings | Out-Null
                $this.Text = if ($newVal) { "✓  Auto-start Auto Toggle after un-project" } else { "    Auto-start Auto Toggle after un-project" }
                $this.ForeColor = if ($newVal) { [Drawing.Color]::FromArgb(80, 220, 80) } else { [Drawing.Color]::White }
            })
        $cms.Items.Add($miAutoStartToggle) | Out-Null
        $cms.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null

        # Monitor selection
        $screens = Get-ZoomProjectorScreens
        $savedIdx = 0
        if ($script:Cfg.Zoom.Contains('ZoomProjectorMonitor')) { $savedIdx = [int]$script:Cfg.Zoom.ZoomProjectorMonitor }
        # Capture for GetNewClosure() — $script: scope is not accessible inside closures (resolves to dynamic module scope)
        $captCfg = $script:Cfg
        $captSaveFn = ${function:Save-Settings}
        for ($i = 0; $i -lt $screens.Count; $i++) {
            $sc = $screens[$i]
            $tag = if ($sc.Primary) { ' [Primary]' } else { '' }
            $baseLabel = "Monitor $($i+1)$tag  $($sc.Bounds.Width)×$($sc.Bounds.Height)  @ ($($sc.Bounds.Left),$($sc.Bounds.Top))"
            $isSelected = ($i -eq $savedIdx)
            $mi = New-Object System.Windows.Forms.ToolStripMenuItem($(if ($isSelected) { "✓  $baseLabel" } else { "    $baseLabel" }))
            # No native checkmark — we use the ✓ prefix so it honours ForeColor
            $mi.CheckOnClick = $false
            $mi.ForeColor = if ($isSelected) { [Drawing.Color]::FromArgb(80, 220, 80) } else { [Drawing.Color]::White }
            $mi.Tag = $baseLabel
            $captIdx = $i
            $mi.Add_Click({
                    $captCfg.Zoom['ZoomProjectorMonitor'] = $captIdx
                    & $captSaveFn | Out-Null
                    foreach ($item in $cms.Items) {
                        if ($item -is [System.Windows.Forms.ToolStripMenuItem] -and $item.Tag) {
                            $item.Text = "    $($item.Tag)"
                            $item.ForeColor = [Drawing.Color]::White
                        }
                    }
                    $this.Text = "✓  $($this.Tag)"
                    $this.ForeColor = [Drawing.Color]::FromArgb(80, 220, 80)
                }.GetNewClosure())
            $cms.Items.Add($mi) | Out-Null
        }

        Show-WpfAwareMenu $cms $script:btnZoomToggle
}

# ---- moved from the main script (v7.0.27p, line 24956): Suspend-ZoomScans ... Update-ZoomFocusButtonVisual (36 items) ----
# ##==========================================================================
# ## [ZOOM-PACING] Scan pacing, load and health (continued)
# ##==========================================================================

# ---------- Zoom control ----------
function Suspend-ZoomScans([int]$Seconds = 10) {
    # The background Zoom scans (status, Waiting Room, Hand Alert, Attendance) all query Zoom's UI Automation and keep its
    # window busy. While a keystroke (Alt+A / Alt+V ...) is being sent they pause, so Zoom can answer it at once.
    # A pause is never made shorter by a later, shorter one (the 2-minute pause from the "Zoom" warning must not be cut to 10 s by a key press).
    $until = (Get-Date).AddSeconds($Seconds)
    if (-not $script:_zoomInputBusyUntil -or $until -gt $script:_zoomInputBusyUntil) { $script:_zoomInputBusyUntil = $until }
}

# Click on the orange "Zoom" warning in the status bar: pause all background Zoom scans for 2 minutes so Zoom can recover;
# a second click while paused resumes them at once. Scans already running finish; no new one starts during the pause.
$script:_zoomManualPauseUntil = $null
function Switch-ZoomScanPause {
    $now = Get-Date
    if ($script:_zoomManualPauseUntil -and $now -lt $script:_zoomManualPauseUntil) {
        $script:_zoomManualPauseUntil = $null
        $script:_zoomInputBusyUntil = $null
        Log 'Zoom health: background Zoom scans resumed (warning clicked again)'
    }
    else {
        $script:_zoomManualPauseUntil = $now.AddSeconds(120)
        Suspend-ZoomScans 120
        Log 'Zoom health: all background Zoom scans paused for 2 minutes (warning clicked) - click it again to resume at once'
    }
}
function Test-ZoomInputBusy {
    return [bool](($script:_zoomInputBusyUntil -and (Get-Date) -lt $script:_zoomInputBusyUntil) -or $script:_zoomScansStopped -or $script:_zoomColdGate.Active)
}

# Attendance has the lowest priority: it does not START while the Waiting Room or the Auto Hand scan has been running longer than a
# quick scan takes (3 s; the slow ones are full searches of Zoom's window, and a second request on top of one makes both slower).
# After 3 minutes of being held back it runs anyway, so the count still updates. Status is exempt (short; the mic/camera icons use it).
function Test-ZoomAttendanceYield {
    try {
        $now = Get-Date
        $slowMs = 3000
        $other = $false
        if ($script:_waitingRoomAsyncResult -and -not $script:_waitingRoomAsyncResult.IsCompleted -and $script:_waitingRoomScanStartedAt -and (($now - $script:_waitingRoomScanStartedAt).TotalMilliseconds -gt $slowMs)) { $other = $true }
        if ($script:_autoHandAsync -and -not $script:_autoHandAsync.IsCompleted -and $script:_autoHandScanStartedAt -and (($now - $script:_autoHandScanStartedAt).TotalMilliseconds -gt $slowMs)) { $other = $true }
        if (-not $other) { $script:_attendanceYieldSince = $null; return $false }
        if (-not $script:_attendanceYieldSince) { $script:_attendanceYieldSince = $now }
        if (($now - $script:_attendanceYieldSince).TotalSeconds -gt 180) { $script:_attendanceYieldSince = $null; return $false }
        return $true
    }
    catch { return $false }
}

# The app is closing: stop every Zoom scan and timer at once, and keep any from starting again (Test-ZoomInputBusy), so no Zoom
# work runs on the UI thread while the closing sequence waits for OnlyT, JW Library and OBS. Nothing here waits for Zoom.
function Stop-ZoomScanners {
    $script:_zoomScansStopped = $true
    try { Stop-AutoHandAlertMonitor } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-ZoomScanners #1' "Zoom: ignored error in Stop-ZoomScanners #1 - $($_.Exception.Message)" 300 } }
    foreach ($tn in '_waitingRoomPollTimer', 'WaitingRoomMonitorTimer', '_admitHeartbeatTimer', 'ZoomStatusTimer', '_statusPollTimer', '_attendancePollTimer', '_attendanceRefreshTimer', '_attendanceOneShotTimer', '_pollsPollTimer', '_participantsPollTimer') {
        try { $tv = Get-Variable -Name $tn -Scope Script -ValueOnly -ErrorAction SilentlyContinue; if ($tv) { $tv.Stop() } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-ZoomScanners #2' "Zoom: ignored error in Stop-ZoomScanners #2 - $($_.Exception.Message)" 300 } }
    }
    try { Stop-RunspaceAsync $script:_waitingRoomPS $script:_waitingRoomRS } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-ZoomScanners #3' "Zoom: ignored error in Stop-ZoomScanners #3 - $($_.Exception.Message)" 300 } }
    try { Stop-RunspaceAsync $script:_statusPS $script:_zoomStatusRS } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-ZoomScanners #4' "Zoom: ignored error in Stop-ZoomScanners #4 - $($_.Exception.Message)" 300 } }
    try { Stop-RunspaceAsync $script:_attendancePS $script:_attendanceRunspace } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-ZoomScanners #5' "Zoom: ignored error in Stop-ZoomScanners #5 - $($_.Exception.Message)" 300 } }
    try { Stop-RunspaceAsync $script:_pollsPS $script:_pollsRunspace } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-ZoomScanners #6' "Zoom: ignored error in Stop-ZoomScanners #6 - $($_.Exception.Message)" 300 } }
    try { Stop-RunspaceAsync $script:_participantsPS $script:_participantsRunspace } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-ZoomScanners #7' "Zoom: ignored error in Stop-ZoomScanners #7 - $($_.Exception.Message)" 300 } }
    try { Stop-ZoomPressRunspace } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-ZoomScanners #8' "Zoom: ignored error in Stop-ZoomScanners #8 - $($_.Exception.Message)" 300 } }
}

# Pause before the next background scan: it grows with the time the last scan took (a slow scan means Zoom is slow to answer
# UI Automation), so the scans leave Zoom some time for its own window and for key presses. Between MinMs and MaxMs.
function Get-ZoomScanPauseMs([double]$LastMs, [double]$Factor, [int]$MinMs, [int]$MaxMs) {
    return [Math]::Min($MaxMs, [Math]::Max($MinMs, [int][Math]::Round($LastMs * $Factor)))
}

# Pause before the next Zoom status scan. A scan that did not find the user's tile or Participants row ran the whole window search; repeating it
# back to back kept Zoom busy 67% of the time (13 Dec meeting). A scan that finds the user never waits (the mic/camera icons stay current).
#  - Zoom's window exists but the user was not found, meeting minute >= BackoffFromMinute: 3 x the scan time, at least 5 s and doubling with each
#    miss in a row, max 60 s. At the end of the live meeting (minute >= SlowFromMinute) such a scan waits at least SlowSeconds.
#  - Otherwise: 3 x the scan time (5-60 s) only for a scan of 2 s or more; a quick scan (e.g. no meeting window) has no pause.
function Get-ZoomStatusPauseMs([double]$ScanMs, [bool]$Found, [bool]$WindowExists = $false) {
    $min = Get-ZoomStatusMeetingMinute
    $ms = 0
    if ($Found) { $script:_statusMissStreak = 0 }
    elseif ($WindowExists -and $min -ge [int]$script:_statusSchedule.BackoffFromMinute) {
        # Past the busy start of a live meeting: every scan that finds neither tile nor row backs off, and the pause doubles with each miss in a row
        $script:_statusMissStreak = [Math]::Min(10, 1 + [int]$script:_statusMissStreak)
        $grow = 5000 * [Math]::Pow(2, [Math]::Min([int]$script:_statusMissStreak - 1, 4))
        $ms = [int][Math]::Min(60000, [Math]::Max($grow, [Math]::Round($ScanMs * 3)))
        # End of the live meeting (closing song and prayer, the other scans are slow too): a miss only needs a check now and then
        if ($min -ge [int]$script:_statusSchedule.SlowFromMinute) { $ms = [Math]::Max($ms, 1000 * [int]$script:_statusSchedule.SlowSeconds) }
    }
    else {
        $script:_statusMissStreak = 0
        if ($ScanMs -ge 2000) { $ms = [int][Math]::Min(60000, [Math]::Max(5000, [Math]::Round($ScanMs * 3))) }
    }
    return $ms
}

# Minutes since the scheduled start of the live meeting (same live window as the Hand scan), or -1 when no meeting is live.
function Get-ZoomStatusMeetingMinute([datetime]$Now = (Get-Date)) {
    try {
        $start = Get-RunningMeetingStart $Now ([int]$script:_handSchedule.LiveMinutes)
        if (-not $start) { return -1 }
        return [int][Math]::Floor(($Now - $start).TotalMinutes)
    }
    catch { return -1 }
}

# $true from minute WaitingRoomEaseFromMinute of a live meeting (start .. start + LiveMinutes, the same live window the Hand and Attendance schedules use).
function Test-ZoomWaitingRoomEased([datetime]$Now = (Get-Date)) {
    $start = Get-RunningMeetingStart $Now ([int]$script:_handSchedule.LiveMinutes)
    if (-not $start) { return $false }
    return (($Now - $start).TotalMinutes -ge [double]$script:_zoomPace.WaitingRoomEaseFromMinute)
}

# Pause before the next Waiting Room scan. Busy (a guest was seen waiting or admitted recently): the short minimum. Otherwise the normal pause,
# and at least WaitingRoomEasedMs once the meeting is past WaitingRoomEaseFromMinute.
function Get-ZoomWaitingRoomPauseMs([double]$ScanMs, [bool]$Busy, [datetime]$Now = (Get-Date)) {
    $p = $script:_zoomPace
    if ($Busy) { return [int]$p.WaitingRoomMinMs }
    $ms = Get-ZoomScanPauseMs $ScanMs $p.WaitingRoomFactor $p.WaitingRoomMinMs $p.WaitingRoomMaxMs
    if (Test-ZoomWaitingRoomEased $Now) { return [Math]::Max([int]$p.WaitingRoomEasedMs, $ms) }
    return $ms
}

# A new Waiting Room session (Admit clicked, or auto-started before the meeting): the first scan runs at once and the short
# pause applies while people are arriving.
function Reset-ZoomWaitingRoomPacing {
    $script:_waitingRoomNextAt = [DateTime]::MinValue
    $script:_waitingRoomLastActiveAt = Get-Date
    $script:_waitingRoomMode = 'NORMAL'
    $script:_waitingRoomFirstSeen = @{}
}

# How much of the time between From and To no scan, one scan, or two or more scans were asking Zoom (milliseconds), from the recorded scan
# intervals and the scans that are running now (counted up to To). Scans that run at the same time overlap here instead of adding up.
function Get-ZoomLoadCoverage([datetime]$From, [datetime]$To) {
    $total = ($To - $From).TotalMilliseconds
    $r = @{ Zero = $total; One = 0.0; Many = 0.0; Total = $total }
    try {
        $t = $script:_zoomLoad
        if (-not $t -or $total -le 0) { return $r }
        $points = New-Object System.Collections.Generic.List[object]
        $add = {
            param([datetime]$s, [datetime]$e)
            if ($s -lt $From) { $s = $From }
            if ($e -gt $To) { $e = $To }
            if ($e -gt $s) { $points.Add(@($s.Ticks, 1)); $points.Add(@($e.Ticks, -1)) }
        }
        foreach ($iv in $t.Intervals) { & $add $iv.S $iv.E }
        foreach ($k in @($t.Active.Keys)) { & $add ([datetime]$t.Active[$k]) $To }
        $sorted = @($points | Sort-Object { $_[0] }, { $_[1] })
        $zero = 0.0; $one = 0.0; $many = 0.0
        $level = 0; $at = $From.Ticks
        foreach ($p in $sorted) {
            $span = ($p[0] - $at) / 10000.0
            if ($span -gt 0) { if ($level -le 0) { $zero += $span } elseif ($level -eq 1) { $one += $span } else { $many += $span } }
            $level += $p[1]; $at = $p[0]
        }
        $span = ($To.Ticks - $at) / 10000.0
        if ($span -gt 0) { if ($level -le 0) { $zero += $span } elseif ($level -eq 1) { $one += $span } else { $many += $span } }
        $r.Zero = $zero; $r.One = $one; $r.Many = $many
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Get-ZoomLoadCoverage #1' "Zoom: ignored error in Get-ZoomLoadCoverage #1 - $($_.Exception.Message)" 300 } }
    return $r
}

# Measures how much the background scans (status, Waiting Room, Auto Hand Alert, Attendance) keep Zoom busy and how often they
# run at the same time: they all query the same Zoom window. Called on the UI thread with Phase 'start', 'end', 'skip' (tick
# skipped because the previous scan is still running), 'paced' (tick skipped by the pause) or 'kill' (stuck scan abandoned).
# Every scan is recorded as a time interval (start .. end); the load figures are made from the intervals (see Get-ZoomLoadCoverage), so
# scans that run at the same time are counted once, not twice. A summary line is logged every _zoomLoadSummarySec seconds.
# RealMs (optional, 'end' only): how long Zoom was really being asked (the helper's own time). The scans are timed by the app's polling
# timers (500 ms for Auto Hand Alert, 200 ms for the others), which only notice that a scan has finished at their next tick, so ElapsedMs is
# rounded up to that tick. With RealMs the scan's interval ends after that time, so the figures show the real load on Zoom (the pause between
# scans still uses ElapsedMs).
function Register-ZoomScanLoad([string]$Name, [string]$Phase, [int]$ElapsedMs = 0, [int]$RealMs = 0) {
    try {
        $now = Get-Date
        $t = $script:_zoomLoad
        if (-not $t) {
            $t = @{ Since = $now; Active = @{}; Intervals = (New-Object System.Collections.ArrayList); Scans = @{} }
            $script:_zoomLoad = $t
        }
        # A scan that ended by some other path (monitor stopped, runspace closed) must not count as running for ever
        foreach ($stale in @($t.Active.Keys | Where-Object { ($now - $t.Active[$_]).TotalSeconds -gt 120 })) { $t.Active.Remove($stale) }
        $cum = $script:_zoomLoadCum
        if (-not $t.Scans.ContainsKey($Name)) { $t.Scans[$Name] = @{ N = 0; TotalMs = 0; MaxMs = 0; Skipped = 0; Paced = 0; Killed = 0 } }
        $s = $t.Scans[$Name]
        switch ($Phase) {
            'start' { $t.Active[$Name] = $now }
            'end' {
                $began = if ($t.Active.ContainsKey($Name)) { [datetime]$t.Active[$Name] } else { $now.AddMilliseconds(-$ElapsedMs) }
                $ended = $now
                if ($RealMs -gt 0 -and $RealMs -lt ($now - $began).TotalMilliseconds) { $ended = $began.AddMilliseconds($RealMs); $ElapsedMs = $RealMs }
                [void]$t.Intervals.Add(@{ S = $began; E = $ended })
                $t.Active.Remove($Name); $s.N++; $s.TotalMs += $ElapsedMs; if ($ElapsedMs -gt $s.MaxMs) { $s.MaxMs = $ElapsedMs }
                $cum.Scan[$Name] = [double]$cum.Scan[$Name] + $ElapsedMs
            }
            'kill' {
                if ($t.Active.ContainsKey($Name)) { [void]$t.Intervals.Add(@{ S = [datetime]$t.Active[$Name]; E = $now }) }
                $t.Active.Remove($Name); $s.Killed++
            }
            'skip' { $s.Skipped++ }
            'paced' { $s.Paced++ }
        }
        $windowMs = ($now - $t.Since).TotalMilliseconds
        if ($windowMs -lt ($script:_zoomLoadSummarySec * 1000)) { return }

        $cov = Get-ZoomLoadCoverage $t.Since $now
        $pct = { param($ms) [int][Math]::Round(100 * $ms / $windowMs) }
        $parts = @(foreach ($k in ($t.Scans.Keys | Sort-Object)) {
            $x = $t.Scans[$k]
            $avg = if ($x.N) { [int]($x.TotalMs / $x.N) } else { 0 }
            $extra = ''
            if ($x.Skipped) { $extra += ", $($x.Skipped) ticks skipped (previous scan still running)" }
            if ($x.Paced) { $extra += ", $($x.Paced) ticks paced" }
            if ($x.Killed) { $extra += ", $($x.Killed) killed" }
            "${k}: $($x.N) scans, avg ${avg}ms, max $($x.MaxMs)ms, busy $(& $pct $x.TotalMs)%$extra"
        })
        $a = $script:_waitingRoomAdmitStats
        if ($a.N -gt 0) { $parts += "admissions: $($a.N), listed-to-admitted avg $([int]($a.TotalMs / $a.N))ms max $($a.MaxMs)ms, scan interval now $($script:_waitingRoomScanIntervalMs)ms" }
        Log ("Zoom scan load (last $([int][Math]::Round($windowMs / 60000)) min): Zoom queried by no scan $(& $pct $cov.Zero)% / one scan $(& $pct $cov.One)% / two or more at once $(& $pct $cov.Many)% | " + ($parts -join ' | '))
        $script:_waitingRoomAdmitStats = @{ N = 0; TotalMs = 0; MaxMs = 0 }
        # Intervals older than the window are no longer needed
        $keep = New-Object System.Collections.ArrayList
        foreach ($iv in $t.Intervals) { if ($iv.E -gt $now.AddMinutes(-1)) { [void]$keep.Add($iv) } }
        $t.Intervals = $keep
        $t.Since = $now; $t.Scans = @{}
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Register-ZoomScanLoad #1' "Zoom: ignored error in Register-ZoomScanLoad #1 - $($_.Exception.Message)" 300 } }
}

# ##==========================================================================
# ## [ZOOM-KEYS] Mic, camera and mute keys (continued)
# ##==========================================================================

# Keys are now sent without waiting for Zoom (so Auto Toggle can start at once). To make sure Zoom really acted on them,
# the next Zoom status polls are compared with what was wanted; if it is still muted / camera off in two polls in a row,
# the key is sent once more. Cancelled as soon as the user clicks the mic/camera button themselves.
function Register-ZoomKeyVerify([string]$What) {
    $v = $script:_zoomKeyVerify
    if (-not $v) {
        $v = @{ Mic = $false; Cam = $false; MicOff = 0; CamOff = 0; MicRetry = 0; CamRetry = 0; LastSeq = [int]$script:_zoomPollSeq; StartedAt = Get-Date; SentAt = Get-Date }
        $script:_zoomKeyVerify = $v
    }
    $v[$What] = $true
    $v.SentAt = Get-Date
    $v.StartedAt = Get-Date
    $script:_zoomLastKeySentAt = $v.SentAt   # the Zoom health check does not count the mic change this key causes (see Test-ZoomMicChangeExplained)
}

function Step-ZoomKeyVerify {
    try {
        $v = $script:_zoomKeyVerify
        if (-not $v) { return }
        $now = Get-Date
        if (($now - $v.StartedAt).TotalSeconds -gt 60) { $script:_zoomKeyVerify = $null; return }
        if ($script:_lastManualToggleTime -and $script:_lastManualToggleTime -gt $v.SentAt.AddSeconds(1)) { $script:_zoomKeyVerify = $null; return }
        if ([int]$script:_zoomPollSeq -eq [int]$v.LastSeq) { return }
        $v.LastSeq = [int]$script:_zoomPollSeq
        # Only polls that were read after the key had time to take effect
        if (($script:_zoomPollAt - $v.SentAt).TotalSeconds -lt 3) { return }

        foreach ($item in @(@('Mic', 'Alt+A', '%a', $script:_zoomPollMic), @('Cam', 'Alt+V', '%v', $script:_zoomPollCam))) {
            $key = $item[0]
            if (-not $v[$key]) { continue }
            $val = $item[3]
            if ($null -eq $val) { continue }
            if ([bool]$val) { $v[$key] = $false; Log "Zoom: $key confirmed on after $($item[1])"; continue }
            $v["${key}Off"] = 1 + [int]$v["${key}Off"]
            if ([int]$v["${key}Off"] -lt 2) { continue }
            if ([int]$v["${key}Retry"] -lt 1) {
                $v["${key}Retry"] = 1 + [int]$v["${key}Retry"]
                $v["${key}Off"] = 0
                Log "Zoom: $key still off after $($item[1]) - sending it again"
                Suspend-ZoomScans 8
                [void](Send-ZoomToggleKey $key 'on')
                $v.SentAt = Get-Date
                $script:_zoomLastKeySentAt = $v.SentAt
            }
            else {
                $v[$key] = $false
                Log "Zoom: $key is still off after sending $($item[1]) twice - please check it in Zoom"
            }
        }
        if (-not $v.Mic -and -not $v.Cam) { $script:_zoomKeyVerify = $null }
    }
    catch { try { Log "Zoom key check error: $_" } catch {} }
}

function Set-ZoomWindowFocus {
    try {
        # The meeting window first: Zoom also has a main "Zoom Workplace" window (home screen) that is a process of its own, and the keys
        # (Alt+A, Alt+V, Alt+U ...) only work in the meeting window
        $zp = @(Get-Process -Name "Zoom" -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 })
        $p = $zp | Where-Object { $_.MainWindowTitle -like '*Zoom Meeting*' } | Select-Object -First 1
        if (-not $p) { $p = $zp | Select-Object -First 1 }
        if ($p) {
            [Microsoft.VisualBasic.Interaction]::AppActivate($p.Id) | Out-Null
            Start-Sleep -Milliseconds 120
            return $true
        }
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Set-ZoomWindowFocus #1' "Zoom: ignored error in Set-ZoomWindowFocus #1 - $($_.Exception.Message)" 300 } }
    try {
        if ([Microsoft.VisualBasic.Interaction]::AppActivate("Zoom")) {
            Start-Sleep -Milliseconds 120
            return $true
        }
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Set-ZoomWindowFocus #2' "Zoom: ignored error in Set-ZoomWindowFocus #2 - $($_.Exception.Message)" 300 } }
    return $false
}
function Set-ZoomMuteAll {
    if (-not (Set-ZoomWindowFocus)) { Log "Zoom: could not activate window."; return $false }
    try { [System.Windows.Forms.SendKeys]::SendWait('%m'); Log "Zoom: ALT+M sent (Mute All except Host)."; return $true }catch { Log "Zoom sendkeys error: $_"; return $false }
}

function Enable-ZoomCamera {
    # Only send Alt+V if camera is known to be off. If already on or state unknown, skip to avoid toggling it off.
    if ($script:ZoomCameraStatus -ne $false) {
        Log "Zoom Camera: already on or state unknown (state=$($script:ZoomCameraStatus)); skipping."
        return $true
    }
    try {
        Suspend-ZoomScans 10
        if (-not (Send-ZoomToggleKey 'Cam' 'on')) { Log "Zoom: could not activate window."; return $false }
        Log "Zoom: camera on requested (Zoom's video button through the helper, else ALT+V)."
        $script:ZoomCameraStatus = $true
        $script:_lastManualToggleTime = Get-Date  # block UIA poll from overwriting for 3s
        Register-ZoomKeyVerify 'Cam'
        $statusUpd = @{ Found = $true; MicOn = $script:ZoomMicStatus; CameraOn = $true }
        try { Update-ZoomStatusIcons $statusUpd } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Enable-ZoomCamera #1' "Zoom: ignored error in Enable-ZoomCamera #1 - $($_.Exception.Message)" 300 } }
        return $true
    }
    catch { Log "Zoom sendkeys error: $_"; return $false }
}

# NOTE (audit cleanup): Open-ZoomParticipantsPanel and Open-ZoomPollPanel were confirmed to
# have zero callers anywhere in the app (dead code). Both used an unguarded
# TreeScope::Subtree UI-Automation search with no async/timeout protection - the same pattern
# already flagged elsewhere as a freeze risk - so they were removed as a landmine rather than
# left lying around for someone to wire up later. Restore from the pre-audit backup if this
# functionality is ever needed again.

# ##==========================================================================
# ## [ZOOM-POLLS] Polls and Attendance (continued)
# ##==========================================================================

function Start-ZoomFirstPoll {
    param(
        [int]$DelayMs = 700,
        [switch]$Silent  # suppress message boxes when called from auto-mode
    )

    try {
        $root = Get-ZoomUIAutomationRoot
        if (-not $root) { return $false }

        if ($DelayMs -gt 0) { Start-Sleep -Milliseconds $DelayMs }

        # Use narrow scope for top-level windows and full subtree only under the poll panel
        $treeScopeSubtree = [System.Windows.Automation.TreeScope]::Subtree
        $treeScopeWindows = [System.Windows.Automation.TreeScope]::Children
        $typeProp = [System.Windows.Automation.AutomationElement]::ControlTypeProperty

        $windowType = [System.Windows.Automation.ControlType]::Window
        $buttonType = [System.Windows.Automation.ControlType]::Button
        $listItemType = [System.Windows.Automation.ControlType]::ListItem

        $windowCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, $windowType)
        $buttonCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, $buttonType)
        $listItemCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, $listItemType)

        $timeoutMs = 2000
        $stepMs = 500
        $elapsed = 0
        $launchButton = $null
        $pollPanelFound = $false

        while (-not $launchButton -and $elapsed -lt $timeoutMs) {

            $pollPanel = $null

            # Look for a dedicated Polls window first (top-level only, much cheaper)
            $windows = $root.FindAll($treeScopeWindows, $windowCond)
            if ($windows -and $windows.Count -gt 0) {
                for ($i = 0; $i -lt $windows.Count; $i++) {
                    $el = $windows.Item($i)
                    $n = ""
                    try { $n = $el.Current.Name } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomFirstPoll #1' "Zoom: ignored error in Start-ZoomFirstPoll #1 - $($_.Exception.Message)" 300 } }
                    if ($n -and $n -match 'poll' -and (& { param($e) try { (Get-Process -Id ([int]$e.Current.ProcessId) -ErrorAction Stop).ProcessName -match '(?i)^(zoom|zwebview|cpthost)' } catch { $false } } $el)) {
                        $pollPanel = $el
                        break
                    }
                }
            }

            if ($pollPanel) {
                # First check if a poll is already running (End/Stop button present)
                # Also trigger a delayed attendance read since results may be visible
                # If so, there is nothing to launch - treat as success
                $allButtons = $pollPanel.FindAll($treeScopeSubtree, $buttonCond)
                $pollAlreadyRunning = $false
                if ($allButtons -and $allButtons.Count -gt 0) {
                    for ($i = 0; $i -lt $allButtons.Count; $i++) {
                        $bn = ""
                        try { $bn = $allButtons.Item($i).Current.Name } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomFirstPoll #2' "Zoom: ignored error in Start-ZoomFirstPoll #2 - $($_.Exception.Message)" 300 } }
                        if ($bn -and $bn -match '(end poll|stop poll|end quiz|stop quiz)') {
                            $pollAlreadyRunning = $true
                            break
                        }
                    }
                }
                if ($pollAlreadyRunning) {
                    Log "Zoom Polls: Poll is already running - nothing to launch."
                    # Read attendance now (results may already be posted)
                    Invoke-ZoomAttendanceReadDelayed -DelayMs 1000
                    return $true
                }

                # Try to select the first poll item (may be ListItem or Text control type)
                $textType = [System.Windows.Automation.ControlType]::Text
                $textCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, $textType)
                $items = $pollPanel.FindAll($treeScopeSubtree, $listItemCond)
                if (-not $items -or $items.Count -eq 0) {
                    # Fallback: Zoom sometimes uses Text controls instead of ListItem
                    $items = $pollPanel.FindAll($treeScopeSubtree, $textCond)
                }
                if ($items -and $items.Count -gt 0) {
                    $li = $items.Item(0)
                    try {
                        $selPattern = $li.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern)
                        if ($selPattern) { $selPattern.Select() }
                    }
                    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomFirstPoll #3' "Zoom: ignored error in Start-ZoomFirstPoll #3 - $($_.Exception.Message)" 300 } }
                    # Give Zoom time to render the Launch button after selection
                    Start-Sleep -Milliseconds 600
                }

                # Scan the full poll panel for Launch/Start button (renders outside the list item)
                $buttons = $pollPanel.FindAll($treeScopeSubtree, $buttonCond)
                if ($buttons -and $buttons.Count -gt 0) {
                    for ($i = 0; $i -lt $buttons.Count; $i++) {
                        $b = $buttons.Item($i)
                        $n = ""
                        try { $n = $b.Current.Name } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomFirstPoll #4' "Zoom: ignored error in Start-ZoomFirstPoll #4 - $($_.Exception.Message)" 300 } }
                        if ($n -and $n -match '(launch|start|re-launch|relaunch)') {
                            $launchButton = $b
                            break
                        }
                    }
                }
                $pollPanelFound = $true
            }

            if (-not $launchButton) {
                Start-Sleep -Milliseconds $stepMs
                $elapsed += $stepMs
            }
        }

        if (-not $launchButton) {
            if ($pollPanelFound) {
                Log "Zoom Polls: Poll panel found but no launchable poll detected."
                if (-not $Silent) { [System.Windows.Forms.MessageBox]::Show($script:form, "Polls panel is open but no 'Launch' or 'Start' button was detected.", "Zoom Polls") | Out-Null }
            }
            else {
                Log "Zoom Polls: Polls panel not detected in UI Automation tree."
                if (-not $Silent) { [System.Windows.Forms.MessageBox]::Show($script:form, "Polls panel not detected in Zoom UI.", "Zoom Polls") | Out-Null }
            }
            return $false
        }

        $invokePattern = $launchButton.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern)
        if (-not $invokePattern) {
            Log "Zoom Polls: Launch button does not support InvokePattern."
            if (-not $Silent) { [System.Windows.Forms.MessageBox]::Show($script:form, "Unable to click poll Launch/Start button via UI Automation.", "Zoom Polls") | Out-Null }
            return $false
        }

        $invokePattern.Invoke()
        Log "Zoom Polls: Launch/Start button invoked."
        # Schedule an attendance read ~8s after launch (give participants time to answer)
        Invoke-ZoomAttendanceReadDelayed -DelayMs 8000
        return $true
    }
    catch {
        Log "Zoom Polls: error starting first poll: $_"
        if (-not $Silent) { [System.Windows.Forms.MessageBox]::Show($script:form, "Error starting poll:`r`n$_", "Zoom Polls") | Out-Null }
        return $false
    }
}

# Opens the Zoom Polls panel AND launches the first poll entirely in a background STA runspace.
# Polls button goes orange while working; purple when done. No UI thread freeze.
function Start-PollsRunspace {
    param([int]$DelayMs = 0)
    # Skip if a polls operation is already in flight
    if ($script:_pollsAsyncResult -and -not $script:_pollsAsyncResult.IsCompleted) { return }
    $script:_attendanceNoDataStreak = 0   # a poll is being (re)started: read the votes quickly again

    # Orange = working
    if ($btnZoomPolls) { $btnZoomPolls.BackColor = [Drawing.Color]::FromArgb(255, 140, 0) }

    $pollsScript = {
        param([int]$InitialDelay)
        try {
            Add-Type -AssemblyName UIAutomationClient -ErrorAction SilentlyContinue
            Add-Type -AssemblyName UIAutomationTypes  -ErrorAction SilentlyContinue

            if ($InitialDelay -gt 0) { Start-Sleep -Milliseconds $InitialDelay }

            $root = [System.Windows.Automation.AutomationElement]::RootElement
            $treeScopeSubtree = [System.Windows.Automation.TreeScope]::Subtree
            $treeScopeChildren = [System.Windows.Automation.TreeScope]::Children
            $nameProp = [System.Windows.Automation.AutomationElement]::NameProperty
            $typeProp = [System.Windows.Automation.AutomationElement]::ControlTypeProperty

            $windowCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, [System.Windows.Automation.ControlType]::Window)
            $buttonCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, [System.Windows.Automation.ControlType]::Button)
            $listItemCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, [System.Windows.Automation.ControlType]::ListItem)
            $textCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, [System.Windows.Automation.ControlType]::Text)
            $paneCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, [System.Windows.Automation.ControlType]::Pane)

            $nCond = New-Object System.Windows.Automation.PropertyCondition($nameProp, 'Zoom Meeting')
            $zCond = New-Object System.Windows.Automation.AndCondition($nCond, $windowCond)

            # Slow PCs: the meeting window / toolbar can take a while to appear in UI Automation, so every step
            # below is retried until a deadline instead of giving up on the first miss.
            $deadline = (Get-Date).AddSeconds(30)
            $clicked = $false
            $lastResult = 'no_zoom_window'
            $lastDetail = ''
            $noLaunchSince = $null
            $reloaded = $false
            $pn1 = New-Object System.Windows.Automation.PropertyCondition($nameProp, 'Polls/quizzes')
            $pn2 = New-Object System.Windows.Automation.PropertyCondition($nameProp, 'Polls / Quizzes')
            $pOr = New-Object System.Windows.Automation.OrCondition($pn1, $pn2)
            $pBC = New-Object System.Windows.Automation.AndCondition($buttonCond, $pOr)
            # Dedicated Polls window OF ZOOM, or an embedded pane named like "poll" (never the bare Zoom window).
            # Only Zoom's own windows count: any other window with "poll" in its title (an editor, a browser tab) was
            # taken for the Polls window before, and its buttons made the launch fail ("Unsupported Pattern").
            $findPollPanel = {
                param($zw)
                $found = $null
                $zPid = -1; try { if ($zw) { $zPid = [int]$zw.Current.ProcessId } } catch {}
                $isZoomPid = {
                    param([int]$p)
                    if ($p -eq $zPid) { return $true }
                    try { return ((Get-Process -Id $p -ErrorAction Stop).ProcessName -match '(?i)^(zoom|zwebview|cpthost)') } catch { return $false }
                }
                $wins = $root.FindAll($treeScopeChildren, $windowCond)
                if ($wins) {
                    for ($i = 0; $i -lt $wins.Count; $i++) {
                        $n = ''; $wp = -2
                        try { $n = $wins.Item($i).Current.Name; $wp = [int]$wins.Item($i).Current.ProcessId } catch {}
                        if ($n -match 'poll' -and (& $isZoomPid $wp)) { $found = $wins.Item($i); break }
                    }
                }
                if (-not $found -and $zw) {
                    $panes = $zw.FindAll($treeScopeSubtree, $paneCond)
                    if ($panes) {
                        for ($i = 0; $i -lt $panes.Count; $i++) {
                            $n = ''; try { $n = $panes.Item($i).Current.Name } catch {}
                            if ($n -match 'poll') { $found = $panes.Item($i); break }
                        }
                    }
                }
                return $found
            }

            while ((Get-Date) -lt $deadline) {
                # Step 1: Find Zoom Meeting window
                # Top-level windows are direct children of the Desktop root - avoids descending into
                # every other open window's full UI tree (see Zoom status/Waiting Room scans).
                $zoomWin = (& { param($r, $c) $all = $r.FindAll([System.Windows.Automation.TreeScope]::Children, $c); if (-not $all -or $all.Count -eq 0) { return $null }; if ($all.Count -eq 1) { return $all.Item(0) }; $mt = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'Meeting tools'); $best = $null; $bestA = -1.0; for ($i = 0; $i -lt $all.Count; $i++) { $w = $all.Item($i); try { if ($w.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $mt)) { return $w }; if ($w.Current.IsOffscreen) { continue }; $br = $w.Current.BoundingRectangle; $a = [double]$br.Width * [double]$br.Height; if ($a -gt $bestA) { $best = $w; $bestA = $a } } catch {} }; if ($best) { return $best }; return $all.Item(0) } $root $zCond)   # real meeting window (the one with "Meeting tools"), not a floating video window or a stale one left after a reconnect
                if (-not $zoomWin) { $lastResult = 'no_zoom_window'; Start-Sleep -Milliseconds 1500; continue }

                # Step 2: Is the panel already open (an earlier attempt, or the user)? Then do NOT click the
                # toolbar button again - that would close it.
                $pollPanel = & $findPollPanel $zoomWin

                if (-not $pollPanel -and -not $clicked) {
                    $pn1 = New-Object System.Windows.Automation.PropertyCondition($nameProp, 'Polls/quizzes')
                    $pn2 = New-Object System.Windows.Automation.PropertyCondition($nameProp, 'Polls / Quizzes')
                    $pOr = New-Object System.Windows.Automation.OrCondition($pn1, $pn2)
                    $pBC = New-Object System.Windows.Automation.AndCondition($buttonCond, $pOr)
                    $pBtn = $zoomWin.FindFirst($treeScopeSubtree, $pBC)
                    if (-not $pBtn) { $lastResult = 'no_polls_button'; Start-Sleep -Milliseconds 1500; continue }
                    $inv = $pBtn.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern)
                    if (-not $inv) { return 'no_invoke' }
                    $inv.Invoke()
                    $clicked = $true

                    # Step 3: Wait (up to ~6 s) for the panel to appear
                    for ($w = 0; $w -lt 12 -and -not $pollPanel; $w++) {
                        Start-Sleep -Milliseconds 500
                        $pollPanel = & $findPollPanel $zoomWin
                    }
                }

                # Step 4: Where to look for the poll buttons
                $searchRoot = $pollPanel
                $launchRx = '(launch|start|re-launch|relaunch)'
                if (-not $searchRoot) {
                    if (-not $clicked) { Start-Sleep -Milliseconds 1000; continue }
                    # Polls embedded in the meeting window: only accept real "launch" buttons there, so unrelated
                    # toolbar buttons such as "Start Video" can never be clicked by mistake.
                    $searchRoot = $zoomWin
                    $launchRx = '(launch|re-launch|relaunch)'
                }

                # Step 5: Check if poll already running (End/Stop button present)
                $btns = $searchRoot.FindAll($treeScopeSubtree, $buttonCond)
                if ($btns) {
                    for ($i = 0; $i -lt $btns.Count; $i++) {
                        $bn = ''; try { $bn = $btns.Item($i).Current.Name } catch {}
                        if ($bn -match '(end poll|stop poll|end quiz|stop quiz)') { return 'already_running' }
                    }
                }

                # Step 6: Select first poll item (ListItem, fallback Text)
                $items = $searchRoot.FindAll($treeScopeSubtree, $listItemCond)
                if (-not $items -or $items.Count -eq 0) { $items = $searchRoot.FindAll($treeScopeSubtree, $textCond) }
                if ($items -and $items.Count -gt 0 -and $pollPanel) {
                    try {
                        $sel = $items.Item(0).GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern)
                        if ($sel) { $sel.Select() }
                    }
                    catch {}
                    Start-Sleep -Milliseconds 600
                }

                # Step 7: Find and click Launch/Start button
                $btns2 = $searchRoot.FindAll($treeScopeSubtree, $buttonCond)
                if ($btns2) {
                    for ($i = 0; $i -lt $btns2.Count; $i++) {
                        $bn = ''; try { $bn = $btns2.Item($i).Current.Name } catch {}
                        if ($bn -match $launchRx) {
                            $inv2 = $null
                            try { $inv2 = $btns2.Item($i).GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern) } catch {}
                            if ($inv2) { $inv2.Invoke(); return 'launched' }
                        }
                    }
                }
                $lastResult = 'no_launch_btn'
                # Keep the names of the buttons that were visible, so the log shows what the panel looked like
                $seen = New-Object System.Collections.Generic.List[string]
                if ($btns2) {
                    for ($i = 0; $i -lt $btns2.Count -and $seen.Count -lt 12; $i++) {
                        $bn = ''; try { $bn = $btns2.Item($i).Current.Name } catch {}
                        if ($bn) { $seen.Add($bn.Substring(0, [Math]::Min(30, $bn.Length))) }
                    }
                }
                $lastDetail = $seen -join '; '

                # Panel open but no poll to launch for 12+ s (e.g. the list was still loading the first time):
                # close and reopen the Polls panel once to make Zoom reload its poll list.
                if (-not $noLaunchSince) { $noLaunchSince = Get-Date }
                elseif ($pollPanel -and -not $reloaded -and ((Get-Date) - $noLaunchSince).TotalSeconds -gt 12) {
                    $reloaded = $true
                    try {
                        $rb = $zoomWin.FindFirst($treeScopeSubtree, $pBC)
                        if ($rb) {
                            $rb.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
                            Start-Sleep -Milliseconds 1500
                            $rb2 = $zoomWin.FindFirst($treeScopeSubtree, $pBC)
                            if ($rb2) { $rb2.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke() }
                            Start-Sleep -Milliseconds 2500
                        }
                    }
                    catch {}
                }
                Start-Sleep -Milliseconds 1500
            }
            if ($lastResult -eq 'no_launch_btn' -and $lastDetail) { return "no_launch_btn|$lastDetail" }
            return $lastResult
        }
        catch { return "error:$_" }
    }

    $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
    $rs.ApartmentState = 'STA'
    $rs.ThreadOptions = 'ReuseThread'
    $rs.Open()
    $script:_pollsRunspace = $rs

    $ps = [System.Management.Automation.PowerShell]::Create()
    $ps.Runspace = $rs
    if (Test-ZoomHelperEnabled) {
        # The helper opens the Polls panel and launches the poll itself, also when the app's own reader is blind. With "Hide Polls window after
        # launch" (Settings > Zoom) it then minimizes the Polls window the Windows way (it stays readable for the scans).
        $hidePolls = $false; try { $hidePolls = [bool]($script:Cfg.Zoom.Contains('HidePollsAfterLaunch') -and $script:Cfg.Zoom.HidePollsAfterLaunch) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-PollsRunspace #1' "Zoom: ignored error in Start-PollsRunspace #1 - $($_.Exception.Message)" 300 } }
        [void]$ps.AddScript($script:ZoomHelperPollsScript).AddArgument((Get-ZoomHelperPaths).Helper).AddArgument($DelayMs).AddArgument($hidePolls)
    }
    else { [void]$ps.AddScript($pollsScript).AddArgument($DelayMs) }
    $script:_pollsPS = $ps
    $script:_pollsAsyncResult = $ps.BeginInvoke()

    # 200ms completion-check timer on UI thread
    if ($script:_pollsPollTimer -and -not $script:_pollsPollTimer.IsDisposed) {
        $script:_pollsPollTimer.Stop(); $script:_pollsPollTimer.Dispose()
    }
    $script:_pollsPollTimer = New-Object System.Windows.Forms.Timer
    $script:_pollsPollTimer.Interval = 200
    $script:_pollsPollTimer.Add_Tick({
            try {
                if (-not $script:_pollsAsyncResult -or -not $script:_pollsAsyncResult.IsCompleted) { return }
                $script:_pollsPollTimer.Stop()
                $script:_pollsPollTimer.Dispose()
                $script:_pollsPollTimer = $null

                $status = 'unknown'
                try {
                    $out = $script:_pollsPS.EndInvoke($script:_pollsAsyncResult)
                    if ($out -and $out.Count -gt 0) { $status = "$($out[0])" }
                }
                catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-PollsRunspace (_pollsPollTimer Tick) #1' "Zoom: ignored error in Start-PollsRunspace (_pollsPollTimer Tick) #1 - $($_.Exception.Message)" 300 } }
                $statusDetail = ''
                if ($status -like 'no_launch_btn|*') { $statusDetail = $status.Substring(14); $status = 'no_launch_btn' }
                Stop-RunspaceAsync $script:_pollsPS $script:_pollsRunspace
                $script:_pollsRunspace = $null
                $script:_pollsPS = $null

                # Restore Polls button to active purple (grey again when it failed, so it can be retried)
                $pollsFailed = $status -in @('no_zoom_window', 'no_polls_button', 'no_launch_btn', 'no_invoke', 'unknown') -or $status -like 'error:*'
                if ($script:btnZoomPolls) {
                    $script:btnZoomPolls.BackColor = if ($pollsFailed) { [Drawing.Color]::FromArgb(128, 128, 128) } else { [Drawing.Color]::FromArgb(120, 60, 180) }
                }
                if ($pollsFailed) {
                    # Allow the automatic start to try again (limited), instead of silently staying "activated"
                    $script:_pollsActivated = $false
                    $script:_pollsAutoFailCount = 1 + [int]$script:_pollsAutoFailCount
                    Set-ZoomStartupStep 'Polls' $(if ($script:_pollsAutoFailCount -lt 4) { 'retry' } else { 'fail' })
                }
                else {
                    $script:_pollsAutoFailCount = 0
                    # Say what happened: a fresh launch, or a poll that was already running
                    try { if ($script:_zoomStartup) { $script:_zoomStartup.PollsNote = $(if ($status -eq 'already_running') { 'running' } else { 'launched' }) } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-PollsRunspace (_pollsPollTimer Tick) #2' "Zoom: ignored error in Start-PollsRunspace (_pollsPollTimer Tick) #2 - $($_.Exception.Message)" 300 } }
                    Set-ZoomStartupStep 'Polls' 'ok'
                }

                switch ($status) {
                    'launched' {
                        Log 'Zoom Polls: launched successfully (background).'
                        try { if ((Test-ZoomHelperEnabled) -and $script:Cfg.Zoom.Contains('HidePollsAfterLaunch') -and [bool]$script:Cfg.Zoom.HidePollsAfterLaunch) { $script:_pollsWindowHidden = $true; Log 'Zoom Polls: window minimized after the launch (Settings > Zoom > Hide Polls window after launch); the eye on the Polls button shows it again' } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-PollsRunspace (_pollsPollTimer Tick) #3' "Zoom: ignored error in Start-PollsRunspace (_pollsPollTimer Tick) #3 - $($_.Exception.Message)" 300 } }
                        Invoke-ZoomAttendanceReadDelayed -DelayMs 8000
                    }
                    'already_running' {
                        Log 'Zoom Polls: poll already running (background).'
                        try { if ((Test-ZoomHelperEnabled) -and $script:Cfg.Zoom.Contains('HidePollsAfterLaunch') -and [bool]$script:Cfg.Zoom.HidePollsAfterLaunch) { $script:_pollsWindowHidden = $true } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-PollsRunspace (_pollsPollTimer Tick) #4' "Zoom: ignored error in Start-PollsRunspace (_pollsPollTimer Tick) #4 - $($_.Exception.Message)" 300 } }
                        Invoke-ZoomAttendanceReadDelayed -DelayMs 1000
                    }
                    'no_zoom_window' { Log "Zoom Polls: Zoom Meeting window not found (attempt $($script:_pollsAutoFailCount))." }
                    'no_polls_button' { Log "Zoom Polls: Polls/Quizzes button not found in toolbar (attempt $($script:_pollsAutoFailCount))." }
                    'no_launch_btn' { Log "Zoom Polls: panel opened but no Launch/Start button found (attempt $($script:_pollsAutoFailCount)). Buttons seen: $statusDetail" }
                    default { Log "Zoom Polls: runspace result=$status" }
                }
            }
            catch { Log "Polls runspace poll-check error: $_" }
        })
    $script:_pollsPollTimer.Start()
}

# ##==========================================================================
# ## [ZOOM-PANELS] Participants panel and meeting panels - Opening the Participants panel and the Polls panel in order, and the per-meeting state they share.
# ##==========================================================================

# Opens the Zoom Participants panel in an STA background runspace so the UI thread never freezes.
function Start-ParticipantsPanelRunspace {
    param([int]$DelayMs = 0)
    # Audit fix #11: skip if already in flight, but if it's been stuck too long (same root cause
    # as the Zoom status / Waiting Room / Attendance scans - a blocked native UIA call), force-close
    # the runspace instead of leaving the Participants panel permanently disabled for the session.
    if ($script:_participantsAsyncResult -and -not $script:_participantsAsyncResult.IsCompleted) {
        $elapsedMs = if ($script:_participantsScanStartedAt) { ((Get-Date) - $script:_participantsScanStartedAt).TotalMilliseconds } else { 0 }
        if ($elapsedMs -lt 45000) { return }
        Log "Zoom Participants: previous scan stuck for ${elapsedMs}ms - closing the runspace to force-kill it"
        Suspend-ZoomScans 15   # Zoom may still be answering the abandoned request: leave it alone for a moment
        Stop-RunspaceAsync $script:_participantsPS $script:_participantsRunspace
        $script:_participantsRunspace = $null
        $script:_participantsPS = $null
        $script:_participantsAsyncResult = $null
        if ($script:_participantsPollTimer -and -not $script:_participantsPollTimer.IsDisposed) {
            try { $script:_participantsPollTimer.Stop(); $script:_participantsPollTimer.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ParticipantsPanelRunspace #1' "Zoom: ignored error in Start-ParticipantsPanelRunspace #1 - $($_.Exception.Message)" 300 } }
            $script:_participantsPollTimer = $null
        }
    }
    $script:_participantsScanStartedAt = Get-Date

    $partScript = {
        param([int]$InitialDelay)
        try {
            Add-Type -AssemblyName UIAutomationClient -ErrorAction SilentlyContinue
            Add-Type -AssemblyName UIAutomationTypes  -ErrorAction SilentlyContinue

            if ($InitialDelay -gt 0) { Start-Sleep -Milliseconds $InitialDelay }

            $root = [System.Windows.Automation.AutomationElement]::RootElement
            $scope = [System.Windows.Automation.TreeScope]::Subtree
            $nameProp = [System.Windows.Automation.AutomationElement]::NameProperty
            $typeProp = [System.Windows.Automation.AutomationElement]::ControlTypeProperty
            $winType = [System.Windows.Automation.ControlType]::Window
            $btnType = [System.Windows.Automation.ControlType]::Button

            $nCond = New-Object System.Windows.Automation.PropertyCondition($nameProp, 'Zoom Meeting')
            $tCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, $winType)
            $zCond = New-Object System.Windows.Automation.AndCondition($nCond, $tCond)
            # Top-level windows are direct children of the Desktop root - Children scope avoids
            # descending into every other open window's full UI tree (see Zoom status/Waiting Room scans).
            $bCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, $btnType)
            $listItemCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, [System.Windows.Automation.ControlType]::ListItem)

            # Slow PCs: the meeting window / toolbar can take a while to show up in UI Automation, so look again
            # (up to ~15 s) instead of treating the first miss as "already open".
            $deadline = (Get-Date).AddSeconds(15)
            $invokedAt = $null
            $invokeCount = 0
            $lastResult = 'no_zoom_window'
            while ((Get-Date) -lt $deadline) {
                $zoomWin = (& { param($r, $c) $all = $r.FindAll([System.Windows.Automation.TreeScope]::Children, $c); if (-not $all -or $all.Count -eq 0) { return $null }; if ($all.Count -eq 1) { return $all.Item(0) }; $mt = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'Meeting tools'); $best = $null; $bestA = -1.0; for ($i = 0; $i -lt $all.Count; $i++) { $w = $all.Item($i); try { if ($w.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $mt)) { return $w }; if ($w.Current.IsOffscreen) { continue }; $br = $w.Current.BoundingRectangle; $a = [double]$br.Width * [double]$br.Height; if ($a -gt $bestA) { $best = $w; $bestA = $a } } catch {} }; if ($best) { return $best }; return $all.Item(0) } $root $zCond)   # real meeting window (the one with "Meeting tools"), not a floating video window or a stale one left after a reconnect
                if (-not $zoomWin) { $lastResult = 'no_zoom_window'; Start-Sleep -Milliseconds 1500; continue }

                $allBtns = $zoomWin.FindAll($scope, $bCond)
                $pBtn = $null
                $anyParticipantsBtn = $false
                for ($i = 0; $i -lt $allBtns.Count; $i++) {
                    $n = ''; try { $n = $allBtns.Item($i).Current.Name } catch {}
                    if ($n -like '*Participants*open panel*') { $pBtn = $allBtns.Item($i); break }
                    if ($n -like '*Participants*') { $anyParticipantsBtn = $true }
                }

                if ($pBtn) {
                    # Already clicked and the participant list is showing: the panel is open, even if Zoom has not renamed
                    # the button yet (that rename can lag for seconds and held up Polls)
                    if ($invokeCount -gt 0) {
                        $rowsNow = $null
                        try { $rowsNow = $zoomWin.FindFirst($scope, $listItemCond) } catch {}
                        if ($rowsNow) { return 'opened' }
                    }
                    # Button still says "open panel": click it - but only again if the last click had no effect for 5+ s
                    # (clicking an already-open panel's button would close it).
                    if ($invokedAt -and ((Get-Date) - $invokedAt).TotalSeconds -lt 5) { Start-Sleep -Milliseconds 700; continue }
                    if ($invokeCount -ge 2) { return 'unverified' }
                    $inv = $pBtn.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern)
                    if (-not $inv) { return 'no_invoke' }
                    $inv.Invoke()
                    $invokeCount++
                    $invokedAt = Get-Date
                    Start-Sleep -Milliseconds 1200
                    continue
                }

                # No "open panel" button: the panel is open if we just opened it, if the button now reads differently,
                # or if participant rows are visible.
                if ($invokeCount -gt 0) { return 'opened' }
                if ($anyParticipantsBtn) { return 'already_open' }
                $rows = $zoomWin.FindFirst($scope, $listItemCond)
                if ($rows) { return 'already_open' }

                # Toolbar not populated yet (meeting still loading): wait and look again
                $lastResult = 'no_participants_button'
                Start-Sleep -Milliseconds 1500
            }
            if ($invokeCount -gt 0) { return 'unverified' }
            return $lastResult
        }
        catch { return "error:$_" }
    }

    $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
    $rs.ApartmentState = 'STA'
    $rs.ThreadOptions = 'ReuseThread'
    $rs.Open()
    $script:_participantsRunspace = $rs

    $ps = [System.Management.Automation.PowerShell]::Create()
    $ps.Runspace = $rs
    if (Test-ZoomHelperEnabled) {
        # The helper presses the Participants button itself (no mouse, no keys) and works when the app's own reader is blind
        [void]$ps.AddScript($script:ZoomHelperPanelScript).AddArgument((Get-ZoomHelperPaths).Helper).AddArgument($DelayMs)
    }
    else { [void]$ps.AddScript($partScript).AddArgument($DelayMs) }
    $script:_participantsPS = $ps
    $script:_participantsAsyncResult = $ps.BeginInvoke()

    # 200ms completion-check timer on UI thread
    if ($script:_participantsPollTimer -and -not $script:_participantsPollTimer.IsDisposed) {
        $script:_participantsPollTimer.Stop(); $script:_participantsPollTimer.Dispose()
    }
    $script:_participantsPollTimer = New-Object System.Windows.Forms.Timer
    $script:_participantsPollTimer.Interval = 200
    $script:_participantsPollTimer.Add_Tick({
            try {
                if (-not $script:_participantsAsyncResult -or -not $script:_participantsAsyncResult.IsCompleted) { return }
                $script:_participantsPollTimer.Stop()
                $script:_participantsPollTimer.Dispose()
                $script:_participantsPollTimer = $null

                $status = 'unknown'
                try {
                    $out = $script:_participantsPS.EndInvoke($script:_participantsAsyncResult)
                    if ($out -and $out.Count -gt 0) { $status = "$($out[0])" }
                }
                catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ParticipantsPanelRunspace (_participantsPollTimer Tick) #1' "Zoom: ignored error in Start-ParticipantsPanelRunspace (_participantsPollTimer Tick) #1 - $($_.Exception.Message)" 300 } }
                try { $script:_participantsPS.Dispose() }                                             catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ParticipantsPanelRunspace (_participantsPollTimer Tick) #2' "Zoom: ignored error in Start-ParticipantsPanelRunspace (_participantsPollTimer Tick) #2 - $($_.Exception.Message)" 300 } }
                try { $script:_participantsRunspace.Close(); $script:_participantsRunspace.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ParticipantsPanelRunspace (_participantsPollTimer Tick) #3' "Zoom: ignored error in Start-ParticipantsPanelRunspace (_participantsPollTimer Tick) #3 - $($_.Exception.Message)" 300 } }
                $script:_participantsRunspace = $null
                $script:_participantsPS = $null
                $script:_participantsScanStartedAt = $null

                switch ($status) {
                    'opened' { Log 'Zoom Participants: Participants panel opened.' }
                    'already_open' { Log 'Zoom Participants: panel already open.' }
                    'unverified' { Log 'Zoom Participants: clicked the Participants button but could not confirm the panel opened.' }
                    'no_zoom_window' { Log "Zoom Participants: Zoom Meeting window not found (attempt $($script:_participantsFailCount + 1))." }
                    'no_participants_button' { Log "Zoom Participants: Participants button not found in the toolbar (attempt $($script:_participantsFailCount + 1))." }
                    'no_invoke' { Log 'Zoom Participants: button does not support InvokePattern.' }
                    default { Log "Zoom Participants: runspace result=$status" }
                }

                # A miss is retried by the next Zoom status update (limited), instead of being silently dropped
                if ($status -in @('opened', 'already_open', 'unverified')) { $script:_participantsFailCount = 0; Set-ZoomStartupStep 'Parts' 'ok' }
                else {
                    $script:_participantsAutoOpened = $false
                    $script:_participantsFailCount = 1 + [int]$script:_participantsFailCount
                    Set-ZoomStartupStep 'Parts' $(if ($script:_participantsFailCount -lt 3) { 'retry' } else { 'fail' })
                    # Helper on and its button press found no Participants button twice: Zoom's own shortcut Alt+U, once per run
                    if ($status -eq 'no_participants_button' -and $script:_participantsFailCount -ge 2 -and (Test-ZoomHelperEnabled)) {
                        Log 'Zoom Participants: the helper found no Participants button twice - trying Zoom''s shortcut Alt+U'
                        Send-ZoomParticipantsKey
                    }
                }

                # Polls start only after the Participants step has finished (Participants first, then Polls)
                if ($script:_panelsPollsPending) {
                    $script:_panelsPollsPending = $false
                    Start-ZoomAutoPolls
                }
            }
            catch { Log "Participants runspace poll-check error: $_" }
        })
    $script:_participantsPollTimer.Start()
}

# ##==========================================================================
# ## [ZOOM-POLLS] Polls and Attendance (continued)
# ##==========================================================================

# Starts the automatic Polls launch (if enabled and not already done) after the Zoom meeting is up.
function Start-ZoomAutoPolls {
    if (-not $script:Cfg.Zoom.AutoPollsAfterJoin -or $script:_pollsActivated) { return }
    Log 'Auto Polls: opening Polls panel...'
    $script:_pollsActivated = $true
    Set-ZoomStartupStep 'Polls' 'run'
    if ($btnZoomPolls) { $btnZoomPolls.BackColor = [Drawing.Color]::FromArgb(120, 60, 180) }
    try { [void](Set-ZoomWindowFocus) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomAutoPolls #1' "Zoom: ignored error in Start-ZoomAutoPolls #1 - $($_.Exception.Message)" 300 } }
    Start-PollsRunspace -DelayMs 500
}

# ##==========================================================================
# ## [ZOOM-PANELS] Participants panel and meeting panels (continued)
# ##==========================================================================

# Per-meeting state for the automatic Participants/Polls start: cleared when a meeting ends or a new join starts.
function Reset-ZoomMeetingPanelState {
    $script:_pollsWindowHidden = $false
    $script:_participantsAutoOpened = $false
    $script:_participantsFailCount = 0
    $script:_pollsActivated = $false
    $script:_pollsAutoFailCount = 0
    $script:_panelsPollsPending = $false
    Stop-ZoomStartup
}

# One ordered start-up sequence for the meeting panels: Participants panel first, then (if enabled) Polls.
# Safe to call repeatedly: each step is skipped once done and retries are limited per meeting.
function Start-ZoomPanelsSequence {
    param([int]$ParticipantsDelayMs = 2000)
    $needPolls = [bool]($script:Cfg.Zoom.AutoPollsAfterJoin -and -not $script:_pollsActivated -and ([int]$script:_pollsAutoFailCount -lt 4))
    $needParts = [bool](-not $script:_participantsAutoOpened -and ([int]$script:_participantsFailCount -lt 3))

    # Meeting joined some other way (or the app was started mid-meeting): still show the progress
    if (($needParts -or $needPolls) -and -not ($script:_zoomStartup -and $script:_zoomStartup.Active)) { Start-ZoomStartup 'ok' }

    if ($needParts) {
        $script:_participantsAutoOpened = $true
        $script:_panelsPollsPending = $needPolls
        Set-ZoomStartupStep 'Parts' 'run'
        Log 'Auto-opening Participants panel in background...'
        Start-ParticipantsPanelRunspace -DelayMs $ParticipantsDelayMs
    }
    elseif ($needPolls) {
        if ($script:_participantsAsyncResult -and -not $script:_participantsAsyncResult.IsCompleted) {
            # Participants step still running: Polls follow when it completes
            $script:_panelsPollsPending = $true
        }
        else {
            Start-ZoomAutoPolls
        }
    }
}

# ##==========================================================================
# ## [ZOOM-POLLS] Polls and Attendance (continued)
# ##==========================================================================

# Runs Get-ZoomPollAttendance in an STA background runspace so the UI never freezes.
# Turns the Polls button orange while running, restores purple on completion.
function Start-AttendanceRunspace {
    # Paused while the Settings dialog is being built or is open (see Start-ZoomStatusRunspace). The read is tried again soon on its own: the refresh
    # timer only fires after a full pause (5 min), so a read that fell into an open Settings dialog used to be lost until then.
    if ($script:_settingsDialogBusy -or (Test-ZoomInputBusy)) { Invoke-ZoomAttendanceReadDelayed -DelayMs 5000; return }
    # Right after the app starts the first status scan walks Zoom's whole window tree: read the attendance a bit later
    if (((Get-Date) - $script:_zoomHealthStart).TotalSeconds -lt 40) { Invoke-ZoomAttendanceReadDelayed -DelayMs 10000; return }
    # Skip if a read is already in flight. If it's been stuck too long (same root cause as the
    # Zoom status / Waiting Room scans - a blocked native UIA call on a window that's mid
    # reconnect/teardown), force-close the runspace so it isn't silently skipped forever.
    if ($script:_attendanceAsyncResult -and -not $script:_attendanceAsyncResult.IsCompleted) {
        $elapsedMs = if ($script:_attendanceScanStartedAt) { ((Get-Date) - $script:_attendanceScanStartedAt).TotalMilliseconds } else { 0 }
        # A read of 20-70 s is normal while Zoom is busy: only a read stuck far beyond that is abandoned
        if ($elapsedMs -lt 120000) { return }
        Log "Zoom Attendance: previous scan stuck for ${elapsedMs}ms - closing the runspace to force-kill it"
        Register-ZoomScanLoad 'Attendance' 'kill'
        Suspend-ZoomScans 15   # Zoom may still be answering the abandoned request: leave it alone for a moment
        Stop-RunspaceAsync $script:_attendancePS $script:_attendanceRunspace
        $script:_attendanceRunspace = $null
        $script:_attendancePS = $null
        $script:_attendanceAsyncResult = $null
        if ($script:_attendancePollTimer -and -not $script:_attendancePollTimer.IsDisposed) {
            try { $script:_attendancePollTimer.Stop(); $script:_attendancePollTimer.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-AttendanceRunspace #1' "Zoom: ignored error in Start-AttendanceRunspace #1 - $($_.Exception.Message)" 300 } }
            $script:_attendancePollTimer = $null
        }
        # No new read right away (the refresh timer starts the next one after the pause): an immediate restart only piled a new
        # full search onto a Zoom that was still busy with the abandoned one
        if ($script:btnZoomPolls) { $script:btnZoomPolls.BackColor = [Drawing.Color]::FromArgb(120, 60, 180) }
        Request-ZoomAttendanceRetry 15000
        return
    }

    # Lowest priority: do not start while the Waiting Room or the Hand scan is slow (they are the ones that must stay quick)
    if (Test-ZoomAttendanceYield) { Register-ZoomScanLoad 'Attendance' 'paced'; Request-ZoomAttendanceRetry 5000; return }

    # Immediately orange = "reading in progress"
    if ($btnZoomPolls) { $btnZoomPolls.BackColor = [Drawing.Color]::FromArgb(255, 140, 0) }

    # One shared object for the whole session: carries the poll panel found by the last read (fast path) and the step timing
    if (-not $script:_attendanceShared) { $script:_attendanceShared = [hashtable]::Synchronized(@{ Step = 'queued'; Timing = ''; Panel = $null }) }
    $script:_attendanceShared.Step = 'queued'; $script:_attendanceShared.Timing = ''; $script:_attendanceShared.PanelState = ''; $script:_attendanceShared.HelperMs = 0
    foreach ($k in 'HelperError', 'HelperLog', 'HelperStartMs', 'HelperRecovered', 'HelperOpened', 'HelperClosed') { $script:_attendanceShared[$k] = $null }
    $script:_attendanceUsedHelper = Test-ZoomHelperAttendanceEnabled
    # A hidden Polls window is opened to be read at most once every 5 minutes (a click on the Polls readout also counts): the read pace is 5 s
    # during the meeting, and a window that pops up every 5 s would be in the way. A window that is open or minimized is read at any time.
    $script:_attendanceOpenNow = (-not $script:_attendanceLastOpenAt) -or (((Get-Date) - $script:_attendanceLastOpenAt).TotalSeconds -ge 290)

    # Self-contained script block — no calls to script-level functions so it runs cleanly in an isolated runspace
    $readScript = {
        param($Sh)
        $swScan = [System.Diagnostics.Stopwatch]::StartNew()
        $mark = { param([string]$n) try { $Sh.Step = $n; $Sh.Timing = "$($Sh.Timing)$n@$($swScan.ElapsedMilliseconds) " } catch {} }
        try {
            & $mark 'init'
            Add-Type -AssemblyName UIAutomationClient -ErrorAction SilentlyContinue
            Add-Type -AssemblyName UIAutomationTypes  -ErrorAction SilentlyContinue

            $treeScopeSubtree = [System.Windows.Automation.TreeScope]::Subtree
            $treeScopeChildren = [System.Windows.Automation.TreeScope]::Children
            $nameProp = [System.Windows.Automation.AutomationElement]::NameProperty
            $typeProp = [System.Windows.Automation.AutomationElement]::ControlTypeProperty
            $root = [System.Windows.Automation.AutomationElement]::RootElement

            $windowCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, [System.Windows.Automation.ControlType]::Window)
            $textCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, [System.Windows.Automation.ControlType]::Text)

            # Find poll panel: top-level window first, then embedded pane inside Zoom Meeting window
            # Fast path: the full pane search walks Zoom's whole window tree (6-10 s), so the panel found last time is reused
            # while it is still there; only a vanished panel triggers the search again.
            $pollPanel = $null
            $isFallbackPanel = $false
            $cp = $Sh.Panel
            if ($cp) {
                try { [void]$cp.Current.ProcessId; $pollPanel = $cp } catch { $Sh.Panel = $null }
            }
            & $mark $(if ($pollPanel) { 'panel-cached' } else { 'find-panel' })
            $windows = if ($pollPanel) { $null } else { $root.FindAll($treeScopeChildren, $windowCond) }
            if ($windows) {
                for ($i = 0; $i -lt $windows.Count; $i++) {
                    $n = ''; try { $n = $windows.Item($i).Current.Name } catch {}
                    if ($n -match 'poll' -and (& { param($e) try { (Get-Process -Id ([int]$e.Current.ProcessId) -ErrorAction Stop).ProcessName -match '(?i)^(zoom|zwebview|cpthost)' } catch { $false } } $windows.Item($i))) { $pollPanel = $windows.Item($i); break }
                }
            }
            if (-not $pollPanel) {
                $zoomNameCond = New-Object System.Windows.Automation.PropertyCondition($nameProp, 'Zoom Meeting')
                $zoomWinCond = New-Object System.Windows.Automation.AndCondition($windowCond, $zoomNameCond)
                $zoomWin = (& { param($r, $c) $all = $r.FindAll([System.Windows.Automation.TreeScope]::Children, $c); if (-not $all -or $all.Count -eq 0) { return $null }; if ($all.Count -eq 1) { return $all.Item(0) }; $mt = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'Meeting tools'); $best = $null; $bestA = -1.0; for ($i = 0; $i -lt $all.Count; $i++) { $w = $all.Item($i); try { if ($w.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $mt)) { return $w }; if ($w.Current.IsOffscreen) { continue }; $br = $w.Current.BoundingRectangle; $a = [double]$br.Width * [double]$br.Height; if ($a -gt $bestA) { $best = $w; $bestA = $a } } catch {} }; if ($best) { return $best }; return $all.Item(0) } $root $zoomWinCond)   # real meeting window (the one with "Meeting tools"), not a floating video window or a stale one left after a reconnect
                if ($zoomWin) {
                    $paneCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, [System.Windows.Automation.ControlType]::Pane)
                    $panes = $zoomWin.FindAll($treeScopeSubtree, $paneCond)
                    if ($panes) {
                        for ($i = 0; $i -lt $panes.Count; $i++) {
                            $pn = ''; try { $pn = $panes.Item($i).Current.Name } catch {}
                            if ($pn -match 'poll') { $pollPanel = $panes.Item($i); break }
                        }
                    }
                    if (-not $pollPanel) { $pollPanel = $zoomWin; $isFallbackPanel = $true }
                }
            }
            # What the read found, so the "no data" log line can say whether the poll panel was there at all
            $Sh.PanelState = if (-not $pollPanel) { 'no-meeting-window' } elseif ($isFallbackPanel) { 'panel-not-found' } else { 'panel-found' }
            if (-not $pollPanel) { return $null }
            if (-not $isFallbackPanel) { $Sh.Panel = $pollPanel }
            & $mark 'collect-text'

            # Single tree walk: collect text elements AND keep their live AutomationElement handles
            # alongside the strings. On this hardware each individual UIA property fetch has real
            # per-call latency, so re-walking the whole tree a second time (an earlier fix) just to
            # catch a one-pass-stale vote count doubled the scan time. Instead keep the handles so
            # a later "settle" pass can re-query just the few elements that fed the tally.
            $allTextElems = $null
            $cacheAct = $null
            try {
                $cacheReq = New-Object System.Windows.Automation.CacheRequest
                $cacheReq.Add($nameProp)
                $cacheAct = $cacheReq.Activate()
            }
            catch { $cacheAct = $null }
            try { $allTextElems = $pollPanel.FindAll($treeScopeSubtree, $textCond) }
            finally { if ($cacheAct) { try { $cacheAct.Dispose() } catch {} } }
            & $mark 'text-found'
            $textList = [System.Collections.Generic.List[string]]::new()
            $elemList = [System.Collections.Generic.List[object]]::new()
            for ($i = 0; $i -lt $allTextElems.Count; $i++) {
                $txt = ''; try { $txt = $allTextElems.Item($i).Cached.Name } catch { try { $txt = $allTextElems.Item($i).Current.Name } catch {} }
                if ($txt -ne '') { $textList.Add($txt); $elemList.Add($allTextElems.Item($i)) }
            }
            & $mark 'parse'

            # Tallies attendance from $list ("X of Y participated" + answer-number x vote-count for
            # every poll option) and returns which list indices fed a match, for the settle re-check.
            $parse = {
                param($list)
                $responded = 0; $totalInvited = 0
                foreach ($t in $list) {
                    if ($t -match '(\d+)\s+of\s+(\d+).*participated') {
                        $responded = [int]$Matches[1]; $totalInvited = [int]$Matches[2]; break
                    }
                }
                $totalAttendance = 0; $anyVoteFound = $false; $resolvedResponded = $responded
                $used = [System.Collections.Generic.List[int]]::new()
                for ($i = 1; $i -lt $list.Count; $i++) {
                    $t = $list[$i]
                    if ($t -match '\((\d+)/(\d+)\)') {
                        $votes = [int]$Matches[1]; $total = [int]$Matches[2]
                        if ($total -gt $totalInvited) { $totalInvited = $total }
                        if ($resolvedResponded -eq 0) { $resolvedResponded = $total }
                        $answerNum = 0
                        if ($list[$i - 1] -match '(\d+)') { $answerNum = [int]$Matches[1] }
                        if ($votes -gt 0 -and $answerNum -gt 0) {
                            $totalAttendance += $answerNum * $votes; $anyVoteFound = $true
                            $used.Add($i); $used.Add($i - 1)
                        }
                    }
                }
                if ($anyVoteFound) {
                    return @{
                        Result = [pscustomobject]@{ AttendanceAnswer = "$totalAttendance"; Responded = $resolvedResponded; Total = $totalInvited }
                        Used   = $used
                    }
                }
                return @{ Result = $null; Used = $used }
            }

            $pass1 = & $parse $textList

            # Zoom's poll panel can render one pass behind a fresh vote when it isn't the
            # foreground window - re-query just the handful of elements that fed the tally after a
            # short settle gap, instead of re-walking the whole tree (cheap regardless of panel size).
            if ($pass1.Used.Count -gt 0) {
                Start-Sleep -Milliseconds 700
                foreach ($idx in ($pass1.Used | Select-Object -Unique)) {
                    try { $textList[$idx] = $elemList[$idx].Current.Name } catch {}
                }
                $pass2 = & $parse $textList
                if ($pass2.Result) { return $pass2.Result }
            }
            return $pass1.Result
        }
        catch { return $null }
    }

    # Create an STA runspace (UI Automation requires STA thread). Reused across scans (like the
    # Zoom status / Waiting Room scans) instead of creating a fresh one every call - repeated
    # Add-Type + runspace-open overhead was a meaningful chunk of the per-scan time on this
    # machine, and a runspace's session state (loaded assemblies) persists across invocations.
    if (-not $script:_attendanceRunspace -or $script:_attendanceRunspace.RunspaceStateInfo.State -ne 'Opened') {
        $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
        $rs.ApartmentState = 'STA'
        $rs.ThreadOptions = 'ReuseThread'
        $rs.Open()
        $script:_attendanceRunspace = $rs
        Log 'Zoom Attendance: persistent STA runspace ready'
    }

    $ps = [System.Management.Automation.PowerShell]::Create()
    $ps.Runspace = $script:_attendanceRunspace
    if ($script:_attendanceUsedHelper) {
        $zpa = Get-ZoomHelperPaths
        [void]$ps.AddScript($script:ZoomHelperAttendanceScript).AddArgument($zpa.Client).AddArgument($zpa.Helper).AddArgument($script:_attendanceShared).AddArgument([bool]$script:_attendanceOpenNow)
    }
    else { [void]$ps.AddScript($readScript).AddArgument($script:_attendanceShared) }
    $script:_attendancePS = $ps
    $script:_attendanceScanStartedAt = Get-Date
    $script:_attendanceAsyncResult = $ps.BeginInvoke()
    Register-ZoomScanLoad 'Attendance' 'start'

    # 200ms completion-check timer — fires on the UI thread, never blocks it
    if ($script:_attendancePollTimer -and -not $script:_attendancePollTimer.IsDisposed) {
        $script:_attendancePollTimer.Stop(); $script:_attendancePollTimer.Dispose()
    }
    $script:_attendancePollTimer = New-Object System.Windows.Forms.Timer
    $script:_attendancePollTimer.Interval = 200
    $script:_attendancePollTimer.Add_Tick({
            try {
                if (-not $script:_attendanceAsyncResult -or -not $script:_attendanceAsyncResult.IsCompleted) { return }
                $script:_attendancePollTimer.Stop()
                $script:_attendancePollTimer.Dispose()
                $script:_attendancePollTimer = $null

                # Collect result from the runspace
                $result = $null
                try {
                    $out = $script:_attendancePS.EndInvoke($script:_attendanceAsyncResult)
                    if ($out -and $out.Count -gt 0) { $result = $out[0] }
                }
                catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-AttendanceRunspace (_attendancePollTimer Tick) #1' "Zoom: ignored error in Start-AttendanceRunspace (_attendancePollTimer Tick) #1 - $($_.Exception.Message)" 300 } }
                # Dispose only the PowerShell pipeline - keep the runspace itself open for reuse
                # by the next scan (see the stuck-runspace guard above for the force-recreate path).
                try { $script:_attendancePS.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-AttendanceRunspace (_attendancePollTimer Tick) #2' "Zoom: ignored error in Start-AttendanceRunspace (_attendancePollTimer Tick) #2 - $($_.Exception.Message)" 300 } }
                $script:_attendancePS = $null
                $attScanMs = if ($script:_attendanceScanStartedAt) { [int]((Get-Date) - $script:_attendanceScanStartedAt).TotalMilliseconds } else { 0 }
                Register-ZoomScanLoad 'Attendance' 'end' $attScanMs $(try { if ($script:_attendanceUsedHelper -and $script:_attendanceShared['HelperMs']) { [int]$script:_attendanceShared['HelperMs'] } else { 0 } } catch { 0 })
                if ($script:_attendanceUsedHelper) {
                    $shr = $script:_attendanceShared
                    if ($shr['HelperStartMs']) { Log "Zoom helper (attendance): started in $($shr['HelperStartMs']) ms" }
                    foreach ($hl in @($shr['HelperLog'])) { if ($hl) { Log "Zoom helper (attendance): $hl" } }
                    if ($shr['HelperRecovered']) { Log 'Zoom helper (attendance): the Zoom window was unreadable and is readable again after the helper recreated its UI Automation connection' }
                    if ($shr['HelperOpened']) {
                        $script:_attendanceLastOpenAt = Get-Date
                        if ($shr['HelperClosed']) { $script:_pollsWindowHidden = $true; Log 'Zoom Attendance: the Polls window was hidden (by Zoom''s Minimize button) - it was opened to read the votes and minimized again; it stays readable from now on' }
                        else { Log 'Zoom Attendance: the Polls window was hidden - it was opened to read the votes but could NOT be put away again (use the eye on the Polls button, or minimize it by hand)' }
                    }
                    if ($shr['HelperError']) {
                        Write-ThrottledLog 'AttendanceHelperErr' "Zoom helper (attendance): $($shr['HelperError'])" 30
                        $script:_zoomHelperAttFails = 1 + [int]$script:_zoomHelperAttFails
                        if ($script:_zoomHelperAttFails -ge 3) {
                            $script:_zoomHelperAttFails = 0
                            $script:_zoomHelperAttRetryAt = (Get-Date).AddMinutes(5)
                            Log 'Zoom helper (attendance): 3 failed reads in a row - the built-in reader is used for the next 5 minutes'
                        }
                    }
                    else { $script:_zoomHelperAttFails = 0 }
                }
                if ($attScanMs -ge 3000) { Write-ThrottledLog 'AttendanceSlowDone' "Zoom Attendance: read took $attScanMs ms | steps (ms since read start): $($script:_attendanceShared.Timing)" 10 }
                $script:_attendanceScanStartedAt = $null

                # Restore Polls button to active purple
                if ($script:btnZoomPolls) { $script:btnZoomPolls.BackColor = [Drawing.Color]::FromArgb(120, 60, 180) }

                if ($result -and -not [string]::IsNullOrEmpty($result.AttendanceAnswer)) {
                    $script:ZoomAttendanceCount = $result
                    $ts = (Get-Date).ToString('HH:mm')
                    $attSig = "$($result.AttendanceAnswer)|$($result.Responded)|$($result.Total)"
                    if ($script:_attendanceLastSig -ne $attSig) {
                        $script:_attendanceLastSig = $attSig
                        Log "Zoom Attendance: total=$($result.AttendanceAnswer), $($result.Responded)/$($result.Total) responded (at $ts)"
                    }
                    if ($script:lblAttendance) {
                        # Dropped the "- HH:mm" suffix - the label is only as wide as the Polls
                        # button, so the full "Att. N  -  HH:mm" text was getting clipped.
                        $script:lblAttendance.Text = "Att. $($result.AttendanceAnswer)"
                        $script:lblAttendance.Visible = $true
                    }
                    # Data found - read again after each read: 5 s normally, longer while Zoom answers slowly (a read of 20 s
                    # is followed by a 30 s pause), so the reads never keep Zoom busy all the time
                    $script:_attendanceNoDataStreak = 0
                    [void](Set-ZoomAttendanceNextRead ([Math]::Min(60000, [Math]::Max(5000, [int]($attScanMs * 1.5)))))
                }
                else {
                    # No data yet: retry soon (5 s, or longer while Zoom answers slowly), but the longer there are no votes the longer
                    # the pause (up to 2 min): a poll panel without votes does not change, and each read keeps Zoom busy for 20+ s
                    $script:_attendanceNoDataStreak = 1 + [int]$script:_attendanceNoDataStreak
                    $ramp = $script:_zoomPace.NoDataRampMs
                    $noDataMs = [Math]::Max([Math]::Min(60000, [Math]::Max(5000, [int]($attScanMs * 1.5))), [int]$ramp[[Math]::Min($ramp.Count - 1, $script:_attendanceNoDataStreak - 1)])
                    $nextMs = Set-ZoomAttendanceNextRead $noDataMs
                    $nextTxt = if ($nextMs -gt 0) { "next read in $([int]($nextMs / 1000))s" } else { 'no automatic reads' }
                    $noDataWhy = switch ([string]$script:_attendanceShared.PanelState) {
                        'panel-not-found'   { 'Polls panel not found in the Zoom window (closed, hidden or Zoom minimized?) - open it again' }
                        'no-meeting-window' { 'Zoom meeting window not found' }
                        'helper-error'      { 'the Zoom helper could not read it' }
                        'helper-unreadable' { 'the Zoom window is unreadable even after the helper reset - a fresh helper starts next' }
                        default             { 'no votes in the poll results' }
                    }
                    Write-ThrottledLog 'AttendanceNoData' "Zoom Attendance: no data yet ($noDataWhy) - $nextTxt" 60
                }
            }
            catch { Log "Attendance poll-check error: $_" }
        })
    $script:_attendancePollTimer.Start()
}

# Schedules a one-shot timer to read poll attendance after a delay
function Invoke-ZoomAttendanceReadDelayed {
    param([int]$DelayMs = 5000)
    try {
        # Stop/dispose any previous one-shot timer still pending
        if ($script:_attendanceOneShotTimer -and -not $script:_attendanceOneShotTimer.IsDisposed) {
            $script:_attendanceOneShotTimer.Stop()
            $script:_attendanceOneShotTimer.Dispose()
        }
        # PS5 closure fix: use script-scope variable so the tick handler can reference it
        $script:_attendanceOneShotTimer = New-Object System.Windows.Forms.Timer
        $script:_attendanceOneShotTimer.Interval = $DelayMs
        $script:_attendanceOneShotTimer.Add_Tick({
                try {
                    $script:_attendanceOneShotTimer.Stop()
                    $script:_attendanceOneShotTimer.Dispose()
                    $script:_attendanceOneShotTimer = $null
                    Start-AttendanceRunspace
                }
                catch { Log "Attendance timer error: $_" }
            })
        $script:_attendanceOneShotTimer.Start()
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Invoke-ZoomAttendanceReadDelayed #1' "Zoom: ignored error in Invoke-ZoomAttendanceReadDelayed #1 - $($_.Exception.Message)" 300 } }
}

# A read that could not start now (Zoom paused for a key press, a slow Waiting Room / Hand scan, a killed read, the Settings dialog) must be
# tried again, or the poll result would never appear until the Polls readout is clicked: the repeating refresh timer only exists after the
# FIRST read has completed. Once it exists its own ticks retry, so only the one-shot is armed when it does not. Not while the app is closing.
function Request-ZoomAttendanceRetry([int]$DelayMs = 5000) {
    try {
        if ($script:_zoomScansStopped -or $script:ShuttingDown) { return }
        if ($script:_attendanceRefreshTimer -and -not $script:_attendanceRefreshTimer.IsDisposed -and $script:_attendanceRefreshTimer.Enabled) { return }
        Invoke-ZoomAttendanceReadDelayed -DelayMs $DelayMs
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Request-ZoomAttendanceRetry #1' "Zoom: ignored error in Request-ZoomAttendanceRetry #1 - $($_.Exception.Message)" 300 } }
}

# Attendance reading speed from the meeting schedule (same approach as the Auto Hand Alert scan speed):
#   ACTIVE = normal pace: before the meeting (the next one starts within EarlyMinutes) and up to ActiveToMinute after its start
#   EASED  = one read per EasedSeconds, until the live meeting ends (LiveMinutes after the start)
#   IDLE   = no live meeting: one read per EasedSeconds while the Polls panel is in use, no automatic reads otherwise; the first read after
#            the poll opens and a click on the Polls readout also read at once.
# No readable schedule or any error means ACTIVE: reading must never silently stop.
function Get-ZoomAttendanceMode {
    param([datetime]$Now = (Get-Date))
    $script:_attendanceModeWhy = ''
    try {
        $sch = $script:_attendanceSchedule
        $start = Get-RunningMeetingStart $Now ([int]$sch.LiveMinutes)
        if ($start) {
            $min = [int][Math]::Floor(($Now - $start).TotalMinutes)
            $script:_attendanceModeWhy = "minute $min of the meeting"
            if ($min -le [int]$sch.ActiveToMinute) { return 'ACTIVE' }
            return 'EASED'
        }
        $next = Get-NextMeeting $Now
        if (-not $next) { $script:_attendanceModeWhy = 'no readable meeting schedule'; return 'ACTIVE' }
        if (($next - $Now).TotalMinutes -le [int]$sch.EarlyMinutes) { $script:_attendanceModeWhy = 'the meeting is about to start'; return 'ACTIVE' }
        $script:_attendanceModeWhy = 'no live meeting'
        return 'IDLE'
    }
    catch { $script:_attendanceModeWhy = 'schedule check failed'; return 'ACTIVE' }
}

# Re-evaluates the mode and logs a change once.
function Update-ZoomAttendanceMode {
    $m = Get-ZoomAttendanceMode
    if ($m -ne $script:_attendanceMode) {
        $script:_attendanceMode = $m
        $what = switch ($m) { 'EASED' { "one read every $([int]([int]$script:_attendanceSchedule.EasedSeconds / 60)) min" } 'IDLE' { "one read every $([int]([int]$script:_attendanceSchedule.EasedSeconds / 60)) min while Polls are open, none otherwise" } default { 'normal pace' } }
        Log "Zoom Attendance: $what ($($script:_attendanceModeWhy))"
    }
    return $m
}

# Sets when the next automatic read happens, after a read has completed: the pace asked for, but not faster than the meeting schedule allows.
# Returns the pause in ms, or 0 when there are no automatic reads.
# IDLE (no live meeting: a test, or well before / after the meeting): while the Polls panel is in use ($script:_pollsActivated) there is still one read
# every EasedSeconds (5 min, never faster) so the count on the Polls readout stays current; without Polls in use there are no automatic reads.
function Set-ZoomAttendanceNextRead([int]$IntervalMs) {
    $mode = Update-ZoomAttendanceMode
    if ($mode -eq 'IDLE') {
        if ($script:_pollsActivated) {
            $IntervalMs = [Math]::Max($IntervalMs, 1000 * [int]$script:_attendanceSchedule.EasedSeconds)
            Start-AttendanceRefreshTimer -IntervalMs $IntervalMs
            return $IntervalMs
        }
        try { if ($script:_attendanceRefreshTimer) { $script:_attendanceRefreshTimer.Stop(); $script:_attendanceRefreshTimer.Dispose(); $script:_attendanceRefreshTimer = $null } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Set-ZoomAttendanceNextRead #1' "Zoom: ignored error in Set-ZoomAttendanceNextRead #1 - $($_.Exception.Message)" 300 } }
        return 0
    }
    if ($mode -eq 'EASED') { $IntervalMs = [Math]::Max($IntervalMs, 1000 * [int]$script:_attendanceSchedule.EasedSeconds) }
    Start-AttendanceRefreshTimer -IntervalMs $IntervalMs
    return $IntervalMs
}

# Starts (or restarts) the repeating attendance refresh timer.
# Pass -IntervalMs 60000 to retry quickly until first data found, then call with 300000 (5 min).
function Start-AttendanceRefreshTimer {
    param([int]$IntervalMs = 60000)
    try {
        # Stop any existing timer so we can restart with a new interval
        if ($script:_attendanceRefreshTimer -and -not $script:_attendanceRefreshTimer.IsDisposed) {
            $script:_attendanceRefreshTimer.Stop(); $script:_attendanceRefreshTimer.Dispose()
            $script:_attendanceRefreshTimer = $null
        }
        $script:_attendanceRefreshTimer = New-Object System.Windows.Forms.Timer
        $script:_attendanceRefreshTimer.Interval = $IntervalMs
        $script:_attendanceRefreshTimer.Add_Tick({
                try {
                    # Stop only when the polls really ended (meeting over: set after 4+ missed Zoom checks in a row).
                    # A single missed Zoom status check (Zoom busy for a moment) just skips this refresh - it used to stop
                    # the refresh for good, so the count no longer updated until the Polls button was pressed again.
                    if (-not $script:_pollsActivated) { Stop-AttendanceRefreshTimer; return }
                    if (-not $script:ZoomInMeeting) { return }
                    Start-AttendanceRunspace
                }
                catch { Log "Attendance refresh error: $_" }
            })
        $script:_attendanceRefreshTimer.Start()
        # The timer is restarted after every read: only log when the interval really changes
        if (-not $script:_attendanceRefreshLoggedMs) {
            $script:_attendanceRefreshLoggedMs = $IntervalMs
            Log "Zoom Attendance: auto-refresh started (every $([int]($IntervalMs / 1000))s after each read)"
        }
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-AttendanceRefreshTimer #1' "Zoom: ignored error in Start-AttendanceRefreshTimer #1 - $($_.Exception.Message)" 300 } }
}

# Stops and disposes all attendance timers and any in-flight background runspace
function Stop-AttendanceRefreshTimer {
    try {
        # Clean up any in-flight polls runspace (open panel + start poll)
        if ($script:_pollsPollTimer -and -not $script:_pollsPollTimer.IsDisposed) {
            $script:_pollsPollTimer.Stop(); $script:_pollsPollTimer.Dispose()
            $script:_pollsPollTimer = $null
        }
        if ($script:_pollsRunspace) {
            Stop-RunspaceAsync $script:_pollsPS $script:_pollsRunspace
            $script:_pollsRunspace = $null
        }
        if ($script:_attendancePollTimer -and -not $script:_attendancePollTimer.IsDisposed) {
            $script:_attendancePollTimer.Stop()
            $script:_attendancePollTimer.Dispose()
            $script:_attendancePollTimer = $null
        }
        if ($script:_attendanceRunspace) {
            Stop-RunspaceAsync $script:_attendancePS $script:_attendanceRunspace
            $script:_attendanceRunspace = $null
        }
        $script:_attendanceScanStartedAt = $null
        if ($script:_attendanceOneShotTimer -and -not $script:_attendanceOneShotTimer.IsDisposed) {
            $script:_attendanceOneShotTimer.Stop()
            $script:_attendanceOneShotTimer.Dispose()
            $script:_attendanceOneShotTimer = $null
        }
        if ($script:_attendanceRefreshTimer -and -not $script:_attendanceRefreshTimer.IsDisposed) {
            $script:_attendanceRefreshTimer.Stop()
            $script:_attendanceRefreshTimer.Dispose()
        }
        $script:_attendanceRefreshTimer = $null
        $script:_attendanceRefreshLoggedMs = $null
        $script:_attendanceLastSig = $null
        # Restore button color if it was left orange
        if ($script:btnZoomPolls) { $script:btnZoomPolls.BackColor = [Drawing.Color]::FromArgb(120, 60, 180) }
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-AttendanceRefreshTimer #1' "Zoom: ignored error in Stop-AttendanceRefreshTimer #1 - $($_.Exception.Message)" 300 } }
}

# Reads attendance count from the open Zoom Polls/Quizzes window via UI Automation
# Returns [pscustomobject]@{Answered=N; Total=M} or $null if not found
function Get-ZoomPollAttendance {
    try {
        $root = Get-ZoomUIAutomationRoot
        if (-not $root) { return $null }

        $treeScopeSubtree = [System.Windows.Automation.TreeScope]::Subtree
        $treeScopeChildren = [System.Windows.Automation.TreeScope]::Children
        $nameProp = [System.Windows.Automation.AutomationElement]::NameProperty
        $typeProp = [System.Windows.Automation.AutomationElement]::ControlTypeProperty
        $windowCond = New-Object System.Windows.Automation.PropertyCondition(
            $typeProp, [System.Windows.Automation.ControlType]::Window)
        $textCond = New-Object System.Windows.Automation.PropertyCondition(
            $typeProp, [System.Windows.Automation.ControlType]::Text)

        # Find the Polls top-level window, or the panel embedded inside Zoom Meeting window
        $pollPanel = $null
        $windows = $root.FindAll($treeScopeChildren, $windowCond)
        if ($windows) {
            for ($i = 0; $i -lt $windows.Count; $i++) {
                $n = ""; try { $n = $windows.Item($i).Current.Name } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Get-ZoomPollAttendance #1' "Zoom: ignored error in Get-ZoomPollAttendance #1 - $($_.Exception.Message)" 300 } }
                if ($n -match 'poll' -and (& { param($e) try { (Get-Process -Id ([int]$e.Current.ProcessId) -ErrorAction Stop).ProcessName -match '(?i)^(zoom|zwebview|cpthost)' } catch { $false } } $windows.Item($i))) { $pollPanel = $windows.Item($i); break }
            }
        }

        # Fallback: poll panel may be embedded inside the Zoom Meeting window
        if (-not $pollPanel) {
            $zoomNameCond = New-Object System.Windows.Automation.PropertyCondition($nameProp, "Zoom Meeting")
            $zoomWinCond = New-Object System.Windows.Automation.AndCondition($windowCond, $zoomNameCond)
            $zoomWin = (& { param($r, $c) $all = $r.FindAll([System.Windows.Automation.TreeScope]::Children, $c); if (-not $all -or $all.Count -eq 0) { return $null }; if ($all.Count -eq 1) { return $all.Item(0) }; $mt = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'Meeting tools'); $best = $null; $bestA = -1.0; for ($i = 0; $i -lt $all.Count; $i++) { $w = $all.Item($i); try { if ($w.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $mt)) { return $w }; if ($w.Current.IsOffscreen) { continue }; $br = $w.Current.BoundingRectangle; $a = [double]$br.Width * [double]$br.Height; if ($a -gt $bestA) { $best = $w; $bestA = $a } } catch {} }; if ($best) { return $best }; return $all.Item(0) } $root $zoomWinCond)   # real meeting window (the one with "Meeting tools"), not a floating video window or a stale one left after a reconnect
            if ($zoomWin) {
                $paneCond = New-Object System.Windows.Automation.PropertyCondition(
                    $typeProp, [System.Windows.Automation.ControlType]::Pane)
                $panes = $zoomWin.FindAll($treeScopeSubtree, $paneCond)
                if ($panes) {
                    for ($i = 0; $i -lt $panes.Count; $i++) {
                        $pn = ""; try { $pn = $panes.Item($i).Current.Name } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Get-ZoomPollAttendance #2' "Zoom: ignored error in Get-ZoomPollAttendance #2 - $($_.Exception.Message)" 300 } }
                        if ($pn -match 'poll') { $pollPanel = $panes.Item($i); break }
                    }
                }
                if (-not $pollPanel) { $pollPanel = $zoomWin }
            }
        }
        if (-not $pollPanel) { return $null }

        # Collect all non-empty text strings in document order
        $allTextElems = $pollPanel.FindAll($treeScopeSubtree, $textCond)
        $textList = [System.Collections.Generic.List[string]]::new()
        for ($i = 0; $i -lt $allTextElems.Count; $i++) {
            $txt = ""; try { $txt = $allTextElems.Item($i).Current.Name } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Get-ZoomPollAttendance #3' "Zoom: ignored error in Get-ZoomPollAttendance #3 - $($_.Exception.Message)" 300 } }
            if ($txt -ne '') { $textList.Add($txt) }
        }
        Log "Get-ZoomPollAttendance: found $($textList.Count) text elements: $($textList -join ' | ')"

        # Find "X of Y (Z%) participated" summary
        $responded = 0; $totalInvited = 0
        foreach ($t in $textList) {
            if ($t -match '(\d+)\s+of\s+(\d+).*participated') {
                $responded = [int]$Matches[1]
                $totalInvited = [int]$Matches[2]
                break
            }
        }

        # Sum all answers: each option label (e.g. "3") × its vote count from "(votes/total) pct%"
        # This gives total people in attendance across all locations
        $totalAttendance = 0; $anyVoteFound = $false; $resolvedResponded = $responded
        for ($i = 1; $i -lt $textList.Count; $i++) {
            $t = $textList[$i]
            if ($t -match '\((\d+)/(\d+)\)') {
                $votes = [int]$Matches[1]
                $total = [int]$Matches[2]
                if ($total -gt $totalInvited) { $totalInvited = $total }
                if ($resolvedResponded -eq 0) { $resolvedResponded = $total }
                $answerLabel = $textList[$i - 1]
                # Parse the answer as a number (handles "7" and "7 or more" etc.)
                $answerNum = 0
                if ($answerLabel -match '(\d+)') { $answerNum = [int]$Matches[1] }
                if ($votes -gt 0 -and $answerNum -gt 0) {
                    $totalAttendance += $answerNum * $votes
                    $anyVoteFound = $true
                    Log "Get-ZoomPollAttendance: option '$answerLabel' x $votes votes = $($answerNum * $votes)"
                }
            }
        }

        if ($anyVoteFound) {
            Log "Get-ZoomPollAttendance: TOTAL attendance=$totalAttendance, $resolvedResponded/$totalInvited responded"
            return [pscustomobject]@{
                AttendanceAnswer = "$totalAttendance"
                Responded        = $resolvedResponded
                Total            = $totalInvited
            }
        }
        return $null
    }
    catch {
        Log "Get-ZoomPollAttendance error: $_"
        return $null
    }
}

# ##==========================================================================
# ## [ZOOM-FOCUS] Focus Mode and meeting info - Zoom Focus Mode state, its button and toggle, and meeting participant info.
# ##==========================================================================

function Get-ZoomFocusModeState {
    try {
        $root = Get-ZoomUIAutomationRoot
        if (-not $root) { return $null }

        $treeScope = [System.Windows.Automation.TreeScope]::Subtree
        $nameProp = [System.Windows.Automation.AutomationElement]::NameProperty
        $typeProp = [System.Windows.Automation.AutomationElement]::ControlTypeProperty
        $windowType = [System.Windows.Automation.ControlType]::Window

        $nameCond = New-Object System.Windows.Automation.PropertyCondition($nameProp, "Zoom Meeting")
        $typeCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, $windowType)
        $zoomCond = New-Object System.Windows.Automation.AndCondition($nameCond, $typeCond)

        $zoomWindow = (& { param($r, $c) $all = $r.FindAll([System.Windows.Automation.TreeScope]::Children, $c); if (-not $all -or $all.Count -eq 0) { return $null }; if ($all.Count -eq 1) { return $all.Item(0) }; $mt = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'Meeting tools'); $best = $null; $bestA = -1.0; for ($i = 0; $i -lt $all.Count; $i++) { $w = $all.Item($i); try { if ($w.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $mt)) { return $w }; if ($w.Current.IsOffscreen) { continue }; $br = $w.Current.BoundingRectangle; $a = [double]$br.Width * [double]$br.Height; if ($a -gt $bestA) { $best = $w; $bestA = $a } } catch {} }; if ($best) { return $best }; return $all.Item(0) } $root $zoomCond)   # real meeting window (the one with "Meeting tools"), not a floating video window or a stale one left after a reconnect
        if (-not $zoomWindow) { return $null }

        # Open the More / More meeting controls menu so the Focus Mode entry is visible
        $buttonType = [System.Windows.Automation.ControlType]::Button
        $buttonTypeCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, $buttonType)
        $moreNameCond = New-Object System.Windows.Automation.PropertyCondition($nameProp, "More")
        $moreCond = New-Object System.Windows.Automation.AndCondition($buttonTypeCond, $moreNameCond)

        $moreButton = $zoomWindow.FindFirst($treeScope, $moreCond)
        if (-not $moreButton) {
            $menuItemTypeForMore = [System.Windows.Automation.ControlType]::MenuItem
            $miMoreTypeCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, $menuItemTypeForMore)
            $moreMeetingNameCond = New-Object System.Windows.Automation.PropertyCondition($nameProp, "More meeting controls")
            $moreMiCond = New-Object System.Windows.Automation.AndCondition($miMoreTypeCond, $moreMeetingNameCond)
            $moreButton = $zoomWindow.FindFirst($treeScope, $moreMiCond)
        }

        if ($moreButton) {
            try {
                $invokeMore = $moreButton.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern)
                if ($invokeMore) {
                    $invokeMore.Invoke()
                    Start-Sleep -Milliseconds 300
                }
            }
            catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Get-ZoomFocusModeState #1' "Zoom: ignored error in Get-ZoomFocusModeState #1 - $($_.Exception.Message)" 300 } }
        }

        $menuItemType = [System.Windows.Automation.ControlType]::MenuItem
        $miTypeCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, $menuItemType)
        $startNameCond = New-Object System.Windows.Automation.PropertyCondition($nameProp, "Start focus mode")
        $stopNameCond = New-Object System.Windows.Automation.PropertyCondition($nameProp, "Stop focus mode")
        $nameAnyCond = New-Object System.Windows.Automation.OrCondition($startNameCond, $stopNameCond)
        $focusCond = New-Object System.Windows.Automation.AndCondition($miTypeCond, $nameAnyCond)

        $focusItem = $null
        $timeoutMs = 2000
        $stepMs = 250
        $elapsed = 0
        while (-not $focusItem -and $elapsed -lt $timeoutMs) {
            $focusItem = $root.FindFirst($treeScope, $focusCond)
            if (-not $focusItem) {
                Start-Sleep -Milliseconds $stepMs
                $elapsed += $stepMs
            }
        }

        if (-not $focusItem) { return $null }

        $name = ""
        try { $name = $focusItem.Current.Name } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Get-ZoomFocusModeState #2' "Zoom: ignored error in Get-ZoomFocusModeState #2 - $($_.Exception.Message)" 300 } }

        # Try to close the menu so we don't leave it hanging open
        try { [System.Windows.Forms.SendKeys]::SendWait("{ESC}") } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Get-ZoomFocusModeState #3' "Zoom: ignored error in Get-ZoomFocusModeState #3 - $($_.Exception.Message)" 300 } }

        if ([string]::IsNullOrWhiteSpace($name)) { return $null }
        if ($name -eq "Stop focus mode") { return $true }
        if ($name -eq "Start focus mode") { return $false }

        return $null
    }
    catch {
        Log "Get-ZoomFocusModeState error: $_"
        return $null
    }
}

function Get-ZoomMeetingParticipantInfo {
    param([string]$displayName)

    $result = @{
        MeetingRunning   = $false
        ParticipantCount = 0
        IsHost           = $false
    }

    try {
        $root = Get-ZoomUIAutomationRoot
        if (-not $root) { return $result }

        $treeScope = [System.Windows.Automation.TreeScope]::Subtree
        $nameProp = [System.Windows.Automation.AutomationElement]::NameProperty
        $typeProp = [System.Windows.Automation.AutomationElement]::ControlTypeProperty
        $windowType = [System.Windows.Automation.ControlType]::Window

        $nameCond = New-Object System.Windows.Automation.PropertyCondition($nameProp, "Zoom Meeting")
        $typeCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, $windowType)
        $zoomCond = New-Object System.Windows.Automation.AndCondition($nameCond, $typeCond)

        $zoomWindow = (& { param($r, $c) $all = $r.FindAll([System.Windows.Automation.TreeScope]::Children, $c); if (-not $all -or $all.Count -eq 0) { return $null }; if ($all.Count -eq 1) { return $all.Item(0) }; $mt = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'Meeting tools'); $best = $null; $bestA = -1.0; for ($i = 0; $i -lt $all.Count; $i++) { $w = $all.Item($i); try { if ($w.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $mt)) { return $w }; if ($w.Current.IsOffscreen) { continue }; $br = $w.Current.BoundingRectangle; $a = [double]$br.Width * [double]$br.Height; if ($a -gt $bestA) { $best = $w; $bestA = $a } } catch {} }; if ($best) { return $best }; return $all.Item(0) } $root $zoomCond)   # real meeting window (the one with "Meeting tools"), not a floating video window or a stale one left after a reconnect
        if (-not $zoomWindow) { return $result }

        $result.MeetingRunning = $true

        $paneControlType = [System.Windows.Automation.ControlType]::Pane
        $paneCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, $paneControlType)

        $candidates = $zoomWindow.FindAll($treeScope, $paneCond)
        if (-not $candidates -or $candidates.Count -eq 0) { return $result }

        $participantCount = 0
        $isHost = $false

        for ($i = 0; $i -lt $candidates.Count; $i++) {
            $el = $candidates.Item($i)
            $name = ""
            try { $name = $el.Current.Name } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Get-ZoomMeetingParticipantInfo #1' "Zoom: ignored error in Get-ZoomMeetingParticipantInfo #1 - $($_.Exception.Message)" 300 } }
            if ([string]::IsNullOrWhiteSpace($name)) { continue }

            # Heuristic: participant panes expose audio/video status in the name
            if ($name -match '(Computer audio|Phone audio|Video on|Video off)') {
                $participantCount++

                if (-not $isHost -and $displayName -and $name -like "*${displayName}*" -and $name -like "*Host*") {
                    $isHost = $true
                }
            }
        }

        $result.ParticipantCount = $participantCount
        $result.IsHost = $isHost
        return $result
    }
    catch {
        Log "Get-ZoomMeetingParticipantInfo error: $_"
        return $result
    }
}

function Update-ZoomFocusButtonVisual {
    param([bool]$isOn)

    try {
        $script:ZoomFocusModeOn = [bool]$isOn

        if ($btnZoomFocus) {
            if ($isOn) {
                $btnZoomFocus.BackColor = [System.Drawing.Color]::FromArgb(0, 192, 0)
                $btnZoomFocus.ForeColor = [System.Drawing.Color]::Black
            }
            else {
                $btnZoomFocus.BackColor = [System.Drawing.Color]::FromArgb(128, 128, 128)
                $btnZoomFocus.ForeColor = [System.Drawing.Color]::White
            }
        }

        if ($lblZoomFocusStatus) {
            if ($isOn) {
                $lblZoomFocusStatus.Text = "Focus Mode Active"
                $lblZoomFocusStatus.ForeColor = [System.Drawing.Color]::FromArgb(0, 192, 0)
            }
            else {
                $lblZoomFocusStatus.Text = "Focus Mode Off"
                $lblZoomFocusStatus.ForeColor = [System.Drawing.Color]::LightGray
            }
        }
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Update-ZoomFocusButtonVisual #1' "Zoom: ignored error in Update-ZoomFocusButtonVisual #1 - $($_.Exception.Message)" 300 } }
}

# ---- moved from the main script (v7.0.27p, line 26701): Switch-ZoomFocusMode ----
function Switch-ZoomFocusMode {
    try {
        # Cooldown guard: after stopping Focus Mode, Zoom re-disables it for ~60s.
        if (-not $script:ZoomFocusModeOn -and $script:ZoomFocusModeStoppedAt) {
            $secondsElapsed = ([DateTime]::Now - $script:ZoomFocusModeStoppedAt).TotalSeconds
            if ($secondsElapsed -lt 58) {
                $remaining = [int](58 - $secondsElapsed)
                Log "Focus Mode: cooldown active - Zoom needs ~${remaining}s more before focus can be re-enabled."
                if ($lblZoomFocusStatus) {
                    $lblZoomFocusStatus.Text = "Wait ${remaining}s"
                    $lblZoomFocusStatus.ForeColor = [System.Drawing.Color]::Orange
                }
                return $false
            }
        }

        $root = Get-ZoomUIAutomationRoot
        if (-not $root) { Log "Focus Mode: UI Automation not available."; return $false }

        $treeScope = [System.Windows.Automation.TreeScope]::Subtree
        $nameProp = [System.Windows.Automation.AutomationElement]::NameProperty
        $typeProp = [System.Windows.Automation.AutomationElement]::ControlTypeProperty
        $windowType = [System.Windows.Automation.ControlType]::Window

        $nameCond = New-Object System.Windows.Automation.PropertyCondition($nameProp, "Zoom Meeting")
        $typeCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, $windowType)
        $zoomCond = New-Object System.Windows.Automation.AndCondition($nameCond, $typeCond)
        $zoomWindow = (& { param($r, $c) $all = $r.FindAll([System.Windows.Automation.TreeScope]::Children, $c); if (-not $all -or $all.Count -eq 0) { return $null }; if ($all.Count -eq 1) { return $all.Item(0) }; $mt = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'Meeting tools'); $best = $null; $bestA = -1.0; for ($i = 0; $i -lt $all.Count; $i++) { $w = $all.Item($i); try { if ($w.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $mt)) { return $w }; if ($w.Current.IsOffscreen) { continue }; $br = $w.Current.BoundingRectangle; $a = [double]$br.Width * [double]$br.Height; if ($a -gt $bestA) { $best = $w; $bestA = $a } } catch {} }; if ($best) { return $best }; return $all.Item(0) } $root $zoomCond)   # real meeting window (the one with "Meeting tools"), not a floating video window or a stale one left after a reconnect
        if (-not $zoomWindow) { Log "Focus Mode: Zoom meeting window not found."; return $false }

        $buttonType = [System.Windows.Automation.ControlType]::Button
        $menuItemType = [System.Windows.Automation.ControlType]::MenuItem

        $buttonTypeCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, $buttonType)
        $moreNameCond = New-Object System.Windows.Automation.PropertyCondition($nameProp, "More")
        $moreCond = New-Object System.Windows.Automation.AndCondition($buttonTypeCond, $moreNameCond)
        $moreButton = $zoomWindow.FindFirst($treeScope, $moreCond)

        # Fallback: 'More meeting controls' MenuItem for newer Zoom builds
        if (-not $moreButton) {
            $miMoreTypeCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, $menuItemType)
            $moreMeetingNameCond = New-Object System.Windows.Automation.PropertyCondition($nameProp, "More meeting controls")
            $moreMiCond = New-Object System.Windows.Automation.AndCondition($miMoreTypeCond, $moreMeetingNameCond)
            $moreButton = $zoomWindow.FindFirst($treeScope, $moreMiCond)
        }

        if ($moreButton) {
            try {
                $invokeMore = $moreButton.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern)
                if ($invokeMore) { $invokeMore.Invoke(); Start-Sleep -Milliseconds 200 }
            }
            catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Switch-ZoomFocusMode #1' "Zoom: ignored error in Switch-ZoomFocusMode #1 - $($_.Exception.Message)" 300 } }
        }

        $miTypeCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, $menuItemType)
        $startNameCond = New-Object System.Windows.Automation.PropertyCondition($nameProp, "Start focus mode")
        $stopNameCond = New-Object System.Windows.Automation.PropertyCondition($nameProp, "Stop focus mode")
        $nameAnyCond = New-Object System.Windows.Automation.OrCondition($startNameCond, $stopNameCond)
        $focusCond = New-Object System.Windows.Automation.AndCondition($miTypeCond, $nameAnyCond)

        # Search from root: Zoom opens the submenu in a separate window on some builds
        $focusItem = $null
        $elapsed = 0
        while (-not $focusItem -and $elapsed -lt 1000) {
            $focusItem = $root.FindFirst($treeScope, $focusCond)
            if (-not $focusItem) { Start-Sleep -Milliseconds 100; $elapsed += 100 }
        }
        if (-not $focusItem) { Log "Focus Mode: Start/Stop focus mode menu item not found."; return $false }

        # Position cursor over the item (BoundingRectangle gives physical screen coords)
        try {
            $rect = $focusItem.Current.BoundingRectangle
            if ($rect -and -not $rect.IsEmpty) {
                $cx = [int](($rect.Left + $rect.Right) / 2)
                $cy = [int](($rect.Top + $rect.Bottom) / 2)
                [System.Windows.Forms.Cursor]::Position = [System.Drawing.Point]::new($cx, $cy)
            }
        }
        catch { Log "Focus Mode: could not position cursor on menu item: $_" }

        $targetOn = -not $script:ZoomFocusModeOn

        # Click via mouse_event -- InvokePattern/SetFocus both fail on this menu item
        try {
            Start-Sleep -Milliseconds 50
            Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public class MouseClick {
    [DllImport("user32.dll")]
    public static extern void mouse_event(int dwFlags, int dx, int dy, int dwData, int dwExtraInfo);
}
'@ -ErrorAction SilentlyContinue
            [MouseClick]::mouse_event(0x02, 0, 0, 0, 0)
            [MouseClick]::mouse_event(0x04, 0, 0, 0, 0)
            Log "Focus Mode: clicked '$($focusItem.Current.Name)' via mouse_event."
        }
        catch { Log "Focus Mode: mouse click failed: $_" }

        # Record stop time for cooldown guard
        if (-not $targetOn) { $script:ZoomFocusModeStoppedAt = [DateTime]::Now }

        Update-ZoomFocusButtonVisual $targetOn
        Log "Focus Mode: Status updated to $(if ($targetOn) { 'ON' } else { 'OFF' })"
        return $true
    }
    catch {
        Log "Focus Mode: error toggling focus mode: $_"
        return $false
    }
}

# ---- moved from the main script (v7.0.27p, line 27393): Show-ZoomReminderPopup ----
# ##==========================================================================
# ## [ZOOM-OTHER] Other Zoom functions - Reminder pop-up, audio-activity check and anything else about Zoom.
# ##==========================================================================

function Show-ZoomReminderPopup {
    param([datetime]$meetingStart, [int]$reminderNum = 1)

    $key = $meetingStart.ToString('yyyyMMddHHmm') + "_R$reminderNum"
    if ($script:_ActiveReminders.Contains($key)) {
        $st = $script:_ActiveReminders[$key]
        if ($st -and $st.shown) { return }
    }

    $msg = if ($reminderNum -eq 1) { [string]$script:Cfg.Reminders.Message } else { [string]$script:Cfg.Reminders.Message2 }
    $title = if ($reminderNum -eq 1) { "Zoom Settings Reminder" } else { "Meeting Reminder #2" }
    $frm = New-FlashingReminderForm -title $title -message $msg

    $auto = New-Object System.Windows.Forms.Timer
    $auto.Interval = 20000
    $auto.Tag = @{ form = $frm; key = $key }
    $auto.Add_Tick({
            param($src, $e)
            try {
                $info = $src.Tag
                $frm = $info.form
                if ($frm -and -not $frm.IsDisposed) { $frm.Close() }
                $src.Stop()
            }
            catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-ZoomReminderPopup (auto Tick) #1' "Zoom: ignored error in Show-ZoomReminderPopup (auto Tick) #1 - $($_.Exception.Message)" 300 } }
        })

    $tinfo = $frm.Tag
    $tinfo['key'] = $key
    $tinfo['auto'] = $auto
    $frm.Tag = $tinfo

    try { $frm.Show() | Out-Null } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-ZoomReminderPopup #1' "Zoom: ignored error in Show-ZoomReminderPopup #1 - $($_.Exception.Message)" 300 } }
    $script:_ActiveReminders[$key] = @{ shown = $true; dismissed = $false; form = $frm }
}

# ---- moved from the main script (v7.0.27p, line 29081): Test-ZoomAudioActive ----
# Check if the Zoom In Line mixer input level (pre-fader, via OSC meters) exceeds the Zoom threshold
function Test-ZoomAudioActive {
    try {
        $zoomCh = [int]$script:Cfg.Zoom.ZoomInLine
        $threshDB = [double]$script:Cfg.Zoom.ZoomThresholdDb
        $levelDB = -90.0
        if ($script:XrMeterLevels.Contains($zoomCh)) {
            $levelDB = [double]$script:XrMeterLevels[$zoomCh]
        }
        $audioActive = ($levelDB -gt $threshDB)
        if ($audioActive -ne [bool]$script:_zoomAudioActive) {
            Log ("Zoom Audio: {0} (CH{1} = {2} dB, threshold {3} dB)" -f $(if ($audioActive) { 'DETECTED' } else { 'SILENT' }), $zoomCh, $levelDB.ToString('F1'), $threshDB)
        }
        return $audioActive
    }
    catch { return $false }
}

# ##==========================================================================
# ## [ZOOM-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.0.27p, line 29419): $script:_zoomRaiseBelowThresholdSince ----
$script:_zoomRaiseBelowThresholdSince = $null

# ##==========================================================================
# ## [ZOOM-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.0.27p, line 30084): $script:_zoomMutedThisMeeting ... $script:_zoomFocusToggledThisMeeting (4 items) ----
$script:_zoomMutedThisMeeting = $false
$script:_zoomCameraToggledThisMeeting = $false
$script:_zoomUnmutedThisMeeting = $false
$script:_zoomFocusToggledThisMeeting = $false

# ##==========================================================================
# ## [ZOOM-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.0.27p, line 30090): $script:_waitingRoomAutoAdmitStarted ----
$script:_waitingRoomAutoAdmitStarted = $false   # Zoom Auto-Admit: has the Waiting Room monitor been armed for the current meeting yet?

# ---- moved from the main script (v7.0.27p, line 31692): Test-ZoomInstalled ... Get-ZoomUIAutomationRoot (3 items) ----
# ##==========================================================================
# ## [ZOOM-STATUS] Status read, cold start and buttons - Finding Zoom, the cold-start gate, the status scan (mic / camera / in meeting), the Zoom button icons and the status timer.
# ##==========================================================================

function Test-ZoomInstalled {
    # Check common Zoom installation paths
    $zoomPaths = @(
        "${env:ProgramFiles}\Zoom\bin\Zoom.exe",
        "${env:ProgramFiles(x86)}\Zoom\bin\Zoom.exe",
        "${env:LOCALAPPDATA}\Zoom\bin\Zoom.exe",
        "${env:APPDATA}\Zoom\bin\Zoom.exe"
    )
    
    foreach ($path in $zoomPaths) {
        if (Test-Path $path) {
            return $path
        }
    }
    
    # Check if zoom is in PATH
    try {
        $zoomInPath = Get-Command "Zoom.exe" -ErrorAction SilentlyContinue
        if ($zoomInPath) {
            return $zoomInPath.Source
        }
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Test-ZoomInstalled #1' "Zoom: ignored error in Test-ZoomInstalled #1 - $($_.Exception.Message)" 300 } }
    
    return $null
}

function Start-ZoomProcess {
    $zoomPath = Test-ZoomInstalled
    if (-not $zoomPath) {
        [System.Windows.Forms.MessageBox]::Show(
            $script:form,
            "Zoom Workplace is not installed or not found in common locations.",
            "Zoom Not Found",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        ) | Out-Null
        return $false
    }
    
    try {
        # Check if Zoom is already running
        $zoomProcess = Get-Process "Zoom" -ErrorAction SilentlyContinue
        if ($zoomProcess) {
            Log "Zoom is already running"
            return $true
        }
        
        Log "Starting Zoom Workplace..."
        Start-Process -FilePath $zoomPath -WindowStyle Normal
        
        # Wait a moment for Zoom to start
        $timeout = 10 # seconds
        $elapsed = 0
        while ($elapsed -lt $timeout) {
            Wait-UiPumped 1000
            $elapsed++
            $zoomProcess = Get-Process "Zoom" -ErrorAction SilentlyContinue
            if ($zoomProcess) {
                Log "Zoom started successfully"
                Wait-UiPumped 2000  # Give it time to fully initialize
                return $true
            }
        }
        
        Log "Zoom failed to start within $timeout seconds"
        return $false
    }
    catch {
        Log "Failed to start Zoom: $_"
        [System.Windows.Forms.MessageBox]::Show(
            $script:form,
            "Failed to start Zoom Workplace: $_",
            "Error",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        ) | Out-Null
        return $false
    }
}

# ========== ZOOM UI AUTOMATION FOR STATUS MONITORING ==========

function Get-ZoomUIAutomationRoot {
    # Check if UI Automation assemblies are available
    if (-not $script:UIAutomationAvailable) {
        return $null
    }

    # Use cached result if we've already tested and know it's not working
    if ($script:UIAutomationTested -and -not $script:UIAutomationWorking) {
        return $null
    }

    try {
        if (-not $script:UIAutomationTested) {
            $script:UIAutomationTested = $true
            Log "Testing .NET UI Automation root element access..."
        }

        # Use managed UIAutomation: System.Windows.Automation
        $root = [System.Windows.Automation.AutomationElement]::RootElement

        if (-not $script:UIAutomationWorking) {
            $script:UIAutomationWorking = $true
            Log "UI Automation (.NET) is working - Zoom status monitoring enabled"
            try { Update-ZoomStatusTooltips } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Get-ZoomUIAutomationRoot #1' "Zoom: ignored error in Get-ZoomUIAutomationRoot #1 - $($_.Exception.Message)" 300 } }
        }

        return $root
    }
    catch {
        if (-not $script:UIAutomationTested) {
            Log "UI Automation (.NET) not available: $_ - Zoom status monitoring disabled"
            $script:UIAutomationWorking = $false
            $script:UIAutomationTested = $true
        }
        return $null
    }
}

# ##==========================================================================
# ## [ZOOM-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.0.27p, line 31815): $script:_zoomHealthEvents ... Start-ZoomJoinOrRefresh (42 items) ----
$script:_zoomHealthEvents = New-Object System.Collections.Generic.List[object]
$script:_zoomHealthWarn = $false
$script:_zoomHealthLastSlow = [DateTime]::MinValue
$script:_zoomLastPollMic = $null
# A mic change within this many seconds after the app itself pressed Alt+A / Alt+V (Auto Toggle, the mic button, the key re-send) is the
# expected result of that key, not Zoom misbehaving, so it is not counted as a "flip".
$script:_zoomMicExplainedSec = 30
$script:_zoomLastKeySentAt = [DateTime]::MinValue

# ##==========================================================================
# ## [ZOOM-PACING] Scan pacing, load and health (continued)
# ##==========================================================================

function Test-ZoomMicChangeExplained {
    try {
        $last = $script:_zoomLastKeySentAt
        if ($script:_lastManualToggleTime -and $script:_lastManualToggleTime -gt $last) { $last = $script:_lastManualToggleTime }
        return (((Get-Date) - $last).TotalSeconds -le [double]$script:_zoomMicExplainedSec)
    }
    catch { return $false }
}
function Add-ZoomHealthEvent([string]$kind) {
    try {
        $now = Get-Date
        if ($kind -eq 'slow') {
            # one slow-scan event per 10 s at most (the same long scan is seen on several ticks)
            if (($now - $script:_zoomHealthLastSlow).TotalSeconds -lt 10) { return }
            $script:_zoomHealthLastSlow = $now
        }
        [void]$script:_zoomHealthEvents.Add([pscustomobject]@{ At = $now; Kind = $kind })
        [void](Get-ZoomHealthWarn)
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Add-ZoomHealthEvent #1' "Zoom: ignored error in Add-ZoomHealthEvent #1 - $($_.Exception.Message)" 300 } }
}

function Get-ZoomHealthWarn {
    # Warn when, within the last 2 minutes, Zoom status scans were very slow 3+ times or the mic status flipped 4+ times.
    # Not evaluated during the first 90 s after the app starts (Zoom and the app are both busy then).
    try {
        $now = Get-Date
        for ($i = $script:_zoomHealthEvents.Count - 1; $i -ge 0; $i--) {
            if (($now - $script:_zoomHealthEvents[$i].At).TotalSeconds -gt 120) { $script:_zoomHealthEvents.RemoveAt($i) }
        }
        $slow = @($script:_zoomHealthEvents | Where-Object { $_.Kind -eq 'slow' }).Count
        $flap = @($script:_zoomHealthEvents | Where-Object { $_.Kind -eq 'flap' }).Count
        $warn = ((($now - $script:_zoomHealthStart).TotalSeconds -gt 90) -and ($slow -ge 3 -or $flap -ge 4))
        if ($warn -and -not $script:_zoomHealthWarn) { Log "Zoom health: Zoom looks unresponsive (slow scans=$slow, mic status flips=$flap in the last 2 min) - restarting Zoom usually fixes it" }
        elseif (-not $warn -and $script:_zoomHealthWarn) {
            Log 'Zoom health: Zoom is responding normally again'
            # The 2-minute scan pause started by clicking the warning was to let Zoom recover: it has, so the scans start again now.
            if ($script:_zoomManualPauseUntil -and $now -lt $script:_zoomManualPauseUntil) {
                $script:_zoomManualPauseUntil = $null
                $script:_zoomInputBusyUntil = $null
                Log 'Zoom health: background Zoom scans resumed (the pause ended early, Zoom is responding normally again)'
            }
        }
        $script:_zoomHealthWarn = $warn
        return $warn
    }
    catch { return $false }
}

# Runs the Zoom participant status read in an STA background runspace so the UI thread never freezes.
# Reuses the persistent $script:_zoomStatusRS runspace (created in Start-ZoomStatusMonitoring) so
# UIAutomation assemblies are loaded only once — eliminating per-call startup overhead.
# On completion the 200ms polling timer calls Update-ZoomStatusIcons on the UI thread.
# (The "blind app" check and the automatic restart that used to be here were removed in v7.0.27p: the Zoom helper reads Zoom in a process of its
# own and recreates its connection or is restarted when it sees an empty window - see the v7.0.27c notes.)
$script:_zoomAltUSent = $false
# ##==========================================================================
# ## [ZOOM-KEYS] Mic, camera and mute keys (continued)
# ##==========================================================================

# Zoom's own shortcut for the Participants panel (Alt+U): needs no reading of Zoom, used when the helper finds no Participants button. It toggles, so it is sent once.
function Send-ZoomParticipantsKey {
    try {
        if ($script:_zoomAltUSent) { return }
        $script:_zoomAltUSent = $true
        if (Set-ZoomWindowFocus) {
            Suspend-ZoomScans 8
            [System.Windows.Forms.SendKeys]::Send('%u')
            Log 'Zoom: Alt+U sent to open the Participants panel (no Participants button was found)'
        }
        else { Log 'Zoom: Alt+U not sent - the Zoom meeting window could not be activated' }
    }
    catch { Log "Zoom Alt+U error: $_" }
}
# ##==========================================================================
# ## [ZOOM-STATUS] Status read, cold start and buttons (continued)
# ##==========================================================================

# Starts a short-lived process that reads Zoom's meeting windows; it writes ELEMENTS=<most elements in any 'Zoom Meeting' window> and JOIN=<1 when a Join button is shown in a Zoom window>.
# Used by the cold start gate (see Start-ZoomColdGate).
function New-ZoomProbe([switch]$Diag, [switch]$Visible) {
    $code = @'
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$diag = 0
$outFile = ''
$root = [Windows.Automation.AutomationElement]::RootElement
$ids = @(Get-Process -Name Zoom -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
$tp = [Windows.Automation.AutomationElement]::ControlTypeProperty
$np = [Windows.Automation.AutomationElement]::NameProperty
$cJoin = New-Object Windows.Automation.AndCondition((New-Object Windows.Automation.PropertyCondition($tp, [Windows.Automation.ControlType]::Button)), (New-Object Windows.Automation.PropertyCondition($np, 'Join')))
$cTools = New-Object Windows.Automation.PropertyCondition($np, 'Meeting tools')
$best = 0; $join = 0; $nWin = 0
$wins = New-Object System.Collections.Generic.List[string]
foreach ($w in $root.FindAll('Children', [Windows.Automation.Condition]::TrueCondition)) {
    try {
        if ($ids -notcontains $w.Current.ProcessId) { continue }
        if ($w.Current.Name -eq 'Zoom Meeting') {
            $nWin++
            $n = $w.FindAll('Subtree', [Windows.Automation.Condition]::TrueCondition).Count; if ($n -gt $best) { $best = $n }
            if ($diag) {
                $h = '?'; try { $h = '0x{0:X}' -f [int]$w.Current.NativeWindowHandle } catch {}
                $tl = [int]([bool]$w.FindFirst('Descendants', $cTools)); $of = [int][bool]$w.Current.IsOffscreen; $r = $w.Current.BoundingRectangle
                $wins.Add("hwnd=$h elements=$n tools=$tl offscreen=$of size=$([int]$r.Width)x$([int]$r.Height)")
            }
        }
        elseif ($diag) { $wins.Add("other='$($w.Current.Name)'") }
        if ($w.Current.Name -ne 'Zoom Workplace' -and $w.FindFirst('Subtree', $cJoin)) { $join = 1 }
    } catch {}
}
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add("ELEMENTS=$best"); $lines.Add("WINDOWS=$nWin"); $lines.Add("JOIN=$join")
if ($diag) { $lines.Add('WIN=' + ($wins -join ' ; ')) }
if ($outFile) { [IO.File]::WriteAllLines($outFile, $lines) } else { $lines }
'@
    if ($Diag) { $code = $code.Replace('$diag = 0', '$diag = 1') }
    $exe = Join-Path $PSHOME 'pwsh.exe'
    if (-not (Test-Path $exe)) { $exe = Join-Path $PSHOME 'powershell.exe' }
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("jwl_zoomprobe_{0}.txt" -f [guid]::NewGuid().ToString('N'))
    if ($Visible) {
        # Comparison helper: a minimized window and no redirected output (it writes its result to the file itself)
        $code = $code.Replace("`$outFile = ''", "`$outFile = '" + $tmp.Replace("'", "''") + "'")
        $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($code))
        $p = Start-Process -FilePath $exe -ArgumentList @('-NoProfile', '-NonInteractive', '-STA', '-EncodedCommand', $enc) -WindowStyle Minimized -PassThru
    }
    else {
        $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($code))
        $p = Start-Process -FilePath $exe -ArgumentList @('-NoProfile', '-NonInteractive', '-STA', '-EncodedCommand', $enc) -WindowStyle Hidden -RedirectStandardOutput $tmp -PassThru
    }
    return @{ Proc = $p; File = $tmp; StartedAt = Get-Date }
}
# Result of a finished probe: @{ Elements; WinCount; Join; Windows }, or $null when it gave no answer. The output file is removed.
function Read-ZoomProbe($File) {
    $r = $null
    try {
        $txt = Get-Content -LiteralPath $File -Raw -ErrorAction Stop
        if ($txt -match 'ELEMENTS=(\d+)') { $r = @{ Elements = [int]$Matches[1]; WinCount = $(if ($txt -match 'WINDOWS=(\d+)') { [int]$Matches[1] } else { -1 }); Join = ($txt -match 'JOIN=1'); Windows = $(if ($txt -match '(?m)^WIN=(.*)$') { $Matches[1].Trim() } else { '' }) } }
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Read-ZoomProbe #1' "Zoom: ignored error in Read-ZoomProbe #1 - $($_.Exception.Message)" 300 } }
    try { Remove-Item -LiteralPath $File -Force -ErrorAction SilentlyContinue } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Read-ZoomProbe #2' "Zoom: ignored error in Read-ZoomProbe #2 - $($_.Exception.Message)" 300 } }
    return $r
}
# Cold Zoom start gate (see $script:_zoomColdGate): started when the app launches Zoom itself. A helper process looks every 3 s; when it sees the
# meeting window loaded (>= 60 elements) the gate opens; it also opens when a meeting window has existed for 10 s. When it sees a Join dialog the Join-button
# search is released (it must click it). After 30 s the gate opens anyway, so nothing stays held back for long.
function Start-ZoomColdGate {
    $g = $script:_zoomColdGate
    $g.Active = $true; $g.Since = Get-Date; $g.Proc = $null; $g.JoinSeen = $false; $g.LoadedAt = $null; $g.LoadedElements = 0; $g.MeetingSeenAt = $null
    try { if ($g.Timer) { $g.Timer.Stop(); $g.Timer.Dispose() } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomColdGate #1' "Zoom: ignored error in Start-ZoomColdGate #1 - $($_.Exception.Message)" 300 } }
    $g.Timer = New-Object System.Windows.Forms.Timer
    $g.Timer.Interval = 3000
    $g.Timer.Add_Tick({ Step-ZoomColdGate })
    $g.Timer.Start()
    Log 'Zoom Join: Zoom was started by the app - no Zoom scan, Auto Polls or Join search touches it until its meeting window has loaded (max 30 s)'
}
function Stop-ZoomColdGate([string]$Why) {
    $g = $script:_zoomColdGate
    $g.Active = $false
    try { if ($g.Timer) { $g.Timer.Stop(); $g.Timer.Dispose() } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-ZoomColdGate #1' "Zoom: ignored error in Stop-ZoomColdGate #1 - $($_.Exception.Message)" 300 } }
    $g.Timer = $null
    try { if ($g.Proc -and -not $g.Proc.HasExited) { $g.Proc.Kill() } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-ZoomColdGate #2' "Zoom: ignored error in Stop-ZoomColdGate #2 - $($_.Exception.Message)" 300 } }
    $g.Proc = $null
    try { if ($script:_autoJoinShared) { $script:_autoJoinShared.Hold = $false } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-ZoomColdGate #3' "Zoom: ignored error in Stop-ZoomColdGate #3 - $($_.Exception.Message)" 300 } }
    Log "Zoom Join: Zoom scans released - $Why"
}
function Step-ZoomColdGate {
    try {
        $g = $script:_zoomColdGate
        if (-not $g.Active) { return }
        if ($script:ShuttingDown -or $script:_zoomScansStopped) { Stop-ZoomColdGate 'app closing'; return }
        $secs = [int]((Get-Date) - $g.Since).TotalSeconds
        if ($g.Proc) {
            if (-not $g.Proc.HasExited) {
                if (((Get-Date) - $g.StartedAt).TotalSeconds -gt 30) { try { $g.Proc.Kill() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Step-ZoomColdGate #1' "Zoom: ignored error in Step-ZoomColdGate #1 - $($_.Exception.Message)" 300 } }; $g.Proc = $null }
            }
            else {
                $pr = Read-ZoomProbe $g.File
                $g.Proc = $null
                if ($pr) {
                    Log "Zoom cold-start check: $secs s after Zoom was started - $($pr.WinCount) meeting window(s), most elements in one: $($pr.Elements)$(if ($pr.Join) { ', a Join dialog is showing' })"
                    if ($pr.WinCount -ge 1 -and -not $g.MeetingSeenAt) { $g.MeetingSeenAt = Get-Date }
                    if ($pr.Elements -ge 60) { $g.LoadedAt = Get-Date; $g.LoadedElements = [int]$pr.Elements; Stop-ZoomColdGate "Zoom's meeting window has loaded ($($pr.Elements) elements) after $secs s"; return }
                    if ($pr.Join -and -not $g.JoinSeen) {
                        $g.JoinSeen = $true
                        try { if ($script:_autoJoinShared) { $script:_autoJoinShared.Hold = $false } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Step-ZoomColdGate #2' "Zoom: ignored error in Step-ZoomColdGate #2 - $($_.Exception.Message)" 300 } }
                        Log "Zoom Join: a Join dialog is showing after $secs s - the Join search may click it (scans stay held back)"
                    }
                    # A meeting window that has existed for 10 s without loading further is not going to: waiting longer only delays everything
                    if ($g.MeetingSeenAt -and ((Get-Date) - $g.MeetingSeenAt).TotalSeconds -ge 10) { Stop-ZoomColdGate "a meeting window has existed for 10 s ($($pr.Elements) elements) - not waiting for more"; return }
                }
                else { Log "Zoom cold-start check: $secs s after Zoom was started - the helper gave no answer" }
            }
        }
        if ($secs -ge 30) { Stop-ZoomColdGate "no loaded meeting window after 30 s - released anyway"; return }
        if (-not $g.Proc) {
            $pr = New-ZoomProbe
            $g.Proc = $pr.Proc; $g.File = $pr.File; $g.StartedAt = $pr.StartedAt
        }
    }
    catch { Write-ThrottledLog 'ZoomColdGateErr' "Zoom cold-start gate error: $_" 60 }
}

function Start-ZoomStatusRunspace {
    param([switch]$Force)   # -Force: a check the user or the join sequence asked for; it skips the pause after a long scan (see Get-ZoomStatusPauseMs)
    # Keep every background Zoom scan off while the Settings dialog is being built or is open: they all compete
    # with the UI thread (and with each other) for the same slow Zoom window, which made Settings take a minute.
    if ($script:_settingsDialogBusy -or (Test-ZoomInputBusy)) { return }
    # Guard: skip if a read is already in flight. If it's been stuck too long (the root
    # Desktop Subtree FindFirst can hang, same as the Waiting Room scan sometimes does),
    # force-close the runspace so future ticks aren't silently swallowed by this guard forever.
    if ($script:_statusAsyncResult -and -not $script:_statusAsyncResult.IsCompleted) {
        $elapsedMs = if ($script:_statusScanStartedAt) { ((Get-Date) - $script:_statusScanStartedAt).TotalMilliseconds } else { 0 }
        # A full pane search can take a minute while Zoom is busy: abandon a scan only when it is stuck far beyond that
        if ($elapsedMs -lt 60000) {
            if ($elapsedMs -ge 7000) { Add-ZoomHealthEvent 'slow' }
            Write-ThrottledLog 'ZoomStatusInFlight' "Zoom status scan: previous scan still running (${elapsedMs}ms) - skipping this tick | now in step '$($script:_statusShared.Step)' | steps: $($script:_statusShared.Timing)" 10
            return
        }
        Add-ZoomHealthEvent 'slow'
        Log "Zoom status scan: previous scan stuck for ${elapsedMs}ms - closing the runspace to force-kill it | now in step '$($script:_statusShared.Step)' | steps: $($script:_statusShared.Timing)"
        Register-ZoomScanLoad 'Status' 'kill'
        Suspend-ZoomScans 15   # Zoom may still be answering the abandoned request: leave it alone for a moment
        Stop-RunspaceAsync $script:_statusPS $script:_zoomStatusRS
        $script:_zoomStatusRS = $null
        $script:_statusPS = $null
        $script:_statusAsyncResult = $null
        if ($script:_statusPollTimer -and -not $script:_statusPollTimer.IsDisposed) {
            try { $script:_statusPollTimer.Stop(); $script:_statusPollTimer.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomStatusRunspace #1' "Zoom: ignored error in Start-ZoomStatusRunspace #1 - $($_.Exception.Message)" 300 } }
            $script:_statusPollTimer = $null
        }
        # No new scan right away (the next ticks are held back by Suspend-ZoomScans)
        return
    }

    # The scan before this one took long and did not find the user: wait (see Get-ZoomStatusPauseMs). Checks the user asked for skip this.
    if (-not $Force -and $script:_statusNextAt -and (Get-Date) -lt $script:_statusNextAt) {
        Register-ZoomScanLoad 'Status' 'paced'
        return
    }

    if (-not $script:UIAutomationAvailable) { return }
    $dn = $script:Cfg.Zoom.JoinDisplayName
    if ([string]::IsNullOrWhiteSpace($dn)) { return }

    # Quick pre-check: if Zoom isn't running at all, handle immediately on UI thread (no heavy work)
    $zp = Get-Process 'Zoom' -ErrorAction SilentlyContinue
    if (-not $zp) {
        if ($script:ZoomParticipantFound) {
            Log 'Refresh-ZoomStatus: Zoom is not running (clearing status)'
            Update-ZoomStatusIcons @{ Found = $false }
        }
        return
    }

    # one shared object for the whole session: it also carries the Zoom tile found by the last scan (fast path)
    if (-not $script:_statusShared) { $script:_statusShared = [hashtable]::Synchronized(@{ Step = 'queued'; Timing = ''; Pane = $null; List = $null; ListTriedAt = [long]0; DeepAt = [long]0 }) }
    $script:_statusShared.Step = 'queued'; $script:_statusShared.Timing = ''
    # Past the busy start of a live meeting, once the user was found before: no desktop-wide fallback search (the most expensive step)
    $script:_statusShared.SkipDeep = [bool]($script:_statusLastFoundAt -and (Get-ZoomStatusMeetingMinute) -ge [int]$script:_statusSchedule.BackoffFromMinute)
    $statusScript = {
        param([string]$DisplayName, $Sh)
        # Diagnostics: which step is running and when each step began (ms since the scan started), read by the UI thread
        $swScan = [System.Diagnostics.Stopwatch]::StartNew()
        $mark = { param([string]$n) try { $Sh.Step = $n; $Sh.Timing = "$($Sh.Timing)$n@$($swScan.ElapsedMilliseconds) " } catch {} }
        try {
            & $mark 'init'
            Add-Type -AssemblyName UIAutomationClient -ErrorAction SilentlyContinue
            Add-Type -AssemblyName UIAutomationTypes  -ErrorAction SilentlyContinue

            # --- helpers: the user's own Participants-list row (works as host, co-host or participant) and the shared parsing ---
            # A row reads "<name>, (Host, me), Computer audio muted, Video on, Press tab for more options": "(me)" marks the user's own row
            # whatever the role ("(Host, me)", "(Co-host, me)", "(me)"). Only rows that look like participant rows count.
            $partRowRx = '(?i)(computer|phone|telephone|dial[- ]?in) audio|audio (muted|unmuted|on|off)|video (on|off)|no video|press tab for more options'
            $meMarkRx = '\((?:[^)]*,\s*)?me\)'
            # Index of the user's row in $Names: a row with the "(me)" mark first, else a row that contains the display name; -1 when none
            $pickOwnRow = {
                param($Names, [string]$DisplayName)
                $byName = -1
                for ($i = 0; $i -lt $Names.Count; $i++) {
                    $n = [string]$Names[$i]
                    if ([string]::IsNullOrWhiteSpace($n) -or $n -notmatch $partRowRx) { continue }
                    if ($n -match $meMarkRx) { return $i }
                    if ($byName -lt 0 -and $n -like "*$DisplayName*") { $byName = $i }
                }
                return $byName
            }
            # Mic and camera from a tile or row name (the same words in both)
            $parseStatus = {
                param([string]$Name)
                $mic = $null
                if ($Name -like '*unmuted*') { $mic = $true }
                elseif ($Name -like '*muted*') { $mic = $false }
                return @{ MicOn = $mic; CameraOn = (-not ($Name -like '*Video off*')) }
            }
            # $true when at least $GapSec seconds passed since $LastTicks (0 = never done)
            $gapPassed = {
                param([long]$LastTicks, [long]$NowTicks, [int]$GapSec)
                return (($LastTicks -le 0) -or (($NowTicks - $LastTicks) -ge ([long]$GapSec * 10000000)))
            }
            $hNameProp = [System.Windows.Automation.AutomationElement]::NameProperty
            $hListItem = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::ListItem)
            # The user's row name from a remembered Participants list (direct rows only, about half a second); $null when the list no longer answers
            $readOwnRow = {
                param($ListEl, [string]$DisplayName)
                $act = $null
                try {
                    $cr = New-Object System.Windows.Automation.CacheRequest
                    $cr.Add($hNameProp)
                    $act = $cr.Activate()
                    $rows = $ListEl.FindAll([System.Windows.Automation.TreeScope]::Children, $hListItem)
                    if (-not $rows -or $rows.Count -eq 0) { return $null }
                    $rowNames = New-Object System.Collections.Generic.List[string]
                    for ($i = 0; $i -lt $rows.Count; $i++) { $nm = ''; try { $nm = $rows.Item($i).Cached.Name } catch {}; $rowNames.Add($nm) }
                    $ix = & $pickOwnRow $rowNames $DisplayName
                    if ($ix -ge 0) { return $rowNames[$ix] }
                    return $null
                }
                catch { return $null }
                finally { if ($act) { try { $act.Dispose() } catch {} } }
            }
            # Searches the meeting windows for the Participants list holding the user's row. Returns @{ Row; List } (List only when its direct
            # rows can be read again, so the next scans can use $readOwnRow), or $null.
            $discoverList = {
                param($Wins, [string]$DisplayName)
                foreach ($zw in $Wins) {
                    $items = $null
                    $act = $null
                    try {
                        $cr = New-Object System.Windows.Automation.CacheRequest
                        $cr.Add($hNameProp)
                        $act = $cr.Activate()
                        $items = $zw.FindAll([System.Windows.Automation.TreeScope]::Subtree, $hListItem)
                    }
                    catch { $items = $null }
                    finally { if ($act) { try { $act.Dispose() } catch {} } }
                    if (-not $items -or $items.Count -eq 0) { continue }
                    $allNames = New-Object System.Collections.Generic.List[string]
                    for ($i = 0; $i -lt $items.Count; $i++) { $nm = ''; try { $nm = $items.Item($i).Cached.Name } catch {}; $allNames.Add($nm) }
                    $ix = & $pickOwnRow $allNames $DisplayName
                    if ($ix -lt 0) { continue }
                    $parent = $null
                    try { $parent = [System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($items.Item($ix)) } catch {}
                    $keep = $null
                    if ($parent -and (& $readOwnRow $parent $DisplayName)) { $keep = $parent }
                    return @{ Row = $allNames[$ix]; List = $keep }
                }
                return $null
            }
            $rowName = $null
            $fullSearched = $false
            & $mark 'find-window'
            # Fast path: the full pane search walks Zoom's whole window tree (6-10 s). Re-read the tile found last time instead;
            # only when it is gone (rejoin, layout change) the full search below runs again.
            $participantPane = $null
            $via = ''
            $cp = $Sh.Pane
            if ($cp) {
                $staleWhy = ''
                # Zoom briefly shows a plain 'Video content' name on the same pane (seen while the window is minimized or redrawing):
                # look again a few times before treating the remembered tile as lost (a full search costs 10+ s).
                # With a remembered Participants list as the cheap fallback below, one look is enough.
                $maxLooks = if ($Sh.List) { 1 } else { 4 }
                for ($ct = 0; $ct -lt $maxLooks -and -not $participantPane; $ct++) {
                    if ($ct -gt 0) { Start-Sleep -Milliseconds 400 }
                    try {
                        $cn = [string]$cp.Current.Name
                        if ($cn -like "*$DisplayName*") { $participantPane = $cp; $via = 'cached' } else { $staleWhy = "name='$($cn.Substring(0, [Math]::Min(40, $cn.Length)))'" }
                    }
                    catch { $staleWhy = "error: $($_.Exception.Message)"; break }
                }
                if (-not $participantPane) { $Sh.Pane = $null }
                & $mark $(if ($participantPane) { "cached-tile-ok(try $($ct))" } else { "cached-tile-stale($staleWhy)" })
            }
            # The tile is gone (another participant's name sits on it when they speak, or it is not shown): read the user's own row in the
            # remembered Participants list instead, a direct read of its rows. This also works when the user is co-host rather than host.
            if (-not $participantPane -and $Sh.List) {
                & $mark 'list-cached'
                $rowName = & $readOwnRow $Sh.List $DisplayName
                if ($rowName) { & $mark 'list-row-ok' } else { $Sh.List = $null; & $mark 'list-stale' }
            }
            if (-not $participantPane -and -not $rowName) {
                $fullSearched = $true
                $root = [System.Windows.Automation.AutomationElement]::RootElement
                $treeScopeSubtree = [System.Windows.Automation.TreeScope]::Subtree
                $typeProp = [System.Windows.Automation.AutomationElement]::ControlTypeProperty
                $nameProp = [System.Windows.Automation.AutomationElement]::NameProperty
                $windowType = [System.Windows.Automation.ControlType]::Window
                $paneType = [System.Windows.Automation.ControlType]::Pane

                $nCond = New-Object System.Windows.Automation.PropertyCondition($nameProp, 'Zoom Meeting')
                $tCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, $windowType)
                $zCond = New-Object System.Windows.Automation.AndCondition($nCond, $tCond)
                # Top-level windows are direct children of the Desktop root - Children scope finds it just
                # as reliably as Subtree but without descending into every other open window's full UI tree
                # (that full-system walk was the real cause of this scan sometimes taking 20-30s+/getting "stuck").
                $zoomWin = (& { param($r, $c) $all = $r.FindAll([System.Windows.Automation.TreeScope]::Children, $c); if (-not $all -or $all.Count -eq 0) { return $null }; if ($all.Count -eq 1) { return $all.Item(0) }; $mt = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'Meeting tools'); $best = $null; $bestA = -1.0; for ($i = 0; $i -lt $all.Count; $i++) { $w = $all.Item($i); try { if ($w.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $mt)) { return $w }; if ($w.Current.IsOffscreen) { continue }; $br = $w.Current.BoundingRectangle; $a = [double]$br.Width * [double]$br.Height; if ($a -gt $bestA) { $best = $w; $bestA = $a } } catch {} }; if ($best) { return $best }; return $all.Item(0) } $root $zCond)   # real meeting window (the one with "Meeting tools"), not a floating video window or a stale one left after a reconnect
                if (-not $zoomWin) { return @{ Found = $false; Reason = 'no_window' } }

                # Your own video tile ("Michel von Papen (Host, me) ...") can be in ANY of Zoom's meeting windows - e.g. the small
                # floating video window, while the main window shows the active speaker. Search the chosen window first, then the others.
                $winList = New-Object System.Collections.Generic.List[object]
                $winList.Add($zoomWin)
                & $mark 'list-windows'
                try {
                    $allMeet = $root.FindAll([System.Windows.Automation.TreeScope]::Children, $zCond)
                    for ($wi = 0; $wi -lt $allMeet.Count; $wi++) {
                        $wx = $allMeet.Item($wi)
                        if (-not [System.Windows.Automation.Automation]::Compare($wx, $zoomWin)) { $winList.Add($wx) }
                    }
                }
                catch {}

                $paneCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, $paneType)
                $participantPane = $null
                $anyPanes = $false
                & $mark 'pane-search'
                foreach ($zw in $winList) {
                    $candidates = $null
                    # Names are fetched together with the panes (one cross-process call) instead of one call per pane
                    $cacheAct = $null
                    try {
                        $cacheReq = New-Object System.Windows.Automation.CacheRequest
                        $cacheReq.Add([System.Windows.Automation.AutomationElement]::NameProperty)
                        $cacheAct = $cacheReq.Activate()
                    }
                    catch { $cacheAct = $null }
                    try { $candidates = $zw.FindAll($treeScopeSubtree, $paneCond) } catch {}
                    finally { if ($cacheAct) { try { $cacheAct.Dispose() } catch {} } }
                    & $mark "panes-found($(if ($candidates) { $candidates.Count } else { 0 }))"
                    if (-not $candidates -or $candidates.Count -eq 0) { continue }
                    $anyPanes = $true
                    for ($i = 0; $i -lt $candidates.Count; $i++) {
                        $el = $candidates.Item($i)
                        $name = ''
                        try { $name = $el.Cached.Name } catch { try { $name = $el.Current.Name } catch {} }
                        if (-not [string]::IsNullOrWhiteSpace($name) -and $name -like "*$DisplayName*") {
                            $participantPane = $el; break
                        }
                    }
                    if ($participantPane) { break }
                }
            }
            $via = ''
            $nowTicks = [DateTime]::UtcNow.Ticks
            if ($fullSearched -and $participantPane -and -not $Sh.List -and (& $gapPassed $Sh.ListTriedAt $nowTicks 120)) {
                # Found the tile the slow way: also learn where the Participants list is, so the next time the tile is lost (every few
                # minutes while others speak) the user's row is read in half a second instead of searching the whole window again
                $Sh.ListTriedAt = $nowTicks
                & $mark 'list-warmup'
                try { $dl = & $discoverList $winList $DisplayName; if ($dl -and $dl.List) { $Sh.List = $dl.List; & $mark 'list-learned' } } catch { $Sh.List = $null }
            }
            elseif ($fullSearched -and -not $participantPane -and (& $gapPassed $Sh.ListTriedAt $nowTicks 60)) {
                # No tile anywhere: the Participants list may still show the user's row
                $Sh.ListTriedAt = $nowTicks
                & $mark 'list-search'
                $dl = $null
                try { $dl = & $discoverList $winList $DisplayName } catch { $dl = $null }
                if ($dl) { $rowName = $dl.Row; if ($dl.List) { $Sh.List = $dl.List } }
            }
            # The desktop-wide search below (and the element count after it) is only for a window frame that looks empty after a restart:
            # once it has run, it is not repeated for 60 s, so a lost tile no longer costs three full window searches in every scan
            $deepRan = $false
            if (-not $participantPane -and -not $rowName) {
                if (-not $Sh.SkipDeep -and (& $gapPassed $Sh.DeepAt $nowTicks 60)) {
                    $deepRan = $true
                    $Sh.DeepAt = $nowTicks
                    & $mark 'desktop-fallback'
                    # v6.1.13's exact method as a fallback: find the meeting window with a full desktop-tree search (Subtree, not
                    # top-level Children) and look for the tile there. A restarted v7 sometimes only got Zoom's empty window frame
                    # from its own search while v6.1.13, started at the same moment, read everything.
                    try {
                        $v6Win = $root.FindFirst($treeScopeSubtree, $zCond)
                        if ($v6Win) {
                            $v6Panes = $v6Win.FindAll($treeScopeSubtree, (New-Object System.Windows.Automation.PropertyCondition($typeProp, $paneType)))
                            for ($i = 0; $i -lt $v6Panes.Count; $i++) {
                                $name = ''
                                try { $name = $v6Panes.Item($i).Current.Name } catch {}
                                if (-not [string]::IsNullOrWhiteSpace($name) -and $name -like "*$DisplayName*") { $participantPane = $v6Panes.Item($i); $via = 'v6'; break }
                            }
                        }
                    }
                    catch { $participantPane = $null }
                }
                else { & $mark 'deep-skipped' }
            }
            if (-not $participantPane -and -not $rowName) {
                $elCount = -1
                if ($deepRan) {
                    & $mark 'count-elements'
                    try { $elCount = $zoomWin.FindAll($treeScopeSubtree, [System.Windows.Automation.Condition]::TrueCondition).Count } catch { $elCount = -1 }
                }
                # Unreadable = the window shows (almost) nothing, e.g. Zoom hid its toolbar; $null = not known (element count skipped).
                # A window with many elements but no tile or row of the user is a different case: Zoom's layout does not show the user.
                $unreadable = $null
                if (-not $anyPanes) { $unreadable = $true }
                elseif ($elCount -ge 0) { $unreadable = ($elCount -lt 60) }
                $elText = if ($elCount -ge 0) { "$elCount elements" } else { 'element count skipped' }
                if (-not $anyPanes) { return @{ Found = $false; Reason = "no_panes, $($winList.Count) meeting window(s), $elText"; WindowExists = $true; Unreadable = $unreadable } }
                return @{ Found = $false; Reason = "no_participant, $($winList.Count) meeting window(s), $elText"; WindowExists = $true; Unreadable = $unreadable }
            }

            $nameProp2 = ''
            if ($rowName) {
                $nameProp2 = $rowName
                $via = 'list'
                & $mark 'read-row'
            }
            else {
                $Sh.Pane = $participantPane
                & $mark 'read-name'
                try { $nameProp2 = $participantPane.Current.Name } catch { $nameProp2 = '' }
            }
            if ([string]::IsNullOrWhiteSpace($nameProp2)) { return @{ Found = $false; Reason = 'empty_name'; WindowExists = $true } }

            $st = & $parseStatus $nameProp2

            return @{
                Found      = $true
                MicOn      = $st.MicOn
                CameraOn   = $st.CameraOn
                StatusText = $nameProp2
                Via        = $via
            }
        }
        catch { return @{ Found = $false; Reason = "error:$_" } }
    }

    # Reuse the persistent runspace — no CreateRunspace/Open/assembly-load overhead per call
    $rs = $script:_zoomStatusRS
    if (-not $rs -or $rs.RunspaceStateInfo.State -ne 'Opened') {
        # Fallback: create a one-shot runspace if persistent one isn't ready yet
        $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
        $rs.ApartmentState = 'STA'
        $rs.ThreadOptions = 'ReuseThread'
        $rs.Open()
        $script:_statusRunspace = $rs  # mark as disposable
    }
    else {
        $script:_statusRunspace = $null  # persistent — don't dispose after scan
    }

    $ps = [System.Management.Automation.PowerShell]::Create()
    $ps.Runspace = $rs
    if (Test-ZoomHelperStatusEnabled) {
        $zp2 = Get-ZoomHelperPaths
        [void]$ps.AddScript($script:ZoomHelperStatusScript).AddArgument($zp2.Client).AddArgument($zp2.Helper).AddArgument($dn).AddArgument($script:_statusShared)
    }
    else { [void]$ps.AddScript($statusScript).AddArgument($dn).AddArgument($script:_statusShared) }
    $script:_statusPS = $ps
    $script:_statusAsyncResult = $ps.BeginInvoke()
    $script:_statusScanStartedAt = Get-Date
    Register-ZoomScanLoad 'Status' 'start'
    # 200ms completion-check timer — fires on UI thread, never blocks it
    if ($script:_statusPollTimer -and -not $script:_statusPollTimer.IsDisposed) {
        $script:_statusPollTimer.Stop(); $script:_statusPollTimer.Dispose()
    }
    $pollTimer = New-Object System.Windows.Forms.Timer
    $script:_statusPollTimer = $pollTimer
    $pollTimer.Interval = 200
    $pollTimer.Add_Tick({
            param($tickSrc, $tickArgs)
            $pollTimer = $tickSrc   # the function-local $pollTimer is gone once the function returns
            try {
                if (-not $script:_statusAsyncResult -or -not $script:_statusAsyncResult.IsCompleted) { return }
                try { $pollTimer.Stop() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomStatusRunspace (pollTimer Tick) #1' "Zoom: ignored error in Start-ZoomStatusRunspace (pollTimer Tick) #1 - $($_.Exception.Message)" 300 } }
                try { $pollTimer.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomStatusRunspace (pollTimer Tick) #2' "Zoom: ignored error in Start-ZoomStatusRunspace (pollTimer Tick) #2 - $($_.Exception.Message)" 300 } }
                if ([object]::ReferenceEquals($script:_statusPollTimer, $pollTimer)) { $script:_statusPollTimer = $null }

                $status = $null
                try {
                    $out = $script:_statusPS.EndInvoke($script:_statusAsyncResult)
                    if ($out -and $out.Count -gt 0) { $status = $out[0] }
                }
                catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomStatusRunspace (pollTimer Tick) #3' "Zoom: ignored error in Start-ZoomStatusRunspace (pollTimer Tick) #3 - $($_.Exception.Message)" 300 } }
                $script:_statusAsyncResult = $null
                $scanMs = if ($script:_statusScanStartedAt) { [int]((Get-Date) - $script:_statusScanStartedAt).TotalMilliseconds } else { 0 }
                Register-ZoomScanLoad 'Status' 'end' $scanMs $(if ($status -and $status['HelperMs']) { [int]$status['HelperMs'] } else { 0 })
                if ($scanMs -ge 3000) { Write-ThrottledLog 'ZoomStatusSlowDone' "Zoom status scan finished after $scanMs ms | steps (ms since scan start): $($script:_statusShared.Timing)" 10 }
                $script:_statusScanStartedAt = $null
                if ($status -and $status['UsedHelper']) {
                    try { if ($status['HelperPid']) { $script:_zoomHelperPids.Status = [int]$status['HelperPid'] } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomStatusRunspace (pollTimer Tick) #4' "Zoom: ignored error in Start-ZoomStatusRunspace (pollTimer Tick) #4 - $($_.Exception.Message)" 300 } }
                    if ($status['HelperStartMs']) { Log "Zoom helper (status): started in $($status['HelperStartMs']) ms" }
                    foreach ($hl in @($status['HelperLog'])) { if ($hl) { Log "Zoom helper (status): $hl" } }
                    if ($status['HelperRecovered']) { Log 'Zoom helper (status): the Zoom window was unreadable and is readable again after the helper recreated its UI Automation connection' }
                    if ($status['HelperError']) {
                        $script:_zoomHelperStatusFails = 1 + [int]$script:_zoomHelperStatusFails
                        Write-ThrottledLog 'ZoomHelperStatusErr' "Zoom helper (status): read failed - $($status['Reason'])" 30
                        if ($script:_zoomHelperStatusFails -ge 3) {
                            $script:_zoomHelperStatusFails = 0
                            $script:_zoomHelperStatusRetryAt = (Get-Date).AddMinutes(5)
                            Log 'Zoom helper (status): 3 failed reads in a row - the built-in reader is used for the next 5 minutes'
                        }
                    }
                    else { $script:_zoomHelperStatusFails = 0 }
                }
                # A long scan that did not find the user: pause before the next one (checks the user asked for skip the pause)
                $pauseMs = Get-ZoomStatusPauseMs $scanMs ([bool]($status -and $status['Found'])) ([bool]($status -and $status['WindowExists'] -eq $true))
                $script:_statusNextAt = if ($pauseMs -gt 0) { (Get-Date).AddMilliseconds($pauseMs) } else { $null }
                if ($pauseMs -gt 0 -and -not ($status -and $status['Found'])) { Write-ThrottledLog 'ZoomStatusBackoff' "Zoom status scan: did not find your tile or Participants row in ${scanMs}ms - next scan in $([int]($pauseMs / 1000)) s (miss $($script:_statusMissStreak) in a row) | steps: $($script:_statusShared.Timing)" 30 }
                try { $script:_statusPS.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomStatusRunspace (pollTimer Tick) #5' "Zoom: ignored error in Start-ZoomStatusRunspace (pollTimer Tick) #5 - $($_.Exception.Message)" 300 } }
                # Only dispose the runspace if it was a one-shot fallback (not the persistent one)
                if ($script:_statusRunspace) {
                    try { $script:_statusRunspace.Close(); $script:_statusRunspace.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomStatusRunspace (pollTimer Tick) #6' "Zoom: ignored error in Start-ZoomStatusRunspace (pollTimer Tick) #6 - $($_.Exception.Message)" 300 } }
                    $script:_statusRunspace = $null
                }
                $script:_statusPS = $null

                if ($status -and $status['Found']) {
                    $script:_zoomUnreadableSince = $null   # the meeting window's controls can be read again
                    $script:_statusLastFoundAt = Get-Date
                    $st = $status['StatusText']
                    try {
                        $pm = $status['MicOn']
                        if ($null -ne $pm -and $null -ne $script:_zoomLastPollMic -and ([bool]$pm) -ne ([bool]$script:_zoomLastPollMic)) {
                            if (Test-ZoomMicChangeExplained) { Write-ThrottledLog 'ZoomFlapExplained' 'Zoom health: mic status change not counted as a flip - the app pressed Alt+A/Alt+V a moment ago' 60 }
                            else { Add-ZoomHealthEvent 'flap' }
                        }
                        if ($null -ne $pm) { $script:_zoomLastPollMic = [bool]$pm }
                    }
                    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomStatusRunspace (pollTimer Tick) #7' "Zoom: ignored error in Start-ZoomStatusRunspace (pollTimer Tick) #7 - $($_.Exception.Message)" 300 } }
                    # One status line per change of mic/camera state (plus a heartbeat every 5 min) instead of 3 lines every poll
                    $statusSig = "mic=$($status['MicOn']) cam=$($status['CameraOn'])"
                    $logStatus = ($statusSig -ne $script:_zoomStatusLoggedSig) -or -not $script:_zoomStatusLoggedAt -or (((Get-Date) - $script:_zoomStatusLoggedAt).TotalSeconds -ge 300)
                    if ($logStatus) {
                        $script:_zoomStatusLoggedSig = $statusSig
                        $script:_zoomStatusLoggedAt = Get-Date
                        Log "Found Zoom participant: $($script:Cfg.Zoom.JoinDisplayName)"
                        Log "Participant status: $st"
                    }
                    if ($status['Via'] -eq 'v6') { Write-ThrottledLog 'ZoomViaV6' 'Zoom status: own search saw only the empty Zoom frame - found you with the full desktop search (v6.1.13 method)' 60 }
                    if ($status['Via'] -eq 'list') { Write-ThrottledLog 'ZoomViaList' 'Zoom status: your video tile is not shown - mic and camera are read from your own row in the Participants list (works as host or co-host)' 300 }

                    # Record this poll for the key check (did Zoom really act on Alt+A / Alt+V?)
                    $script:_zoomPollSeq = 1 + [int]$script:_zoomPollSeq
                    $script:_zoomPollAt = Get-Date
                    $script:_zoomPollMic = $status['MicOn']
                    $script:_zoomPollCam = $status['CameraOn']
                    Step-ZoomKeyVerify
                    # Skip mic/cam colour overwrite if user manually clicked within the last 3 seconds
                    $skipColorUpdate = $script:_lastManualToggleTime -and
                    ((Get-Date) - $script:_lastManualToggleTime).TotalSeconds -lt 3

                    # While Auto Toggle is active, protect mic/camera from being forced OFF by a
                    # stale UIA poll result (Zoom may not have processed Alt+A/Alt+V yet).
                    # If the poll says mic/cam is off but our local state says on, re-correct silently.
                    if ($script:running -and -not $skipColorUpdate) {
                        $pollMicOn = $status['MicOn']
                        $pollCamOn = $status['CameraOn']
                        if ($pollMicOn -eq $false -and $script:ZoomMicStatus -eq $true) {
                            Log 'Auto Toggle active: UIA poll says mic=off but local=on — re-correcting silently'
                            try { Enable-ZoomAudioIfMuted } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomStatusRunspace (pollTimer Tick) #8' "Zoom: ignored error in Start-ZoomStatusRunspace (pollTimer Tick) #8 - $($_.Exception.Message)" 300 } }
                            $skipColorUpdate = $true
                        }
                        if ($pollCamOn -eq $false -and $script:ZoomCameraStatus -eq $true) {
                            Log 'Auto Toggle active: UIA poll says camera=off but local=on — re-correcting silently'
                            try { Enable-ZoomCamera } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomStatusRunspace (pollTimer Tick) #9' "Zoom: ignored error in Start-ZoomStatusRunspace (pollTimer Tick) #9 - $($_.Exception.Message)" 300 } }
                            $skipColorUpdate = $true
                        }
                    }

                    Update-ZoomStatusIcons $status
                    if ($logStatus) { Log 'Refresh-ZoomStatus: Zoom status refreshed (participant detected)' }

                    # Flash mic/cam buttons when Auto Toggle is active but either is off
                    if ($script:running) {
                        if ($status['MicOn'] -eq $false -or $status['CameraOn'] -eq $false) {
                            if (-not $script:_zoomAlertFlashTimer -or $script:_zoomAlertFlashTimer.IsDisposed) {
                                $script:_zoomAlertFlashFrame = 0
                                $script:_zoomAlertFlashTimer = New-Object System.Windows.Forms.Timer
                                $script:_zoomAlertFlashTimer.Interval = 400
                                $script:_zoomAlertFlashTimer.Add_Tick({
                                        try {
                                            $script:_zoomAlertFlashFrame++
                                            $bright = ($script:_zoomAlertFlashFrame % 2) -eq 0
                                            $c = if ($bright) { [Drawing.Color]::FromArgb(255, 120, 0) } else { [Drawing.Color]::FromArgb(180, 30, 30) }
                                            if ($btnZoomMic -and $script:ZoomMicStatus -eq $false) { $btnZoomMic.BackColor = $c }
                                            if ($btnZoomCamera -and $script:ZoomCameraStatus -eq $false) { $btnZoomCamera.BackColor = $c }
                                        }
                                        catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomStatusRunspace (_zoomAlertFlashTimer Tick) #1' "Zoom: ignored error in Start-ZoomStatusRunspace (_zoomAlertFlashTimer Tick) #1 - $($_.Exception.Message)" 300 } }
                                    })
                                $script:_zoomAlertFlashTimer.Start()
                                Log 'Auto Toggle: mic/camera off — flashing buttons as alert'
                            }
                        }
                        else {
                            if ($script:_zoomAlertFlashTimer -and -not $script:_zoomAlertFlashTimer.IsDisposed) {
                                $script:_zoomAlertFlashTimer.Stop(); $script:_zoomAlertFlashTimer.Dispose(); $script:_zoomAlertFlashTimer = $null
                                Log 'Auto Toggle: mic/camera restored — stopped button flash'
                            }
                        }
                    }
                }
                else {
                    $script:_zoomStatusLoggedSig = $null   # the next successful poll is logged again
                    $reason = if ($status -and $status['Reason']) { $status['Reason'] } else { 'null' }
                    $windowStillExists = $status -and $status['WindowExists'] -eq $true
                    if ($windowStillExists) {
                        # The built-in reader (Helper off, or the helper failed 3 times and the built-in reader stands in for 5 minutes) can
                        # still go blind after a cold start; nothing restarts the app any more. Say what helps.
                        if (-not ($status -and $status['UsedHelper']) -and $status['Unreadable'] -eq $true) {
                            Write-ThrottledLog 'ZoomBuiltInUnreadable' "Zoom: the app's own reader sees an empty Zoom window. Settings > Zoom > Helper reads Zoom in a separate process and avoids this" 300
                        }
                        # Zoom Meeting window is alive but UIA pane tree shuffled (e.g. participant admitted).
                        # Keep current green/grey state — don't go grey until the window itself disappears.
                        $script:_zoomGoneSince = $null
                        # Why nothing was found. "Unreadable": the window shows (almost) nothing, e.g. Zoom hid its toolbar (Join Zoom can then send
                        # the meeting link again, see $script:_zoomUnreadableSince). Otherwise the window is readable but neither the user's video
                        # tile nor the user's Participants row is in it (Zoom's layout does not show them, or the Participants panel is closed).
                        $unreadable = if ($status) { $status['Unreadable'] } else { $null }
                        if ($unreadable -eq $true) {
                            if (-not $script:_zoomUnreadableSince) { $script:_zoomUnreadableSince = Get-Date }
                            if (((Get-Date) - $script:_zoomUnreadableSince).TotalSeconds -ge 20) {
                                Write-ThrottledLog 'ZoomUnreadable' "Zoom: the meeting window is open but its controls cannot be read (Zoom hides its toolbar). Move the mouse over the Zoom window, turn on Zoom > Settings > Accessibility > 'Always show meeting controls', or press Join Zoom to join again" 120
                            }
                        }
                        elseif ($unreadable -eq $false) {
                            $script:_zoomUnreadableSince = $null
                            Write-ThrottledLog 'ZoomOwnTileHidden' "Zoom: the meeting window can be read, but your own video tile and Participants row were not found - mic/camera status is kept as last read. Keep the Participants panel open (Zoom > Participants)" 120
                        }
                        Write-ThrottledLog 'ZoomParticipant' "Zoom pane not found ($reason) but window alive — keeping status" 5
                    }
                    else {
                        $script:_zoomUnreadableSince = $null   # no meeting window any more
                        if ($script:ZoomParticipantFound) {
                            Update-ZoomStatusIcons @{ Found = $false }
                            Log 'Refresh-ZoomStatus: Zoom participant no longer detected'
                        }
                        else {
                            Write-ThrottledLog 'ZoomParticipant' "Zoom participant not found ($reason)" 5
                        }
                        # The meeting window has been gone for 8+ s: the next meeting must open Participants/Polls again.
                        # (Update-ZoomStatusIcons only counts misses on the first not-found poll, so its own reset never fired.)
                        # Not while a join is still under way: the meeting window simply isn't there yet, and the reset
                        # would switch off the start-up progress line right after Join Zoom was clicked.
                        $joinRunning = $script:_zoomStartup -and $script:_zoomStartup.Active -and $script:_zoomStartup.Join -eq 'run'
                        if (-not $script:_zoomGoneSince -or $joinRunning) { $script:_zoomGoneSince = Get-Date }
                        elseif (((Get-Date) - $script:_zoomGoneSince).TotalSeconds -ge 8) {
                            if ($script:_participantsAutoOpened -or $script:_pollsActivated) { Log 'Zoom meeting window closed - Participants/Polls auto-open re-armed for the next meeting' }
                            Reset-ZoomMeetingPanelState
                        }
                    }
                }
            }
            catch { Log "Zoom status poll-check error: $_" }
        })
    $pollTimer.Start()
}

function Update-ZoomStatusIcons {
    param($status)
    
    try {
        # Support both hashtable and object-style status input
        $found = $null
        $micOn = $null
        $camOn = $null

        if ($status -is [hashtable]) {
            if ($status.Contains('Found')) { $found = [bool]$status['Found'] }
            if ($status.Contains('MicOn')) { $micOn = [bool]$status['MicOn'] }
            if ($status.Contains('CameraOn')) { $camOn = [bool]$status['CameraOn'] }
        }
        else {
            $found = [bool]$status.Found
            $micOn = [bool]$status.MicOn
            $camOn = [bool]$status.CameraOn
        }

        if (-not $found) {
            # Zoom participant not found — go grey immediately.
            # ZoomInMeeting = $false is set straight away so the button reverts to "Join Zoom"
            # and the flash alert stops. This path is only reached when the Zoom Meeting window
            # is gone (no_window) — pane-not-found with window alive (no_participant etc.) is
            # handled earlier in the poll callback with WindowExists=$true and never reaches here.
            $script:ZoomParticipantFound = $false
            $script:ZoomInMeeting = $false
            $script:_zoomNotFoundStreak++

            # Stop flash alert — meeting is gone
            if ($script:_zoomAlertFlashTimer -and -not $script:_zoomAlertFlashTimer.IsDisposed) {
                $script:_zoomAlertFlashTimer.Stop(); $script:_zoomAlertFlashTimer.Dispose(); $script:_zoomAlertFlashTimer = $null
            }

            # Reset the Admit button/badge immediately too, so it doesn't keep showing a stale
            # "Waiting: N" from before Zoom closed.
            Update-ZoomAdmitButtonVisual -Armed $false
            $script:_waitingRoomHasUnknownWaiting = $false

            if ($btnZoomMuteAll) {
                $btnZoomMuteAll.Enabled = $false
                $btnZoomMuteAll.BackColor = [Drawing.Color]::FromArgb(128, 128, 128)
            }
            if ($btnZoomMic) {
                $btnZoomMic.Enabled = $false
                $btnZoomMic.BackColor = [Drawing.Color]::FromArgb(128, 128, 128)
            }
            if ($btnZoomCamera) {
                $btnZoomCamera.Enabled = $false
                $btnZoomCamera.BackColor = [Drawing.Color]::FromArgb(128, 128, 128)
            }
            # Reset polls/attendance only after 4+ consecutive misses to avoid flicker on brief blips
            if ($script:_zoomNotFoundStreak -ge 4) {
                $script:_pollsActivated = $false
                if ($btnZoomPolls) {
                    $btnZoomPolls.Enabled = $false
                    $btnZoomPolls.BackColor = [Drawing.Color]::FromArgb(128, 128, 128)
                }
                Stop-AttendanceRefreshTimer
                if ($script:lblAttendance) { $script:lblAttendance.Text = "Polls: --" }
                $script:_participantsAutoOpened = $false
                $script:_participantsFailCount = 0
                $script:_pollsAutoFailCount = 0
                $script:_panelsPollsPending = $false
                # Meeting is genuinely over - clear waiting-room tracking so a future meeting starts fresh
                $script:_waitingRoomPrevNames = @{}
                $script:_waitingRoomLastAttempt = @{}
                $script:_waitingRoomPromptedNames.Clear()
                # Inside a live meeting (start .. start + 105 min) Auto-Admit stays armed, so it keeps working if Zoom is restarted or rejoined
                if (-not (Get-RunningMeetingStart (Get-Date) 105)) { $script:_waitingRoomAutoAdmitStarted = $false }
            }
            else {
                if ($btnZoomPolls) { $btnZoomPolls.Enabled = $false }
            }

            if ($btnZoomFocus) {
                $btnZoomFocus.Enabled = $false
                Update-ZoomFocusButtonVisual $false
            }
            $btnZoomMic.Text = [char]0xE720   # mic icon
            $btnZoomCamera.Text = [char]0xE714   # camera icon
            try { Update-ZoomJoinButtonVisual } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Update-ZoomStatusIcons #1' "Zoom: ignored error in Update-ZoomStatusIcons #1 - $($_.Exception.Message)" 300 } }
            return
        }

        $script:ZoomParticipantFound = $true
        $script:ZoomInMeeting = $true
        # In the meeting: the Join-dialog auto-clicker has nothing left to do
        if ($script:_autoJoinShared -and -not $script:_autoJoinShared.Done) { $script:_autoJoinShared.StopRequested = $true }
        $script:_zoomNotFoundStreak = 0  # Reset miss counter when participant is found
        $script:_zoomGoneSince = $null
        # First time the participant is seen after a join: step 1 (Zoom started) is done
        if ($script:_zoomStartup -and $script:_zoomStartup.Active -and $script:_zoomStartup.Join -in @('run', 'pending', 'fail')) { Set-ZoomStartupStep 'Join' 'ok' }

        # Background runspace already proved UIAutomation works — mark it so UI-thread calls skip the 11s test
        if (-not $script:UIAutomationTested) {
            $script:UIAutomationTested = $true
            $script:UIAutomationWorking = $true
        }

        # Open the meeting panels in order (Participants first, then Polls), each with verification and limited retries.
        # Runs in background STA runspaces so the UI thread (and OBS capture) never freezes.
        Start-ZoomPanelsSequence -ParticipantsDelayMs 700

        if ($btnZoomMuteAll) {
            $btnZoomMuteAll.Enabled = $true
            $btnZoomMuteAll.BackColor = [Drawing.Color]::FromArgb(200, 80, 80)
        }
        # Only re-enable mic/cam if Auto Toggle is NOT locking them
        if ($btnZoomMic) { $btnZoomMic.Enabled = (-not $script:running) }
        if ($btnZoomCamera) { $btnZoomCamera.Enabled = (-not $script:running) }
        if ($btnZoomPolls) {
            $btnZoomPolls.Enabled = $true
            # Stay gray until polls are manually clicked or auto-started
            if ($script:_pollsActivated) {
                $btnZoomPolls.BackColor = [Drawing.Color]::FromArgb(120, 60, 180)
            }
            else {
                $btnZoomPolls.BackColor = [Drawing.Color]::FromArgb(128, 128, 128)
            }
        }

        if ($btnZoomFocus) {
            $btnZoomFocus.Enabled = $true
        }
        
        # Update microphone status
        if ($micOn) {
            $btnZoomMic.BackColor = [Drawing.Color]::FromArgb(0, 180, 0)  # Green for ON
            $btnZoomMic.FlatAppearance.MouseOverBackColor = [Drawing.Color]::FromArgb(0, 210, 0)
            $btnZoomMic.FlatAppearance.MouseDownBackColor = [Drawing.Color]::FromArgb(0, 140, 0)
            $script:ZoomMicStatus = $true
        }
        else {
            $btnZoomMic.BackColor = [Drawing.Color]::FromArgb(200, 50, 50)  # Red for OFF/MUTED
            $btnZoomMic.FlatAppearance.MouseOverBackColor = [Drawing.Color]::FromArgb(230, 80, 80)
            $btnZoomMic.FlatAppearance.MouseDownBackColor = [Drawing.Color]::FromArgb(160, 30, 30)
            $script:ZoomMicStatus = $false
        }
        try { $btnZoomMic.Refresh() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Update-ZoomStatusIcons #2' "Zoom: ignored error in Update-ZoomStatusIcons #2 - $($_.Exception.Message)" 300 } }
        
        # Update camera status  
        if ($camOn) {
            $btnZoomCamera.BackColor = [Drawing.Color]::FromArgb(0, 180, 0)  # Green for ON
            $btnZoomCamera.FlatAppearance.MouseOverBackColor = [Drawing.Color]::FromArgb(0, 210, 0)
            $btnZoomCamera.FlatAppearance.MouseDownBackColor = [Drawing.Color]::FromArgb(0, 140, 0)
            $script:ZoomCameraStatus = $true
        }
        else {
            $btnZoomCamera.BackColor = [Drawing.Color]::FromArgb(200, 50, 50)  # Red for OFF
            $btnZoomCamera.FlatAppearance.MouseOverBackColor = [Drawing.Color]::FromArgb(230, 80, 80)
            $btnZoomCamera.FlatAppearance.MouseDownBackColor = [Drawing.Color]::FromArgb(160, 30, 30)
            $script:ZoomCameraStatus = $false
        }
        try { $btnZoomCamera.Refresh() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Update-ZoomStatusIcons #3' "Zoom: ignored error in Update-ZoomStatusIcons #3 - $($_.Exception.Message)" 300 } }

        try { Update-ZoomJoinButtonVisual } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Update-ZoomStatusIcons #4' "Zoom: ignored error in Update-ZoomStatusIcons #4 - $($_.Exception.Message)" 300 } }
    }
    catch {
        Log "Error updating Zoom status icons: $_"
    }
}

function Update-ZoomStatusTooltips {
    try {
        if ($script:UIAutomationAvailable -and $script:UIAutomationWorking) {
            $script:tooltip.SetToolTip($btnZoomMic, "Microphone status and toggle (Alt+A). Green MIC=ON, Red MUTE=Muted")
            $script:tooltip.SetToolTip($btnZoomCamera, "Camera status and toggle (Alt+V). Green CAM=ON, Red OFF=Camera off")
        }
        else {
            $script:tooltip.SetToolTip($btnZoomMic, "Zoom microphone control (Alt+A) - Text shows MIC or MUTE status")
            $script:tooltip.SetToolTip($btnZoomCamera, "Zoom camera control (Alt+V) - Text shows CAM or OFF status")
        }
    }
    catch {
        Log "Error updating Zoom status tooltips: $_"
    }
}

function Update-ZoomJoinButtonVisual {
    try {
        if (-not $btnZoomJoin) { return }

        # Stop any running checking animation
        if ($script:_joinAnimTimer -and -not $script:_joinAnimTimer.IsDisposed) {
            $script:_joinAnimTimer.Stop(); $script:_joinAnimTimer.Dispose()
            $script:_joinAnimTimer = $null
        }

        if ($script:ZoomInMeeting) {
            # Meeting active: orange button, updated text and tooltip
            $btnZoomJoin.Text = "In Meeting"
            $btnZoomJoin.BackColor = [System.Drawing.Color]::FromArgb(255, 165, 0)
            if ($script:tooltip) {
                $script:tooltip.SetToolTip($btnZoomJoin, "Zoom meeting is active — click to focus the Zoom window")
            }
        }
        else {
            # No meeting: blue button, plain join text
            $btnZoomJoin.Text = "Join Zoom"
            $btnZoomJoin.BackColor = [System.Drawing.Color]::FromArgb(0, 120, 215)
            if ($script:tooltip) {
                $script:tooltip.SetToolTip($btnZoomJoin, "Join Zoom meeting using the configured Meeting ID")
            }
        }
    }
    catch {
        Log "Error updating Join Zoom button visual: $_"
    }
}

function Start-ZoomStatusMonitoring {
    param([switch]$KeepVisuals)
    # Initialize MIC/CAM visuals to neutral grey until a meeting is detected
    # (-KeepVisuals: restarting the regular polling while already in a meeting - leave the buttons as they are)
    if ($btnZoomMic -and -not $KeepVisuals) {
        $btnZoomMic.BackColor = [Drawing.Color]::FromArgb(128, 128, 128)
        $btnZoomMic.Text = [char]0xE720
        $btnZoomMic.Enabled = $false
    }
    if ($btnZoomCamera -and -not $KeepVisuals) {
        $btnZoomCamera.BackColor = [Drawing.Color]::FromArgb(128, 128, 128)
        $btnZoomCamera.Text = [char]0xE714
        $btnZoomCamera.Enabled = $false
    }

    if (-not $KeepVisuals) { try { Update-ZoomStatusTooltips } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomStatusMonitoring #1' "Zoom: ignored error in Start-ZoomStatusMonitoring #1 - $($_.Exception.Message)" 300 } } }

    # Stop any existing timer before (re)starting
    if ($script:ZoomStatusTimer) {
        try { $script:ZoomStatusTimer.Stop(); $script:ZoomStatusTimer.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomStatusMonitoring #2' "Zoom: ignored error in Start-ZoomStatusMonitoring #2 - $($_.Exception.Message)" 300 } }
        $script:ZoomStatusTimer = $null
    }

    if (-not $script:UIAutomationAvailable) {
        Log "Zoom status monitoring: UI Automation not available — polling disabled"
        return
    }

    # Create a persistent STA runspace once — reused for every scan so UIAutomation
    # assemblies are only loaded a single time, eliminating per-call startup overhead.
    if (-not $script:_zoomStatusRS -or $script:_zoomStatusRS.RunspaceStateInfo.State -ne 'Opened') {
        try {
            $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
            $rs.ApartmentState = 'STA'
            $rs.ThreadOptions = 'ReuseThread'
            $rs.Open()
            # Pre-load UIAutomation assemblies so every subsequent scan is near-instant
            $init = [System.Management.Automation.PowerShell]::Create()
            $init.Runspace = $rs
            [void]$init.AddScript('Add-Type -AssemblyName UIAutomationClient -ErrorAction SilentlyContinue; Add-Type -AssemblyName UIAutomationTypes -ErrorAction SilentlyContinue')
            [void]$init.Invoke()
            $init.Dispose()
            $script:_zoomStatusRS = $rs
            Log 'Zoom status runspace: persistent STA runspace ready'
        }
        catch { Log "Zoom status runspace init error: $_" }
    }

    # Poll every 5 seconds; Start-ZoomStatusRunspace has all the guards needed
    $script:ZoomStatusTimer = New-Object System.Windows.Forms.Timer
    $script:ZoomStatusTimer.Interval = 5000
    $script:ZoomStatusTimer.Add_Tick({
            if ($script:ShuttingDown) { $script:ZoomStatusTimer.Stop(); return }
            try { Start-ZoomStatusRunspace } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomStatusMonitoring (ZoomStatusTimer Tick) #1' "Zoom: ignored error in Start-ZoomStatusMonitoring (ZoomStatusTimer Tick) #1 - $($_.Exception.Message)" 300 } }
        })
    $script:ZoomStatusTimer.Start()
    Log "Zoom status monitoring started (polling every 5 s)"
}

function Stop-ZoomStatusMonitoring {
    if ($script:ZoomStatusTimer) {
        try {
            $script:ZoomStatusTimer.Stop()
            $script:ZoomStatusTimer.Dispose()
        }
        catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-ZoomStatusMonitoring #1' "Zoom: ignored error in Stop-ZoomStatusMonitoring #1 - $($_.Exception.Message)" 300 } }
        $script:ZoomStatusTimer = $null
        Log "Zoom status monitoring stopped"
    }
    # Close the persistent runspace on shutdown
    if ($script:_zoomStatusRS) {
        Stop-RunspaceAsync $script:_statusPS $script:_zoomStatusRS
        $script:_zoomStatusRS = $null
    }
}

# ##==========================================================================
# ## [ZOOM-ADMIT] Waiting room and Auto-Admit - The waiting room scan, the list of known guests, admitting them, the Admit button and its prompts.
# ##==========================================================================

# ── Zoom Auto-Admit: master list, admission log, and normalization ───────────
function Get-ZoomAutoAdmitListPath {
    $dir = Split-Path (Get-ConfigPath) -Parent
    return Join-Path $dir 'ZoomAutoAdmit.json'
}

function Get-ZoomAdmissionLogPath {
    $dir = Split-Path (Get-ConfigPath) -Parent
    return Join-Path $dir 'ZoomAdmissionLog.json'
}

# No persistent Zoom user ID is available via UI Automation, so matching is name-based.
# Normalizes away common device/role suffixes so "John Smith - iPhone" == "John Smith".
function Get-NormalizedZoomName([string]$name) {
    if ([string]::IsNullOrWhiteSpace($name)) { return '' }
    $n = $name.Trim().ToLowerInvariant()
    $n = $n -replace '\s*\((host|co-host|guest|phone|ipad|iphone)\)\s*$', ''
    $n = $n -replace '\s*-\s*(iphone|ipad|android|phone)\s*$', ''
    $n = $n -replace '\s+', ' '
    return $n.Trim()
}

function Import-ZoomAutoAdmitList {
    $script:ZoomAutoAdmitList = @()
    $path = Get-ZoomAutoAdmitListPath
    if (-not (Test-Path $path)) { return }
    try {
        $raw = Get-Content $path -Raw | ConvertFrom-Json
        if ($raw) { $script:ZoomAutoAdmitList = @($raw) }
        Log "Zoom Auto-Admit: loaded $($script:ZoomAutoAdmitList.Count) known participant(s)"
    }
    catch { Log "Zoom Auto-Admit: failed to load list - $_" }
}

function Save-ZoomAutoAdmitList {
    try {
        $path = Get-ZoomAutoAdmitListPath
        $script:ZoomAutoAdmitList | ConvertTo-Json -Depth 4 | Set-Content -Path $path -Encoding UTF8
    }
    catch { Log "Zoom Auto-Admit: failed to save list - $_" }
}

# Adds a person, or updates their AutoAdmit flag if already known.
function Add-ZoomAutoAdmitEntry {
    param([string]$Name, [bool]$AutoAdmit)
    $norm = Get-NormalizedZoomName $Name
    $existing = $script:ZoomAutoAdmitList | Where-Object { $_.NormalizedName -eq $norm } | Select-Object -First 1
    if ($existing) {
        $existing.AutoAdmit = $AutoAdmit
    }
    else {
        $script:ZoomAutoAdmitList = @($script:ZoomAutoAdmitList) + [PSCustomObject]@{ Name = $Name; NormalizedName = $norm; AutoAdmit = $AutoAdmit }
    }
    Save-ZoomAutoAdmitList

    # If the Manager dialog is currently open, its ListView was populated at open-time and
    # won't otherwise pick up entries added while it's still showing (e.g. via the
    # Add-to-Auto-Admit prompt firing while the manager window is open) - update it live.
    if ($script:_zoomAutoAdmitManagerListView -and -not $script:_zoomAutoAdmitManagerListView.IsDisposed) {
        $lv = $script:_zoomAutoAdmitManagerListView
        $row = $lv.Items | Where-Object { $_.Tag -eq $norm } | Select-Object -First 1
        if ($row) {
            $row.Checked = $AutoAdmit
            $row.SubItems[1].Text = if ($AutoAdmit) { 'Auto' } else { 'Manual' }
        }
        else {
            $item = New-Object System.Windows.Forms.ListViewItem($Name)
            $item.Checked = $AutoAdmit
            [void]$item.SubItems.Add($(if ($AutoAdmit) { 'Auto' } else { 'Manual' }))
            $item.Tag = $norm
            [void]$lv.Items.Add($item)
        }
    }
}

function Test-ZoomAutoAdmitKnown([string]$Name) {
    $norm = Get-NormalizedZoomName $Name
    return ($script:ZoomAutoAdmitList | Where-Object { $_.NormalizedName -eq $norm } | Select-Object -First 1)
}

function Add-ZoomAdmissionLogEntry {
    param([string]$Name, [string]$Action)
    try {
        $path = Get-ZoomAdmissionLogPath
        $entries = @()
        if (Test-Path $path) {
            try { $entries = @(Get-Content $path -Raw | ConvertFrom-Json) } catch { $entries = @() }
        }
        $entries += [PSCustomObject]@{ Timestamp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'); Name = $Name; Action = $Action }
        if ($entries.Count -gt 1000) { $entries = $entries[($entries.Count - 1000)..($entries.Count - 1)] }
        $entries | ConvertTo-Json -Depth 4 | Set-Content -Path $path -Encoding UTF8
    }
    catch { Log "Zoom Admission Log: failed to write entry - $_" }
}

# Asks the host whether a person who was just admitted/removed manually (via Zoom's own
# UI, detected by disappearing from the Waiting Room) should be trusted for auto-admit.
# Uses a manually-positioned custom Form (not MessageBox/CenterParent) — on this multi-monitor
# setup, centered dialogs have previously landed off-screen while still blocking all input,
# which looks exactly like a frozen app (see camera-picker dialog fix for the same issue).
function Show-ZoomAddToAutoAdmitPrompt {
    param([string]$Name)
    try {
        $dlg = New-Object System.Windows.Forms.Form
        $dlg.Text = 'Zoom Auto-Admit'
        $dlg.Size = [System.Drawing.Size]::new(380, 170)
        $dlg.StartPosition = 'Manual'
        $dlg.Location = [System.Drawing.Point]::new(
            $script:form.Left + [int](($script:form.Width - 380) / 2),
            $script:form.Top + [int](($script:form.Height - 170) / 2))
        $dlg.FormBorderStyle = 'FixedDialog'
        $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
        $dlg.TopMost = $true
        $dlg.BackColor = [Drawing.Color]::FromArgb(45, 45, 45)
        $dlg.ForeColor = [Drawing.Color]::White

        $lbl = New-Object System.Windows.Forms.Label
        $lbl.Text = "'$Name' just left the Waiting Room (admitted or removed in Zoom).`n`nAdd to Auto-Admit list for next time?"
        $lbl.AutoSize = $false
        $lbl.Size = [System.Drawing.Size]::new(356, 70)
        $lbl.Location = [System.Drawing.Point]::new(10, 10)
        $lbl.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
        $dlg.Controls.Add($lbl)

        $btnYes = New-Object System.Windows.Forms.Button
        $btnYes.Text = 'Yes, Auto-Admit'
        $btnYes.Size = [System.Drawing.Size]::new(150, 30)
        $btnYes.Location = [System.Drawing.Point]::new(30, 95)
        $btnYes.FlatStyle = 'Flat'
        $btnYes.BackColor = [Drawing.Color]::FromArgb(0, 120, 0)
        $btnYes.ForeColor = [Drawing.Color]::White
        $btnYes.Add_Click({ $dlg.Tag = 'Yes'; $dlg.Close() })
        $dlg.Controls.Add($btnYes)

        $btnNo = New-Object System.Windows.Forms.Button
        $btnNo.Text = 'No'
        $btnNo.Size = [System.Drawing.Size]::new(150, 30)
        $btnNo.Location = [System.Drawing.Point]::new(200, 95)
        $btnNo.FlatStyle = 'Flat'
        $btnNo.BackColor = [Drawing.Color]::FromArgb(80, 80, 80)
        $btnNo.ForeColor = [Drawing.Color]::White
        $btnNo.Add_Click({ $dlg.Tag = 'No'; $dlg.Close() })
        $dlg.Controls.Add($btnNo)

        $dlg.AcceptButton = $btnYes
        $dlg.CancelButton = $btnNo
        $dlg.ShowDialog($script:form) | Out-Null
        $result = $dlg.Tag
        $dlg.Dispose()

        if ($result -eq 'Yes') {
            Add-ZoomAutoAdmitEntry -Name $Name -AutoAdmit $true
            Add-ZoomAdmissionLogEntry -Name $Name -Action 'Manually admitted - added to Auto-Admit list'
            Log "Zoom Auto-Admit: added '$Name' to the Auto-Admit list"
        }
        else {
            Add-ZoomAdmissionLogEntry -Name $Name -Action 'Manually admitted - not added'
            Log "Zoom Auto-Admit: '$Name' left the Waiting Room, not added to list"
        }
    }
    catch { Log "Zoom Auto-Admit: prompt error - $_" }
}

function Stop-ZoomAutoAdmitForNow {
    # "Stop Auto-Admit" from the Auto-Admit list window: stops scanning for this meeting. The Admit button goes grey
    # and clicking it starts Auto-Admit again. The lead-time auto-start will not turn it back on until the next meeting.
    $script:_waitingRoomUserStopped = $true
    $script:_waitingRoomAutoAdmitStarted = $false
    $script:_waitingRoomHasUnknownWaiting = $false
    try { Update-ZoomAdmitButtonVisual -Armed $false } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-ZoomAutoAdmitForNow #1' "Zoom: ignored error in Stop-ZoomAutoAdmitForNow #1 - $($_.Exception.Message)" 300 } }
    Log 'Zoom Auto-Admit: stopped by user (click the Admit button to start it again)'
}

# Management screen: check/uncheck AutoAdmit per known person, or remove entries.
function Show-ZoomAutoAdmitManagerDialog {
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = 'Zoom Auto-Admit List'
    # Use ClientSize (not Size) so control positions are guaranteed relative to the usable
    # area regardless of window-border/DPI scaling - a prior version used Size=460 with a
    # button ending at x=450, which got clipped by the non-client border on this system.
    $dlg.ClientSize = [System.Drawing.Size]::new(500, 460)
    $dlg.StartPosition = 'Manual'
    $dlg.Location = [System.Drawing.Point]::new($script:form.Left + 60, $script:form.Top + 60)
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    # The new UI window is always-on-top: without this the dialog opens behind it, and because it is modal
    # the whole new UI looks frozen while the invisible dialog waits for an answer.
    $dlg.TopMost = $true
    $dlg.BackColor = [Drawing.Color]::FromArgb(45, 45, 45)
    $dlg.ForeColor = [Drawing.Color]::White

    $lv = New-Object System.Windows.Forms.ListView
    $lv.View = [System.Windows.Forms.View]::Details
    $lv.CheckBoxes = $true
    $lv.FullRowSelect = $true
    $lv.Size = [System.Drawing.Size]::new(480, 360)
    $lv.Location = [System.Drawing.Point]::new(10, 10)
    $lv.BackColor = [Drawing.Color]::FromArgb(30, 30, 30)
    $lv.ForeColor = [Drawing.Color]::White
    [void]$lv.Columns.Add('Name', 320)
    [void]$lv.Columns.Add('Status', 140)
    foreach ($entry in $script:ZoomAutoAdmitList) {
        $item = New-Object System.Windows.Forms.ListViewItem($entry.Name)
        $item.Checked = [bool]$entry.AutoAdmit
        [void]$item.SubItems.Add($(if ($entry.AutoAdmit) { 'Auto' } else { 'Manual' }))
        $item.Tag = $entry.NormalizedName
        [void]$lv.Items.Add($item)
    }
    $dlg.Controls.Add($lv)
    # Tracked so Add-ZoomAutoAdmitEntry can live-update this ListView if a person gets added
    # (e.g. via the Add-to-Auto-Admit prompt) while this dialog is still open.
    $script:_zoomAutoAdmitManagerListView = $lv

    $btnRemove = New-Object System.Windows.Forms.Button
    $btnRemove.Text = 'Remove Selected'
    $btnRemove.Size = [System.Drawing.Size]::new(130, 30)
    $btnRemove.Location = [System.Drawing.Point]::new(10, 380)
    $btnRemove.FlatStyle = 'Flat'
    $btnRemove.BackColor = [Drawing.Color]::FromArgb(100, 30, 30)
    $btnRemove.ForeColor = [Drawing.Color]::White
    $btnRemove.Add_Click({ foreach ($sel in @($lv.SelectedItems)) { $lv.Items.Remove($sel) } })
    $dlg.Controls.Add($btnRemove)

    $btnStopAdmit = New-Object System.Windows.Forms.Button
    $btnStopAdmit.Text = 'Stop Auto-Admit'
    $btnStopAdmit.Size = [System.Drawing.Size]::new(140, 30)
    $btnStopAdmit.Location = [System.Drawing.Point]::new(150, 380)
    $btnStopAdmit.FlatStyle = 'Flat'
    $btnStopAdmit.BackColor = [Drawing.Color]::FromArgb(170, 90, 0)
    $btnStopAdmit.ForeColor = [Drawing.Color]::White
    $btnStopAdmit.Enabled = [bool]$script:_waitingRoomAutoAdmitStarted
    $btnStopAdmit.Add_Click({
            try { Stop-ZoomAutoAdmitForNow } catch { Log "Zoom Auto-Admit: stop failed - $_" }
            $dlg.Close()
        })
    $dlg.Controls.Add($btnStopAdmit)

    $btnOK = New-Object System.Windows.Forms.Button
    $btnOK.Text = 'Save'
    $btnOK.Size = [System.Drawing.Size]::new(90, 30)
    $btnOK.Location = [System.Drawing.Point]::new(300, 380)
    $btnOK.FlatStyle = 'Flat'
    $btnOK.BackColor = [Drawing.Color]::FromArgb(0, 120, 0)
    $btnOK.ForeColor = [Drawing.Color]::White
    $btnOK.Add_Click({
            $newList = @()
            foreach ($item in $lv.Items) {
                $newList += [PSCustomObject]@{ Name = $item.Text; NormalizedName = [string]$item.Tag; AutoAdmit = $item.Checked }
            }
            $script:ZoomAutoAdmitList = $newList
            Save-ZoomAutoAdmitList
            $dlg.Close()
        })
    $dlg.Controls.Add($btnOK)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = 'Cancel'
    $btnCancel.Size = [System.Drawing.Size]::new(90, 30)
    $btnCancel.Location = [System.Drawing.Point]::new(400, 380)
    $btnCancel.FlatStyle = 'Flat'
    $btnCancel.BackColor = [Drawing.Color]::FromArgb(80, 80, 80)
    $btnCancel.ForeColor = [Drawing.Color]::White
    $btnCancel.Add_Click({ $dlg.Close() })
    $dlg.Controls.Add($btnCancel)

    $dlg.ShowDialog($script:form) | Out-Null
    $script:_zoomAutoAdmitManagerListView = $null
    $dlg.Dispose()
}

# ── Zoom Auto-Admit: Waiting Room monitor ─────────────────────────────────────
# Scans the already-open Participants panel for a Waiting Room section. Known
# people with AutoAdmit=true are admitted automatically (Select + DoDefaultAction
# on their ListItem); anyone else is left for the host to admit manually in Zoom.
# Admit button color: grey = monitoring off/not in a meeting, green = armed and watching,
# orange = someone unrecognized is currently waiting (set separately, see poll-timer callback).
# Pulses the Admit button green/blue every 1.5s so the host can see the waiting-room
# monitor is actually alive, even during the long stretches when nobody is waiting.
function Start-AdmitHeartbeat {
    if ($script:_admitHeartbeatTimer -and -not $script:_admitHeartbeatTimer.IsDisposed -and $script:_admitHeartbeatTimer.Enabled) { return }
    if (-not $btnAdmit) { return }
    $script:_admitHeartbeatBlue = $false
    $btnAdmit.BackColor = [Drawing.Color]::FromArgb(0, 150, 0)
    $btnAdmit.Text = 'Admit'
    $script:_admitHeartbeatTimer = New-Object System.Windows.Forms.Timer
    $script:_admitHeartbeatTimer.Interval = 2000
    $script:_admitHeartbeatTimer.Add_Tick({
            try {
                if (-not $btnAdmit) { return }
                $script:_admitHeartbeatBlue = -not $script:_admitHeartbeatBlue
                if ($script:_admitHeartbeatBlue) {
                    $btnAdmit.BackColor = [Drawing.Color]::FromArgb(50, 110, 200)
                    $btnAdmit.Text = 'Scan'
                }
                else {
                    $btnAdmit.BackColor = [Drawing.Color]::FromArgb(0, 150, 0)
                    $btnAdmit.Text = 'Admit'
                }
            }
            catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-AdmitHeartbeat (_admitHeartbeatTimer Tick) #1' "Zoom: ignored error in Start-AdmitHeartbeat (_admitHeartbeatTimer Tick) #1 - $($_.Exception.Message)" 300 } }
        })
    $script:_admitHeartbeatTimer.Start()
}

function Stop-AdmitHeartbeat {
    if ($script:_admitHeartbeatTimer -and -not $script:_admitHeartbeatTimer.IsDisposed) {
        try { $script:_admitHeartbeatTimer.Stop(); $script:_admitHeartbeatTimer.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-AdmitHeartbeat #1' "Zoom: ignored error in Stop-AdmitHeartbeat #1 - $($_.Exception.Message)" 300 } }
    }
    $script:_admitHeartbeatTimer = $null
    if ($btnAdmit) { $btnAdmit.Text = 'Admit' }
}

function Update-ZoomAdmitButtonVisual {
    param([bool]$Armed)
    if (-not $btnAdmit) { return }
    if ($Armed) {
        Start-AdmitHeartbeat
    }
    else {
        Stop-AdmitHeartbeat
        $btnAdmit.BackColor = [Drawing.Color]::FromArgb(64, 64, 64)
    }
    if ($script:lblAdmitBadge) { $script:lblAdmitBadge.Visible = $false }
}

function Start-WaitingRoomRunspace {
    # Paused while the Settings dialog is being built or is open (see Start-ZoomStatusRunspace).
    if ($script:_settingsDialogBusy -or (Test-ZoomInputBusy)) { return }
    # A real scan on this system has measured up to 70+ seconds (confirmed via logging - this
    # is NOT a threading/message-pump issue, the underlying UI Automation call is just this
    # slow on this machine/Zoom build). Running it on the UI thread froze the whole app, so
    # this MUST stay in a background runspace no matter how slow it is.
    #
    # IMPORTANT: never start a new pipeline while one is still in flight on the same runspace -
    # a Runspace can only run one pipeline at a time, so doing so just queues work behind the
    # stuck call (this is what actually happened before: each "fresh" scan was silently queuing
    # behind the still-running original, making things progressively slower, not actually fresh).
    # A stuck PowerShell.Stop() cannot interrupt a blocked native COM call either. The only real
    # recovery is fully closing the Runspace itself (which does forcibly kill the thread).
    if ($script:_waitingRoomAsyncResult -and -not $script:_waitingRoomAsyncResult.IsCompleted) {
        $elapsedMs = if ($script:_waitingRoomScanStartedAt) { ((Get-Date) - $script:_waitingRoomScanStartedAt).TotalMilliseconds } else { 0 }
        if ($elapsedMs -lt 90000) {
            Register-ZoomScanLoad 'WaitingRoom' 'skip'
            Write-ThrottledLog 'WaitingRoomInFlight' "Waiting Room scan: previous scan still running (${elapsedMs}ms) - skipping this tick" 15
            return
        }
        Log "Waiting Room scan: previous scan stuck for ${elapsedMs}ms - closing the runspace to force-kill it"
        Register-ZoomScanLoad 'WaitingRoom' 'kill'
        Suspend-ZoomScans 15   # Zoom may still be answering the abandoned request: leave it alone for a moment
        Stop-RunspaceAsync $script:_waitingRoomPS $script:_waitingRoomRS
        $script:_waitingRoomRS = $null
        $script:_waitingRoomPS = $null
        $script:_waitingRoomAsyncResult = $null
        if ($script:_waitingRoomPollTimer -and -not $script:_waitingRoomPollTimer.IsDisposed) {
            try { $script:_waitingRoomPollTimer.Stop(); $script:_waitingRoomPollTimer.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-WaitingRoomRunspace #1' "Zoom: ignored error in Start-WaitingRoomRunspace #1 - $($_.Exception.Message)" 300 } }
            $script:_waitingRoomPollTimer = $null
        }
        # No new scan right away: the next ticks are held back by Suspend-ZoomScans. An immediate restart only piled a new full
        # search onto a Zoom that was still busy with the abandoned one.
        return
    }
    if (-not [bool]$script:Cfg.Zoom.WaitingRoomAutoAdmit) {
        Write-ThrottledLog 'WaitingRoomGuard' 'Waiting Room scan: skipped (feature disabled in Settings)' 30
        Update-ZoomAdmitButtonVisual -Armed $false
        $script:_waitingRoomHasUnknownWaiting = $false
        return
    }
    if (-not $script:_waitingRoomAutoAdmitStarted) {
        Write-ThrottledLog 'WaitingRoomGuard' 'Waiting Room scan: skipped (not started yet - waiting for lead-time or manual click)' 900
        Update-ZoomAdmitButtonVisual -Armed $false
        $script:_waitingRoomHasUnknownWaiting = $false
        return
    }
    if (-not $script:ZoomInMeeting) {
        Write-ThrottledLog 'WaitingRoomGuard' 'Waiting Room scan: skipped (no active Zoom meeting detected)' 30
        Update-ZoomAdmitButtonVisual -Armed $false
        $script:_waitingRoomHasUnknownWaiting = $false
        return
    }
    if (-not $script:UIAutomationAvailable) {
        Write-ThrottledLog 'WaitingRoomGuard' 'Waiting Room scan: skipped (UI Automation not available)' 30
        Update-ZoomAdmitButtonVisual -Armed $false
        $script:_waitingRoomHasUnknownWaiting = $false
        return
    }
    # Don't stomp an existing orange "unknown guest waiting" state back to green just because a
    # new scan cycle is kicking off - only the scan's own completion handler below (which knows
    # the current StillWaiting count) is allowed to change the color while someone is waiting.
    if (-not $script:_waitingRoomHasUnknownWaiting) {
        Update-ZoomAdmitButtonVisual -Armed $true
    }

    # Pause between scans (set when the last scan finished): a scan that takes 20-30 s must not be followed at once by the next
    if ((Get-Date) -lt $script:_waitingRoomNextAt) { Register-ZoomScanLoad 'WaitingRoom' 'paced'; return }

    $waitScript = {
        param($KnownList, $AttemptSnapshot, $CooldownMs)
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $steps = New-Object System.Text.StringBuilder   # diagnostics: ms since the scan started at the end of each step (logged with the scan time)
        $cacheWhy = ''                                  # diagnostics: why the participant list could not be remembered / reused
        try {
            Add-Type -AssemblyName UIAutomationClient -ErrorAction SilentlyContinue
            Add-Type -AssemblyName UIAutomationTypes  -ErrorAction SilentlyContinue
            Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue

            # Duplicated from Test-ZoomAutoAdmitKnown/Get-NormalizedZoomName (main runspace
            # functions aren't visible inside this background runspace) — keep in sync.
            $normalize = {
                param($nm)
                if ([string]::IsNullOrWhiteSpace($nm)) { return '' }
                $x = $nm.Trim().ToLowerInvariant()
                $x = $x -replace '\s*\((host|co-host|guest|phone|ipad|iphone)\)\s*$', ''
                $x = $x -replace '\s*-\s*(iphone|ipad|android|phone)\s*$', ''
                $x = $x -replace '\s+', ' '
                return $x.Trim()
            }

            $root = [System.Windows.Automation.AutomationElement]::RootElement
            $scope = [System.Windows.Automation.TreeScope]::Subtree
            $nameProp = [System.Windows.Automation.AutomationElement]::NameProperty
            $typeProp = [System.Windows.Automation.AutomationElement]::ControlTypeProperty
            $winType = [System.Windows.Automation.ControlType]::Window

            $nCond = New-Object System.Windows.Automation.PropertyCondition($nameProp, 'Zoom Meeting')
            $tCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, $winType)
            $zCond = New-Object System.Windows.Automation.AndCondition($nCond, $tCond)
            # Top-level windows are direct children of the Desktop root - Children scope finds it just
            # as reliably as Subtree but without descending into every other open window's full UI tree
            # (that full-system walk was a major cause of this scan sometimes taking 20-30s+/getting "stuck").
            $zoomWin = (& { param($r, $c) $all = $r.FindAll([System.Windows.Automation.TreeScope]::Children, $c); if (-not $all -or $all.Count -eq 0) { return $null }; if ($all.Count -eq 1) { return $all.Item(0) }; $mt = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, 'Meeting tools'); $best = $null; $bestA = -1.0; for ($i = 0; $i -lt $all.Count; $i++) { $w = $all.Item($i); try { if ($w.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $mt)) { return $w }; if ($w.Current.IsOffscreen) { continue }; $br = $w.Current.BoundingRectangle; $a = [double]$br.Width * [double]$br.Height; if ($a -gt $bestA) { $best = $w; $bestA = $a } } catch {} }; if ($best) { return $best }; return $all.Item(0) } $root $zCond)   # real meeting window (the one with "Meeting tools"), not a floating video window or a stale one left after a reconnect
            if (-not $zoomWin) { return @{ WindowFound = $false; ElapsedMs = $sw.ElapsedMilliseconds } }
            [void]$steps.Append("window@$($sw.ElapsedMilliseconds) ")

            $listItemCond = New-Object System.Windows.Automation.PropertyCondition($typeProp, [System.Windows.Automation.ControlType]::ListItem)

            # Really bring the Zoom meeting window to the front before sending the Space key. Element.SetFocus() alone
            # does not do that (our own always-on-top window or another app may be in front), so the key was lost.
            $focusZoom = {
                $zh = [IntPtr]::Zero
                try { $zh = [IntPtr][int]$zoomWin.Current.NativeWindowHandle } catch {}
                if ($zh -ne [IntPtr]::Zero) { try { [Win32JWL]::ForceSetForeground($zh) } catch {} }
                else { try { $zoomWin.SetFocus() } catch {} }
                Start-Sleep -Milliseconds 350
            }

            # Confirmed via Accessibility Insights: Zoom exposes no separate "Admit" button.
            # Each waiting participant is a ListItem whose Name IS the instruction, e.g.
            # "Nicki von Papen, Press Space to admit" — and the "Waiting room (N)" group
            # header is also a ListItem. Classifies a set of ListItems already found under
            # some search root; returns whether anything relevant was found at all.
            $classify = {
                param($items, $AttemptSnapshot, $CooldownMs)
                $h = New-Object System.Collections.Generic.List[string]
                $w = New-Object System.Collections.Generic.List[string]
                $a = New-Object System.Collections.Generic.List[string]
                $f = New-Object System.Collections.Generic.List[hashtable]
                $attempted = New-Object System.Collections.Generic.List[string]
                # Captured lazily on the first person in this batch that actually needs the
                # SendKeys fallback, and restored once at the end - so admitting several people
                # in the same scan only flickers focus once, not once per person.
                $batchPrevFg = $null
                for ($i = 0; $i -lt $items.Count; $i++) {
                    $li = $items.Item($i)
                    $n = ''; try { $n = $li.Current.Name } catch {}
                    if ([string]::IsNullOrWhiteSpace($n)) { continue }
                    if ($n -match '^Waiting [Rr]oom \(\d+\)') {
                        $h.Add($n)
                    }
                    elseif ($n -match '^(.+),\s*Press Space to admit$') {
                        $personName = $matches[1]
                        $norm = & $normalize $personName
                        $knownAutoAdmit = $false
                        foreach ($k in $KnownList) {
                            if ($k.NormalizedName -eq $norm -and $k.AutoAdmit) { $knownAutoAdmit = $true; break }
                        }
                        if ($knownAutoAdmit) {
                            # Skip re-attempting (and re-stealing focus) if we already tried this
                            # person within the cooldown window - Zoom may just be slow to actually
                            # remove them from the list after a successful admit.
                            $lastAttempt = $null
                            foreach ($la in $AttemptSnapshot) { if ($la.NormalizedName -eq $norm) { $lastAttempt = $la.LastAttempt; break } }
                            if ($lastAttempt -and ((Get-Date) - $lastAttempt).TotalMilliseconds -lt $CooldownMs) {
                                $w.Add($personName)
                                continue
                            }
                            $attempted.Add($personName)
                            # Only report success if DoDefaultAction (the actual admit trigger)
                            # genuinely completed without throwing - a stale/detached element
                            # reference (common on this system given 10-25s+ scan times, during
                            # which Zoom's own UI can rebuild the list) throws here, and silently
                            # swallowing that previously caused false "admitted" log lines while
                            # the person stayed stuck in the waiting room every cycle.
                            $actionError = $null
                            try {
                                $sel = $li.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern)
                                if ($sel) { $sel.Select() }
                            }
                            catch { $actionError = "Select failed: $_" }
                            if (-not $actionError) {
                                try {
                                    # LegacyIAccessiblePattern.LookupById(10018) returns a null pattern here,
                                    # and the ListItem itself rejects SetFocus ("Target element cannot
                                    # receive focus" - it's a static row, not a focusable control). Try
                                    # InvokePattern first; if unsupported, briefly focus the Zoom window
                                    # (which IS focusable) and send the literal key the item's own
                                    # accessible name instructs ("Press Space to admit"), then restore
                                    # whatever window the user was actually working in - otherwise Zoom
                                    # would steal focus/cursor away from the user on every scan cycle.
                                    $invoked = $false
                                    try {
                                        $ip = $li.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern)
                                        if ($ip) { $ip.Invoke(); $invoked = $true }
                                    }
                                    catch {}
                                    if (-not $invoked) {
                                        if (-not $batchPrevFg) { $batchPrevFg = [Win32JWL]::GetForegroundWindow() }
                                        & $focusZoom
                                        # Put keyboard focus on the participant list and re-select this person's row, so the Space key lands on it
                                        try { if ($global:_jwlWaitList) { $global:_jwlWaitList.SetFocus() } } catch {}
                                        try { $selF = $li.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern); if ($selF) { $selF.Select() } } catch {}
                                        Start-Sleep -Milliseconds 120
                                        [System.Windows.Forms.SendKeys]::SendWait(' ')
                                        Start-Sleep -Milliseconds 50
                                    }
                                }
                                catch { $actionError = "Admit action failed: $_" }
                            }
                            # Slow PCs: the keystroke can get lost (Zoom not focused yet). Check that the row really went
                            # away and retry once right away, instead of waiting for the next scan + cooldown.
                            if (-not $actionError) {
                                Start-Sleep -Milliseconds 1200
                                $stillListed = $false
                                try { if ([string]$li.Current.Name -match 'Press Space to admit$') { $stillListed = $true } } catch { $stillListed = $false }
                                if ($stillListed) {
                                    try {
                                        if (-not $batchPrevFg) { $batchPrevFg = [Win32JWL]::GetForegroundWindow() }
                                        & $focusZoom
                                        try { if ($global:_jwlWaitList) { $global:_jwlWaitList.SetFocus() } } catch {}
                                        try { $sel2 = $li.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern); if ($sel2) { $sel2.Select() } } catch {}
                                        Start-Sleep -Milliseconds 300
                                        [System.Windows.Forms.SendKeys]::SendWait(' ')
                                        Start-Sleep -Milliseconds 1200
                                        $stillListed = $false
                                        try { if ([string]$li.Current.Name -match 'Press Space to admit$') { $stillListed = $true } } catch { $stillListed = $false }
                                    }
                                    catch {}
                                    # Last resort: a real "Admit" button inside this person's own row (never "Admit All")
                                    $rowButtons = ''
                                    if ($stillListed) {
                                        try {
                                            $rb = $li.FindAll([System.Windows.Automation.TreeScope]::Descendants, (New-Object System.Windows.Automation.PropertyCondition($typeProp, [System.Windows.Automation.ControlType]::Button)))
                                            $names = New-Object System.Collections.Generic.List[string]
                                            for ($b = 0; $b -lt $rb.Count; $b++) {
                                                $bn = ''; try { $bn = $rb.Item($b).Current.Name } catch {}
                                                if ($bn) { $names.Add($bn) }
                                                if ($bn -match '^Admit$') {
                                                    $bi = $rb.Item($b).GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern)
                                                    if ($bi) { $bi.Invoke(); Start-Sleep -Milliseconds 1200 }
                                                    break
                                                }
                                            }
                                            $rowButtons = ($names -join '; ')
                                            $stillListed = $false
                                            try { if ([string]$li.Current.Name -match 'Press Space to admit$') { $stillListed = $true } } catch { $stillListed = $false }
                                        }
                                        catch {}
                                    }
                                    if ($stillListed) {
                                        $fgNow = ''; $fgIsZoom = $false
                                        try {
                                            $fgH = [Win32JWL]::GetForegroundWindow()
                                            $sbT = New-Object System.Text.StringBuilder 120; [void][Win32JWL]::GetWindowText($fgH, $sbT, 120); $fgNow = $sbT.ToString()
                                            $fgIsZoom = ($fgH -eq [IntPtr][int]$zoomWin.Current.NativeWindowHandle)
                                        }
                                        catch {}
                                        # Every top-level Zoom window (main menu, meeting, dual-monitor output ...) with its position
                                        $zw = ''
                                        try {
                                            $zpid = $zoomWin.Current.ProcessId
                                            $tops = $root.FindAll([System.Windows.Automation.TreeScope]::Children, (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty, $zpid)))
                                            $zl = New-Object System.Collections.Generic.List[string]
                                            for ($t = 0; $t -lt $tops.Count; $t++) {
                                                $te = $tops.Item($t)
                                                $br = $te.Current.BoundingRectangle
                                                $zl.Add("'$($te.Current.Name)' @$([int]$br.X),$([int]$br.Y) $([int]$br.Width)x$([int]$br.Height)")
                                            }
                                            $zw = $zl -join ' | '
                                        }
                                        catch {}
                                        $actionError = "row still in the waiting room after 2 tries (foreground: '$fgNow', is meeting window: $fgIsZoom; row buttons: '$rowButtons'; Zoom windows: $zw)"
                                    }
                                }
                            }
                            if ($actionError) {
                                $f.Add(@{ Name = $personName; Error = $actionError })
                                $w.Add($personName)
                            }
                            else {
                                $a.Add($personName)
                            }
                        }
                        else {
                            $w.Add($personName)
                        }
                    }
                }
                if ($batchPrevFg -and $batchPrevFg -ne [IntPtr]::Zero) { try { [Win32JWL]::SetForegroundWindow($batchPrevFg) | Out-Null } catch {} }
                return , @($h, $w, $a, $f, $attempted)
            }

            # Confirmed via live testing (2026-09-07): scanning the whole Zoom Meeting window
            # directly finds the participant list reliably; an earlier attempt to scope this
            # to a "ContentLeftPanel" child window (an unverified guess) never found anything.
            # Fast path: the participant list element is found once by a full search and then remembered (this runspace is
            # persistent), so later scans only read its direct rows - milliseconds instead of seconds. A full search is repeated ONLY
            # when the remembered list stops answering (no periodic full search: with the polls panel open one takes a minute, and every
            # other scan queues up behind it). The list is recognised by its rows (they say "Computer audio muted", "Video on/off", "Press tab for
            # more options", "Press Space to admit"), not by "every list row in the window": other lists (poll answers, chat) have rows too.
            # The speaker / microphone drop-downs have entries like "Speakers (2- USB Audio Device)", so a bare "audio" must NOT count as a
            # participant row (it made the list never be remembered: every scan was a full 20 s search).
            $isPartRow = { param($nm) ($nm -match '(?i)(computer|phone|telephone|dial[- ]?in) audio|audio (muted|unmuted|on|off)|video (on|off)|press tab for more options|press space to admit|^waiting room \(\d+\)') }
            $items = $null
            $fastScan = $false
            if ($global:_jwlWaitList) {
                try {
                    $items = $global:_jwlWaitList.FindAll([System.Windows.Automation.TreeScope]::Children, $listItemCond)
                    if ($items.Count -eq 0) { $items = $null }
                    else {
                        # Answering but no longer a participants list (rebuilt panel): search again
                        $anyPart = $false
                        for ($i = 0; $i -lt $items.Count -and -not $anyPart; $i++) {
                            $pn = ''
                            try { $pn = $items.Item($i).Current.Name } catch {}
                            if ($pn -and (& $isPartRow $pn)) { $anyPart = $true }
                        }
                        if (-not $anyPart) { $items = $null }
                    }
                }
                catch { $items = $null }
                if ($items) { $fastScan = $true } else { $global:_jwlWaitList = $null; $cacheWhy = 'remembered list gone' }
            }
            if (-not $items) {
                # The row names are read with the search in one call (CacheRequest), not one cross-process call per row
                $cr = New-Object System.Windows.Automation.CacheRequest
                $cr.Add($nameProp)
                $act = $cr.Activate()
                try {
                    $items = $zoomWin.FindAll($scope, $listItemCond)
                    [void]$steps.Append("list-search@$($sw.ElapsedMilliseconds) ")
                    $global:_jwlWaitList = $null
                    $expected = 0; $firstRow = $null
                    for ($i = 0; $i -lt $items.Count; $i++) {
                        $n = ''
                        try { $n = $items.Item($i).Cached.Name } catch {}
                        if ($n -and (& $isPartRow $n)) { $expected++; if (-not $firstRow) { $firstRow = $items.Item($i) } }
                    }
                    if ($firstRow) {
                        # Remember the list only if its direct rows hold exactly the participant rows the full search found
                        try {
                            $parentList = [System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($firstRow)
                            if ($parentList) {
                                $directRows = $parentList.FindAll([System.Windows.Automation.TreeScope]::Children, $listItemCond)
                                $got = 0
                                for ($j = 0; $j -lt $directRows.Count; $j++) {
                                    $dn = ''
                                    try { $dn = $directRows.Item($j).Cached.Name } catch {}
                                    if ($dn -and (& $isPartRow $dn)) { $got++ }
                                }
                                if ($got -eq $expected) { $global:_jwlWaitList = $parentList; $cacheWhy = "list remembered ($got participant rows of $($items.Count) list rows)" }
                                else { $cacheWhy = "not remembered: $got of $expected participant rows are in the first list; parent type $($parentList.Current.ControlType.ProgrammaticName)" }
                            }
                            else { $cacheWhy = 'not remembered: first participant row has no parent' }
                        }
                        catch { $cacheWhy = "not remembered: error $($_.Exception.Message)" }
                    }
                    elseif ($items.Count -gt 0) { $cacheWhy = "not remembered: no participant row among $($items.Count) list rows" }
                    else { $cacheWhy = 'no list rows found' }
                }
                finally { $act.Dispose() }
            }
            $totalListItems = $items.Count
            $res = & $classify $items $AttemptSnapshot $CooldownMs
            [void]$steps.Append("classify@$($sw.ElapsedMilliseconds) ")
            $waitingRoomHeaders = $res[0]; $stillWaiting = $res[1]; $autoAdmitted = $res[2]; $admitFailures = $res[3]; $attemptedNames = $res[4]

            return @{
                WindowFound    = $true
                Headers        = @($waitingRoomHeaders)
                StillWaiting   = @($stillWaiting)
                AutoAdmitted   = @($autoAdmitted)
                AdmitFailures  = @($admitFailures)
                Attempted      = @($attemptedNames)
                TotalListItems = $totalListItems
                Fast           = $fastScan
                Steps          = $steps.ToString()
                CacheWhy       = $cacheWhy
                ElapsedMs      = $sw.ElapsedMilliseconds
            }
        }
        catch { return @{ WindowFound = $false; Error = "$_"; ElapsedMs = $sw.ElapsedMilliseconds } }
    }

    $rs = $script:_waitingRoomRS
    if (-not $rs -or $rs.RunspaceStateInfo.State -ne 'Opened') {
        $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
        $rs.ApartmentState = 'STA'
        $rs.ThreadOptions = 'ReuseThread'
        $rs.Open()
        $script:_waitingRoomRS = $rs
    }

    $knownSnapshot = @($script:ZoomAutoAdmitList | ForEach-Object { @{ NormalizedName = $_.NormalizedName; AutoAdmit = [bool]$_.AutoAdmit } })
    $attemptSnapshot = @($script:_waitingRoomLastAttempt.Keys | ForEach-Object { @{ NormalizedName = $_; LastAttempt = $script:_waitingRoomLastAttempt[$_] } })
    $cooldownMs = [int]$script:_waitingRoomAdmitCooldownMs

    $ps = [System.Management.Automation.PowerShell]::Create()
    $ps.Runspace = $rs
    if (Test-ZoomHelperWaitingEnabled) {
        $zpw = Get-ZoomHelperPaths
        [void]$ps.AddScript($script:ZoomHelperWaitingScript).AddArgument($zpw.Client).AddArgument($zpw.Helper).AddArgument($knownSnapshot).AddArgument($attemptSnapshot).AddArgument($cooldownMs)
    }
    else { [void]$ps.AddScript($waitScript).AddArgument($knownSnapshot).AddArgument($attemptSnapshot).AddArgument($cooldownMs) }
    $script:_waitingRoomPS = $ps
    $script:_waitingRoomAsyncResult = $ps.BeginInvoke()
    $wrPrevStart = $script:_waitingRoomScanStartedAt
    $script:_waitingRoomScanStartedAt = Get-Date
    $script:_waitingRoomScanIntervalMs = if ($wrPrevStart) { [int](($script:_waitingRoomScanStartedAt - $wrPrevStart).TotalMilliseconds) } else { 0 }
    Register-ZoomScanLoad 'WaitingRoom' 'start'

    if ($script:_waitingRoomPollTimer -and -not $script:_waitingRoomPollTimer.IsDisposed) {
        $script:_waitingRoomPollTimer.Stop(); $script:_waitingRoomPollTimer.Dispose()
    }
    $pollTimer = New-Object System.Windows.Forms.Timer
    $script:_waitingRoomPollTimer = $pollTimer
    $pollTimer.Interval = 200
    $pollTimer.Add_Tick({
            param($tickSrc, $tickArgs)
            $pollTimer = $tickSrc   # the function-local $pollTimer is gone once the function returns
            try {
                if (-not $script:_waitingRoomAsyncResult -or -not $script:_waitingRoomAsyncResult.IsCompleted) { return }
                try { $pollTimer.Stop(); $pollTimer.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-WaitingRoomRunspace (pollTimer Tick) #1' "Zoom: ignored error in Start-WaitingRoomRunspace (pollTimer Tick) #1 - $($_.Exception.Message)" 300 } }
                if ([object]::ReferenceEquals($script:_waitingRoomPollTimer, $pollTimer)) { $script:_waitingRoomPollTimer = $null }

                $result = $null
                try {
                    $out = $script:_waitingRoomPS.EndInvoke($script:_waitingRoomAsyncResult)
                    if ($out -and $out.Count -gt 0) { $result = $out[0] }
                }
                catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-WaitingRoomRunspace (pollTimer Tick) #2' "Zoom: ignored error in Start-WaitingRoomRunspace (pollTimer Tick) #2 - $($_.Exception.Message)" 300 } }
                $script:_waitingRoomAsyncResult = $null
                try { $script:_waitingRoomPS.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-WaitingRoomRunspace (pollTimer Tick) #3' "Zoom: ignored error in Start-WaitingRoomRunspace (pollTimer Tick) #3 - $($_.Exception.Message)" 300 } }
                $script:_waitingRoomPS = $null

                # Pause before the next scan, in proportion to how long this one took (see Get-ZoomScanPauseMs). While guests are
                # arriving (one was seen waiting or admitted in the last WaitingRoomBusySec) the short pause applies below.
                $wrPace = $script:_zoomPace
                $wrScanMs = if ($script:_waitingRoomScanStartedAt) { [int]((Get-Date) - $script:_waitingRoomScanStartedAt).TotalMilliseconds } else { 0 }
                Register-ZoomScanLoad 'WaitingRoom' 'end' $wrScanMs $(if ($result -and $result['HelperMs']) { [int]$result['HelperMs'] } else { 0 })
                $script:_waitingRoomNextAt = (Get-Date).AddMilliseconds((Get-ZoomWaitingRoomPauseMs $wrScanMs $false))

                if ($result -and $result['UsedHelper']) {
                    try { if ($result['HelperPid']) { $script:_zoomHelperPids.WaitingRoom = [int]$result['HelperPid'] } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-WaitingRoomRunspace (pollTimer Tick) #4' "Zoom: ignored error in Start-WaitingRoomRunspace (pollTimer Tick) #4 - $($_.Exception.Message)" 300 } }
                    if ($result['HelperStartMs']) { Log "Zoom helper (waiting room): started in $($result['HelperStartMs']) ms" }
                    foreach ($hl in @($result['HelperLog'])) { if ($hl) { Log "Zoom helper (waiting room): $hl" } }
                    if ($result['HelperRecovered']) { Log 'Zoom helper (waiting room): the Zoom window was unreadable and is readable again after the helper recreated its UI Automation connection' }
                    if ($result['HelperError']) {
                        $script:_zoomHelperWaitFails = 1 + [int]$script:_zoomHelperWaitFails
                        if ($script:_zoomHelperWaitFails -ge 3) {
                            $script:_zoomHelperWaitFails = 0
                            $script:_zoomHelperWaitRetryAt = (Get-Date).AddMinutes(5)
                            Log 'Zoom helper (waiting room): 3 failed reads in a row - the built-in reader is used for the next 5 minutes'
                        }
                    }
                    else { $script:_zoomHelperWaitFails = 0 }
                }
                if (-not $result -or -not $result['WindowFound']) {
                    $err = if ($result -and $result['Error']) { $result['Error'] } else { 'zoom_window_not_found' }
                    $elapsed = if ($result -and $result['ElapsedMs']) { $result['ElapsedMs'] } else { 0 }
                    Write-ThrottledLog 'WaitingRoomScan' "Waiting Room scan: no result ($err) after ${elapsed}ms" 15
                    return
                }
                # The user stopped Auto-Admit while this scan was running: don't re-arm the button.
                if (-not $script:_waitingRoomAutoAdmitStarted) { return }
                $headers = @($result['Headers'])
                $stillWaiting = @($result['StillWaiting'])
                $autoAdmitted = @($result['AutoAdmitted'])
                $admitFailures = @($result['AdmitFailures'])
                $attemptedNames = @($result['Attempted'])
                Write-ThrottledLog 'WaitingRoomTiming' "Waiting Room scan: completed in $($result['ElapsedMs'])ms ($($result['TotalListItems']) list items scanned$(if ($result['Fast']) { ', fast' })) | steps (ms since scan start): $($result['Steps'])$(if ($result['CacheWhy']) { "| list: $($result['CacheWhy'])" })" 30
                foreach ($h in $headers) { Log "Waiting Room scan: header text = '$h'" }
                foreach ($p in $stillWaiting) { Log "Waiting Room scan: participant - '$p'" }
                foreach ($fail in $admitFailures) { Log "Zoom Auto-Admit: FAILED to admit '$($fail['Name'])' - $($fail['Error'])" }

                # Admission delay: remember when each guest was first seen waiting (at the latest the start of this scan), and keep the
                # short pause while guests are arriving so admitting stays as quick as before.
                $wrSeenAt = if ($script:_waitingRoomScanStartedAt) { $script:_waitingRoomScanStartedAt } else { Get-Date }
                foreach ($n in (@($stillWaiting) + @($autoAdmitted))) {
                    $seenKey = Get-NormalizedZoomName $n
                    if (-not $script:_waitingRoomFirstSeen.ContainsKey($seenKey)) { $script:_waitingRoomFirstSeen[$seenKey] = $wrSeenAt }
                }
                if ($stillWaiting.Count -gt 0 -or $autoAdmitted.Count -gt 0) { $script:_waitingRoomLastActiveAt = Get-Date }
                $wrBusy = [bool]($script:_waitingRoomLastActiveAt -and ((Get-Date) - $script:_waitingRoomLastActiveAt).TotalSeconds -lt $wrPace.WaitingRoomBusySec)
                if ($wrBusy) { $script:_waitingRoomNextAt = (Get-Date).AddMilliseconds((Get-ZoomWaitingRoomPauseMs $wrScanMs $true)) }
                $wrNewMode = if (-not $wrBusy -and (Test-ZoomWaitingRoomEased)) { 'EASED' } else { 'NORMAL' }
                if ($wrNewMode -ne $script:_waitingRoomMode) {
                    $script:_waitingRoomMode = $wrNewMode
                    if ($wrNewMode -eq 'EASED') { Log "Zoom Auto-Admit: Waiting Room scan EASED (one scan every $([int]($wrPace.WaitingRoomEasedMs / 1000)) s or more) - live meeting minute $($wrPace.WaitingRoomEaseFromMinute)+, nobody waiting" }
                    else { Log "Zoom Auto-Admit: Waiting Room scan back to NORMAL (one scan every $([int]($wrPace.WaitingRoomMinMs / 1000)) s) - $(if ($wrBusy) { 'a guest was seen' } else { 'no live meeting' })" }
                }

                # Record when each person was actually attempted this cycle so the next scan's
                # cooldown check (in the background runspace) can skip re-attempting them too soon.
                $nowStamp = Get-Date
                foreach ($name in $attemptedNames) { $script:_waitingRoomLastAttempt[(Get-NormalizedZoomName $name)] = $nowStamp }

                foreach ($name in $autoAdmitted) {
                    $admitKey = Get-NormalizedZoomName $name
                    $listedMs = if ($script:_waitingRoomFirstSeen.ContainsKey($admitKey)) { [int]((Get-Date) - $script:_waitingRoomFirstSeen[$admitKey]).TotalMilliseconds } else { $wrScanMs }
                    $script:_waitingRoomFirstSeen.Remove($admitKey)
                    $script:_waitingRoomAdmitStats.N++
                    $script:_waitingRoomAdmitStats.TotalMs += $listedMs
                    if ($listedMs -gt $script:_waitingRoomAdmitStats.MaxMs) { $script:_waitingRoomAdmitStats.MaxMs = $listedMs }
                    Log "Zoom Auto-Admit: admitted '$name' automatically (first seen waiting ${listedMs}ms earlier; scan took ${wrScanMs}ms, scans start every ~$($script:_waitingRoomScanIntervalMs)ms)"
                    Add-ZoomAdmissionLogEntry -Name $name -Action 'Auto-Admitted'
                }

                # Disappearance detection: anyone waiting last scan but not now, and not just
                # auto-admitted above, was handled manually in Zoom's own UI (admitted or denied).
                $currentNorms = New-Object System.Collections.Generic.HashSet[string]
                foreach ($n in $stillWaiting) { [void]$currentNorms.Add((Get-NormalizedZoomName $n)) }
                foreach ($n in $autoAdmitted) { [void]$currentNorms.Add((Get-NormalizedZoomName $n)) }

                foreach ($prevNorm in @($script:_waitingRoomPrevNames.Keys)) {
                    if ($currentNorms.Contains($prevNorm)) { continue }
                    $displayName = $script:_waitingRoomPrevNames[$prevNorm]
                    if (Test-ZoomAutoAdmitKnown $displayName) { continue }  # already decided before, don't re-ask
                    if ($script:_waitingRoomPromptedNames.Contains($prevNorm)) { continue }
                    [void]$script:_waitingRoomPromptedNames.Add($prevNorm)
                    Show-ZoomAddToAutoAdmitPrompt -Name $displayName
                }

                # Rebuild the "who's waiting" snapshot for next cycle's disappearance check
                $script:_waitingRoomPrevNames = @{}
                foreach ($n in $stillWaiting) { $script:_waitingRoomPrevNames[(Get-NormalizedZoomName $n)] = $n }

                # Clear cooldown entries for anyone no longer in the waiting room - a genuine
                # rejoin must never inherit a stale cooldown from a previous, unrelated visit.
                foreach ($norm in @($script:_waitingRoomLastAttempt.Keys)) {
                    if (-not $currentNorms.Contains($norm)) { $script:_waitingRoomLastAttempt.Remove($norm) }
                }
                foreach ($norm in @($script:_waitingRoomFirstSeen.Keys)) {
                    if (-not $currentNorms.Contains($norm)) { $script:_waitingRoomFirstSeen.Remove($norm) }
                }

                # Admit button doubles as a status indicator: orange while someone unrecognized
                # is waiting, green (armed/active) when the waiting room is empty.
                if ($btnAdmit) {
                    if ($stillWaiting.Count -gt 0) {
                        $script:_waitingRoomHasUnknownWaiting = $true
                        Stop-AdmitHeartbeat
                        $btnAdmit.BackColor = [Drawing.Color]::FromArgb(255, 140, 0)
                        $btnAdmit.Text = 'Admit'
                        if ($script:lblAdmitBadge) {
                            $script:lblAdmitBadge.Text = "Waiting: $($stillWaiting.Count)"
                            $script:lblAdmitBadge.Visible = $true
                        }
                    }
                    else {
                        $script:_waitingRoomHasUnknownWaiting = $false
                        Update-ZoomAdmitButtonVisual -Armed $true
                    }
                }
            }
            catch { Log "Waiting Room scan poll-check error: $_" }
        })
    $pollTimer.Start()
}

function Start-WaitingRoomMonitoring {
    if (-not [bool]$script:Cfg.Zoom.WaitingRoomAutoAdmit) {
        Log "Zoom Auto-Admit: Waiting Room monitor not started (feature disabled in Settings)"
        return
    }
    if ($script:WaitingRoomMonitorTimer -and -not $script:WaitingRoomMonitorTimer.IsDisposed -and $script:WaitingRoomMonitorTimer.Enabled) { return }  # already running
    $script:WaitingRoomMonitorTimer = New-Object System.Windows.Forms.Timer
    $script:WaitingRoomMonitorTimer.Interval = 3000
    $script:WaitingRoomMonitorTimer.Add_Tick({
            if ($script:ShuttingDown) { $script:WaitingRoomMonitorTimer.Stop(); return }
            if (-not [bool]$script:Cfg.Zoom.WaitingRoomAutoAdmit) {
                $script:WaitingRoomMonitorTimer.Stop()
                $script:_waitingRoomHasUnknownWaiting = $false
                Update-ZoomAdmitButtonVisual -Armed $false
                Log "Zoom Auto-Admit: Waiting Room monitor stopped (feature disabled in Settings)"
                return
            }
            try { Start-WaitingRoomRunspace } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-WaitingRoomMonitoring (WaitingRoomMonitorTimer Tick) #1' "Zoom: ignored error in Start-WaitingRoomMonitoring (WaitingRoomMonitorTimer Tick) #1 - $($_.Exception.Message)" 300 } }
        })
    $script:WaitingRoomMonitorTimer.Start()
    Log "Zoom Auto-Admit: Waiting Room monitor started (polling every 3 s)"
}

function Stop-WaitingRoomMonitoring {
    if ($script:WaitingRoomMonitorTimer -and -not $script:WaitingRoomMonitorTimer.IsDisposed) {
        try { $script:WaitingRoomMonitorTimer.Stop() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-WaitingRoomMonitoring #1' "Zoom: ignored error in Stop-WaitingRoomMonitoring #1 - $($_.Exception.Message)" 300 } }
    }
    $script:_waitingRoomAutoAdmitStarted = $false
    $script:_waitingRoomHasUnknownWaiting = $false
    Update-ZoomAdmitButtonVisual -Armed $false
}

# ##==========================================================================
# ## [ZOOM-JOIN] Joining the meeting - Join / refresh, the join watchdog and the link launch.
# ##==========================================================================

function Start-ZoomJoinWatchdog {
    # Zoom sometimes takes the Join click but never opens the meeting window (seen: 2 minutes of "no_window" until the
    # operator pressed Join Zoom again). 60 s after the click, with still no meeting window, join once more by itself.
    try { if ($script:_joinWatchTimer) { $script:_joinWatchTimer.Stop(); $script:_joinWatchTimer.Dispose() } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomJoinWatchdog #1' "Zoom: ignored error in Start-ZoomJoinWatchdog #1 - $($_.Exception.Message)" 300 } }
    $t = New-Object System.Windows.Forms.Timer
    $t.Interval = 60000
    $t.Add_Tick({
            try {
                $script:_joinWatchTimer.Stop(); $script:_joinWatchTimer.Dispose(); $script:_joinWatchTimer = $null
                if ($script:ShuttingDown -or $script:ZoomParticipantFound -or $script:_zoomJoinInProgress) { return }
                $hasMeetingWindow = @(Get-Process -Name 'Zoom' -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -like '*Zoom Meeting*' }).Count -gt 0
                if ($hasMeetingWindow) { return }
                if ($script:_joinWatchdogUsed) { Log 'Zoom Join: still no meeting window 60 s after Join was clicked again - please check Zoom'; return }
                $script:_joinWatchdogUsed = $true
                Log 'Zoom Join: no meeting window 60 s after Join was clicked - joining again (once)'
                Start-ZoomJoinMeeting
            }
            catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomJoinWatchdog (t Tick) #1' "Zoom: ignored error in Start-ZoomJoinWatchdog (t Tick) #1 - $($_.Exception.Message)" 300 } }
        })
    $script:_joinWatchTimer = $t
    $t.Start()
}

function Start-ZoomJoinMeeting {
    try {
        # Validate Meeting ID is provided
        if ([string]::IsNullOrWhiteSpace($script:Cfg.Zoom.JoinMeetingID)) {
            Log "Join Meeting: No Meeting ID configured - please configure in Zoom settings"
            [System.Windows.Forms.MessageBox]::Show(
                $script:form,
                "No Meeting ID is configured.`n`nPlease go to Settings and enter your Zoom Meeting ID before joining.",
                "Meeting ID Not Configured",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Warning
            ) | Out-Null
            return
        }
        
        Log "Starting Zoom Join Meeting automation..."
        Log "Meeting ID: '$($script:Cfg.Zoom.JoinMeetingID)'"
        Log "Display Name: '$($script:Cfg.Zoom.JoinDisplayName)'"
        
        # Update status if we have a status label
        try { 
            if ($script:sbLeft -and -not $script:sbLeft.IsDisposed) { 
                $script:sbLeft.Text = "Launching Zoom..." 
            } 
        }
        catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomJoinMeeting #1' "Zoom: ignored error in Start-ZoomJoinMeeting #1 - $($_.Exception.Message)" 300 } }
        
        # Note: We don't need to manually start Zoom - the URL scheme will handle this
        
        # Update status
        try { 
            if ($script:sbLeft -and -not $script:sbLeft.IsDisposed) { 
                $script:sbLeft.Text = "Joining meeting directly..." 
            } 
        }
        catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomJoinMeeting #2' "Zoom: ignored error in Start-ZoomJoinMeeting #2 - $($_.Exception.Message)" 300 } }
        
        # Use Zoom URL scheme for direct meeting join (much more reliable!)
        # Strip spaces from meeting ID — spaces in confno= break the URL on some systems
        $cleanMeetingId = ($script:Cfg.Zoom.JoinMeetingID -replace '\s', '')
        $meetingUrl = "zoommtg://zoom.us/join?confno=$cleanMeetingId"
        
        # Add display name if configured (simple URL encoding)
        if (-not [string]::IsNullOrWhiteSpace($script:Cfg.Zoom.JoinDisplayName)) {
            $encodedName = [System.Uri]::EscapeDataString($script:Cfg.Zoom.JoinDisplayName)
            $meetingUrl += "&uname=$encodedName"
        }
        
        # Add password if configured  
        if (-not [string]::IsNullOrWhiteSpace($script:Cfg.Zoom.JoinMeetingPassword)) {
            $encodedPassword = [System.Uri]::EscapeDataString($script:Cfg.Zoom.JoinMeetingPassword)
            $meetingUrl += "&pwd=$encodedPassword"
        }

        $safeMeetingUrl = $meetingUrl -replace '([?&]pwd=)[^&]*', '$1***'
        Log "Launching Zoom with URL: $safeMeetingUrl"
        
        try {
            # Zoom not running at all: start Zoom itself first and wait for its main window. Opened only by the
            # join link, a cold Zoom sometimes stays completely hidden and never shows the Join dialog.
            if (-not (Get-Process -Name 'Zoom' -ErrorAction SilentlyContinue)) {
                $zoomExe = Test-ZoomInstalled
                if ($zoomExe) {
                    Log 'Zoom Join: Zoom is not running - starting Zoom first, then joining'
                    $zproc = Start-Process -FilePath $zoomExe -WindowStyle Normal -PassThru
                    Log "Zoom Join: Zoom started directly by the app (process $($zproc.Id) is a child process of the app, window style Normal)"
                    # A Zoom that is still starting shows only an empty window frame: nothing may read it until it has loaded
                    Start-ZoomColdGate
                    $zsw = [System.Diagnostics.Stopwatch]::StartNew()
                    $zReady = $false
                    while ($zsw.ElapsedMilliseconds -lt 25000) {
                        Wait-UiPumped 500
                        if (Get-Process -Name 'Zoom' -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle }) { $zReady = $true; break }
                    }
                    if ($zReady) {
                        Wait-UiPumped 5000   # Zoom's main window shows before it has finished signing in; a link sent too early gets lost
                        Log "Zoom Join: Zoom is ready after $([int]($zsw.ElapsedMilliseconds / 1000)) s"
                    }
                    else { Log 'Zoom Join: Zoom main window did not show within 25 s - opening the meeting link anyway' }
                }
            }

            # Launch Zoom directly to the meeting
            Start-Process $meetingUrl -ErrorAction Stop

            # Auto-click the Zoom "Join" confirmation popup — runs in a background STA
            # runspace so the heavy UIA tree scan never blocks the UI thread (preview stutter fix).
            if ($script:_autoJoinClickTimer -and -not $script:_autoJoinClickTimer.IsDisposed) {
                $script:_autoJoinClickTimer.Stop(); $script:_autoJoinClickTimer.Dispose()
            }
            if ($script:_autoJoinShared) { $script:_autoJoinShared.StopRequested = $true }

            $script:_autoJoinShared = [hashtable]::Synchronized(@{
                    StopRequested = $false
                    Done          = $false
                    Result        = ''
                    Url           = $meetingUrl
                    Retries       = 0
                    Hold          = [bool]($script:_zoomColdGate.Active -and -not $script:_zoomColdGate.JoinSeen)
                    NoResend      = $false
                })
            $script:_autoJoinRetriesLogged = 0

            $autoJoinWorker = {
                param([hashtable]$shared)
                if (-not ('AjWin' -as [type])) {
                    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class AjWin {
    [StructLayout(LayoutKind.Sequential)] struct P { public int X; public int Y; }
    [DllImport("user32.dll")] static extern bool GetCursorPos(out P p);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint f, int x, int y, uint d, IntPtr e);
    [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte sc, uint f, IntPtr e);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool BringWindowToTop(IntPtr h);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int c);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, IntPtr p);
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint a, uint b, bool f);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
    // Per-monitor DPI for this thread: the button position from UIA and SetCursorPos then both use real pixels,
    // so the mouse click lands on the button even with display scaling on mixed monitors.
    public static void PerMonitorDpi() { try { SetThreadDpiAwarenessContext((IntPtr)(-4)); } catch { } }
    public static bool IsFront(IntPtr h) { return GetForegroundWindow() == h; }
    // A background app may not take the focus directly; briefly joining the input of the current foreground thread allows it.
    public static bool Front(IntPtr h) {
        if (h == IntPtr.Zero) return false;
        if (IsIconic(h)) ShowWindow(h, 9);
        IntPtr fg = GetForegroundWindow();
        if (fg == h) return true;
        uint me = GetCurrentThreadId();
        uint ft = GetWindowThreadProcessId(fg, IntPtr.Zero);
        uint tt = GetWindowThreadProcessId(h, IntPtr.Zero);
        bool a1 = false, a2 = false;
        if (ft != 0 && ft != me) a1 = AttachThreadInput(me, ft, true);
        if (tt != 0 && tt != me && tt != ft) a2 = AttachThreadInput(me, tt, true);
        BringWindowToTop(h);
        SetForegroundWindow(h);
        if (a1) AttachThreadInput(me, ft, false);
        if (a2) AttachThreadInput(me, tt, false);
        System.Threading.Thread.Sleep(200);
        return GetForegroundWindow() == h;
    }
    public static void Enter() { keybd_event(0x0D, 0, 0, IntPtr.Zero); keybd_event(0x0D, 0, 2, IntPtr.Zero); }
    public static void Click(int x, int y) {
        P s; GetCursorPos(out s); SetCursorPos(x, y);
        mouse_event(2, 0, 0, 0, IntPtr.Zero); mouse_event(4, 0, 0, 0, IntPtr.Zero);
        System.Threading.Thread.Sleep(30); SetCursorPos(s.X, s.Y);
    }
}
'@
                }
                [AjWin]::PerMonitorDpi()
                try { Add-Type -AssemblyName UIAutomationClient; Add-Type -AssemblyName UIAutomationTypes } catch {}
                # Only Zoom's own top-level windows are searched. A search of the whole desktop tree came back empty
                # whenever another app's window (e.g. OnlyT parked off-screen) was in the way, so the visible Join
                # dialog was never clicked until the app was restarted.
                $uiaRoot = [System.Windows.Automation.AutomationElement]::RootElement
                $tp = [System.Windows.Automation.AutomationElement]::ControlTypeProperty
                $np = [System.Windows.Automation.AutomationElement]::NameProperty
                $pp = [System.Windows.Automation.AutomationElement]::ProcessIdProperty
                $cBtn = New-Object System.Windows.Automation.PropertyCondition($tp, [System.Windows.Automation.ControlType]::Button)
                $cName = New-Object System.Windows.Automation.PropertyCondition($np, 'Join')
                $cJoin = New-Object System.Windows.Automation.AndCondition($cBtn, $cName)
                $lastWins = ''
                $lastError = ''
                $clicks = 0
                $tries = New-Object System.Collections.Generic.List[string]
                $disabledSeen = ''
                # Cold Zoom start: do not touch Zoom's still empty windows (see $script:_zoomColdGate); the app clears Hold when they have loaded
                $holdUntil = (Get-Date).AddSeconds(100)
                while ($shared.Hold -and -not $shared.StopRequested -and (Get-Date) -lt $holdUntil) { Start-Sleep -Milliseconds 500 }
                # Time-based limit: a cold Zoom start can take well over 30 s before the Join dialog shows up
                $deadline = (Get-Date).AddSeconds(75)
                $lastLaunch = Get-Date
                Start-Sleep -Milliseconds 1500   # wait for Zoom dialog to render
                while (-not $shared.StopRequested -and (Get-Date) -lt $deadline) {
                    # A cold Zoom that was still starting can drop the meeting link (no Join dialog, no meeting window ever
                    # shows): send the link again, at most twice, while no Join dialog has been seen.
                    if ($clicks -eq 0 -and -not $disabledSeen -and -not $shared.NoResend -and $shared.Url -and [int]$shared.Retries -lt 2 -and ((Get-Date) - $lastLaunch).TotalSeconds -ge 20) {
                        try { Start-Process ([string]$shared.Url) -ErrorAction Stop } catch {}
                        $lastLaunch = Get-Date
                        $shared.Retries = [int]$shared.Retries + 1
                    }
                    try {
                        $names = New-Object System.Collections.Generic.List[string]
                        $joinBtn = $null
                        $joinTop = $null
                        foreach ($zp in @(Get-Process -Name 'Zoom' -ErrorAction SilentlyContinue)) {
                            $tops = $uiaRoot.FindAll([System.Windows.Automation.TreeScope]::Children, (New-Object System.Windows.Automation.PropertyCondition($pp, [int]$zp.Id)))
                            for ($i = 0; $i -lt $tops.Count -and -not $joinBtn; $i++) {
                                $top = $tops.Item($i)
                                $tn = ''; try { $tn = [string]$top.Current.Name } catch {}
                                $names.Add("'$tn'")
                                # A repeat click only ever goes to the Join dialog, never into the meeting window itself
                                if ($clicks -gt 0 -and $tn -eq 'Zoom Meeting') { continue }
                                try { $joinBtn = $top.FindFirst([System.Windows.Automation.TreeScope]::Subtree, $cJoin) } catch {}
                                if ($joinBtn) { $joinTop = $top }
                            }
                            if ($joinBtn) { break }
                        }
                        $lastWins = $names -join ', '
                        if (-not $joinBtn) {
                            # Clicked before and the Join dialog is gone: Zoom took the click
                            if ($clicks -gt 0) { $shared.Result = $(if ($clicks -eq 1) { 'clicked' } else { "clicked|$clicks|$($tries -join '; ')" }); $shared.Done = $true; return }
                        }
                        else {
                            $winName = ''; try { $winName = [string]$joinTop.Current.Name } catch {}
                            $enabled = $true; try { $enabled = [bool]$joinBtn.Current.IsEnabled } catch {}
                            # Zoom shows the Join button greyed out while it still loads the camera preview / meeting info,
                            # and a click on it then does nothing - wait until it is enabled (still within the 75 s limit)
                            if (-not $enabled) {
                                $disabledSeen = "window '$winName'"
                                if (-not $shared.StopRequested) { Start-Sleep -Milliseconds 1000 }
                                continue
                            }
                            if ($clicks -ge 5) { $shared.Result = "stuck|$clicks|$($tries -join '; ')"; $shared.Done = $true; return }
                            $clicks++
                            $r = $null; try { $r = $joinBtn.Current.BoundingRectangle } catch {}
                            $hasPos = ($null -ne $r -and -not $r.IsEmpty)
                            $pos = if (-not $hasPos) { 'no position' } else { "at $([int]($r.X + $r.Width / 2)),$([int]($r.Y + $r.Height / 2))" }
                            $hwnd = [IntPtr]::Zero; try { $hwnd = [IntPtr]$joinTop.Current.NativeWindowHandle } catch {}
                            # Zoom sometimes accepts the click while it is still busy and ignores it (the dialog stays open):
                            # try 1-2 accessibility Invoke; try 3 the dialog to the front + Enter (Join is its default button);
                            # try 4-5 the dialog to the front + a real mouse click (pointer put back afterwards).
                            # Bringing the dialog to the front first stops Zoom from using the click only to activate its window.
                            $method = ''
                            if ($clicks -le 2) {
                                $inv = $null
                                try { $inv = $joinBtn.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern) } catch {}
                                if ($inv) { $inv.Invoke(); $method = 'Invoke' }
                            }
                            if (-not $method -and $clicks -eq 3) {
                                if ([AjWin]::Front($hwnd)) {
                                    try { $joinBtn.SetFocus() } catch {}
                                    if ([AjWin]::IsFront($hwnd)) { [AjWin]::Enter(); $method = 'Enter key' }
                                }
                            }
                            if (-not $method -and $hasPos) {
                                $front = [AjWin]::Front($hwnd)
                                [AjWin]::Click([int]($r.X + $r.Width / 2), [int]($r.Y + $r.Height / 2))
                                $method = if ($front) { 'mouse click' } else { 'mouse click (dialog not in front)' }
                            }
                            if (-not $method) { $shared.Result = 'noinvoke'; $shared.Done = $true; return }
                            $tries.Add("try $clicks $method in '$winName' $pos")
                            $shared.Clicks = $clicks
                            Start-Sleep -Milliseconds 3000   # give Zoom time to act on it, then check the dialog is gone
                            continue
                        }
                    }
                    catch { $lastError = "$_" }   # transient UIA errors (window closing/redrawing): just look again
                    if (-not $shared.StopRequested) { Start-Sleep -Milliseconds 1500 }
                }
                if (-not $shared.Done) {
                    $shared.Result = if ($clicks -gt 0) { $(if ($clicks -eq 1) { 'clicked' } else { "clicked|$clicks|$($tries -join '; ')" }) } elseif ($shared.StopRequested) { 'stopped' } elseif ($disabledSeen) { "disabled|$disabledSeen" } else { "notfound|$lastWins|$lastError" }
                    $shared.Done = $true
                }
            }

            $ajRS = [runspacefactory]::CreateRunspace()
            $ajRS.ApartmentState = [System.Threading.ApartmentState]::STA
            $ajRS.ThreadOptions = [System.Management.Automation.Runspaces.PSThreadOptions]::ReuseThread
            $ajRS.Open()
            $ajPS = [powershell]::Create(); $ajPS.Runspace = $ajRS
            [void]$ajPS.AddScript($autoJoinWorker.ToString())
            [void]$ajPS.AddArgument($script:_autoJoinShared)
            [void]$ajPS.BeginInvoke()

            # Lightweight UI-thread poll — no UIA work here, just reads the shared flag
            $script:_autoJoinClickTimer = New-Object System.Windows.Forms.Timer
            $script:_autoJoinClickTimer.Interval = 200
            $script:_autoJoinClickTimer.Add_Tick({
                    try {
                        if ($script:_autoJoinShared -and [int]$script:_autoJoinShared.Retries -gt [int]$script:_autoJoinRetriesLogged) {
                            $script:_autoJoinRetriesLogged = [int]$script:_autoJoinShared.Retries
                            Log "Auto-Join: no Join dialog after 20 s - Zoom was probably still starting; sent the meeting link again ($($script:_autoJoinRetriesLogged)/2)"
                        }
                        if (-not $script:_autoJoinShared -or -not $script:_autoJoinShared.Done) { return }
                        $script:_autoJoinClickTimer.Stop(); $script:_autoJoinClickTimer.Dispose()
                        $script:_zoomJoinInProgress = $false
                        switch -Wildcard ([string]$script:_autoJoinShared.Result) {
                            'clicked' { Log 'Auto-Join: clicked Join button via InvokePattern'; Start-ZoomJoinWatchdog }
                            'clicked|*' {
                                $cp = ([string]$script:_autoJoinShared.Result).Split('|')
                                Log "Auto-Join: Join dialog stayed open after the first click - clicked $($cp[1]) times in total, now it is gone"
                                if ($cp.Count -gt 2 -and $cp[2]) { Log "Auto-Join details: $($cp[2])" }
                                Start-ZoomJoinWatchdog
                            }
                            'stuck|*' {
                                $sp = ([string]$script:_autoJoinShared.Result).Split('|')
                                Log "Auto-Join: Zoom ignored $($sp[1]) clicks on Join - please click Join in Zoom"
                                if ($sp.Count -gt 2 -and $sp[2]) { Log "Auto-Join details: $($sp[2])" }
                            }
                            'disabled|*' { Log "Auto-Join: the Join button stayed greyed out for 75 s ($(([string]$script:_autoJoinShared.Result).Split('|')[1])) - please click Join in Zoom" }
                            'noinvoke' { Log 'Auto-Join: InvokePattern not available on Join button' }
                            'stopped' { Log 'Auto-Join: meeting already joined - stopped looking for the Join button' }
                            'notfound*' {
                                $nf = ([string]$script:_autoJoinShared.Result).Split('|')
                                $wins = if ($nf.Count -gt 1 -and $nf[1]) { $nf[1] } else { 'none' }
                                $err = if ($nf.Count -gt 2 -and $nf[2]) { " | last error: $($nf[2])" } else { '' }
                                Log "Auto-Join: Join button not found within 75s - giving up (Zoom windows seen: $wins$err)"
                            }
                            default { Log "Auto-Join: $($script:_autoJoinShared.Result)" }
                        }
                    }
                    catch { try { $script:_autoJoinClickTimer.Stop(); $script:_autoJoinClickTimer.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomJoinMeeting (_autoJoinClickTimer Tick) #1' "Zoom: ignored error in Start-ZoomJoinMeeting (_autoJoinClickTimer Tick) #1 - $($_.Exception.Message)" 300 } } }
                })
            $script:_autoJoinClickTimer.Start()

            Log "Zoom meeting join launched - auto-clicking Join confirmation..."
            
            # If audio/video settings are configured, we may need to handle them after join
            if ($script:Cfg.Zoom.JoinDontConnectAudio -or $script:Cfg.Zoom.JoinTurnOffVideo) {
                Log "Note: Audio/video preferences set. You may need to manually adjust them in Zoom."
                # The URL scheme doesn't support audio/video settings, so we inform the user
            }
            
            Log "Zoom Join Meeting automation completed successfully."

            # After join, schedule a short series of status refreshes so the MIC/CAM
            # buttons auto-activate once the Zoom meeting window and participant are ready
            try {
                # Ensure any previous status timer is cleaned up
                if ($script:ZoomStatusTimer) {
                    try {
                        $script:ZoomStatusTimer.Stop()
                        $script:ZoomStatusTimer.Dispose()
                    }
                    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomJoinMeeting #3' "Zoom: ignored error in Start-ZoomJoinMeeting #3 - $($_.Exception.Message)" 300 } }
                    $script:ZoomStatusTimer = $null
                }

                $script:ZoomStatusTimer = New-Object System.Windows.Forms.Timer
                $script:ZoomStatusTimer.Interval = 1000  # Reduced from 2000ms for faster detection

                # Use the Tag property to track how many attempts we've made
                $script:ZoomStatusTimer.Tag = 0

                $script:ZoomStatusTimer.Add_Tick({
                        param($src, $e)
                        try {
                            # Guard against shutdown
                            if ($script:ShuttingDown) {
                                $src.Stop(); $src.Dispose(); return
                            }

                            # Increment attempt counter (stored in Tag)
                            $attempt = 0
                            try { if ($null -ne $src.Tag) { $attempt = [int]$src.Tag } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomJoinMeeting (ZoomStatusTimer Tick) #1' "Zoom: ignored error in Start-ZoomJoinMeeting (ZoomStatusTimer Tick) #1 - $($_.Exception.Message)" 300 } }
                            $attempt++
                            $src.Tag = $attempt

                            # Refresh Zoom status (reuses persistent runspace — near-instant)
                            try { Start-ZoomStatusRunspace -Force } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomJoinMeeting (ZoomStatusTimer Tick) #2' "Zoom: ignored error in Start-ZoomJoinMeeting (ZoomStatusTimer Tick) #2 - $($_.Exception.Message)" 300 } }

                            # Stop if we already detected a participant or we've tried enough times
                            if ($script:ZoomParticipantFound -or $attempt -ge 10) {
                                # Increased from 8 to 10 attempts for better detection
                                $src.Stop(); $src.Dispose()
                                if ([object]::ReferenceEquals($script:ZoomStatusTimer, $src)) { $script:ZoomStatusTimer = $null }
                                # This accelerated timer replaced the regular 5s polling timer above — restore it now,
                                # ALWAYS. It used to be restored only when the participant was NOT found: a fast join
                                # (participant found within these 10 s) left the app with no Zoom polling at all, so the
                                # Participants/Polls retries, the startup line and the mic/cam buttons never updated again.
                                try { Start-ZoomStatusMonitoring -KeepVisuals:([bool]$script:ZoomParticipantFound) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomJoinMeeting (ZoomStatusTimer Tick) #3' "Zoom: ignored error in Start-ZoomJoinMeeting (ZoomStatusTimer Tick) #3 - $($_.Exception.Message)" 300 } }
                            }
                        }
                        catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomJoinMeeting (ZoomStatusTimer Tick) #4' "Zoom: ignored error in Start-ZoomJoinMeeting (ZoomStatusTimer Tick) #4 - $($_.Exception.Message)" 300 } }
                    })

                $script:ZoomStatusTimer.Start()
                Log "Zoom Join: scheduled post-join Zoom status checks (up to ~10 seconds)."  # Updated timing description
            }
            catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomJoinMeeting #4' "Zoom: ignored error in Start-ZoomJoinMeeting #4 - $($_.Exception.Message)" 300 } }
            
            # Update status
            try { 
                if ($script:sbLeft -and -not $script:sbLeft.IsDisposed) { 
                    $script:sbLeft.Text = "Joined meeting successfully" 
                } 
            }
            catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomJoinMeeting #5' "Zoom: ignored error in Start-ZoomJoinMeeting #5 - $($_.Exception.Message)" 300 } }
        }
        catch {
            Log "Error launching Zoom URL: $_"
            # Removed blocking MessageBox for better performance - info available in logs
        }
    }
    catch {
        Log "Zoom Join Meeting error: $_"
        # Removed blocking MessageBox for better performance
    }
    finally {
        # Reset status
        try { 
            if ($script:sbLeft -and -not $script:sbLeft.IsDisposed) { 
                $script:sbLeft.Text = "Ready" 
            } 
        }
        catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomJoinMeeting #6' "Zoom: ignored error in Start-ZoomJoinMeeting #6 - $($_.Exception.Message)" 300 } }
    }
}

function Start-ZoomJoinOrRefresh {
    # Decide based on whether an actual Zoom Meeting window exists, not just the process
    try {
        $zoomProcs = Get-Process "Zoom" -ErrorAction SilentlyContinue
    }
    catch {
        $zoomProcs = $null
    }

    $meetingProc = $null

    if ($zoomProcs) {
        try {
            $meetingProc = $zoomProcs | Where-Object { $_.MainWindowTitle -like "*Zoom Meeting*" } | Select-Object -First 1
        }
        catch {
            $meetingProc = $null
        }
    }

    # The link is only sent again when the helper (a reader that does not go blind) says the controls cannot be read: from the built-in reader the
    # same answer can be a blind app, and sending the link again would only pull Zoom's start window to the front
    if ($meetingProc -and $script:_zoomUnreadableSince -and -not $script:ZoomParticipantFound -and (Test-ZoomHelperStatusEnabled) -and (((Get-Date) - $script:_zoomUnreadableSince).TotalSeconds -ge 15)) {
        # The meeting window is open, but for 15+ s none of its controls could be read (hidden toolbar / half-built window):
        # refreshing the status would only repeat that, so send the meeting link again (Zoom brings the meeting forward or joins again)
        Log "Zoom Join/Refresh: the meeting window is open but its controls cannot be read - sending the meeting link again"
        $script:_zoomUnreadableSince = $null
        try { Reset-ZoomMeetingPanelState } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomJoinOrRefresh #1' "Zoom: ignored error in Start-ZoomJoinOrRefresh #1 - $($_.Exception.Message)" 300 } }
        $script:_joinWatchdogUsed = $false
        Start-ZoomStartup 'run'
        Start-ZoomJoinMeeting
    }
    elseif ($meetingProc) {
        # Already inside a meeting: refresh status synchronously (fast, like v5.1.1)
        Log "Zoom Join/Refresh: Zoom meeting window detected - refreshing status only"
        # Show a 'syncing' colour on mic/cam buttons so user knows something is happening
        try {
            if ($btnZoomMic -and $script:ZoomParticipantFound) {
                $btnZoomMic.BackColor = [Drawing.Color]::FromArgb(80, 80, 180)   # soft blue = syncing
            }
            if ($btnZoomCamera -and $script:ZoomParticipantFound) {
                $btnZoomCamera.BackColor = [Drawing.Color]::FromArgb(80, 80, 180)
            }
        }
        catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomJoinOrRefresh #2' "Zoom: ignored error in Start-ZoomJoinOrRefresh #2 - $($_.Exception.Message)" 300 } }
        Start-ZoomStatusRunspace -Force
    }
    else {
        # No active meeting window (Zoom closed or idle): join via URL scheme
        Log "Zoom Join/Refresh: No active Zoom meeting window - joining meeting via URL"
        try { Reset-ZoomMeetingPanelState } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-ZoomJoinOrRefresh #3' "Zoom: ignored error in Start-ZoomJoinOrRefresh #3 - $($_.Exception.Message)" 300 } }
        $script:_joinWatchdogUsed = $false
        Start-ZoomStartup 'run'
        Start-ZoomJoinMeeting
    }
}

# ##==========================================================================
# ## [ZOOM-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.0.27p, line 34353): $script:_zoomLoadLevels ... $script:_zoomLoadShownLevel (5 items) ----
# Live Zoom scan load for the status bar (Settings > CPU Monitor box > "Show the Zoom scan load"): the share of the time since the last
# reading in which at least one background scan (status, Hand Alert, Waiting Room, Attendance) was asking Zoom something. It uses the
# running totals kept by Register-ZoomScanLoad, so it needs no extra Zoom access. Level: green up to Yellow, yellow up to Red, red above.
$script:_zoomLoadLevels = @{ Yellow = 45; Red = 65 }
$script:_zoomLoadLiveText = ''
$script:_zoomLoadLiveTip = ''
$script:_zoomLoadLiveLevel = 'green'
$script:_zoomLoadShownLevel = ''

# ---- moved from the main script (v7.0.27p, line 34362): Step-ZoomLoadReadout ----
# ##==========================================================================
# ## [ZOOM-PACING] Scan pacing, load and health (continued)
# ##==========================================================================

function Step-ZoomLoadReadout {
    if ($script:ShuttingDown) { return }
    $now = Get-Date
    $c = $script:_zoomLoadCum
    $snap = @{ At = $now; Scan = @{} }
    foreach ($k in @($c.Scan.Keys)) { $snap.Scan[$k] = [double]$c.Scan[$k] }
    $prev = $script:_zlPrev
    $script:_zlPrev = $snap
    if (-not $prev) { return }   # first reading only sets the starting point
    $totalD = ($snap.At - $prev.At).TotalMilliseconds
    if ($totalD -lt 1000) { return }
    $cov = Get-ZoomLoadCoverage $prev.At $snap.At
    $busy = [Math]::Max(0.0, [Math]::Min(100.0, 100.0 * (1.0 - $cov.Zero / $totalD)))
    $lvl = if ($busy -gt [double]$script:_zoomLoadLevels.Red) { 'red' } elseif ($busy -gt [double]$script:_zoomLoadLevels.Yellow) { 'yellow' } else { 'green' }
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $lines = foreach ($k in ($snap.Scan.Keys | Sort-Object)) {
        $d = $snap.Scan[$k] - [double]$prev.Scan[$k]
        "$k " + [string]::Format($inv, '{0:0}%', [Math]::Max(0.0, 100.0 * $d / $totalD))
    }
    $script:_zoomLoadLiveText = 'Zoom scans ' + [string]::Format($inv, '{0:0}%', $busy)
    $script:_zoomLoadLiveLevel = $lvl
    $script:_zoomLoadLiveTip = "Zoom scan load - share of the last $([int][Math]::Round($totalD / 1000)) s in which a background scan was asking Zoom something`r`n" + ($lines -join "`r`n") + "`r`nGreen up to $($script:_zoomLoadLevels.Yellow)%, yellow up to $($script:_zoomLoadLevels.Red)%, red above"
    # One log line per reading (same interval as the CPU Monitor) so the load can be analysed afterwards. A scan counts in the reading in which it ENDS.
    $running = if ($script:_zoomLoad -and $script:_zoomLoad.Active) { @($script:_zoomLoad.Active.Keys | Sort-Object) } else { @() }
    Log ("Zoom scan load (last $([int][Math]::Round($totalD / 1000)) s): $([string]::Format($inv, '{0:0}%', $busy)) $($lvl.ToUpper()) | " + $(if (@($lines | Where-Object { $_ -notmatch ' 0%$' }).Count) { @($lines | Where-Object { $_ -notmatch ' 0%$' }) -join ', ' } else { 'no scan finished' }) + " | running now: " + $(if ($running.Count) { $running -join '+' } else { 'none' }))
}

