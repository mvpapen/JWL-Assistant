param([int]$Cycles = 3)
# Scratch test: re-open the camera connection on the SAME MediaPlayer/video window (Stop -> new Media -> Play) and time the gap to the first picture.
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$vlcDir = "$env:APPDATA\JWL-OBS-Assistant\vlc"; $nat = Join-Path $vlcDir 'native'
Add-Type -Path (Join-Path $vlcDir 'LibVLCSharp.dll')
[LibVLCSharp.Shared.Core]::Initialize($nat)
$form = New-Object System.Windows.Forms.Form; $form.StartPosition = 'Manual'; $form.Location = [System.Drawing.Point]::new(-4000, -4000); $form.ClientSize = [System.Drawing.Size]::new(540, 304); $form.ShowInTaskbar = $false
$video = New-Object System.Windows.Forms.Panel; $video.Dock = 'Fill'; $form.Controls.Add($video); $form.Show()
$lib = [LibVLCSharp.Shared.LibVLC]::new($false, [string[]]@('--vout=direct3d9'))
$mp = [LibVLCSharp.Shared.MediaPlayer]::new($lib); $mp.AspectRatio = '16:9'; $mp.Hwnd = $video.Handle
function Open-Cam {
    $m = [LibVLCSharp.Shared.Media]::new($lib, 'dshow://', [LibVLCSharp.Shared.FromType]::FromLocation, [string[]]@(':dshow-vdev=OBS Virtual Camera', ':dshow-adev=none', ':live-caching=100'))
    $mp.Media = $m; $m.Dispose(); [void]$mp.Play()
}
function Pump([int]$ms) { $u = [Diagnostics.Stopwatch]::StartNew(); while ($u.ElapsedMilliseconds -lt $ms) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 10 } }
for ($i = 1; $i -le $Cycles; $i++) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    if ($i -gt 1) { $mp.Stop(); $stopMs = $sw.ElapsedMilliseconds; $sw.Restart() } else { $stopMs = 0 }
    Open-Cam; $openMs = $sw.ElapsedMilliseconds
    $first = -1; while ($sw.ElapsedMilliseconds -lt 8000) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 5; try { if ($mp.Media.Statistics.DisplayedPictures -gt 0) { $first = $sw.ElapsedMilliseconds; break } } catch {} }
    Pump 1500
    $dims = ''; try { foreach ($t in $mp.Media.Tracks) { if ($t.TrackType -eq [LibVLCSharp.Shared.TrackType]::Video) { $dims = "{0}x{1}@{2:N1}" -f $t.Data.Video.Width, $t.Data.Video.Height, ($t.Data.Video.FrameRateNum / [math]::Max(1, $t.Data.Video.FrameRateDen)) } } } catch {}
    $a = $mp.Media.Statistics.DisplayedPictures; Pump 2000; $b = $mp.Media.Statistics.DisplayedPictures
    "cycle {0}: Stop() {1} ms | Play() call {2} ms | first picture after {3} ms | track {4} | display {5:N1} fps | state {6}" -f $i, $stopMs, $openMs, $first, $dims, (($b - $a) / 2), $mp.State
}
[Environment]::Exit(0)
