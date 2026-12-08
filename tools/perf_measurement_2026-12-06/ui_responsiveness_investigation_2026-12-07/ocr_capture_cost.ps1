param([int]$N = 200)
# Times Graphics.CopyFromScreen (what the app uses: BitBlt with SRCCOPY|CAPTUREBLT) against plain BitBlt SRCCOPY for the real OCR ROI,
# and checks that both deliver the same pixels. Scratch measurement only.
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
public static class CapProbe {
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr ctx);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool BitBlt(IntPtr dst, int x, int y, int w, int h, IntPtr src, int sx, int sy, int rop);
    public static IntPtr Enter() { return SetThreadDpiAwarenessContext(new IntPtr(-4)); }
    public static void Leave(IntPtr p) { if (p != IntPtr.Zero) SetThreadDpiAwarenessContext(p); }
    public static Bitmap CopyFromScreen(Rectangle r) {
        Bitmap bmp = new Bitmap(r.Width, r.Height);
        using (Graphics g = Graphics.FromImage(bmp)) g.CopyFromScreen(r.Location, Point.Empty, r.Size);
        return bmp;
    }
    public static Bitmap Blt(Rectangle r, int rop) {
        Bitmap bmp = new Bitmap(r.Width, r.Height);
        IntPtr src = GetDC(IntPtr.Zero);
        try { using (Graphics g = Graphics.FromImage(bmp)) { IntPtr dst = g.GetHdc(); try { BitBlt(dst, 0, 0, r.Width, r.Height, src, r.X, r.Y, rop); } finally { g.ReleaseHdc(dst); } } }
        finally { ReleaseDC(IntPtr.Zero, src); }
        return bmp;
    }
    public static bool Same(Bitmap a, Bitmap b) {
        Rectangle rc = new Rectangle(0, 0, a.Width, a.Height);
        BitmapData da = a.LockBits(rc, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb), db = b.LockBits(rc, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        try { int n = Math.Abs(da.Stride) * a.Height; byte[] x = new byte[n], y = new byte[n]; Marshal.Copy(da.Scan0, x, 0, n); Marshal.Copy(db.Scan0, y, 0, n); for (int i = 0; i < n; i++) if (x[i] != y[i]) return false; return true; }
        finally { a.UnlockBits(da); b.UnlockBits(db); }
    }
}
'@ -ReferencedAssemblies System.Drawing
$s = Get-Content "$env:APPDATA\JWL-OBS-Assistant\settings.json" -Raw | ConvertFrom-Json
$r = [System.Drawing.Rectangle]::new([int]$s.ROI.TL.X, [int]$s.ROI.TL.Y, [int]($s.ROI.BR.X - $s.ROI.TL.X), [int]($s.ROI.BR.Y - $s.ROI.TL.Y))
$prev = [CapProbe]::Enter()
function Time-It([scriptblock]$b, $n) { $v = New-Object System.Collections.Generic.List[double]; for ($i = 0; $i -lt $n + 10; $i++) { $sw = [System.Diagnostics.Stopwatch]::StartNew(); $x = & $b; $sw.Stop(); if ($i -ge 10) { $v.Add($sw.Elapsed.TotalMilliseconds) }; $x.Dispose(); Start-Sleep -Milliseconds 30 }; $q = $v | Sort-Object; "{0:N2} ms median, {1:N2} p90, {2:N2} max" -f $q[[int]($q.Count / 2)], $q[[int]($q.Count * .9)], $q[-1] }
"ROI $r"
"CopyFromScreen (SRCCOPY|CAPTUREBLT, as in the app): " + (Time-It { [CapProbe]::CopyFromScreen($r) } $N)
"BitBlt SRCCOPY only (no CAPTUREBLT)               : " + (Time-It { [CapProbe]::Blt($r, 0x00CC0020) } $N)
$a = [CapProbe]::CopyFromScreen($r); $b = [CapProbe]::Blt($r, 0x00CC0020); "same pixels right now: " + [CapProbe]::Same($a, $b); $a.Dispose(); $b.Dispose()
[CapProbe]::Leave($prev)
