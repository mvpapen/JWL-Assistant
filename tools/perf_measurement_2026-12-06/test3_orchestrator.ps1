param(
    [string]$RunDir,
    [int]$StabilizeSec = 150,      # time after the Virtual Camera turned ON before the three measurement windows
    [int]$SeriesWinSec = 10,       # length of the transition-series windows (pre-VC and first minutes after VC ON)
    [int]$MainSec = 60,            # length of each of the three measurement windows
    [int]$ShadowStopAfterSec = 120,
    [int]$AppPidOverride = 0,      # dry-run only
    [switch]$DryRun
)
$ErrorActionPreference = 'Continue'
$files = 'C:\Users\mvpap\.copilot\session-state\71c9160f-f99e-40d6-b3d8-448b8546c211\files'
New-Item -ItemType Directory $RunDir -Force | Out-Null
$olog = Join-Path $RunDir 'orchestrator.log'
function L([string]$m) { $s = '{0} {1}' -f (Get-Date -f 'HH:mm:ss.fff'), $m; Add-Content $olog $s; Write-Host $s }
Add-Type @"
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class W5 { delegate bool EP(IntPtr h, IntPtr l);
 [DllImport("user32.dll")] static extern bool EnumWindows(EP f, IntPtr l); [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
 [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n); [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
 public static List<string> All(){ var r=new List<string>(); EnumWindows((h,l)=>{ uint p; GetWindowThreadProcessId(h,out p); if(IsWindowVisible(h)){ var s=new StringBuilder(120); GetWindowText(h,s,120); if(s.Length>0) r.Add(p+"|"+s); } return true; }, IntPtr.Zero); return r; } }
"@
function Get-AppPid { foreach ($x in [W5]::All()) { $p = $x.Split('|', 2); if ($p[1] -like 'JWL Assistant v7*') { return [int]$p[0] } }; return 0 }
function Test-MixerOpen([int]$p) { foreach ($x in [W5]::All()) { $q = $x.Split('|', 2); if ([int]$q[0] -eq $p -and $q[1] -like 'XR Mixer Panel*') { return $true } }; return $false }
function Read-Shared([string]$path) { try { $fs = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite'); $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8); $t = $sr.ReadToEnd(); $sr.Dispose(); $fs.Dispose(); return $t } catch { return '' } }
function Get-ObsLogFile { Get-ChildItem "$env:APPDATA\obs-studio\logs" -ErrorAction SilentlyContinue | sort LastWriteTime -desc | select -First 1 }
function Get-VcState {
    $f = Get-ObsLogFile; if (-not $f) { return @{ On = $null; Time = $null } }
    $last = $null
    foreach ($ln in ((Read-Shared $f.FullName) -split "`r?`n")) { if ($ln -match '^(\d\d:\d\d:\d\d\.\d+): Virtual output (started|stopped)') { $last = @{ On = ($Matches[2] -eq 'started'); Time = (Get-Date).Date + [TimeSpan]::Parse($Matches[1]) } } }
    if (-not $last) { return @{ On = $false; Time = $null } }
    return $last
}
$appLog = "$env:APPDATA\JWL-OBS-Assistant\logs\app_{0}.log" -f (Get-Date -f 'yyyyMMdd')
$appLogStart = if (Test-Path $appLog) { (Get-Item $appLog).Length } else { 0 }
function Get-AppLogSince { $t = Read-Shared $appLog; $b = [Text.Encoding]::UTF8.GetByteCount($t); if ($b -le $appLogStart) { return '' }; $bytes = [Text.Encoding]::UTF8.GetBytes($t); [Text.Encoding]::UTF8.GetString($bytes, [int]$appLogStart, $bytes.Length - [int]$appLogStart) }
function Run-Threads([int]$pid_, [int]$sec, [string]$out) { & pwsh -NoProfile -File "$files\thread_modules.ps1" -ProcessId $pid_ -Seconds $sec 2>&1 | Out-String -Width 220 | Set-Content $out -Encoding utf8 }

$t0 = Get-Date
L "ORCHESTRATOR START  dryRun=$([bool]$DryRun)  RunDir=$RunDir"
$state = [ordered]@{ Started = $t0.ToString('s') }

# ---- Phase 0/1: wait for the app window and its preview ----
$appPid = 0; $previewAt = $null
if ($DryRun) { $appPid = $AppPidOverride; $previewAt = Get-Date; L "dry run: using pid $appPid" }
else {
    L 'waiting for OBS + JWL Assistant window...'
    $deadline = (Get-Date).AddMinutes(30)
    while ((Get-Date) -lt $deadline -and -not $previewAt) {
        if (-not $appPid) {
            $p = Get-AppPid
            if ($p -gt 0 -and (Get-Process -Id $p -ErrorAction SilentlyContinue).StartTime -gt $t0.AddSeconds(-1)) { $appPid = $p; L "app window found: PID $appPid started $((Get-Process -Id $p).StartTime.ToString('HH:mm:ss'))" }
        }
        if ($appPid) {
            $sl = Get-AppLogSince
            if ($sl -match '\[(\d\d:\d\d:\d\d)\] WPF shell preview: camera preview started using') { $previewAt = (Get-Date).Date + [TimeSpan]::Parse($Matches[1]); L "app log: camera preview started at $($previewAt.ToString('HH:mm:ss'))" }
        }
        Start-Sleep -Milliseconds 400
    }
    if (-not $previewAt) { L 'ABORT: preview start not seen within 30 min'; 'ABORT no preview' | Set-Content "$RunDir\DONE.txt"; return }
}
$state.AppPid = $appPid; $state.PreviewStartedAt = $previewAt.ToString('HH:mm:ss')

# ---- Phase 2: the Virtual Camera must still be OFF ----
$vc0 = Get-VcState
L "OBS Virtual Camera state when preview started: On=$($vc0.On) lastChange=$(if ($vc0.Time) { $vc0.Time.ToString('HH:mm:ss.fff') })"
$state.VcOnAtPreviewStart = $vc0.On
if ($vc0.On -and -not $DryRun) {
    L 'INVALID TEST: the Virtual Camera was already ON when the app preview started. Stop it and repeat the sequence.'
    'INVALID vc was on' | Set-Content "$RunDir\DONE.txt"; return
}

# ---- Phase 3: shadow consumer (same connection as the app's preview, observable format) ----
$shadow = Start-Process pwsh -ArgumentList '-NoProfile', '-STA', '-File', "$files\vlc_shadow_consumer.ps1", '-OutDir', $RunDir -PassThru -WindowStyle Hidden
$state.ShadowPid = $shadow.Id; L "shadow consumer started PID $($shadow.Id) at $(Get-Date -f 'HH:mm:ss.fff')"
$state.ShadowStartedAt = (Get-Date -f 'HH:mm:ss.fff')

# ---- Phase 4: series windows until stabilisation ----
$vcOnAt = $null; $n = 0; $shadowStopped = $false; $seriesIdx = 0
while ($true) {
    if ($appPid -and -not (Get-Process -Id $appPid -ErrorAction SilentlyContinue)) { L 'ABORT: app process ended'; 'ABORT app ended' | Set-Content "$RunDir\DONE.txt"; break }
    $vs = Get-VcState
    if (-not $vcOnAt -and $vs.On -and $vs.Time -and $vs.Time -gt $previewAt.AddSeconds(-2)) { $vcOnAt = $vs.Time; L "Virtual Camera turned ON (OBS log) at $($vcOnAt.ToString('HH:mm:ss.fff'))"; $state.VcOnAt = $vcOnAt.ToString('HH:mm:ss.fff') }
    if ($DryRun -and -not $vcOnAt) { $vcOnAt = Get-Date; $state.VcOnAt = 'dry-run' }
    if ($vcOnAt) {
        $since = ((Get-Date) - $vcOnAt).TotalSeconds
        if (-not $shadowStopped -and $since -ge $ShadowStopAfterSec) { try { Stop-Process -Id $shadow.Id -Force -ErrorAction Stop; L "shadow consumer stopped at T+$([int]$since) s" } catch { L "shadow stop: $_" }; $shadowStopped = $true; $state.ShadowStoppedAt = (Get-Date -f 'HH:mm:ss.fff') }
        if ($since -ge $StabilizeSec) { break }
    }
    $seriesIdx++; $f = Join-Path $RunDir ('series_{0:D3}.txt' -f $seriesIdx)
    $ws = Get-Date
    Run-Threads $appPid $SeriesWinSec $f
    Add-Content $f ("WINDOW {0} -> {1}  vcOnAt={2}" -f $ws.ToString('HH:mm:ss.fff'), (Get-Date -f 'HH:mm:ss.fff'), $(if ($vcOnAt) { $vcOnAt.ToString('HH:mm:ss.fff') } else { 'not yet' }))
}
if (-not $shadowStopped) { try { Stop-Process -Id $shadow.Id -Force -ErrorAction SilentlyContinue } catch {} ; $state.ShadowStoppedAt = (Get-Date -f 'HH:mm:ss.fff') }
$state.MainStartedAt = (Get-Date -f 'HH:mm:ss.fff'); $state.MixerPanelOpen = (Test-MixerOpen $appPid)
L "stabilisation done at T+$([int]((Get-Date) - $vcOnAt).TotalSeconds) s - starting 3 x $MainSec s windows (mixer open: $($state.MixerPanelOpen))"

# ---- Phase 5: the three measurement windows (same method as Test 1/2: thread_modules + gpu_engine_probe in parallel) ----
for ($i = 1; $i -le 3; $i++) {
    $gpuOut = Join-Path $RunDir ("gpu_{0}.txt" -f $i)
    $g = Start-Process pwsh -ArgumentList '-NoProfile', '-File', "$files\gpu_engine_probe.ps1", '-ProcessId', $appPid, '-Seconds', $MainSec -RedirectStandardOutput $gpuOut -PassThru -WindowStyle Hidden
    $ws = Get-Date
    Run-Threads $appPid $MainSec (Join-Path $RunDir ("main_{0}.txt" -f $i))
    $g | Wait-Process -Timeout 40 -ErrorAction SilentlyContinue
    Add-Content (Join-Path $RunDir ("main_{0}.txt" -f $i)) ("WINDOW {0} -> {1}  T+{2}s after VC ON" -f $ws.ToString('HH:mm:ss'), (Get-Date -f 'HH:mm:ss'), [int]($ws - $vcOnAt).TotalSeconds)
    L "window $i finished"
}

# ---- Phase 6: preview rate, screenshot, final fresh-consumer format, log slice ----
& pwsh -NoProfile -STA -File "$files\preview_fps_probe.ps1" -ProcessId $appPid -Seconds 6 2>&1 | Out-String | Set-Content (Join-Path $RunDir 'preview_fps.txt') -Encoding utf8
& pwsh -NoProfile -STA -File "$files\preview_screenshot_check2.ps1" -ProcessId $appPid -Out $RunDir 2>&1 | Out-String | Set-Content (Join-Path $RunDir 'preview_frame_change.txt') -Encoding utf8
$o = & pwsh -NoProfile -STA -File "$files\vlc_feed_probe.ps1" -Log (Join-Path $RunDir 'feed_final_vlc.log') 2>&1 | Out-String -Width 250
$o -split "`n" | ? { $_ -match 'video track|displayed pictures|rawvideo|Using pixel format|D3D11 pool|VoutDisplayEvent' } | Set-Content (Join-Path $RunDir 'feed_final.txt') -Encoding utf8
Get-AppLogSince | Set-Content (Join-Path $RunDir 'applog_slice.txt') -Encoding utf8
$of = Get-ObsLogFile; Read-Shared $of.FullName | Set-Content (Join-Path $RunDir 'obslog_full.txt') -Encoding utf8
Copy-Item "$env:APPDATA\obs-virtualcam.txt" (Join-Path $RunDir 'obs-virtualcam.txt') -ErrorAction SilentlyContinue
$state.Finished = (Get-Date -f 's')
$state | ConvertTo-Json | Set-Content (Join-Path $RunDir 'state.json') -Encoding utf8
'DONE' | Set-Content "$RunDir\DONE.txt"
L 'ALL DONE'
