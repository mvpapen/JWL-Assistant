param([string]$OutDir, [string]$FlagFile, [int]$MaxSeconds = 1500)
# Preview "twin" for Test 5: a scratch consumer that connects exactly like the app's camera preview (same LibVLC options, same dshow media, offscreen 540x304 video window).
# It can be told (flag file) to reconnect with the EXACT sequence tested in vlc_reopen_test.ps1: Stop() -> new Media -> Play().
# Once per second it logs the format LibVLC actually receives. It does not touch the production app.
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$vlcDir = "$env:APPDATA\JWL-OBS-Assistant\vlc"; Add-Type -Path (Join-Path $vlcDir 'LibVLCSharp.dll'); [LibVLCSharp.Shared.Core]::Initialize((Join-Path $vlcDir 'native'))
$csv = Join-Path $OutDir 'twin_formats.csv'; $vlog = Join-Path $OutDir 'twin_vlc_log.txt'; $ack = Join-Path $OutDir 'twin_reconnect_ack.txt'
'time,state,width,height,fps,fourcc,displayed,lost,displayedPerSec,cpuPct,vcfile,vcfileMtime,event' | Set-Content $csv -Encoding utf8
$form = New-Object System.Windows.Forms.Form; $form.StartPosition = 'Manual'; $form.Location = [System.Drawing.Point]::new(-4000, -4000); $form.ClientSize = [System.Drawing.Size]::new(540, 304); $form.ShowInTaskbar = $false
$video = New-Object System.Windows.Forms.Panel; $video.Dock = 'Fill'; $form.Controls.Add($video); $form.Show()
$lib = [LibVLCSharp.Shared.LibVLC]::new($false, [string[]]@('--vout=direct3d9', '--verbose=2'))
$null = Register-ObjectEvent -InputObject $lib -EventName Log -SourceIdentifier vlclog
$mp = [LibVLCSharp.Shared.MediaPlayer]::new($lib); $mp.AspectRatio = '16:9'; $mp.Hwnd = $video.Handle
function Open-Cam {
    $m = [LibVLCSharp.Shared.Media]::new($lib, 'dshow://', [LibVLCSharp.Shared.FromType]::FromLocation, [string[]]@(':dshow-vdev=OBS Virtual Camera', ':dshow-adev=none', ':live-caching=100'))
    $mp.Media = $m; $m.Dispose(); [void]$mp.Play()
}
"connect-called $((Get-Date).ToString('HH:mm:ss.fff'))" | Add-Content $vlog
Open-Cam
$me = [Diagnostics.Process]::GetCurrentProcess(); $lastCpu = $me.TotalProcessorTime.TotalMilliseconds; $lastT = Get-Date
$lastDisp = 0; $sw = [Diagnostics.Stopwatch]::StartNew(); $next = 0; $logLines = 0; $pendingEvent = ''; $nextFlag = 0
$pat = '(?i)dshow|pixel format|pool|resize|vout display|decoder|chroma|resolution|format|size|1916|1276|730|1096'
while ($sw.Elapsed.TotalSeconds -lt $MaxSeconds) {
    [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 10
    if ($sw.ElapsedMilliseconds -ge $nextFlag) {
        $nextFlag = $sw.ElapsedMilliseconds + 250
        if (Test-Path $FlagFile) {
            Remove-Item $FlagFile -Force -ErrorAction SilentlyContinue
            $t0 = Get-Date; $w = [Diagnostics.Stopwatch]::StartNew()
            "RECONNECT begin $($t0.ToString('HH:mm:ss.fff'))" | Add-Content $vlog
            $mp.Stop(); $stopMs = $w.ElapsedMilliseconds; $w.Restart()
            Open-Cam; $playMs = $w.ElapsedMilliseconds
            $first = -1; while ($w.ElapsedMilliseconds -lt 10000) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 5; try { if ($mp.Media.Statistics.DisplayedPictures -gt 0) { $first = $w.ElapsedMilliseconds; break } } catch {} }
            $dims = ''; for ($k = 0; $k -lt 10 -and -not $dims; $k++) { try { foreach ($t in $mp.Media.Tracks) { if ($t.TrackType -eq [LibVLCSharp.Shared.TrackType]::Video) { $dims = "{0}x{1}@{2:N1}" -f $t.Data.Video.Width, $t.Data.Video.Height, ($t.Data.Video.FrameRateNum / [math]::Max(1, $t.Data.Video.FrameRateDen)) } } } catch {}; if (-not $dims) { Start-Sleep -Milliseconds 100 } }
            $done = Get-Date
            "begin=$($t0.ToString('HH:mm:ss.fff')) done=$($done.ToString('HH:mm:ss.fff')) stopMs=$stopMs playCallMs=$playMs firstPictureAfterPlayMs=$first track=$dims state=$($mp.State)" | Set-Content $ack -Encoding utf8
            "RECONNECT done $($done.ToString('HH:mm:ss.fff')) stop=${stopMs}ms play=${playMs}ms firstPicture=${first}ms track=$dims" | Add-Content $vlog
            $pendingEvent = 'RECONNECTED'; $lastDisp = 0; $next = $sw.ElapsedMilliseconds
        }
    }
    if ($sw.ElapsedMilliseconds -lt $next) { continue }
    $next += 1000
    $w = ''; $h = ''; $fps = ''; $fcc = ''
    try { foreach ($t in $mp.Media.Tracks) { if ($t.TrackType -eq [LibVLCSharp.Shared.TrackType]::Video) { $w = $t.Data.Video.Width; $h = $t.Data.Video.Height; $fps = '{0:N1}' -f ($t.Data.Video.FrameRateNum / [math]::Max(1, $t.Data.Video.FrameRateDen)); $fcc = [Text.Encoding]::ASCII.GetString([BitConverter]::GetBytes([uint32]$t.OriginalFourcc)) } } } catch {}
    $disp = 0; $lost = 0; try { $s = $mp.Media.Statistics; $disp = $s.DisplayedPictures; $lost = $s.LostPictures } catch {}
    $me.Refresh(); $cpuNow = $me.TotalProcessorTime.TotalMilliseconds; $nowT = Get-Date
    $cpu = ($cpuNow - $lastCpu) / [math]::Max(1, ($nowT - $lastT).TotalMilliseconds) * 100; $lastCpu = $cpuNow; $lastT = $nowT
    $vf = "$env:APPDATA\obs-virtualcam.txt"; $vc = ''; $vm = ''
    try { $vc = (Get-Content $vf -ErrorAction Stop | select -First 1); $vm = (Get-Item $vf).LastWriteTime.ToString('HH:mm:ss') } catch {}
    ('{0},{1},{2},{3},{4},{5},{6},{7},{8},{9:N1},{10},{11},{12}' -f $nowT.ToString('HH:mm:ss.fff'), $mp.State, $w, $h, $fps, $fcc, $disp, $lost, [math]::Max(0, $disp - $lastDisp), $cpu, $vc, $vm, $pendingEvent) | Add-Content $csv
    $pendingEvent = ''; $lastDisp = $disp
    foreach ($e in @(Get-Event -SourceIdentifier vlclog -ErrorAction SilentlyContinue)) {
        $a = $e.SourceEventArgs; Remove-Event -EventIdentifier $e.EventIdentifier -ErrorAction SilentlyContinue
        if ($logLines -lt 2500 -and ("$($a.Module) $($a.Message)" -match $pat)) { $logLines++; "{0} [{1}] {2}: {3}" -f $e.TimeGenerated.ToString('HH:mm:ss.fff'), $a.Level, $a.Module, $a.Message | Add-Content $vlog }
    }
}
[Environment]::Exit(0)
