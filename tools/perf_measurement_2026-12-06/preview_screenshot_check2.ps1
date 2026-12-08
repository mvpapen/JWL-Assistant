param([int]$ProcessId, [string]$Out)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @"
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class W3 { delegate bool EP(IntPtr h, IntPtr l);
 [DllImport("user32.dll")] static extern bool EnumWindows(EP f, IntPtr l); [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
 [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n); [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r); [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L,T,R,B; }
 public static List<string> Get(uint pid){ var r=new List<string>(); EnumWindows((h,l)=>{ uint p; GetWindowThreadProcessId(h,out p); if(p==pid && IsWindowVisible(h)){ var s=new StringBuilder(100); GetWindowText(h,s,100); RECT rc; GetWindowRect(h,out rc); r.Add(rc.L+","+rc.T+","+rc.R+","+rc.B+"|"+s); } return true; }, IntPtr.Zero); return r; } }
"@
[void][W3]::SetProcessDPIAware()
$wins = [W3]::Get([uint32]$ProcessId) | % { $x = $_.Split('|'); $c = $x[0].Split(','); [pscustomobject]@{ L = [int]$c[0]; T = [int]$c[1]; W = [int]$c[2] - [int]$c[0]; H = [int]$c[3] - [int]$c[1]; Title = $x[1] } }
$wins | ft -auto | out-string
$main = $wins | ? { $_.W -ge 680 -and $_.W -le 690 -and $_.H -gt 600 } | select -First 1
if (-not $main) { $main = $wins | sort { $_.W * $_.H } -desc | select -First 1 }
"capturing window at $($main.L),$($main.T) size $($main.W)x$($main.H)"
function Cap { $b = New-Object Drawing.Bitmap $main.W, $main.H; $g = [Drawing.Graphics]::FromImage($b); $g.CopyFromScreen($main.L, $main.T, 0, 0, [Drawing.Size]::new($main.W, $main.H)); $g.Dispose(); $b }
$a = Cap; $a.Save((Join-Path $Out 'app_shell_preview_check.png'), [Drawing.Imaging.ImageFormat]::Png)
Start-Sleep -Milliseconds 700; $b = Cap
$rect = [Drawing.Rectangle]::new([int]($main.W * .05), [int]($main.H * .20), [int]($main.W * .9), [int]($main.H * .35))
$diff = 0; $n = 0; for ($y = $rect.Top; $y -lt $rect.Bottom; $y += 4) { for ($x = $rect.Left; $x -lt $rect.Right; $x += 4) { $pa = $a.GetPixel($x, $y); $pb = $b.GetPixel($x, $y); $diff += [math]::Abs($pa.R - $pb.R) + [math]::Abs($pa.G - $pb.G) + [math]::Abs($pa.B - $pb.B); $n++ } }
"mean per-pixel colour change between two captures 0.7 s apart (preview area): {0:N2}  (0 = identical picture; camera noise normally gives a small non-zero value)" -f ($diff / $n / 3)

