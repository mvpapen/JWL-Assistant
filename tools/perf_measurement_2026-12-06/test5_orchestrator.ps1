param(
    [string]$RunDir,
    [int]$StabilizeSec = 150,      # settle time after the Virtual Camera turned ON, before the BEFORE window
    [int]$SeriesWinSec = 10,
    [int]$MeasSec = 60,
    [int]$PostStabSec = 30,        # stabilisation after the reconnect, before the AFTER window
    [int]$AppPidOverride = 0,      # dry-run only
    [switch]$DryRun,
    [bool]$AllowWindowsPowerShell = $true
)
# Test 5 harness. Production app is NOT touched. The app stays in the mismatched state (control).
# A scratch "preview twin" connects at the same moment as the app (same stale format), is measured for 60 s, is then reconnected with
# Stop() -> new Media -> Play() (the sequence from vlc_reopen_test.ps1), the new format is verified against OBS's output, and after 30 s it is measured again.
$ErrorActionPreference = 'Continue'
$files = 'C:\Users\mvpap\.copilot\session-state\71c9160f-f99e-40d6-b3d8-448b8546c211\files'
New-Item -ItemType Directory $RunDir -Force | Out-Null
$olog = Join-Path $RunDir 'orchestrator.log'
function L([string]$m) { $s = '{0} {1}' -f (Get-Date -f 'HH:mm:ss.fff'), $m; Add-Content $olog $s; Write-Host $s }
Add-Type @"
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class W9 { delegate bool EP(IntPtr h, IntPtr l);
 [DllImport("user32.dll")] static extern bool EnumWindows(EP f, IntPtr l); [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
 [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n); [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
 public static List<string> All(){ var r=new List<string>(); EnumWindows((h,l)=>{ uint p; GetWindowThreadProcessId(h,out p); if(IsWindowVisible(h)){ var s=new StringBuilder(120); GetWindowText(h,s,120); if(s.Length>0) r.Add(p+"|"+s); } return true; }, IntPtr.Zero); return r; } }
"@
function Get-AppPid { foreach ($x in [W9]::All()) { $p = $x.Split('|', 2); if ($p[1] -like 'JWL Assistant v7*') { return [int]$p[0] } }; return 0 }
function Test-MixerOpen([int]$p) { foreach ($x in [W9]::All()) { $q = $x.Split('|', 2); if ([int]$q[0] -eq $p -and $q[1] -like 'XR Mixer Panel*') { return $true } }; return $false }
function Read-Shared([string]$path) { try { $fs = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite'); $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8); $t = $sr.ReadToEnd(); $sr.Dispose(); $fs.Dispose(); return $t } catch { return '' } }
function Get-ObsLogFile { Get-ChildItem "$env:APPDATA\obs-studio\logs" -ErrorAction SilentlyContinue | sort LastWriteTime -desc | select -First 1 }
function Get-VcState {
    $f = Get-ObsLogFile; if (-not $f) { return @{ On = $null; Time = $null } }
    $last = $null
    foreach ($ln in ((Read-Shared $f.FullName) -split "`r?`n")) { if ($ln -match '^(\d\d:\d\d:\d\d\.\d+): Virtual output (started|stopped)') { $last = @{ On = ($Matches[2] -eq 'started'); Time = (Get-Date).Date + [TimeSpan]::Parse($Matches[1]) } } }
    if (-not $last) { return @{ On = $false; Time = $null } }
    return $last
}
function Get-ObsOutput {
    $f = Get-ObsLogFile; $r = @{ W = 0; H = 0; Fps = ''; At = '' }
    if (-not $f) { return $r }
    foreach ($ln in ((Read-Shared $f.FullName) -split "`r?`n")) {
        if ($ln -match '^(\d\d:\d\d:\d\d\.\d+): \s*output resolution:\s+(\d+)x(\d+)') { $r.W = [int]$Matches[2]; $r.H = [int]$Matches[3]; $r.At = $Matches[1] }
        elseif ($ln -match '^\d\d:\d\d:\d\d\.\d+: \s*fps:\s+(\d+)/(\d+)\s*$') { $r.Fps = "$($Matches[1])/$($Matches[2])" }
    }
    return $r
}
function Get-VcFile { $p = "$env:APPDATA\obs-virtualcam.txt"; $r = @{ Text = ''; W = 0; H = 0; Mtime = '' }
    if (Test-Path $p) { $r.Text = (Get-Content $p -ErrorAction SilentlyContinue | select -First 1); $r.Mtime = (Get-Item $p).LastWriteTime.ToString('HH:mm:ss'); if ($r.Text -match '^(\d+)x(\d+)x') { $r.W = [int]$Matches[1]; $r.H = [int]$Matches[2] } }
    return $r }
$appLog = "$env:APPDATA\JWL-OBS-Assistant\logs\app_{0}.log" -f (Get-Date -f 'yyyyMMdd')
$appLogStart = if (Test-Path $appLog) { (Get-Item $appLog).Length } else { 0 }
function Get-AppLogSince { $t = Read-Shared $appLog; $bytes = [Text.Encoding]::UTF8.GetBytes($t); if ($bytes.Length -le $appLogStart) { return '' }; [Text.Encoding]::UTF8.GetString($bytes, [int]$appLogStart, $bytes.Length - [int]$appLogStart) }
function Fail([string]$why) { L "INVALID/ABORT: $why"; "INVALID: $why" | Set-Content "$RunDir\DONE.txt"; try { if ($twin) { Stop-Process -Id $twin.Id -Force -ErrorAction SilentlyContinue } } catch {} }
function Start-Threads([int]$pid_, [int]$sec, [string]$out) { Start-Process pwsh -ArgumentList '-NoProfile', '-File', "$files\thread_modules.ps1", '-ProcessId', $pid_, '-Seconds', $sec -RedirectStandardOutput $out -PassThru -WindowStyle Hidden }
function Start-Gpu([int]$pid_, [int]$sec, [string]$out) { Start-Process pwsh -ArgumentList '-NoProfile', '-File', "$files\gpu_engine_probe.ps1", '-ProcessId', $pid_, '-Seconds', $sec -RedirectStandardOutput $out -PassThru -WindowStyle Hidden }
# One measurement window on both the real app (control) and the twin, started together
function Measure-Both([string]$label, [int]$sec) {
    $ps = @(); $ws = Get-Date
    $ps += Start-Threads $appPid $sec (Join-Path $RunDir "${label}_app.txt")
    $ps += Start-Threads $twin.Id $sec (Join-Path $RunDir "${label}_twin.txt")
    $ps += Start-Gpu $appPid $sec (Join-Path $RunDir "gpu_${label}_app.txt")
    $ps += Start-Gpu $twin.Id $sec (Join-Path $RunDir "gpu_${label}_twin.txt")
    foreach ($p in $ps) { $p | Wait-Process -Timeout ($sec + 60) -ErrorAction SilentlyContinue }
    $we = Get-Date
    foreach ($w in 'app', 'twin') { Add-Content (Join-Path $RunDir "${label}_$w.txt") ("WINDOW {0} -> {1}" -f $ws.ToString('HH:mm:ss.fff'), $we.ToString('HH:mm:ss.fff')) }
    $script:windows[$label] = @{ Start = $ws.ToString('HH:mm:ss.fff'); End = $we.ToString('HH:mm:ss.fff') }
    L "window '$label' $($ws.ToString('HH:mm:ss')) -> $($we.ToString('HH:mm:ss'))"
}
function Last-TwinRow { $r = @(Import-Csv (Join-Path $RunDir 'twin_formats.csv') -ErrorAction SilentlyContinue); if ($r.Count) { $r[-1] } }

$t0 = Get-Date; $twin = $null; $script:windows = [ordered]@{}
L "TEST 5 ORCHESTRATOR START dryRun=$([bool]$DryRun) RunDir=$RunDir"
$state = [ordered]@{ Started = $t0.ToString('s') }
$po = Get-ObsOutput; $pf = Get-VcFile
L "pre-state: stored '$($pf.Text)' (mtime $($pf.Mtime)); OBS output $($po.W)x$($po.H) @ $($po.Fps); VC On=$((Get-VcState).On)"

# ---- wait for the app and its preview ----
$appPid = 0; $previewAt = $null
if ($DryRun) { $appPid = $AppPidOverride; $previewAt = Get-Date; L "dry run: using pid $appPid" }
else {
    L 'waiting for the JWL Assistant window...'
    $deadline = (Get-Date).AddMinutes(40)
    while ((Get-Date) -lt $deadline -and -not $previewAt) {
        if (-not $appPid) {
            $p = Get-AppPid
            $pr = if ($p -gt 0) { Get-Process -Id $p -ErrorAction SilentlyContinue }
            if ($pr -and $pr.StartTime -gt $t0.AddSeconds(-1)) {
                $appPid = $p; $state.AppProcessName = $pr.ProcessName; L "app window found: PID $appPid ($($pr.ProcessName)) started $($pr.StartTime.ToString('HH:mm:ss'))"
                if ($pr.ProcessName -notin 'pwsh', 'powershell' -or ($pr.ProcessName -eq 'powershell' -and -not $AllowWindowsPowerShell)) { Fail "unexpected app host '$($pr.ProcessName)'"; return }
            }
        }
        if ($appPid) { if ((Get-AppLogSince) -match '\[(\d\d:\d\d:\d\d)\] WPF shell preview: camera preview started using') { $previewAt = (Get-Date).Date + [TimeSpan]::Parse($Matches[1]); L "app log: camera preview started at $($previewAt.ToString('HH:mm:ss'))" } }
        Start-Sleep -Milliseconds 400
    }
    if (-not $previewAt) { Fail 'preview start not seen within 40 min'; return }
}
$state.AppPid = $appPid; $state.PreviewStartedAt = $previewAt.ToString('HH:mm:ss'); $state.ZoomRunning = [bool](Get-Process Zoom -ErrorAction SilentlyContinue)

# ---- preconditions ----
$vc0 = Get-VcState; $f0 = Get-VcFile; $o0 = Get-ObsOutput
$mismatch = ($f0.W -ne $o0.W -or $f0.H -ne $o0.H)
$state.VcOnAtPreviewStart = $vc0.On; $state.StoredFileAtPreview = $f0.Text; $state.ObsOutputAtPreview = "$($o0.W)x$($o0.H) @ $($o0.Fps)"; $state.MismatchPresent = $mismatch
L "at preview start: VC On=$($vc0.On); stored '$($f0.Text)' (mtime $($f0.Mtime)); OBS output $($o0.W)x$($o0.H); mismatch=$mismatch"
if ($vc0.On -and -not $DryRun) { Fail 'the Virtual Camera was already ON when the app preview started.'; return }
if (-not $mismatch -and -not $DryRun) { Fail "no mismatch: stored '$($f0.Text)' equals OBS output $($o0.W)x$($o0.H)."; return }

# ---- twin connects now (same stale condition as the app) ----
$flag = Join-Path $RunDir 'reconnect.flag'
$twin = Start-Process pwsh -ArgumentList '-NoProfile', '-STA', '-File', "$files\vlc_preview_twin.ps1", '-OutDir', $RunDir, '-FlagFile', $flag -PassThru -WindowStyle Hidden
$state.TwinPid = $twin.Id; $state.TwinStartedAt = (Get-Date -f 'HH:mm:ss.fff'); L "twin started PID $($twin.Id)"

# ---- series windows until the settle time after VC ON ----
$vcOnAt = $null; $idx = 0
while ($true) {
    if ($appPid -and -not (Get-Process -Id $appPid -ErrorAction SilentlyContinue)) { Fail 'app process ended'; return }
    $vs = Get-VcState
    if (-not $vcOnAt -and $vs.On -and $vs.Time -and $vs.Time -gt $previewAt.AddSeconds(-2)) { $vcOnAt = $vs.Time; $state.VcOnAt = $vcOnAt.ToString('HH:mm:ss.fff'); L "Virtual Camera turned ON (OBS log) at $($state.VcOnAt)"; Start-Sleep -Seconds 2; $f1 = Get-VcFile; $o1 = Get-ObsOutput; $state.StoredFileAfterVcOn = $f1.Text; $state.ObsOutputAtVcOn = "$($o1.W)x$($o1.H) @ $($o1.Fps)" }
    if ($DryRun -and -not $vcOnAt) { $vcOnAt = Get-Date; $state.VcOnAt = 'dry-run' }
    if ($vcOnAt -and ((Get-Date) - $vcOnAt).TotalSeconds -ge $StabilizeSec) { break }
    $idx++; $fa = Join-Path $RunDir ('series_app_{0:D3}.txt' -f $idx); $ft = Join-Path $RunDir ('series_twin_{0:D3}.txt' -f $idx); $ws = Get-Date
    $tp = Start-Threads $twin.Id $SeriesWinSec $ft
    & pwsh -NoProfile -File "$files\thread_modules.ps1" -ProcessId $appPid -Seconds $SeriesWinSec 2>&1 | Out-String -Width 220 | Set-Content $fa -Encoding utf8
    $tp | Wait-Process -Timeout 30 -ErrorAction SilentlyContinue
    foreach ($x in $fa, $ft) { Add-Content $x ("WINDOW {0} -> {1} vcOnAt={2}" -f $ws.ToString('HH:mm:ss.fff'), (Get-Date -f 'HH:mm:ss.fff'), $(if ($vcOnAt) { $vcOnAt.ToString('HH:mm:ss.fff') } else { 'not yet' })) }
}
$state.MixerPanelOpen = (Test-MixerOpen $appPid)
$pre = Last-TwinRow; $state.TwinFormatBeforeReconnect = "$($pre.width)x$($pre.height)@$($pre.fps) $($pre.fourcc)"
$oNow = Get-ObsOutput; $state.ObsOutputBeforeReconnect = "$($oNow.W)x$($oNow.H) @ $($oNow.Fps)"
L "BEFORE window starts at T+$([int]((Get-Date) - $vcOnAt).TotalSeconds) s; twin receives $($state.TwinFormatBeforeReconnect); OBS output $($state.ObsOutputBeforeReconnect); mixer open: $($state.MixerPanelOpen)"

# ---- BEFORE window (mismatched, both consumers) ----
Measure-Both 'before' $MeasSec

# ---- reconnect the twin only ----
L 'writing reconnect flag (twin: Stop -> new Media -> Play)'
$ackFile = Join-Path $RunDir 'twin_reconnect_ack.txt'; Remove-Item $ackFile -ErrorAction SilentlyContinue
$flagAt = Get-Date; 'go' | Set-Content $flag
$k = 0; while (-not (Test-Path $ackFile) -and $k -lt 300) { Start-Sleep -Milliseconds 100; $k++ }
if (-not (Test-Path $ackFile)) { Fail 'twin did not acknowledge the reconnect within 30 s'; return }
$ack = (Get-Content $ackFile -Raw).Trim(); $state.ReconnectAck = $ack; L "reconnect ack: $ack"
$doneAt = (Get-Date).Date + [TimeSpan]::Parse(([regex]::Match($ack, 'done=(\S+)')).Groups[1].Value)
$state.TwinTrackAfterReconnect = ([regex]::Match($ack, 'track=(\S+)')).Groups[1].Value
$oAfter = Get-ObsOutput; $fAfter = Get-VcFile
$state.ObsOutputAtReconnect = "$($oAfter.W)x$($oAfter.H) @ $($oAfter.Fps)"; $state.StoredFileAtReconnect = $fAfter.Text
$state.NewFormatMatchesObsOutput = ($state.TwinTrackAfterReconnect -like "$($oAfter.W)x$($oAfter.H)@*")
L "new format $($state.TwinTrackAfterReconnect) vs OBS output $($state.ObsOutputAtReconnect): match=$($state.NewFormatMatchesObsOutput)"

# ---- stabilise, then AFTER windows ----
$wait = $PostStabSec - ((Get-Date) - $doneAt).TotalSeconds; if ($wait -gt 0) { Start-Sleep -Seconds ([int]$wait) }
L "AFTER window starts $([int]((Get-Date) - $doneAt).TotalSeconds) s after the reconnect finished"
Measure-Both 'after' $MeasSec
Measure-Both 'after2' $MeasSec

# ---- final checks ----
& pwsh -NoProfile -STA -File "$files\preview_fps_probe.ps1" -ProcessId $appPid -Seconds 6 2>&1 | Out-String | Set-Content (Join-Path $RunDir 'preview_fps_app.txt') -Encoding utf8
& pwsh -NoProfile -STA -File "$files\preview_screenshot_check2.ps1" -ProcessId $appPid -Out $RunDir 2>&1 | Out-String | Set-Content (Join-Path $RunDir 'preview_frame_change_app.txt') -Encoding utf8
$o = & pwsh -NoProfile -STA -File "$files\vlc_feed_probe.ps1" -Log (Join-Path $RunDir 'feed_final_vlc.log') 2>&1 | Out-String -Width 250
$o -split "`n" | ? { $_ -match 'video track|displayed pictures|rawvideo|Using pixel format|D3D11 pool|VoutDisplayEvent' } | Set-Content (Join-Path $RunDir 'feed_final.txt') -Encoding utf8
try { Stop-Process -Id $twin.Id -Force -ErrorAction SilentlyContinue } catch {}
Get-AppLogSince | Set-Content (Join-Path $RunDir 'applog_slice.txt') -Encoding utf8
$of = Get-ObsLogFile; Read-Shared $of.FullName | Set-Content (Join-Path $RunDir 'obslog_full.txt') -Encoding utf8
$state.Windows = $script:windows; $state.Finished = (Get-Date -f 's')
$state | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $RunDir 'state.json') -Encoding utf8
'DONE' | Set-Content "$RunDir\DONE.txt"
L 'ALL DONE'
