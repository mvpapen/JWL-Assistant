param(
    [string]$RunDir,
    [int]$StabilizeSec = 150,
    [int]$SeriesWinSec = 10,
    [int]$MainSec = 60,
    [int]$ShadowStopAfterSec = 120,
    [int]$AppPidOverride = 0,      # dry-run only
    [switch]$DryRun,
    [switch]$AllowWindowsPowerShell   # accept the app running under powershell.exe (Explorer "Run with PowerShell"); the runtime is recorded
)
# Test 4 harness: preview connected while the Virtual Camera is OFF AND the stored VC size differs from OBS's current output (resolution mismatch).
# Same method as Test 3 (series windows + 3 x 60 s thread_modules/gpu_engine_probe + shadow consumer), plus precondition checks.
$ErrorActionPreference = 'Continue'
$files = 'C:\Users\mvpap\.copilot\session-state\71c9160f-f99e-40d6-b3d8-448b8546c211\files'
New-Item -ItemType Directory $RunDir -Force | Out-Null
$olog = Join-Path $RunDir 'orchestrator.log'
function L([string]$m) { $s = '{0} {1}' -f (Get-Date -f 'HH:mm:ss.fff'), $m; Add-Content $olog $s; Write-Host $s }
Add-Type @"
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class W6 { delegate bool EP(IntPtr h, IntPtr l);
 [DllImport("user32.dll")] static extern bool EnumWindows(EP f, IntPtr l); [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
 [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n); [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
 public static List<string> All(){ var r=new List<string>(); EnumWindows((h,l)=>{ uint p; GetWindowThreadProcessId(h,out p); if(IsWindowVisible(h)){ var s=new StringBuilder(120); GetWindowText(h,s,120); if(s.Length>0) r.Add(p+"|"+s); } return true; }, IntPtr.Zero); return r; } }
"@
function Get-AppPid { foreach ($x in [W6]::All()) { $p = $x.Split('|', 2); if ($p[1] -like 'JWL Assistant v7*') { return [int]$p[0] } }; return 0 }
function Test-MixerOpen([int]$p) { foreach ($x in [W6]::All()) { $q = $x.Split('|', 2); if ([int]$q[0] -eq $p -and $q[1] -like 'XR Mixer Panel*') { return $true } }; return $false }
function Read-Shared([string]$path) { try { $fs = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite'); $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8); $t = $sr.ReadToEnd(); $sr.Dispose(); $fs.Dispose(); return $t } catch { return '' } }
function Get-ObsLogFile { Get-ChildItem "$env:APPDATA\obs-studio\logs" -ErrorAction SilentlyContinue | sort LastWriteTime -desc | select -First 1 }
function Get-VcState {
    $f = Get-ObsLogFile; if (-not $f) { return @{ On = $null; Time = $null } }
    $last = $null
    foreach ($ln in ((Read-Shared $f.FullName) -split "`r?`n")) { if ($ln -match '^(\d\d:\d\d:\d\d\.\d+): Virtual output (started|stopped)') { $last = @{ On = ($Matches[2] -eq 'started'); Time = (Get-Date).Date + [TimeSpan]::Parse($Matches[1]) } } }
    if (-not $last) { return @{ On = $false; Time = $null } }
    return $last
}
# OBS's current output size/fps = the last "video settings reset" block in the OBS log
function Get-ObsOutput {
    $f = Get-ObsLogFile; $r = @{ W = 0; H = 0; Fps = ''; At = '' }
    if (-not $f) { return $r }
    foreach ($ln in ((Read-Shared $f.FullName) -split "`r?`n")) {
        if ($ln -match '^(\d\d:\d\d:\d\d\.\d+): \s*output resolution:\s+(\d+)x(\d+)') { $r.W = [int]$Matches[2]; $r.H = [int]$Matches[3]; $r.At = $Matches[1] }
        elseif ($ln -match '^\d\d:\d\d:\d\d\.\d+: \s*fps:\s+(\d+)/(\d+)\s*$') { $r.Fps = "$($Matches[1])/$($Matches[2])" }
    }
    return $r
}
function Get-VcFile { $p = "$env:APPDATA\obs-virtualcam.txt"; $r = @{ Text = ''; W = 0; H = 0; Interval = 0; Mtime = '' }
    if (Test-Path $p) { $r.Text = (Get-Content $p -ErrorAction SilentlyContinue | select -First 1); $r.Mtime = (Get-Item $p).LastWriteTime.ToString('HH:mm:ss'); if ($r.Text -match '^(\d+)x(\d+)x(\d+)') { $r.W = [int]$Matches[1]; $r.H = [int]$Matches[2]; $r.Interval = [int64]$Matches[3] } }
    return $r }
$appLog = "$env:APPDATA\JWL-OBS-Assistant\logs\app_{0}.log" -f (Get-Date -f 'yyyyMMdd')
$appLogStart = if (Test-Path $appLog) { (Get-Item $appLog).Length } else { 0 }
function Get-AppLogSince { $t = Read-Shared $appLog; $bytes = [Text.Encoding]::UTF8.GetBytes($t); if ($bytes.Length -le $appLogStart) { return '' }; [Text.Encoding]::UTF8.GetString($bytes, [int]$appLogStart, $bytes.Length - [int]$appLogStart) }
function Run-Threads([int]$pid_, [int]$sec, [string]$out) { & pwsh -NoProfile -File "$files\thread_modules.ps1" -ProcessId $pid_ -Seconds $sec 2>&1 | Out-String -Width 220 | Set-Content $out -Encoding utf8 }
function Fail([string]$why) { L "INVALID/ABORT: $why"; "INVALID: $why" | Set-Content "$RunDir\DONE.txt" }

$t0 = Get-Date
L "TEST 4 ORCHESTRATOR START  dryRun=$([bool]$DryRun)  RunDir=$RunDir  harnessPS=$($PSVersionTable.PSVersion)"
$state = [ordered]@{ Started = $t0.ToString('s'); HarnessPowerShell = $PSVersionTable.PSVersion.ToString() }
$pre = Get-VcFile; $po = Get-ObsOutput
L "pre-state: stored VC file '$($pre.Text)' (mtime $($pre.Mtime)); OBS output $($po.W)x$($po.H) @ $($po.Fps) (set $($po.At)); VC state On=$((Get-VcState).On)"

# ---- Phase 0/1: wait for the app window and its preview ----
$appPid = 0; $previewAt = $null
if ($DryRun) { $appPid = $AppPidOverride; $previewAt = Get-Date; L "dry run: using pid $appPid" }
else {
    L 'waiting for OBS + JWL Assistant window...'
    $deadline = (Get-Date).AddMinutes(40)
    while ((Get-Date) -lt $deadline -and -not $previewAt) {
        if (-not $appPid) {
            $p = Get-AppPid
            $pr = if ($p -gt 0) { Get-Process -Id $p -ErrorAction SilentlyContinue }
            if ($pr -and $pr.StartTime -gt $t0.AddSeconds(-1)) {
                $appPid = $p; L "app window found: PID $appPid ($($pr.ProcessName)) started $($pr.StartTime.ToString('HH:mm:ss'))"
                $state.AppProcessName = $pr.ProcessName
                try { $state.AppRuntimeVersion = $pr.MainModule.FileVersionInfo.ProductVersion } catch {}
                if ($pr.ProcessName -ne 'pwsh' -and -not ($AllowWindowsPowerShell -and $pr.ProcessName -eq 'powershell')) { Fail "the app is running under '$($pr.ProcessName)', not PowerShell 7 (pwsh). Start it with: pwsh -File <script>"; return }
            }
        }
        if ($appPid) {
            $sl = Get-AppLogSince
            if ($sl -match '\[(\d\d:\d\d:\d\d)\] WPF shell preview: camera preview started using') { $previewAt = (Get-Date).Date + [TimeSpan]::Parse($Matches[1]); L "app log: camera preview started at $($previewAt.ToString('HH:mm:ss'))" }
        }
        Start-Sleep -Milliseconds 400
    }
    if (-not $previewAt) { Fail 'preview start not seen within 40 min'; return }
}
$state.AppPid = $appPid; $state.PreviewStartedAt = $previewAt.ToString('HH:mm:ss'); $state.ZoomRunning = [bool](Get-Process Zoom -ErrorAction SilentlyContinue)

# ---- Phase 2: preconditions: VC OFF, and stored size differs from OBS's current output ----
$vc0 = Get-VcState; $f0 = Get-VcFile; $o0 = Get-ObsOutput
$state.VcOnAtPreviewStart = $vc0.On
$state.StoredFileAtPreview = $f0.Text; $state.StoredFileMtimeAtPreview = $f0.Mtime
$state.ObsOutputAtPreview = "$($o0.W)x$($o0.H) @ $($o0.Fps)"
$mismatch = ($f0.W -ne $o0.W -or $f0.H -ne $o0.H)
$state.StaleMismatchPresent = $mismatch
$state.StaleDirection = if ($f0.W * $f0.H -gt $o0.W * $o0.H) { 'stored size LARGER than OBS output (filter must upscale)' } elseif ($f0.W * $f0.H -lt $o0.W * $o0.H) { 'stored size SMALLER than OBS output (filter must downscale)' } else { 'none' }
L "at preview start: VC On=$($vc0.On); stored '$($f0.Text)' (mtime $($f0.Mtime)); OBS output $($o0.W)x$($o0.H) @ $($o0.Fps); mismatch=$mismatch ($($state.StaleDirection))"
if ($vc0.On -and -not $DryRun) { Fail 'the Virtual Camera was already ON when the app preview started.'; return }
if (-not $mismatch -and -not $DryRun) { Fail "no mismatch: stored VC size '$($f0.Text)' equals OBS output $($o0.W)x$($o0.H). Run VC once at the OLD size, stop it, then change the OBS output size with VC still OFF."; return }

# ---- Phase 3: shadow consumer ----
$shadow = Start-Process pwsh -ArgumentList '-NoProfile', '-STA', '-File', "$files\vlc_shadow_consumer.ps1", '-OutDir', $RunDir -PassThru -WindowStyle Hidden
$state.ShadowPid = $shadow.Id; $state.ShadowStartedAt = (Get-Date -f 'HH:mm:ss.fff'); L "shadow consumer started PID $($shadow.Id)"

# ---- Phase 4: series windows until stabilisation ----
$vcOnAt = $null; $shadowStopped = $false; $seriesIdx = 0
while ($true) {
    if ($appPid -and -not (Get-Process -Id $appPid -ErrorAction SilentlyContinue)) { Fail 'app process ended'; break }
    $vs = Get-VcState
    if (-not $vcOnAt -and $vs.On -and $vs.Time -and $vs.Time -gt $previewAt.AddSeconds(-2)) {
        $vcOnAt = $vs.Time; $state.VcOnAt = $vcOnAt.ToString('HH:mm:ss.fff'); L "Virtual Camera turned ON (OBS log) at $($state.VcOnAt)"
        Start-Sleep -Seconds 2; $f1 = Get-VcFile; $o1 = Get-ObsOutput
        $state.StoredFileAfterVcOn = $f1.Text; $state.StoredFileMtimeAfterVcOn = $f1.Mtime; $state.ObsOutputAtVcOn = "$($o1.W)x$($o1.H) @ $($o1.Fps)"
        L "after VC ON: stored file '$($f1.Text)' (mtime $($f1.Mtime)); OBS output $($o1.W)x$($o1.H) @ $($o1.Fps)"
    }
    if ($DryRun -and -not $vcOnAt) { $vcOnAt = Get-Date; $state.VcOnAt = 'dry-run' }
    if ($vcOnAt) {
        $since = ((Get-Date) - $vcOnAt).TotalSeconds
        if (-not $shadowStopped -and $since -ge $ShadowStopAfterSec) { try { Stop-Process -Id $shadow.Id -Force -ErrorAction Stop; L "shadow consumer stopped at T+$([int]$since) s" } catch { L "shadow stop: $_" }; $shadowStopped = $true; $state.ShadowStoppedAt = (Get-Date -f 'HH:mm:ss.fff') }
        if ($since -ge $StabilizeSec) { break }
    }
    $seriesIdx++; $f = Join-Path $RunDir ('series_{0:D3}.txt' -f $seriesIdx); $ws = Get-Date
    Run-Threads $appPid $SeriesWinSec $f
    Add-Content $f ("WINDOW {0} -> {1}  vcOnAt={2}" -f $ws.ToString('HH:mm:ss.fff'), (Get-Date -f 'HH:mm:ss.fff'), $(if ($vcOnAt) { $vcOnAt.ToString('HH:mm:ss.fff') } else { 'not yet' }))
}
if (-not (Test-Path "$RunDir\DONE.txt")) {
    if (-not $shadowStopped) { try { Stop-Process -Id $shadow.Id -Force -ErrorAction SilentlyContinue } catch {}; $state.ShadowStoppedAt = (Get-Date -f 'HH:mm:ss.fff') }
    $state.MainStartedAt = (Get-Date -f 'HH:mm:ss.fff'); $state.MixerPanelOpen = (Test-MixerOpen $appPid)
    L "stabilisation done at T+$([int]((Get-Date) - $vcOnAt).TotalSeconds) s - starting 3 x $MainSec s windows (mixer open: $($state.MixerPanelOpen))"

    # ---- Phase 5: three measurement windows ----
    for ($i = 1; $i -le 3; $i++) {
        $gpuOut = Join-Path $RunDir ("gpu_{0}.txt" -f $i)
        $g = Start-Process pwsh -ArgumentList '-NoProfile', '-File', "$files\gpu_engine_probe.ps1", '-ProcessId', $appPid, '-Seconds', $MainSec -RedirectStandardOutput $gpuOut -PassThru -WindowStyle Hidden
        $ws = Get-Date
        Run-Threads $appPid $MainSec (Join-Path $RunDir ("main_{0}.txt" -f $i))
        $g | Wait-Process -Timeout 40 -ErrorAction SilentlyContinue
        Add-Content (Join-Path $RunDir ("main_{0}.txt" -f $i)) ("WINDOW {0} -> {1}  T+{2}s after VC ON" -f $ws.ToString('HH:mm:ss'), (Get-Date -f 'HH:mm:ss'), [int]($ws - $vcOnAt).TotalSeconds)
        L "window $i finished"
    }

    # ---- Phase 6: preview rate, screenshot, final fresh-consumer format (VC ON, correct size expected), log slices ----
    & pwsh -NoProfile -STA -File "$files\preview_fps_probe.ps1" -ProcessId $appPid -Seconds 6 2>&1 | Out-String | Set-Content (Join-Path $RunDir 'preview_fps.txt') -Encoding utf8
    & pwsh -NoProfile -STA -File "$files\preview_screenshot_check2.ps1" -ProcessId $appPid -Out $RunDir 2>&1 | Out-String | Set-Content (Join-Path $RunDir 'preview_frame_change.txt') -Encoding utf8
    $o = & pwsh -NoProfile -STA -File "$files\vlc_feed_probe.ps1" -Log (Join-Path $RunDir 'feed_final_vlc.log') 2>&1 | Out-String -Width 250
    $o -split "`n" | ? { $_ -match 'video track|displayed pictures|rawvideo|Using pixel format|D3D11 pool|VoutDisplayEvent' } | Set-Content (Join-Path $RunDir 'feed_final.txt') -Encoding utf8
    Get-AppLogSince | Set-Content (Join-Path $RunDir 'applog_slice.txt') -Encoding utf8
    $of = Get-ObsLogFile; Read-Shared $of.FullName | Set-Content (Join-Path $RunDir 'obslog_full.txt') -Encoding utf8
    Copy-Item "$env:APPDATA\obs-virtualcam.txt" (Join-Path $RunDir 'obs-virtualcam_final.txt') -ErrorAction SilentlyContinue
    $f2 = Get-VcFile; $o2 = Get-ObsOutput; $state.StoredFileFinal = $f2.Text; $state.ObsOutputFinal = "$($o2.W)x$($o2.H) @ $($o2.Fps)"
    $state.Finished = (Get-Date -f 's')
    $state | ConvertTo-Json | Set-Content (Join-Path $RunDir 'state.json') -Encoding utf8
    'DONE' | Set-Content "$RunDir\DONE.txt"
    L 'ALL DONE'
}
$state | ConvertTo-Json | Set-Content (Join-Path $RunDir 'state.json') -Encoding utf8
