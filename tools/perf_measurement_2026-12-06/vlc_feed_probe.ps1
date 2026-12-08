param([string]$Vout = 'direct3d9', [string]$Log = "$env:TEMP\vlc_feed_probe.log", [int]$Seconds = 8)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$vlcDir = "$env:APPDATA\JWL-OBS-Assistant\vlc"; Add-Type -Path (Join-Path $vlcDir 'LibVLCSharp.dll'); [LibVLCSharp.Shared.Core]::Initialize((Join-Path $vlcDir 'native'))
Remove-Item $Log -ErrorAction SilentlyContinue
$form = New-Object System.Windows.Forms.Form; $form.StartPosition = 'Manual'; $form.Location = [System.Drawing.Point]::new(-4000, -4000); $form.ClientSize = [System.Drawing.Size]::new(540, 304); $form.ShowInTaskbar = $false
$video = New-Object System.Windows.Forms.Panel; $video.Dock = 'Fill'; $form.Controls.Add($video); $form.Show()
$lib = [LibVLCSharp.Shared.LibVLC]::new($false, [string[]]@("--vout=$Vout", '--verbose=2'))
$null = Register-ObjectEvent -InputObject $lib -EventName Log -SourceIdentifier vlclog
$mp = [LibVLCSharp.Shared.MediaPlayer]::new($lib)
$media = [LibVLCSharp.Shared.Media]::new($lib, 'dshow://', [LibVLCSharp.Shared.FromType]::FromLocation, [string[]]@(':dshow-vdev=OBS Virtual Camera', ':dshow-adev=none', ':live-caching=100'))
$mp.Media = $media; $mp.Hwnd = $video.Handle; [void]$mp.Play()
$until = (Get-Date).AddSeconds($Seconds); while ((Get-Date) -lt $until) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
try { foreach ($t in $mp.Media.Tracks) { if ($t.TrackType -eq [LibVLCSharp.Shared.TrackType]::Video) { "video track: {0}x{1}  frame rate {2}/{3} = {4:N1} fps  fourcc {5}  codec 0x{6:X}" -f $t.Data.Video.Width, $t.Data.Video.Height, $t.Data.Video.FrameRateNum, $t.Data.Video.FrameRateDen, ($t.Data.Video.FrameRateNum / [math]::Max(1, $t.Data.Video.FrameRateDen)), [Text.Encoding]::ASCII.GetString([BitConverter]::GetBytes([uint32]$t.OriginalFourcc)), $t.Codec } } } catch { "track query failed: $_" }
$st = $mp.Media.Statistics; $a = $st.DisplayedPictures; Start-Sleep -Seconds 5; [System.Windows.Forms.Application]::DoEvents(); $b = $mp.Media.Statistics.DisplayedPictures
"displayed pictures per second (5 s): {0:N1}   lost pictures so far: {1}   player state: {2}" -f (($b - $a) / 5), $mp.Media.Statistics.LostPictures, $mp.State
try { $mp.Stop(); $mp.Dispose(); $lib.Dispose() } catch {}; $form.Close(); Start-Sleep -Milliseconds 500
$lines = @(Get-Event -SourceIdentifier vlclog -ErrorAction SilentlyContinue | % { "[{0}] {1}: {2}" -f $_.SourceEventArgs.Level, $_.SourceEventArgs.Module, $_.SourceEventArgs.Message })
"VLC log messages captured: $($lines.Count)"
"--- video output / conversion / scaling / decoder lines:"
$lines | ? { $_ -notmatch 'CapturePin|CaptureFilter|EnumDeviceCaps|dshow:' -and $_ -match 'vout|d3d|swscale|chroma|convert|filter|scale|display|hw|hardware|decoder|Using|using|picture|video|render|window|chain' } | select -First 40 | % { $_.Substring(0, [math]::Min(200, $_.Length)) }
[Environment]::Exit(0)
