param([string]$OutDir, [int]$Runs = 5, [string]$Modes = 'sync', [int]$HoldSec = 5, [int]$Left = -4000)
# Runs the scratch repro several times per mode under Windows PowerShell 5.1 (the app's host), detects a hung window and kills it.
New-Item -ItemType Directory $OutDir -Force | Out-Null
Add-Type @"
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class W12 { delegate bool EP(IntPtr h, IntPtr l);
 [DllImport("user32.dll")] static extern bool EnumWindows(EP f, IntPtr l); [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
 [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
 [DllImport("user32.dll")] static extern IntPtr SendMessageTimeout(IntPtr h, uint m, IntPtr w, IntPtr l, uint f, uint t, out IntPtr r);
 public static string Ping(uint pid){ string res="no window"; EnumWindows((h,l)=>{ uint p; GetWindowThreadProcessId(h,out p); if(p==pid){ var s=new StringBuilder(80); GetWindowText(h,s,80); if(s.ToString().StartsWith("REPRO_")){ IntPtr r; var sw=System.Diagnostics.Stopwatch.StartNew(); IntPtr ok=SendMessageTimeout(h,0,IntPtr.Zero,IntPtr.Zero,2,1000,out r); res = ok==IntPtr.Zero ? "NO REPLY (hung)" : "replies in "+sw.ElapsedMilliseconds+" ms"; } } return true; }, IntPtr.Zero); return res; } }
"@
$script = 'C:\Users\mvpap\.copilot\session-state\71c9160f-f99e-40d6-b3d8-448b8546c211\files\wpf_host_stop_repro.ps1'
foreach ($mode in ($Modes -split ',')) {
    for ($i = 1; $i -le $Runs; $i++) {
        $tag = '{0}' -f $i; $res = Join-Path $OutDir "result_${mode}_$tag.txt"; Remove-Item $res, (Join-Path $OutDir "progress_${mode}_$tag.txt") -ErrorAction SilentlyContinue
        $p = Start-Process powershell.exe -ArgumentList '-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', $script, '-Mode', $mode, '-Tag', $tag, '-OutDir', $OutDir, '-HoldSec', $HoldSec, '-Left', $Left -PassThru -WindowStyle Hidden
        $deadline = (Get-Date).AddSeconds($HoldSec + 25); while ((Get-Date) -lt $deadline -and -not (Test-Path $res) -and -not $p.HasExited) { Start-Sleep -Milliseconds 500 }
        if (Test-Path $res) { "{0,-5} #{1}: {2}" -f $mode, $i, (Get-Content $res -Raw).Trim() }
        else {
            $ping = if ($p.HasExited) { 'process exited without result' } else { [W12]::Ping([uint32]$p.Id) }
            "{0,-5} #{1}: NO RESULT within {2}s - window {3}" -f $mode, $i, ($HoldSec + 25), $ping
        }
        if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
        Start-Sleep -Milliseconds 800
    }
}
