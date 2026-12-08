param([string]$Variant = 'current', [int]$WarmSec = 8, [int]$MeasureSec = 20)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$vlcDir = "$env:APPDATA\JWL-OBS-Assistant\vlc"; $nat = Join-Path $vlcDir 'native'
Add-Type -Path (Join-Path $vlcDir 'LibVLCSharp.dll')
[LibVLCSharp.Shared.Core]::Initialize($nat)
$cfg = @{
    'current (--vout=direct3d9, as the app runs it)'      = @{ Lib = @('--vout=direct3d9'); Media = @() }
    'direct3d11 output'                                   = @{ Lib = @('--vout=direct3d11'); Media = @() }
    'current + :dshow-fps=15'                             = @{ Lib = @('--vout=direct3d9'); Media = @(':dshow-fps=15') }
    'current + :dshow-size=1280x720'                      = @{ Lib = @('--vout=direct3d9'); Media = @(':dshow-size=1280x720') }
    'current + --no-video-title-show --avcodec-fast'      = @{ Lib = @('--vout=direct3d9', '--no-video-title-show', '--avcodec-fast'); Media = @() }
    'diagnostic: no video output (--vout=none)'            = @{ Lib = @('--vout=none'); Media = @() }
    'current + --swscale-mode=0 (fast bilinear)'          = @{ Lib = @('--vout=direct3d9', '--swscale-mode=0'); Media = @() }
    'current + --no-drop-late-frames --skip-frames'       = @{ Lib = @('--vout=direct3d9', '--skip-frames', '--drop-late-frames'); Media = @() }
}
$c = $cfg[$Variant]
$form = New-Object System.Windows.Forms.Form; $form.StartPosition = 'Manual'; $form.Location = [System.Drawing.Point]::new(-4000, -4000); $form.ClientSize = [System.Drawing.Size]::new(540, 304); $form.ShowInTaskbar = $false
$video = New-Object System.Windows.Forms.Panel; $video.Dock = 'Fill'; $form.Controls.Add($video); $form.Show()
$lib = [LibVLCSharp.Shared.LibVLC]::new($false, [string[]]$c.Lib)
$mp = [LibVLCSharp.Shared.MediaPlayer]::new($lib); $mp.AspectRatio = '16:9'
$opts = @(':dshow-vdev=OBS Virtual Camera', ':dshow-adev=none', ':live-caching=100') + $c.Media
$media = [LibVLCSharp.Shared.Media]::new($lib, 'dshow://', [LibVLCSharp.Shared.FromType]::FromLocation, [string[]]$opts)
$mp.Media = $media; $media.Dispose(); $mp.Hwnd = $video.Handle
[void]$mp.Play()
$until = (Get-Date).AddSeconds($WarmSec); while ((Get-Date) -lt $until) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
$p = [Diagnostics.Process]::GetCurrentProcess()
$t0 = $p.TotalProcessorTime.TotalMilliseconds; $w0 = Get-Date
$until = (Get-Date).AddSeconds($MeasureSec); while ((Get-Date) -lt $until) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
$p.Refresh(); $cpu = ($p.TotalProcessorTime.TotalMilliseconds - $t0) / ((Get-Date) - $w0).TotalMilliseconds * 100
$state = "$($mp.State)"; $fps = ''
try { $st = $mp.Media.Statistics; $fps = "decoded video blocks=$($st.DecodedVideo) lost pictures=$($st.LostPictures) displayed=$($st.DisplayedPictures)" } catch {}
"{0,-52} CPU {1,6:N1} % of one core | player state: {2} | {3}" -f $Variant, $cpu, $state, $fps
try { $mp.Stop(); $mp.Dispose(); $lib.Dispose() } catch {}
$form.Close()

