param(
    [string]$Src = 'C:\Users\mvpap\OneDrive\Pictures\curserlock',
    [string]$Out = "$PSScriptRoot\cursor_icons",
    [int]$OutW = 96,
    [int]$Thresh = 48
)
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
public static class IconKey {
    // Loads a PNG, makes every near-black pixel that is connected to the image border transparent, returns ARGB pixels.
    public static byte[] Load(string path, int thresh, out int w, out int h, out int x0, out int y0, out int x1, out int y1) {
        using (var src = new Bitmap(path))
        using (var bmp = new Bitmap(src.Width, src.Height, PixelFormat.Format32bppArgb)) {
            using (var g = Graphics.FromImage(bmp)) g.DrawImage(src, 0, 0, src.Width, src.Height);
            w = bmp.Width; h = bmp.Height;
            var bd = bmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            byte[] px = new byte[bd.Stride * h];
            Marshal.Copy(bd.Scan0, px, 0, px.Length);
            int stride = bd.Stride; bmp.UnlockBits(bd);
            bool[] bg = new bool[w * h];
            var q = new Queue<int>();
            Func<int, int, bool> dark = (x, y) => { int o = y * stride + x * 4; return Math.Max(px[o], Math.Max(px[o + 1], px[o + 2])) <= thresh; };
            for (int x = 0; x < w; x++) { foreach (int y in new[] { 0, h - 1 }) { int i = y * w + x; if (!bg[i] && dark(x, y)) { bg[i] = true; q.Enqueue(i); } } }
            for (int y = 0; y < h; y++) { foreach (int x in new[] { 0, w - 1 }) { int i = y * w + x; if (!bg[i] && dark(x, y)) { bg[i] = true; q.Enqueue(i); } } }
            while (q.Count > 0) {
                int i = q.Dequeue(); int cx = i % w, cy = i / w;
                if (cx > 0) { int j = i - 1; if (!bg[j] && dark(cx - 1, cy)) { bg[j] = true; q.Enqueue(j); } }
                if (cx < w - 1) { int j = i + 1; if (!bg[j] && dark(cx + 1, cy)) { bg[j] = true; q.Enqueue(j); } }
                if (cy > 0) { int j = i - w; if (!bg[j] && dark(cx, cy - 1)) { bg[j] = true; q.Enqueue(j); } }
                if (cy < h - 1) { int j = i + w; if (!bg[j] && dark(cx, cy + 1)) { bg[j] = true; q.Enqueue(j); } }
            }
            x0 = w; y0 = h; x1 = -1; y1 = -1;
            for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
                int o = y * stride + x * 4;
                if (bg[y * w + x]) { px[o] = 0; px[o + 1] = 0; px[o + 2] = 0; px[o + 3] = 0; }
                else { px[o + 3] = 255; if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y; }
            }
            return px;
        }
    }
    public static Bitmap Crop(byte[] px, int w, int h, int cx, int cy, int cw, int ch) {
        var bmp = new Bitmap(cw, ch, PixelFormat.Format32bppArgb);
        var bd = bmp.LockBits(new Rectangle(0, 0, cw, ch), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
        byte[] dst = new byte[bd.Stride * ch];
        int stride = w * 4;
        for (int y = 0; y < ch; y++) {
            int sy = cy + y; if (sy < 0 || sy >= h) continue;
            for (int x = 0; x < cw; x++) {
                int sx = cx + x; if (sx < 0 || sx >= w) continue;
                Buffer.BlockCopy(px, sy * stride + sx * 4, dst, y * bd.Stride + x * 4, 4);
            }
        }
        Marshal.Copy(dst, 0, bd.Scan0, dst.Length);
        bmp.UnlockBits(bd);
        return bmp;
    }
}
'@ -ReferencedAssemblies System.Drawing

New-Item -ItemType Directory -Force $Out | Out-Null
$files = [ordered]@{ locked = 'Prevent Cursor Escape Icon.png'; free = 'Glossy Unblocked Cursor Icon.png' }
$data = @{}
$ux0 = 99999; $uy0 = 99999; $ux1 = -1; $uy1 = -1
foreach ($k in $files.Keys) {
    $w = 0; $h = 0; $x0 = 0; $y0 = 0; $x1 = 0; $y1 = 0
    $px = [IconKey]::Load((Join-Path $Src $files[$k]), $Thresh, [ref]$w, [ref]$h, [ref]$x0, [ref]$y0, [ref]$x1, [ref]$y1)
    $data[$k] = @{ px = $px; w = $w; h = $h }
    "{0}: content box x {1}-{2}, y {3}-{4}" -f $k, $x0, $x1, $y0, $y1
    $ux0 = [math]::Min($ux0, $x0); $uy0 = [math]::Min($uy0, $y0); $ux1 = [math]::Max($ux1, $x1); $uy1 = [math]::Max($uy1, $y1)
}
$m = 6
$cx = $ux0 - $m; $cy = $uy0 - $m; $cw = ($ux1 - $ux0 + 1) + 2 * $m; $ch = ($uy1 - $uy0 + 1) + 2 * $m
"union crop: x $cx y $cy  $cw x $ch  (aspect {0:N3})" -f ($cw / $ch)
$outH = [int][math]::Round($OutW * $ch / $cw)
foreach ($k in $files.Keys) {
    $d = $data[$k]
    $crop = [IconKey]::Crop($d.px, $d.w, $d.h, $cx, $cy, $cw, $ch)
    # step down in halves first, then to the target size, so the thin bright lines are not lost
    $cur = $crop
    while ($cur.Width / 2 -ge $OutW * 1.5) {
        $nw = [int]($cur.Width / 2); $nh = [int]($cur.Height / 2)
        $n = New-Object System.Drawing.Bitmap($nw, $nh, [System.Drawing.Imaging.PixelFormat]::Format32bppPArgb)
        $g = [System.Drawing.Graphics]::FromImage($n)
        $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'; $g.SmoothingMode = 'HighQuality'; $g.CompositingMode = 'SourceCopy'
        $g.DrawImage($cur, 0, 0, $nw, $nh); $g.Dispose(); $cur.Dispose(); $cur = $n
    }
    $fin = New-Object System.Drawing.Bitmap($OutW, $outH, [System.Drawing.Imaging.PixelFormat]::Format32bppPArgb)
    $g = [System.Drawing.Graphics]::FromImage($fin)
    $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'; $g.SmoothingMode = 'HighQuality'; $g.CompositingMode = 'SourceCopy'
    $g.DrawImage($cur, 0, 0, $OutW, $outH); $g.Dispose(); $cur.Dispose()
    $p = Join-Path $Out "cursor_$k.png"
    $fin.Save($p, [System.Drawing.Imaging.ImageFormat]::Png); $fin.Dispose()
    "{0}: {1}x{2} {3} bytes" -f $p, $OutW, $outH, (Get-Item $p).Length
}
