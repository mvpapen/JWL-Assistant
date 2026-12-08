param([int]$Passes = 60)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
$tess = 'C:\Program Files\Tesseract-OCR\tesseract.exe'
$x = 5842; $y = 386; $w = 114; $h = 80
function ConvertTo-Binary([System.Drawing.Bitmap]$bmp) {
    $out = New-Object System.Drawing.Bitmap $bmp.Width, $bmp.Height
    $g = [System.Drawing.Graphics]::FromImage($out)
    $cm = New-Object System.Drawing.Imaging.ColorMatrix
    $cm.Matrix00 = 0.299; $cm.Matrix01 = 0.299; $cm.Matrix02 = 0.299
    $cm.Matrix10 = 0.587; $cm.Matrix11 = 0.587; $cm.Matrix12 = 0.587
    $cm.Matrix20 = 0.114; $cm.Matrix21 = 0.114; $cm.Matrix22 = 0.114
    $cm.Matrix33 = 1.0; $cm.Matrix44 = 1.0
    $ia = New-Object System.Drawing.Imaging.ImageAttributes; $ia.SetColorMatrix($cm)
    $g.DrawImage($bmp, (New-Object System.Drawing.Rectangle 0, 0, $bmp.Width, $bmp.Height), 0, 0, $bmp.Width, $bmp.Height, [System.Drawing.GraphicsUnit]::Pixel, $ia)
    $g.Dispose(); $ia.Dispose(); return $out
}
function Time-Ms([scriptblock]$b) { $sw = [System.Diagnostics.Stopwatch]::StartNew(); & $b; $sw.Elapsed.TotalMilliseconds }
$startMs = New-Object System.Collections.Generic.List[double]; $collectMs = New-Object System.Collections.Generic.List[double]
$parts = @{ capture = @(); binarize = @(); save = @(); procStart = @() }
$cpuStart = [System.Diagnostics.Process]::GetCurrentProcess().TotalProcessorTime.TotalMilliseconds
$wall = [System.Diagnostics.Stopwatch]::StartNew(); $busy = 0.0
for ($i = 0; $i -lt $Passes; $i++) {
    # ---- start portion (what the scanTimer tick does when it launches a pass) ----
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $bmp = New-Object System.Drawing.Bitmap $w, $h
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $t0 = $sw.Elapsed.TotalMilliseconds
    $g.CopyFromScreen($x, $y, 0, 0, (New-Object System.Drawing.Size $w, $h)); $g.Dispose()
    $t1 = $sw.Elapsed.TotalMilliseconds
    $bw = ConvertTo-Binary $bmp
    $t2 = $sw.Elapsed.TotalMilliseconds
    $pngTmp = [System.IO.Path]::ChangeExtension([System.IO.Path]::GetTempFileName(), '.png')
    $outBase = [System.IO.Path]::Combine([System.IO.Path]::GetTempPath(), [System.IO.Path]::GetRandomFileName())
    $bw.Save($pngTmp, [System.Drawing.Imaging.ImageFormat]::Png)
    $t3 = $sw.Elapsed.TotalMilliseconds
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $tess; $psi.Arguments = '"' + $pngTmp + '" "' + $outBase + '" --oem 1 --psm 6'
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $p = New-Object System.Diagnostics.Process; $p.StartInfo = $psi; [void]$p.Start()
    $t4 = $sw.Elapsed.TotalMilliseconds
    $bw.Dispose(); $bmp.Dispose()
    $startMs.Add($sw.Elapsed.TotalMilliseconds)
    $parts.capture += ($t1 - $t0); $parts.binarize += ($t2 - $t1); $parts.save += ($t3 - $t2); $parts.procStart += ($t4 - $t3)
    # ---- the tesseract run itself (not on the UI thread in the app: the timer only polls HasExited) ----
    $p.WaitForExit()
    # ---- collect portion ----
    $c = Time-Ms {
        $txt = ''
        if (Test-Path ($outBase + '.txt')) { $raw = Get-Content ($outBase + '.txt') -Raw -ErrorAction SilentlyContinue; $txt = if ($raw) { ($raw -replace '\s+', ' ').Trim() } else { '' } }
        $p.Dispose()
        Remove-Item $pngTmp -ErrorAction SilentlyContinue; Remove-Item ($outBase + '.txt') -ErrorAction SilentlyContinue
    }
    $collectMs.Add($c)
    $busy += $startMs[$startMs.Count - 1] + $c
}
$cpuEnd = [System.Diagnostics.Process]::GetCurrentProcess().TotalProcessorTime.TotalMilliseconds
function Stat($a) { $s = $a | Sort-Object; "{0:N1} ms median, {1:N1} p90, {2:N1} max" -f $s[[int]($s.Count / 2)], $s[[int]($s.Count * .9)], $s[-1] }
"PowerShell $($PSVersionTable.PSVersion); ROI ${w}x${h} px; $Passes passes with the real tesseract.exe"
"UI-thread work per pass:"
"  start portion total : " + (Stat $startMs)
"    screen capture    : " + (Stat $parts.capture)
"    grayscale (GDI+)  : " + (Stat $parts.binarize)
"    temp file + PNG   : " + (Stat $parts.save)
"    Process.Start     : " + (Stat $parts.procStart)
"  collect portion     : " + (Stat $collectMs)
$perPass = ($startMs | Measure-Object -Average).Average + ($collectMs | Measure-Object -Average).Average
"  mean UI work per pass: {0:N1} ms" -f $perPass
"  at the observed 382 passes / 245 s (1.56 passes/s): {0:N1} ms of UI thread per second = {1:N1}% of one core" -f ($perPass * 1.56), ($perPass * 1.56 / 10)
"whole test: {0:N1} s wall, this process used {1:N1} s CPU" -f $wall.Elapsed.TotalSeconds, (($cpuEnd - $cpuStart) / 1000)
