<#
.SYNOPSIS
  Writes (and keeps up to date) the section index and the chapter banners of the module files. Comments only: no code is touched.

.DESCRIPTION
  For each file below it
    1. removes the index and the banners it wrote last time (they are marked, nothing else is removed),
    2. puts every top-level function into a section by its name (the patterns in $Files, first match wins),
    3. writes a banner with the section's TAG in front of the first function of every run of one section, and in front of every block of
       start-up variables ("state"),
    4. writes an index (tag, title, what it is, its functions, in file order) right after the file header.
  Search for a tag such as  [ZOOM-STATUS]  to jump to a section; search for  ##INDEX  to see the list.
  The index has function NAMES only, no line numbers, so it does not go stale when code is edited; it goes stale only when a function is added,
  renamed or moved to another section, and then running this script again fixes it.
  Before writing, every function is compared character for character with what it was (banners are outside the functions), and the file must parse.

.EXAMPLE
  .\tools\Update-Index.ps1            # rewrite the index and banners
  .\tools\Update-Index.ps1 -Check     # only say whether they are up to date (exit code 1 if not)
  .\tools\Update-Index.ps1 -List      # show which function lands in which section, nothing written
#>
param(
    [switch]$Check,
    [switch]$List,
    [string[]]$Only
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSCommandPath)

# --- sections per file: Tag, Title, What, Patterns (regular expressions on the function name, matched with -match, first section that matches wins)
$Files = @{
    'Zoom\JWL-Zoom.ps1'   = @{
        Prefix   = 'ZOOM'
        Sections = @(
            @{ Tag = 'ZOOM-HELPER'; Title = 'Zoom helper adapter'; What = 'Runs ZoomHelper\JWL-ZoomHelper.ps1 (a separate process) and sends the mic / camera presses through it; fallbacks when it fails.'
                Patterns = @('ZoomHelper', 'ZoomPress', 'ZoomKeysDirect', 'ZoomToggleKey') },
            @{ Tag = 'ZOOM-PACING'; Title = 'Scan pacing, load and health'; What = 'How often each Zoom scan may run, pausing scans, the scan load readout and the Zoom health events.'
                Patterns = @('ScanPause', 'ZoomScan', 'ScanLoad', 'LoadReadout', 'LoadCoverage', 'ZoomHealth', 'InputBusy', 'AttendanceYield', 'StatusPause', 'StatusMeetingMinute', 'WaitingRoomEased', 'WaitingRoomPause', 'WaitingRoomPacing', 'MicChangeExplained') },
            @{ Tag = 'ZOOM-HANDALERT'; Title = 'Hand Alert and Auto Hand Alert'; What = 'The yellow hand overlay, its monitor / position / timer, and the scan that raises it when someone raises a hand.'
                Patterns = @('HandAlert', 'HandScan', 'AutoHand') },
            @{ Tag = 'ZOOM-ADMIT'; Title = 'Waiting room and Auto-Admit'; What = 'The waiting room scan, the list of known guests, admitting them, the Admit button and its prompts.'
                Patterns = @('WaitingRoom', 'Admit', 'AdmissionLog', 'NormalizedZoomName') },
            @{ Tag = 'ZOOM-POLLS'; Title = 'Polls and Attendance'; What = 'Launching the poll, reading the votes under the Polls button, the read timing and modes.'
                Patterns = @('Poll', 'Attendance') },
            @{ Tag = 'ZOOM-PANELS'; Title = 'Participants panel and meeting panels'; What = 'Opening the Participants panel and the Polls panel in order, and the per-meeting state they share.'
                Patterns = @('ParticipantsPanel', 'ZoomPanelsSequence', 'ZoomMeetingPanelState') },
            @{ Tag = 'ZOOM-FOCUS'; Title = 'Focus Mode and meeting info'; What = 'Zoom Focus Mode state, its button and toggle, and meeting participant info.'
                Patterns = @('ZoomFocus', 'MeetingParticipantInfo') },
            @{ Tag = 'ZOOM-KEYS'; Title = 'Mic, camera and mute keys'; What = 'Unmute, camera on, Mute All, giving Zoom the focus, the key check, and the Alt+U fallback.'
                Patterns = @('ZoomAudioIfMuted', 'ZoomWindowFocus', 'ZoomMuteAll', 'EnableZoomCamera', 'Enable-ZoomCamera', 'ZoomKeyVerify', 'ZoomParticipantsKey', 'AutoToggleWarning') },
            @{ Tag = 'ZOOM-PROJECT'; Title = 'Zoom on the projector monitor'; What = 'Moving Zoom to the projector / back (phases, target rectangle) and the Zoom toggle menu.'
                Patterns = @('ZoomTargetRect', 'ZoomOnMonitor', 'ZoomFromMonitor', 'ZoomProjector', 'ZoomPhase', 'ZoomToggle', 'AutoToggleForZoom') },
            @{ Tag = 'ZOOM-STATUS'; Title = 'Status read, cold start and buttons'; What = 'Finding Zoom, the cold-start gate, the status scan (mic / camera / in meeting), the Zoom button icons and the status timer.'
                Patterns = @('ZoomStatus', 'ZoomColdGate', 'ZoomProbe', 'ZoomJoinButton', 'UIAutomationRoot', 'ZoomInstalled', 'ZoomProcess', 'ZoomStartup') },
            @{ Tag = 'ZOOM-JOIN'; Title = 'Joining the meeting'; What = 'Join / refresh, the join watchdog and the link launch.'
                Patterns = @('ZoomJoin', 'JoinWatchdog') },
            @{ Tag = 'ZOOM-OTHER'; Title = 'Other Zoom functions'; What = 'Reminder pop-up, audio-activity check and anything else about Zoom.'
                Patterns = @('Zoom') }
        )
    }
    'Mixer\JWL-Mixer.ps1' = @{
        Prefix   = 'MIXER'
        Sections = @(
            @{ Tag = 'MIXER-FIND'; Title = 'Finding the mixer'; What = 'Discovery by broadcast, ARP and subnet scan, ping, the background discovery and its retries, auto scan.'
                Patterns = @('Find-X', 'Test-XAirDevice', 'MixerPing', 'XrPing', 'XrDiscovery', 'XrBroadcastRetry', 'Format-XrPad4Bytes', 'AutoScan') },
            @{ Tag = 'MIXER-STATUS'; Title = 'Online status'; What = 'The XR online / offline state, the status bar and panel labels.'
                Patterns = @('Update-XrStatus', 'XrPanelOnlineLabel') },
            @{ Tag = 'MIXER-OSC'; Title = 'OSC messages and faders'; What = 'Sending OSC, reading OSC values, fader positions and the fader taper (linear <-> dB).'
                Patterns = @('Send-XrOsc', 'Read-Osc', 'FaderPosition', 'Sync-XrMixerFaders', 'ConvertTo-LinearFader', 'ConvertTo-Decibels') },
            @{ Tag = 'MIXER-METERS'; Title = 'Meter stream'; What = 'Subscribing to the meters, receiving and decoding the packets, and the level of a channel.'
                Patterns = @('Meter') },
            @{ Tag = 'MIXER-SNAPSHOTS'; Title = 'Snapshots'; What = 'Recalling a mixer snapshot and highlighting it in the panel.'
                Patterns = @('Snapshot', 'SnapPanel') },
            @{ Tag = 'MIXER-AUTO'; Title = 'Auto Mode and ducking'; What = 'Auto Mode, its fader display, and lowering the podium mic while media plays.'
                Patterns = @('AutoMode', 'Duck', 'MediaAudioActive') },
            @{ Tag = 'MIXER-PANEL'; Title = 'Mixer panel'; What = 'The mixer panel window: build, size levels, docking with the main window, show and hide.'
                Patterns = @('MixerPanel', 'MixerSize', 'MixerScale', 'MixerAutoFit', 'Sync-MixerToShell') },
            @{ Tag = 'MIXER-OTHER'; Title = 'Other mixer functions'; What = 'Anything else about the mixer.'
                Patterns = @('Xr', 'XAir', 'Mixer') }
        )
    }
}

$utf8Bom = New-Object System.Text.UTF8Encoding $true
$bannerLine = '# ##' + ('=' * 74)
$bannerRx = '(?m)^# ##=+\r?\n# ## \[[A-Z0-9-]+\][^\r\n]*\r?\n# ##=+\r?\n\r?\n'
$indexRx = '(?ms)^# ##INDEX-BEGIN.*?^# ##INDEX-END[^\r\n]*\r?\n\r?\n'

function Get-Functions([string]$code) {
    $e = $null; $t = $null
    $a = [System.Management.Automation.Language.Parser]::ParseInput($code, [ref]$t, [ref]$e)
    if ($e.Count) { throw "does not parse: $($e[0])" }
    return @{ Ast = $a; Funcs = @($a.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] }); Statements = @($a.EndBlock.Statements) }
}

function Get-SectionOf($cfg, [string]$name) {
    foreach ($s in $cfg.Sections) { foreach ($p in $s.Patterns) { if ($name -match $p) { return $s } } }
    return $null
}

$exit = 0
foreach ($rel in ($Files.Keys | Sort-Object)) {
    if ($Only -and ($Only -notcontains $rel)) { continue }
    $path = Join-Path $root $rel
    if (-not (Test-Path $path)) { Write-Host "$rel : not found, skipped" -ForegroundColor Yellow; continue }
    $cfg = $Files[$rel]
    $raw = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
    $nl = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
    $text = [regex]::Replace([regex]::Replace($raw, $indexRx, ''), $bannerRx, '')

    $parsed = Get-Functions $text
    $original = @{}; foreach ($f in $parsed.Funcs) { $original[$f.Name] = $f.Extent.Text }

    # section of each function, in file order
    $assign = New-Object System.Collections.Generic.List[object]
    foreach ($f in $parsed.Funcs) {
        $s = Get-SectionOf $cfg $f.Name
        if (-not $s) { $s = $cfg.Sections[-1] }
        $assign.Add(@{ Func = $f; Section = $s })
    }
    if ($List) {
        "== $rel"
        foreach ($s in $cfg.Sections) { "[$($s.Tag)] $($s.Title)"; $assign | Where-Object { $_.Section.Tag -eq $s.Tag } | ForEach-Object { "    $($_.Func.Name)" } }
        continue
    }

    function Get-StartWithComments([int]$offset) {
        if ($offset -eq 0) { return 0 }
        $start = $text.LastIndexOf("`n", [Math]::Max(0, $offset - 1)) + 1
        while ($start -gt 0) {
            $prevEnd = $start - 1
            $prevStart = $text.LastIndexOf("`n", [Math]::Max(0, $prevEnd - 1)) + 1
            $line = $text.Substring($prevStart, $prevEnd - $prevStart).Trim()
            if ($line.StartsWith('#') -and -not $line.StartsWith('#requires') -and -not $line.StartsWith('# ---- moved from') -and -not $line.StartsWith('# [moved to ')) { $start = $prevStart } else { break }
        }
        return $start
    }

    # banners: (offset, text); inserted from the back so offsets stay valid
    $inserts = New-Object System.Collections.Generic.List[object]
    $previous = $null
    foreach ($a in $assign) {
        if ($a.Section.Tag -ne $previous) {
            $again = $false; foreach ($i in $inserts) { if ($i.Tag -eq $a.Section.Tag) { $again = $true; break } }
            $title = "$($a.Section.Title)$(if ($again) { ' (continued)' })"
            $b = $bannerLine + $nl + "# ## [$($a.Section.Tag)] $title$(if (-not $again) { ' - ' + $a.Section.What })" + $nl + $bannerLine + $nl + $nl
            $inserts.Add(@{ Offset = (Get-StartWithComments $a.Func.Extent.StartOffset); Text = $b; Tag = $a.Section.Tag })
            $previous = $a.Section.Tag
        }
    }
    # a banner for every block of start-up variables (the "moved from" label whose first item is a variable)
    foreach ($m in [regex]::Matches($text, '(?m)^# ---- moved from the main script \([^)]*\): \$')) {
        $b = $bannerLine + $nl + "# ## [$($cfg.Prefix)-STATE] State variables - the start-up values of this area's `$script: variables (timers, runspaces, flags, settings tables)." + $nl + $bannerLine + $nl + $nl
        $inserts.Add(@{ Offset = $m.Index; Text = $b; Tag = "$($cfg.Prefix)-STATE" })
    }
    $sb = New-Object System.Text.StringBuilder $text
    foreach ($i in ($inserts | Sort-Object { $_.Offset } -Descending)) { [void]$sb.Insert($i.Offset, $i.Text) }
    $newText = $sb.ToString()

    # the index, right after the file header (the first block of comment lines, up to the first blank line)
    $idx = New-Object System.Collections.Generic.List[string]
    $idx.Add('# ##INDEX-BEGIN (written by tools\Update-Index.ps1 - do not edit by hand; search for a [TAG] to jump to a section)')
    $idx.Add('# ##')
    foreach ($s in $cfg.Sections) {
        $names = @($assign | Where-Object { $_.Section.Tag -eq $s.Tag } | ForEach-Object { $_.Func.Name })
        if (-not $names.Count -and $s.Tag -notlike '*-OTHER') { continue }
        if (-not $names.Count) { continue }
        $idx.Add("# ## [$($s.Tag)] $($s.Title)")
        $idx.Add("# ##     $($s.What)")
        $line = '# ##     Functions: '
        foreach ($n in $names) {
            if (($line.Length + $n.Length + 2) -gt 150) { $idx.Add($line.TrimEnd().TrimEnd(',')); $line = '# ##                ' }
            $line += "$n, "
        }
        $idx.Add($line.TrimEnd().TrimEnd(','))
        $idx.Add('# ##')
    }
    $idx.Add("# ##     [$($cfg.Prefix)-STATE]  the start-up variables of this area (blocks labelled 'moved from the main script')")
    $usedTags = @{}
    foreach ($x in $assign) { $usedTags[$x.Section.Tag] = $true }
    $countText = "$($assign.Count) functions in $($usedTags.Count) sections"
    [void]$idx.Add('# ##INDEX-END (' + $countText + ')')
    $indexText = ($idx -join $nl) + $nl + $nl
    $firstBlank = [regex]::Match($newText, '(?m)^\s*\r?\n')
    if (-not $firstBlank.Success) { throw "$rel : no blank line after the header" }
    $newText = $newText.Insert($firstBlank.Index + $firstBlank.Length, $indexText)

    # checks: parses; every function identical; same functions
    $after = Get-Functions $newText
    if ($after.Funcs.Count -ne $original.Count) { throw "$rel : function count changed" }
    foreach ($f in $after.Funcs) { if ($original[$f.Name] -ne $f.Extent.Text) { throw "$rel : function $($f.Name) changed" } }

    if ($Check) {
        if ($newText -ne $raw) { Write-Host "$rel : index / banners are OUT OF DATE (run tools\Update-Index.ps1)" -ForegroundColor Red; $exit = 1 }
        else { Write-Host "$rel : up to date ($($original.Count) functions)" -ForegroundColor Green }
        continue
    }
    if ($newText -ne $raw) { [System.IO.File]::WriteAllText($path, $newText, $utf8Bom) }
    $bn = [regex]::Matches($newText, $bannerRx).Count
    "$rel : index and $bn banners written, $($original.Count) functions unchanged ($($inserts.Count) inserts)"
}
exit $exit

