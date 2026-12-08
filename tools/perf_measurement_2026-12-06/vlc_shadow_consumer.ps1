param([string]$OutDir, [int]$MaxSeconds = 900)
# Shadow consumer for Test 3: connects to the OBS Virtual Camera exactly like the app's preview (same LibVLC options, same device)
# and writes, once per second, the format LibVLC actually receives. It is a separate process (separate filter instance) and does not touch the app.
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$vlcDir = "$env:APPDATA\JWL-OBS-Assistant\vlc"; Add-Type -Path (Join-Path $vlcDir 'LibVLCSharp.dll'); [LibVLCSharp.Shared.Core]::Initialize((Join-Path $vlcDir 'native'))
$csv = Join-Path $OutDir 'shadow_formats.csv'; $vlog = Join-Path $OutDir 'shadow_vlc_log.txt'
'time,state,width,height,fps,fourcc,displayed,lost,displayedPerSec,cpuPct,vcfile,vcfileMtime' | Set-Content $csv -Encoding utf8
$form = New-Object System.Windows.Forms.Form; $form.StartPosition = 'Manual'; $form.Location = [System.Drawing.Point]::new(-4000, -4000); $form.ClientSize = [System.Drawing.Size]::new(540, 304); $form.ShowInTaskbar = $false
$video = New-Object System.Windows.Forms.Panel; $video.Dock = 'Fill'; $form.Controls.Add($video); $form.Show()
$lib = [LibVLCSharp.Shared.LibVLC]::new($false, [string[]]@('--vout=direct3d9', '--verbose=2'))
$null = Register-ObjectEvent -InputObject $lib -EventName Log -SourceIdentifier vlclog
$mp = [LibVLCSharp.Shared.MediaPlayer]::new($lib); $mp.AspectRatio = '16:9'
$media = [LibVLCSharp.Shared.Media]::new($lib, 'dshow://', [LibVLCSharp.Shared.FromType]::FromLocation, [string[]]@(':dshow-vdev=OBS Virtual Camera', ':dshow-adev=none', ':live-caching=100'))
$mp.Media = $media; $mp.Hwnd = $video.Handle
$connectedAt = Get-Date; [void]$mp.Play()
"connect-called $($connectedAt.ToString('HH:mm:ss.fff'))" | Add-Content $vlog
$me = [Diagnostics.Process]::GetCurrentProcess(); $lastCpu = $me.TotalProcessorTime.TotalMilliseconds; $lastT = Get-Date
$lastDisp = 0; $sw = [Diagnostics.Stopwatch]::StartNew(); $next = 0; $logLines = 0
$pat = '(?i)dshow|pixel format|pool|resize|vout display|decoder|chroma|resolution|format|size|1916|3836|1096|2192'
while ($sw.Elapsed.TotalSeconds -lt $MaxSeconds) {
    [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 10
    if ($sw.ElapsedMilliseconds -lt $next) { continue }
    $next += 1000
    $w = ''; $h = ''; $fps = ''; $fcc = ''
    try { foreach ($t in $mp.Media.Tracks) { if ($t.TrackType -eq [LibVLCSharp.Shared.TrackType]::Video) { $w = $t.Data.Video.Width; $h = $t.Data.Video.Height; $fps = '{0:N1}' -f ($t.Data.Video.FrameRateNum / [math]::Max(1, $t.Data.Video.FrameRateDen)); $fcc = [Text.Encoding]::ASCII.GetString([BitConverter]::GetBytes([uint32]$t.OriginalFourcc)) } } } catch {}
    $disp = 0; $lost = 0; try { $s = $mp.Media.Statistics; $disp = $s.DisplayedPictures; $lost = $s.LostPictures } catch {}
    $me.Refresh(); $cpuNow = $me.TotalProcessorTime.TotalMilliseconds; $nowT = Get-Date
    $cpu = ($cpuNow - $lastCpu) / [math]::Max(1, ($nowT - $lastT).TotalMilliseconds) * 100; $lastCpu = $cpuNow; $lastT = $nowT
    $vf = "$env:APPDATA\obs-virtualcam.txt"; $vc = ''; $vm = ''
    try { $vc = (Get-Content $vf -ErrorAction Stop | select -First 1); $vm = (Get-Item $vf).LastWriteTime.ToString('HH:mm:ss') } catch {}
    ('{0},{1},{2},{3},{4},{5},{6},{7},{8},{9:N1},{10},{11}' -f $nowT.ToString('HH:mm:ss.fff'), $mp.State, $w, $h, $fps, $fcc, $disp, $lost, ($disp - $lastDisp), $cpu, $vc, $vm) | Add-Content $csv
    $lastDisp = $disp
    foreach ($e in @(Get-Event -SourceIdentifier vlclog -ErrorAction SilentlyContinue)) {
        $a = $e.SourceEventArgs; Remove-Event -EventIdentifier $e.EventIdentifier -ErrorAction SilentlyContinue
        if ($logLines -lt 1500 -and ("$($a.Module) $($a.Message)" -match $pat)) { $logLines++; "{0} [{1}] {2}: {3}" -f $e.TimeGenerated.ToString('HH:mm:ss.fff'), $a.Level, $a.Module, $a.Message | Add-Content $vlog }
    }
}
[Environment]::Exit(0)
