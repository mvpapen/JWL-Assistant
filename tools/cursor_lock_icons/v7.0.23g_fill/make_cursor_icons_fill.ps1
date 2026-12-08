param(
    [string]$Src = 'C:\Users\mvpap\OneDrive\Pictures\curserlock',
    [string]$Out = "$PSScriptRoot\cursor_icons_fill",
    [double]$MonW = 44,     # DIP: monitor part = button content area (46x32 button minus 1 px border)
    [double]$MonH = 30,
    [double]$PxPerDip = 2,        # pixels per DIP in the PNG
    [int]$Thresh = 48,
    [int]$Quant = 8,        # colour step (1 = none): fewer distinct values make the PNG much smaller
    [int]$QuantA = 16       # alpha step
)
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
public static class IconFill {
    public static byte[] Load(string path, int thresh, out int w, out int h, out int stride,
                              out int mx0, out int mx1, out int my0, out int my1, out int ax1) {
        using (var src = new Bitmap(path))
        using (var bmp = new Bitmap(src.Width, src.Height, PixelFormat.Format32bppArgb)) {
            using (var g = Graphics.FromImage(bmp)) g.DrawImage(src, 0, 0, src.Width, src.Height);
            w = bmp.Width; h = bmp.Height;
            var bd = bmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            byte[] px = new byte[bd.Stride * h];
            Marshal.Copy(bd.Scan0, px, 0, px.Length);
            stride = bd.Stride; bmp.UnlockBits(bd);
            int st = stride;
            int[] colBright = new int[w]; int[] rowBright = new int[h];
            bool[] bg = new bool[w * h];
            var q = new Queue<int>();
            Func<int, int, bool> dark = (x, y) => { int o = y * st + x * 4; return Math.Max(px[o], Math.Max(px[o + 1], px[o + 2])) <= thresh; };
            for (int x = 0; x < w; x++) foreach (int y in new[] { 0, h - 1 }) { int i = y * w + x; if (!bg[i] && dark(x, y)) { bg[i] = true; q.Enqueue(i); } }
            for (int y = 0; y < h; y++) foreach (int x in new[] { 0, w - 1 }) { int i = y * w + x; if (!bg[i] && dark(x, y)) { bg[i] = true; q.Enqueue(i); } }
            while (q.Count > 0) {
                int i = q.Dequeue(); int cx = i % w, cy = i / w;
                if (cx > 0) { int j = i - 1; if (!bg[j] && dark(cx - 1, cy)) { bg[j] = true; q.Enqueue(j); } }
                if (cx < w - 1) { int j = i + 1; if (!bg[j] && dark(cx + 1, cy)) { bg[j] = true; q.Enqueue(j); } }
                if (cy > 0) { int j = i - w; if (!bg[j] && dark(cx, cy - 1)) { bg[j] = true; q.Enqueue(j); } }
                if (cy < h - 1) { int j = i + w; if (!bg[j] && dark(cx, cy + 1)) { bg[j] = true; q.Enqueue(j); } }
            }
            ax1 = -1;
            for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
                int o = y * st + x * 4;
                if (bg[y * w + x]) { px[o] = 0; px[o + 1] = 0; px[o + 2] = 0; px[o + 3] = 0; continue; }
                px[o + 3] = 255; if (x > ax1) ax1 = x;
                int b = px[o], gg = px[o + 1], r = px[o + 2];
                int mn = Math.Min(b, Math.Min(gg, r)), mxv = Math.Max(b, Math.Max(gg, r));
                if (mn >= 150 && mxv - mn <= 50) { colBright[x]++; rowBright[y]++; }
            }
            mx0 = 0; mx1 = w - 1; my0 = 0; my1 = h - 1;
            while (mx0 < w && colBright[mx0] < 300) mx0++;
            while (mx1 > 0 && colBright[mx1] < 300) mx1--;
            while (my0 < h && rowBright[my0] < 300) my0++;
            while (my1 > 0 && rowBright[my1] < 300) my1--;
            return px;
        }
    }
    static byte Q(double v, int q) { return (byte)Math.Min(255, Math.Round(v / q) * q); }
    // Crops [cx, cx+cw) x [cy, cy+ch) and resamples to outW x outH (box-averaged on premultiplied colour, so no dark halos).
    public static Bitmap CropScale(byte[] px, int w, int h, int stride, double cx, double cy, double cw, double ch, int outW, int outH, int quant, int quantA) {
        var bmp = new Bitmap(outW, outH, PixelFormat.Format32bppArgb);
        byte[] dst = new byte[outW * outH * 4];
        double sx = cw / outW, sy = ch / outH;
        for (int oy = 0; oy < outH; oy++) for (int ox = 0; ox < outW; ox++) {
            double x0 = cx + ox * sx, x1 = x0 + sx, y0 = cy + oy * sy, y1 = y0 + sy;
            double sa = 0, sr = 0, sg = 0, sb = 0, wsum = 0;
            for (int y = (int)Math.Floor(y0); y < (int)Math.Ceiling(y1); y++) {
                double wy = Math.Min(y + 1, y1) - Math.Max(y, y0); if (wy <= 0) continue;
                for (int x = (int)Math.Floor(x0); x < (int)Math.Ceiling(x1); x++) {
                    double wx = Math.Min(x + 1, x1) - Math.Max(x, x0); if (wx <= 0) continue;
                    double wt = wx * wy; wsum += wt;
                    if (x < 0 || y < 0 || x >= w || y >= h) continue;
                    int o = y * stride + x * 4; double a = px[o + 3] / 255.0;
                    sa += a * wt; sb += px[o] * a * wt; sg += px[o + 1] * a * wt; sr += px[o + 2] * a * wt;
                }
            }
            int d = (oy * outW + ox) * 4;
            if (sa > 0) {
                dst[d] = Q(sb / sa, quant); dst[d + 1] = Q(sg / sa, quant); dst[d + 2] = Q(sr / sa, quant);
                dst[d + 3] = (byte)Math.Min(255, Math.Round(255.0 * sa / wsum / quantA) * quantA);
            }
        }
        var bd = bmp.LockBits(new Rectangle(0, 0, outW, outH), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
        Marshal.Copy(dst, 0, bd.Scan0, dst.Length);
        bmp.UnlockBits(bd);
        return bmp;
    }
}
'@ -ReferencedAssemblies System.Drawing

New-Item -ItemType Directory -Force $Out | Out-Null
$files = [ordered]@{ locked = 'Prevent Cursor Escape Icon.png'; free = 'Glossy Unblocked Cursor Icon.png' }
$info = @{}
foreach ($k in $files.Keys) {
    $w = 0; $h = 0; $st = 0; $mx0 = 0; $mx1 = 0; $my0 = 0; $my1 = 0; $ax1 = 0
    $px = [IconFill]::Load((Join-Path $Src $files[$k]), $Thresh, [ref]$w, [ref]$h, [ref]$st, [ref]$mx0, [ref]$mx1, [ref]$my0, [ref]$my1, [ref]$ax1)
    $info[$k] = @{ px = $px; w = $w; h = $h; st = $st; mx0 = $mx0; mx1 = $mx1; my0 = $my0; my1 = $my1; ax1 = $ax1 }
    "{0}: monitor x {1}-{2} ({3} px) y {4}-{5} ({6} px); content right edge {7}" -f $k, $mx0, $mx1, ($mx1 - $mx0 + 1), $my0, $my1, ($my1 - $my0 + 1), $ax1
}
# pixels per DIP differ per icon (each monitor is mapped onto the same button-sized box); the arrow extends to the right of it
$monWpx = [int][math]::Round($MonW * $PxPerDip); $monHpx = [int][math]::Round($MonH * $PxPerDip)
$ext = 0
foreach ($k in $files.Keys) { $i = $info[$k]; $scx = $monWpx / ($i.mx1 - $i.mx0 + 1); $i.scx = $scx; $ext = [math]::Max($ext, ($i.ax1 - $i.mx1) * $scx) }
$totW = $monWpx + [int][math]::Ceiling($ext) + 2
"total width $totW px x $monHpx px  (monitor part $monWpx x $monHpx; arrow overhang about {0:N1} DIP)" -f (($totW - $monWpx) / $PxPerDip)
foreach ($k in $files.Keys) {
    $i = $info[$k]
    $cw = $totW / $i.scx; $ch = ($i.my1 - $i.my0 + 1)
    $bmp = [IconFill]::CropScale($i.px, $i.w, $i.h, $i.st, $i.mx0, $i.my0, $cw, $ch, $totW, $monHpx, $Quant, $QuantA)
    $p = Join-Path $Out "cursor_$k.png"
    $bmp.Save($p, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    "{0}: {1} bytes" -f $p, (Get-Item $p).Length
}
