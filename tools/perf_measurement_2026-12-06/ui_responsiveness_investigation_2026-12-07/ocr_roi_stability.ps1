param([int]$Seconds = 90, [int]$IntervalMs = 300, [string]$OutDir)
# Measures how stable the OCR region (your real ROI from settings.json) is: captures it every IntervalMs exactly like the app
# (Per-Monitor-V2 thread context + Graphics.CopyFromScreen) and compares each frame with the previous one and with the "reference" frame
# the proposed change detection would keep. Also prototypes and times the proposed comparison helper (scratch code, not in the app).
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
public static class OcrProbe {
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr ctx);
    public static IntPtr EnterPmV2() { return SetThreadDpiAwarenessContext(new IntPtr(-4)); }
    public static void Leave(IntPtr p) { if (p != IntPtr.Zero) SetThreadDpiAwarenessContext(p); }
    public static Bitmap Capture(Rectangle r) {
        IntPtr prev = EnterPmV2(); Bitmap bmp = null;
        try { bmp = new Bitmap(r.Width, r.Height); using (Graphics g = Graphics.FromImage(bmp)) { g.CopyFromScreen(r.Location, Point.Empty, r.Size); } return bmp; }
        catch { if (bmp != null) bmp.Dispose(); throw; }
        finally { Leave(prev); }
    }
    // ---- prototype of the proposed gate ----
    static byte[] Bytes(Bitmap b, out int w, out int h) {
        w = b.Width; h = b.Height;
        BitmapData d = b.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        try { int n = Math.Abs(d.Stride) * h; byte[] a = new byte[n]; Marshal.Copy(d.Scan0, a, 0, n); return a; }
        finally { b.UnlockBits(d); }
    }
    public static byte[] Snapshot(Bitmap b) { int w, h; return Bytes(b, out w, out h); }
    // 1 identical, 0 different, -1 uncertain
    public static int Compare(byte[] reference, Bitmap b) {
        if (reference == null) return -1;
        try {
            int w, h; byte[] cur = Bytes(b, out w, out h);
            if (cur.Length != reference.Length) return -1;
            for (int i = 0; i < cur.Length; i++) if (cur[i] != reference[i]) return 0;
            return 1;
        } catch { return -1; }
    }
    public static void Diff(byte[] a, byte[] b, out int pixels, out int maxDelta) {
        pixels = 0; maxDelta = 0;
        for (int i = 0; i + 3 < a.Length; i += 4) {
            int d = 0;
            for (int k = 0; k < 3; k++) { int x = Math.Abs(a[i + k] - b[i + k]); if (x > d) d = x; }
            if (d > 0) { pixels++; if (d > maxDelta) maxDelta = d; }
        }
    }
}
'@ -ReferencedAssemblies System.Drawing
$s = Get-Content "$env:APPDATA\JWL-OBS-Assistant\settings.json" -Raw | ConvertFrom-Json
$r = [System.Drawing.Rectangle]::new([int]$s.ROI.TL.X, [int]$s.ROI.TL.Y, [int]($s.ROI.BR.X - $s.ROI.TL.X), [int]($s.ROI.BR.Y - $s.ROI.TL.Y))
"ROI (physical px): $r   keyword='$($s.Keyword)'"
$n = [int]($Seconds * 1000 / $IntervalMs)
$prev = $null; $ref = $null
$same = 0; $diff = 0; $unc = 0; $gateLaunches = 0; $currentLaunches = [int]($Seconds / 0.64)
$diffPix = New-Object System.Collections.Generic.List[int]; $diffMax = New-Object System.Collections.Generic.List[int]
$capMs = New-Object System.Collections.Generic.List[double]; $cmpMs = New-Object System.Collections.Generic.List[double]
$wall = [System.Diagnostics.Stopwatch]::StartNew(); $savedFirst = $false; $savedChanged = $false
for ($i = 0; $i -lt $n; $i++) {
    $due = $i * $IntervalMs; $wait = $due - $wall.ElapsedMilliseconds; if ($wait -gt 0) { Start-Sleep -Milliseconds $wait }
    $t0 = $wall.Elapsed.TotalMilliseconds
    $bmp = [OcrProbe]::Capture($r)
    $t1 = $wall.Elapsed.TotalMilliseconds
    $res = [OcrProbe]::Compare($ref, $bmp)
    $t2 = $wall.Elapsed.TotalMilliseconds
    $capMs.Add($t1 - $t0); $cmpMs.Add($t2 - $t1)
    $snap = [OcrProbe]::Snapshot($bmp)
    if ($res -eq 1) { $same++ }
    elseif ($res -eq 0) {
        $diff++; $gateLaunches++
        $p = 0; $m = 0; [OcrProbe]::Diff($ref, $snap, [ref]$p, [ref]$m); $diffPix.Add($p); $diffMax.Add($m)
        if ($OutDir -and -not $savedChanged) { $bmp.Save((Join-Path $OutDir 'roi_changed.png')); $savedChanged = $true }
        $ref = $snap
    }
    else { $unc++; $gateLaunches++; $ref = $snap; if ($OutDir -and -not $savedFirst) { $bmp.Save((Join-Path $OutDir 'roi_first.png')); $savedFirst = $true } }
    $bmp.Dispose()
}
"{0} captures in {1:N0} s (every {2} ms)" -f $n, $wall.Elapsed.TotalSeconds, $IntervalMs
"vs the reference frame: identical {0} ({1:P1}), different {2}, uncertain/first {3}" -f $same, ($same / $n), $diff, $unc
"launches in this window: today about $currentLaunches (one pass per ~0.64 s); with the gate $gateLaunches"
if ($diffPix.Count) {
    $sp = $diffPix | Sort-Object; $sm = $diffMax | Sort-Object
    "when frames differ: changed pixels median {0}, max {1} of {2}; largest channel delta median {3}, max {4}" -f $sp[[int]($sp.Count / 2)], $sp[-1], ($r.Width * $r.Height), $sm[[int]($sm.Count / 2)], $sm[-1]
}
function Stat($a) { $q = $a | Sort-Object; "{0:N2} ms median, {1:N2} p90, {2:N2} max" -f $q[[int]($q.Count / 2)], $q[[int]($q.Count * .9)], $q[-1] }
"capture time : " + (Stat $capMs)
"compare time : " + (Stat $cmpMs) + "  (the prototype helper; includes copying the frame out of the bitmap)"
