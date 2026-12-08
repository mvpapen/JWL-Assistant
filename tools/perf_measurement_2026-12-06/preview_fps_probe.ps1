param([int]$ProcessId, [int]$Seconds = 5)
# Estimates how often the on-screen preview picture changes by sampling a small screen region at a high rate.
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @"
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class W4 { delegate bool EP(IntPtr h, IntPtr l);
 [DllImport("user32.dll")] static extern bool EnumWindows(EP f, IntPtr l); [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
 [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n); [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r); [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L,T,R,B; }
 public static List<string> Get(uint pid){ var r=new List<string>(); EnumWindows((h,l)=>{ uint p; GetWindowThreadProcessId(h,out p); if(p==pid && IsWindowVisible(h)){ var s=new StringBuilder(100); GetWindowText(h,s,100); RECT rc; GetWindowRect(h,out rc); r.Add(rc.L+","+rc.T+","+rc.R+","+rc.B+"|"+s); } return true; }, IntPtr.Zero); return r; } }
"@
[void][W4]::SetProcessDPIAware()
$w = [W4]::Get([uint32]$ProcessId) | % { $x = $_.Split('|'); $c = $x[0].Split(','); [pscustomobject]@{ L = [int]$c[0]; T = [int]$c[1]; W = [int]$c[2] - [int]$c[0]; H = [int]$c[3] - [int]$c[1] } } | ? { $_.W -ge 680 -and $_.W -le 690 -and $_.H -gt 600 } | select -First 1
# Region well inside the preview, away from the clock overlay (right-centre of the picture)
$rx = $w.L + [int]($w.W * .55); $ry = $w.T + [int]($w.H * .25); $rw = 160; $rh = 120
$bmp = New-Object Drawing.Bitmap $rw, $rh; $g = [Drawing.Graphics]::FromImage($bmp)
$rect = [Drawing.Rectangle]::new(0, 0, $rw, $rh)
$sw = [Diagnostics.Stopwatch]::StartNew(); $prev = $null; $changes = 0; $caps = 0
while ($sw.Elapsed.TotalSeconds -lt $Seconds) {
    $g.CopyFromScreen($rx, $ry, 0, 0, [Drawing.Size]::new($rw, $rh)); $caps++
    $bd = $bmp.LockBits($rect, 'ReadOnly', 'Format32bppArgb'); $bytes = New-Object byte[] ($bd.Stride * $rh)
    [Runtime.InteropServices.Marshal]::Copy($bd.Scan0, $bytes, 0, $bytes.Length); $bmp.UnlockBits($bd)
    $h = [BitConverter]::ToString([Security.Cryptography.MD5]::HashData($bytes))
    if ($null -ne $prev -and $h -ne $prev) { $changes++ }; $prev = $h
}
"captures/s: {0:N0}  distinct picture changes/s: {1:N1}" -f ($caps / $sw.Elapsed.TotalSeconds), ($changes / $sw.Elapsed.TotalSeconds)
