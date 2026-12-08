param([string]$RunDir, [string]$VcOnAt = '00:00:53', [int]$SettleSec = 150, [int]$MeasSec = 60)
# Run 3 measurement for v7.0.23d: same method as Tests 3-5 (thread_modules + gpu_engine_probe), 3 consecutive 60 s windows after the settle time.
$files = 'C:\Users\mvpap\.copilot\session-state\71c9160f-f99e-40d6-b3d8-448b8546c211\files'
New-Item -ItemType Directory $RunDir -Force | Out-Null
function L([string]$m) { $s = '{0} {1}' -f (Get-Date -f 'HH:mm:ss.fff'), $m; Add-Content (Join-Path $RunDir 'run3.log') $s; Write-Host $s }
Add-Type @"
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class W14 { delegate bool EP(IntPtr h, IntPtr l);
 [DllImport("user32.dll")] static extern bool EnumWindows(EP f, IntPtr l); [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
 [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n); [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
 public static List<string> All(){ var r=new List<string>(); EnumWindows((h,l)=>{ uint p; GetWindowThreadProcessId(h,out p); if(IsWindowVisible(h)){ var s=new StringBuilder(120); GetWindowText(h,s,120); if(s.Length>0) r.Add(p+"|"+s); } return true; }, IntPtr.Zero); return r; } }
"@
$appPid = 0; foreach ($x in [W14]::All()) { $p = $x.Split('|', 2); if ($p[1] -like 'JWL Assistant v7*') { $appPid = [int]$p[0] } }
if (-not $appPid) { L 'no app window'; return }
L "app PID $appPid ($((Get-Process -Id $appPid).ProcessName), started $((Get-Process -Id $appPid).StartTime.ToString('HH:mm:ss')))"
$on = (Get-Date).Date + [TimeSpan]::Parse($VcOnAt); $start = $on.AddSeconds($SettleSec)
$w = ($start - (Get-Date)).TotalSeconds; if ($w -gt 0) { L "waiting $([int]$w) s until T+$SettleSec s after VC ON ($VcOnAt)"; Start-Sleep -Seconds ([int]$w) }
for ($i = 1; $i -le 3; $i++) {
    if (-not (Get-Process -Id $appPid -ErrorAction SilentlyContinue)) { L 'app ended'; return }
    $ws = Get-Date
    $g = Start-Process pwsh -ArgumentList '-NoProfile', '-File', "$files\gpu_engine_probe.ps1", '-ProcessId', $appPid, '-Seconds', $MeasSec -RedirectStandardOutput (Join-Path $RunDir "gpu_$i.txt") -PassThru -WindowStyle Hidden
    & pwsh -NoProfile -File "$files\thread_modules.ps1" -ProcessId $appPid -Seconds $MeasSec 2>&1 | Out-String -Width 220 | Set-Content (Join-Path $RunDir "main_$i.txt") -Encoding utf8
    $g | Wait-Process -Timeout 40 -ErrorAction SilentlyContinue
    Add-Content (Join-Path $RunDir "main_$i.txt") ("WINDOW {0} -> {1} T+{2}s after VC ON" -f $ws.ToString('HH:mm:ss'), (Get-Date -f 'HH:mm:ss'), [int]($ws - $on).TotalSeconds)
    L "window $i done"
}
& pwsh -NoProfile -STA -File "$files\preview_fps_probe.ps1" -ProcessId $appPid -Seconds 6 2>&1 | Out-String | Set-Content (Join-Path $RunDir 'preview_fps.txt') -Encoding utf8
& pwsh -NoProfile -STA -File "$files\preview_screenshot_check2.ps1" -ProcessId $appPid -Out $RunDir 2>&1 | Out-String | Set-Content (Join-Path $RunDir 'preview_frame_change.txt') -Encoding utf8
$o = & pwsh -NoProfile -STA -File "$files\vlc_feed_probe.ps1" -Log (Join-Path $RunDir 'feed_final_vlc.log') 2>&1 | Out-String -Width 250
$o -split "`n" | ? { $_ -match 'video track|displayed pictures' } | Set-Content (Join-Path $RunDir 'feed_final.txt') -Encoding utf8
$f = (Get-ChildItem "$env:APPDATA\JWL-OBS-Assistant\logs" -Filter 'app_*.log' | sort LastWriteTime -desc | select -First 1).FullName
Get-Content $f | ? { $_ -notmatch '^\[[\d:]+\] (XR |OSC |Mixer Panel)' } | Select-Object -Last 400 | Set-Content (Join-Path $RunDir 'applog_tail.txt') -Encoding utf8
'DONE' | Set-Content (Join-Path $RunDir 'DONE.txt'); L 'ALL DONE'
