param([string]$RunDir, [int]$WindowSec = 30, [int]$MaxMinutes = 120, [string]$ExpectScript = 'v7.0.23c')
# Live-test watcher for v7.0.23c. Stays armed across app restarts, OBS actions and scenarios; the operator just performs them.
#  * events.log  : timestamped app-log / OBS-log / stored-size events (separate recorder process)
#  * win_NNN_*   : continuous per-thread CPU windows (thread_modules.ps1) + GPU windows (gpu_engine_probe.ps1) of the current app process
#  * fps_*.txt   : preview update-rate probes every 8th window
# Nothing here touches the app or OBS.
$files = 'C:\Users\mvpap\.copilot\session-state\71c9160f-f99e-40d6-b3d8-448b8546c211\files'
New-Item -ItemType Directory $RunDir -Force | Out-Null
Remove-Item (Join-Path $RunDir 'STOP') -ErrorAction SilentlyContinue
$olog = Join-Path $RunDir 'watcher.log'
function L([string]$m) { $s = '{0} {1}' -f (Get-Date -f 'HH:mm:ss.fff'), $m; Add-Content $olog $s; Write-Host $s }
Add-Type @"
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class W10 { delegate bool EP(IntPtr h, IntPtr l);
 [DllImport("user32.dll")] static extern bool EnumWindows(EP f, IntPtr l); [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
 [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n); [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
 public static List<string> All(){ var r=new List<string>(); EnumWindows((h,l)=>{ uint p; GetWindowThreadProcessId(h,out p); if(IsWindowVisible(h)){ var s=new StringBuilder(120); GetWindowText(h,s,120); if(s.Length>0) r.Add(p+"|"+s); } return true; }, IntPtr.Zero); return r; } }
"@
function Get-AppPid { foreach ($x in [W10]::All()) { $p = $x.Split('|', 2); if ($p[1] -like 'JWL Assistant v7*') { return [int]$p[0] } }; return 0 }
$ev = Start-Process pwsh -ArgumentList '-NoProfile', '-File', "$files\test6_events.ps1", '-RunDir', $RunDir, '-MaxMinutes', $MaxMinutes -PassThru -WindowStyle Hidden
L "watcher started; event recorder PID $($ev.Id); windows of $WindowSec s; stop by creating $RunDir\STOP"
$cur = 0; $n = 0; $deadline = (Get-Date).AddMinutes($MaxMinutes)
while ((Get-Date) -lt $deadline -and -not (Test-Path (Join-Path $RunDir 'STOP'))) {
    $p = Get-AppPid
    if ($p -ne $cur) {
        if ($p -gt 0) { $pr = Get-Process -Id $p -ErrorAction SilentlyContinue; $cmd = (Get-CimInstance Win32_Process -Filter "ProcessId=$p" -ErrorAction SilentlyContinue).CommandLine; L "APP window found: PID $p ($($pr.ProcessName)) started $($pr.StartTime.ToString('HH:mm:ss')) cmd: $cmd" }
        else { L "APP window gone (PID $cur)" }
        $cur = $p
    }
    if ($cur -le 0) { Start-Sleep -Milliseconds 700; continue }
    $n++; $tag = '{0:D3}_{1}' -f $n, (Get-Date -f 'HHmmss'); $ws = Get-Date
    $g = Start-Process pwsh -ArgumentList '-NoProfile', '-File', "$files\gpu_engine_probe.ps1", '-ProcessId', $cur, '-Seconds', $WindowSec -RedirectStandardOutput (Join-Path $RunDir "gpu_$tag.txt") -PassThru -WindowStyle Hidden
    & pwsh -NoProfile -File "$files\thread_modules.ps1" -ProcessId $cur -Seconds $WindowSec 2>&1 | Out-String -Width 220 | Set-Content (Join-Path $RunDir "win_$tag.txt") -Encoding utf8
    $g | Wait-Process -Timeout 20 -ErrorAction SilentlyContinue
    Add-Content (Join-Path $RunDir "win_$tag.txt") ("WINDOW {0} -> {1} pid={2}" -f $ws.ToString('HH:mm:ss.fff'), (Get-Date -f 'HH:mm:ss.fff'), $cur)
    if ($n % 8 -eq 0) { & pwsh -NoProfile -STA -File "$files\preview_fps_probe.ps1" -ProcessId $cur -Seconds 6 2>&1 | Out-String | Set-Content (Join-Path $RunDir "fps_$tag.txt") -Encoding utf8 }
}
try { Stop-Process -Id $ev.Id -Force -ErrorAction SilentlyContinue } catch {}
L "watcher finished after $n windows"
'DONE' | Set-Content (Join-Path $RunDir 'DONE.txt')
