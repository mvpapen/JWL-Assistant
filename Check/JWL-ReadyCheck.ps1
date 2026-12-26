# "Ready for the meeting?" (v7.1.3e): one window that lists what should be on before a meeting, and a colour on the "Ready?" link in the status bar.
# It only reads the app's state: nothing is switched, started or played. Loaded into the main script's scope by its MODULE IMPORTS block.
# Marks: ok = ready, auto = not on yet but a timer still turns it on, bad = missing, or off although it should be on,
# wait = still checking, info = not a problem.
# Colours: green = all ready, yellow = only timers are left to do their part, red = at least one 'bad'.
$script:_readyForm = $null
$script:_readySceneNames = @()
$script:_readySceneNamesAt = [datetime]::MinValue
$script:_readyLevel = ''           # colour of the status bar link: '' (first seconds after start) / green / yellow / red
$script:_readyLevelAt = [datetime]::MinValue

function New-ReadyItem([string]$Mark, [string]$Text) { return @{ Mark = $Mark; Text = $Text } }

# Not on yet is fine only while its timer is still to come. $SecToMeeting is -1 when no timer will run (meeting live or none set).
# 20 s of grace: a timer that just fired needs a moment before the function shows as on.
function New-ReadyAutoItem([int]$SecToMeeting, [bool]$Enabled, [int]$LeadSec, [string]$AutoText, [string]$OffText) {
    if ($Enabled -and $SecToMeeting -ge 0 -and $SecToMeeting -gt ($LeadSec - 20)) { return New-ReadyItem 'auto' "$AutoText by itself $LeadSec s before the meeting" }
    return New-ReadyItem 'bad' $OffText
}

function Get-ReadyCheckItems([int]$SecToMeeting, [bool]$Live) {
    $cfg = $script:Cfg

    # OBS, Virtual Camera and the scene names
    if (-not $script:ObsConnected) { New-ReadyItem 'bad' 'OBS is not connected' }
    else {
        if ($script:VirtualCameraStatus) { New-ReadyItem 'ok' 'OBS connected, Virtual Camera on' }
        else {
            New-ReadyItem 'ok' 'OBS connected'
            New-ReadyAutoItem $SecToMeeting ([bool]$cfg.OBSControl.AutoVirtualCamera) ([int]$cfg.OBSControl.AutoVirtualCameraSeconds) 'Virtual Camera: turns on' 'OBS Virtual Camera is off (Zoom gets no picture)'
        }
        $names = @($script:_readySceneNames)
        if ($names.Count -gt 0) {
            foreach ($need in @([string]$cfg.OBS.SceneCam, [string]$cfg.OBS.SceneMed)) {
                if ($need -and $names -notcontains $need) { New-ReadyItem 'bad' "OBS has no scene named '$need'" }
            }
            # only scene picker rows that do something by themselves matter here (the two required scenes are reported above)
            $lost = @(@($cfg.ScenePTZ) | Where-Object { $_ -and $_.Scene -and ($_.FTB -or $_.AutoStart) -and $names -notcontains [string]$_.Scene -and @($cfg.OBS.SceneCam, $cfg.OBS.SceneMed) -notcontains [string]$_.Scene } | ForEach-Object { [string]$_.Scene })
            if ($lost.Count) { New-ReadyItem 'bad' "Scene picker: '$($lost -join "', '")' is not an OBS scene (its Fade to Black / auto start will not work)" }
        }
    }

    # Mixer
    if ($cfg.XR.XRMixerEnabled) {
        $ip = [string]$cfg.XR.MixerIP
        if ([string]::IsNullOrWhiteSpace($ip)) { New-ReadyItem 'info' 'Mixer: none found yet, still searching' }
        else {
            $online = Get-XrPingOnline $ip
            if ($null -eq $online) { New-ReadyItem 'wait' "Mixer: checking $ip" }
            elseif ($online) { New-ReadyItem 'ok' "Mixer online ($ip)" }
            else { New-ReadyItem 'bad' "Mixer does not answer at $ip" }
        }
    }

    # JW Library and what the OCR area shows
    if (-not (Test-JwlProcessRunning)) { New-ReadyItem 'bad' 'JW Library is not open' }
    switch (Get-ReadyScreen) {
        'noroi' { New-ReadyItem 'bad' 'The OCR area is not set or its screen is missing: Auto Toggle cannot work' }
        'notess' { New-ReadyItem 'bad' 'Tesseract OCR was not found: Auto Toggle cannot work' }
        'hit' { New-ReadyItem 'ok' 'Year text is visible in the OCR area' }
        'miss' {
            # during the meeting media on screen is normal
            if ($Live) { New-ReadyItem 'info' 'Year text not on screen (media showing)' }
            else { New-ReadyItem 'bad' 'Year text not seen in the OCR area (a picture or video is showing, or JW Library is not on that screen)' }
        }
        default { New-ReadyItem 'wait' 'Reading the screen' }
    }

    # Screens
    if ($cfg.Zoom.AutoHandAlert -and $cfg.Zoom.HandAlertMonitorName) {
        $screens = @([System.Windows.Forms.Screen]::AllScreens | ForEach-Object { $_.DeviceName })
        if ($screens -contains [string]$cfg.Zoom.HandAlertMonitorName) { New-ReadyItem 'ok' 'Hand alert screen is connected' }
        else { New-ReadyItem 'bad' 'The hand alert screen is not connected' }
    }

    # OnlyT
    if ($cfg.OnlyT.Enabled) {
        if (-not (Get-OnlyTProcess)) {
            New-ReadyAutoItem $SecToMeeting ([bool]$cfg.OnlyT.AutoStart) ([int]$cfg.OnlyT.AutoStartSec) 'OnlyT: opens' 'OnlyT is not open'
        }
        else {
            $shared = if ($script:_onlyTMon) { $script:_onlyTMon.Shared } else { $null }
            if ($shared -and $shared.State -and $shared.State.State -eq 'running') {
                if ($Live) { New-ReadyItem 'ok' 'OnlyT timer running' } else { New-ReadyItem 'bad' 'The OnlyT timer is already running' }
            }
            else {
                $parts = if ($shared -and $shared.Parts) { ", $(@($shared.Parts).Count) parts loaded" } else { '' }
                New-ReadyItem 'ok' "OnlyT open$parts, timer stopped"
            }
        }
    }

    # Zoom
    if (-not $script:ZoomParticipantFound) { New-ReadyItem 'bad' 'Zoom: not in the meeting' }
    else {
        if ($script:ZoomMicStatus -eq $true -and $script:ZoomCameraStatus -eq $true) { New-ReadyItem 'ok' 'Zoom: in the meeting, microphone and camera on' }
        else { New-ReadyItem 'ok' 'Zoom: in the meeting' }
        if ($script:ZoomMicStatus -eq $false) {
            New-ReadyAutoItem $SecToMeeting ([bool]$cfg.Zoom.AutoUnmuteHost) ([int]$cfg.Zoom.AutoUnmuteSeconds) 'Zoom microphone: turns on' 'Zoom microphone is off'
        }
        if ($script:ZoomCameraStatus -eq $false) {
            New-ReadyAutoItem $SecToMeeting ([bool]$cfg.Zoom.AutoCameraOn) ([int]$cfg.Zoom.AutoCameraSeconds) 'Zoom camera: turns on' 'Zoom camera is off'
        }
    }

    # Auto Toggle
    if ($script:running) { New-ReadyItem 'ok' 'Auto Toggle is on' }
    else { New-ReadyAutoItem $SecToMeeting ([bool]$cfg.OBSControl.AutoStartAutoToggle) ([int]$cfg.OBSControl.AutoToggleLeadSeconds) 'Auto Toggle: starts' 'Auto Toggle is off' }
}

# What the OCR area shows. The app reads it every 3 s anyway (JW Library button), so the check reads nothing itself.
function Get-ReadyScreen {
    $cfg = $script:Cfg
    if (-not $cfg.ROI.TL -or -not $cfg.ROI.BR -or $null -eq (Get-RoiRect)) { return 'noroi' }
    if (-not $cfg.Tesseract -or -not (Test-Path $cfg.Tesseract)) { return 'notess' }
    if ($null -eq $script:jwlOutOn) { return 'wait' }
    if ($script:jwlOutOn) { return 'hit' }
    return 'miss'
}

function Get-ReadyHeader([datetime]$Now, $Next, $Live) {
    if ($Live) { return "Meeting in progress (started $($Live.ToString('ddd h:mm tt')))" }
    if (-not $Next) { return 'No meeting time is set' }
    $left = $Next - $Now
    $in = if ($left.TotalDays -ge 1) { "$([int][math]::Floor($left.TotalDays)) d $($left.Hours) h" }
    elseif ($left.TotalHours -ge 1) { "$([int][math]::Floor($left.TotalHours)) h $($left.Minutes) min" }
    else { "$([int][math]::Ceiling($left.TotalMinutes)) min" }
    return "Next meeting $($Next.ToString('ddd h:mm tt'))  (in $in)"
}

function Get-ReadySummary($Items) {
    $bad = @($Items | Where-Object { $_.Mark -eq 'bad' }).Count
    if ($bad) { return "Not ready: $bad thing$(if ($bad -gt 1) { 's' }) missing or off" }
    if (@($Items | Where-Object { $_.Mark -eq 'wait' }).Count) { return 'Checking...' }
    if (@($Items | Where-Object { $_.Mark -eq 'auto' }).Count) { return 'Almost ready: the timers turn on the rest' }
    return 'Ready'
}

# 'red', 'wait', 'yellow' or 'green' for a list of items
function Get-ReadyLevel($Items) {
    $marks = @($Items | ForEach-Object { $_.Mark })
    if ($marks -contains 'bad') { return 'red' }
    if ($marks -contains 'wait') { return 'wait' }
    if ($marks -contains 'auto') { return 'yellow' }
    return 'green'
}

# Reads what is needed and returns the items. Used by the window and by the status bar link.
function Get-ReadyState([datetime]$Now, $Next, $Live) {
    # scene names are asked from OBS once a minute
    if (-not $script:ObsConnected) { $script:_readySceneNames = @(); $script:_readySceneNamesAt = [datetime]::MinValue }
    elseif (($Now - $script:_readySceneNamesAt).TotalSeconds -ge 60) {
        $script:_readySceneNamesAt = $Now
        $script:_readySceneNames = @(Get-ObsSceneNames)
    }
    $sec = if ($Next -and -not $Live) { [int]($Next - $Now).TotalSeconds } else { -1 }
    return @(Get-ReadyCheckItems $sec ([bool]$Live))
}

function Get-ReadyColors([string]$Level) {
    switch ($Level) {
        'green' { return @{ Back = @(46, 150, 67); Fore = @(255, 255, 255) } }
        'yellow' { return @{ Back = @(255, 200, 0); Fore = @(0, 0, 0) } }
        'red' { return @{ Back = @(200, 40, 40); Fore = @(255, 255, 255) } }
        default { return @{ Back = @(90, 90, 90); Fore = @(255, 255, 255) } }
    }
}

# Paints the status bar link with the current level
function Set-ReadyButton {
    $w = $script:_wpfShellWindow
    if (-not $w) { return }
    $lbl = $w.FindName('ReadyCheckLabel')
    if (-not $lbl) { return }
    $text = switch ($script:_readyLevel) {
        'green' { "$([char]0x2714) Ready" }
        'yellow' { "$([char]0x23F1) Almost ready" }
        'red' { "$([char]0x2716) Not ready" }
        default { "$([char]0x2611) Ready?" }
    }
    if ($lbl.Text -ne $text) { $lbl.Text = $text }
    if ($script:_readyLevel) {
        $c = Get-ReadyColors $script:_readyLevel
        $lbl.Background = ConvertTo-WpfBrush ([System.Drawing.Color]::FromArgb($c.Back[0], $c.Back[1], $c.Back[2]))
        $lbl.Foreground = ConvertTo-WpfBrush ([System.Drawing.Color]::FromArgb($c.Fore[0], $c.Fore[1], $c.Fore[2]))
    }
    else {
        $lbl.Background = $null
        $lbl.Foreground = ConvertTo-WpfBrush (Get-ThemeKit (Test-IsDarkTheme)).Text
    }
}

function Set-ReadyLevel([string]$Level, $Items) {
    if ($Level -eq 'wait') { return }   # keep the last colour while something is still being checked
    if ($Level -ne $script:_readyLevel) {
        $missing = @($Items | Where-Object { $_.Mark -eq 'bad' } | ForEach-Object { $_.Text }) -join '; '
        Log "Ready check: $Level$(if ($missing) { " - $missing" })"
        $script:_readyLevel = $Level
    }
}

# Called on every clock tick of the status bar; the check itself runs every 5 s (the open window does it while it is shown)
function Update-ReadyButton {
    $now = Get-Date
    $open = $script:_readyForm -and -not $script:_readyForm.IsDisposed
    if (-not $open -and ($now - $script:_readyLevelAt).TotalSeconds -ge 5) {
        $script:_readyLevelAt = $now
        $items = @(Get-ReadyState $now (Get-NextMeeting $now) (Get-RunningMeetingStart $now))
        Set-ReadyLevel (Get-ReadyLevel $items) $items
    }
    Set-ReadyButton
}

# Fills the open window; the rows are only rebuilt when something changed
function Update-ReadyCheckWindow {
    $f = $script:_readyForm
    if (-not $f -or $f.IsDisposed) { return }
    $ui = $f.Tag
    $now = Get-Date
    $next = Get-NextMeeting $now
    $live = Get-RunningMeetingStart $now
    $items = @(Get-ReadyState $now $next $live)
    $level = Get-ReadyLevel $items
    Set-ReadyLevel $level $items
    Set-ReadyButton

    $c = Get-ReadyColors $level
    $banner = "$(Get-ReadySummary $items)`n$(Get-ReadyHeader $now $next $live)"
    if ($ui.Header.Text -ne $banner) { $ui.Header.Text = $banner }
    $ui.Header.BackColor = [System.Drawing.Color]::FromArgb($c.Back[0], $c.Back[1], $c.Back[2])
    $ui.Header.ForeColor = [System.Drawing.Color]::FromArgb($c.Fore[0], $c.Fore[1], $c.Fore[2])

    $signature = ($items | ForEach-Object { "$($_.Mark)|$($_.Text)" }) -join "`n"
    if ($signature -eq $ui.Signature) { return }
    $ui.Signature = $signature

    $marks = @{
        ok   = @([string][char]0x2714, [System.Drawing.Color]::FromArgb(70, 200, 90))
        auto = @([string][char]0x23F1, [System.Drawing.Color]::FromArgb(255, 200, 0))
        bad  = @([string][char]0x2716, [System.Drawing.Color]::FromArgb(255, 95, 95))
        wait = @([string][char]0x2026, [System.Drawing.Color]::Silver)
        info = @([string][char]0x2013, [System.Drawing.Color]::Silver)
    }
    $s = $ui.Scale
    $ui.Rows.SuspendLayout()
    foreach ($ctl in @($ui.Rows.Controls)) { $ui.Rows.Controls.Remove($ctl); $ctl.Dispose() }
    $y = 0
    foreach ($item in $items) {
        $mark = New-Object System.Windows.Forms.Label
        $mark.Text = $marks[$item.Mark][0]; $mark.ForeColor = $marks[$item.Mark][1]
        $mark.Font = $ui.MarkFont; $mark.AutoSize = $true
        $mark.Location = New-Object System.Drawing.Point(0, $y)
        $text = New-Object System.Windows.Forms.Label
        $text.Text = $item.Text; $text.Font = $ui.TextFont; $text.AutoSize = $true
        $text.MaximumSize = New-Object System.Drawing.Size([int](480 * $s), 0)
        $text.Location = New-Object System.Drawing.Point([int](30 * $s), $y)
        $ui.Rows.Controls.Add($mark); $ui.Rows.Controls.Add($text)
        $y += [math]::Max($text.PreferredSize.Height, $mark.PreferredSize.Height) + [int](6 * $s)
    }
    $ui.Rows.Height = $y
    $ui.Rows.ResumeLayout()
    $bottom = $ui.Rows.Top + $y + [int](10 * $s)
    $ui.Again.Location = New-Object System.Drawing.Point([int](296 * $s), $bottom)
    $ui.Close.Location = New-Object System.Drawing.Point([int](420 * $s), $bottom)
    $f.ClientSize = New-Object System.Drawing.Size([int](534 * $s), ($bottom + $ui.Close.Height + [int](12 * $s)))
}

function Reset-ReadyCheckReads { $script:_readySceneNamesAt = [datetime]::MinValue }

function Show-ReadyCheck {
    if ($script:_readyForm -and -not $script:_readyForm.IsDisposed) { $script:_readyForm.Activate(); return }
    $s = 1.0
    try { $s = [double](Get-DpiScaleFactor) } catch {}

    $f = New-Object System.Windows.Forms.Form
    $f.Text = 'Ready for the meeting?'
    $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false; $f.ShowInTaskbar = $false; $f.TopMost = $true
    $f.StartPosition = 'Manual'
    $f.BackColor = [System.Drawing.Color]::FromArgb(40, 40, 40); $f.ForeColor = [System.Drawing.Color]::White
    $f.ClientSize = New-Object System.Drawing.Size([int](534 * $s), [int](420 * $s))

    # coloured band: the result, with the next meeting under it
    $header = New-Object System.Windows.Forms.Label
    $header.Font = New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)
    $header.AutoSize = $false; $header.TextAlign = 'MiddleLeft'
    $header.Padding = New-Object System.Windows.Forms.Padding([int](10 * $s), 0, 0, 0)
    $header.Location = New-Object System.Drawing.Point(0, 0)
    $header.Size = New-Object System.Drawing.Size([int](534 * $s), [int](56 * $s))
    $rows = New-Object System.Windows.Forms.Panel
    $rows.Location = New-Object System.Drawing.Point([int](14 * $s), [int](66 * $s))
    $rows.Width = [int](512 * $s)

    $again = New-Object System.Windows.Forms.Button
    $again.Text = 'Check again'
    $close = New-Object System.Windows.Forms.Button
    $close.Text = 'Close'
    foreach ($b in @($again, $close)) { $b.FlatStyle = 'Flat'; $b.BackColor = [System.Drawing.Color]::FromArgb(70, 70, 70) }
    $again.Size = New-Object System.Drawing.Size([int](116 * $s), [int](30 * $s))
    $close.Size = New-Object System.Drawing.Size([int](100 * $s), [int](30 * $s))
    $again.Add_Click({ try { Reset-ReadyCheckReads; $script:_readyForm.Tag.Signature = ''; Update-ReadyCheckWindow } catch { Log "Ready check: $_" } })
    $close.Add_Click({ $script:_readyForm.Close() })
    $f.CancelButton = $close
    $f.Controls.AddRange(@($header, $rows, $again, $close))

    # the list follows changes while the window is open
    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 1500
    $timer.Add_Tick({ try { Invoke-Prof 'ready check' { Update-ReadyCheckWindow } } catch { Write-ThrottledLog 'ready-check' "Ready check: $_" 30 } })

    $f.Tag = @{
        Header = $header; Rows = $rows; Again = $again; Close = $close; Scale = $s; Signature = ''; Timer = $timer
        MarkFont = New-Object System.Drawing.Font('Segoe UI Symbol', 11); TextFont = New-Object System.Drawing.Font('Segoe UI', 10)
    }
    $f.Add_FormClosed({
            param($sender, $e)
            $ui = $sender.Tag
            $ui.Timer.Stop(); $ui.Timer.Dispose()
            $ui.MarkFont.Dispose(); $ui.TextFont.Dispose()
            $script:_readyForm = $null
            $script:_readyLevelAt = [datetime]::MinValue   # the status bar link is re-evaluated on the next tick
        })
    $script:_readyForm = $f
    Reset-ReadyCheckReads
    Log 'Ready check: window opened'
    Update-ReadyCheckWindow
    Move-DialogOverApp $f
    $f.Show()
    $timer.Start()
}
