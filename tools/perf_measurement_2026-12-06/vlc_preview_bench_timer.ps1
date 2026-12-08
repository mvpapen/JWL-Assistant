param([int]$TimerMs = 0, [int]$WarmSec = 8, [int]$MeasureSec = 20)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -MemberDefinition '[DllImport("winmm.dll")] public static extern uint timeBeginPeriod(uint ms);' -Name Wm -Namespace Tm
if ($TimerMs -gt 0) { [void][Tm.Wm]::timeBeginPeriod([uint32]$TimerMs) }
$vlcDir = "$env:APPDATA\JWL-OBS-Assistant\vlc"; $nat = Join-Path $vlcDir 'native'
Add-Type -Path (Join-Path $vlcDir 'LibVLCSharp.dll')
[LibVLCSharp.Shared.Core]::Initialize($nat)
$form = New-Object System.Windows.Forms.Form; $form.StartPosition = 'Manual'; $form.Location = [System.Drawing.Point]::new(-4000, -4000); $form.ClientSize = [System.Drawing.Size]::new(540, 304); $form.ShowInTaskbar = $false
$video = New-Object System.Windows.Forms.Panel; $video.Dock = 'Fill'; $form.Controls.Add($video); $form.Show()
$lib = [LibVLCSharp.Shared.LibVLC]::new($false, [string[]]@('--vout=direct3d9'))
$mp = [LibVLCSharp.Shared.MediaPlayer]::new($lib); $mp.AspectRatio = '16:9'
$opts = @(':dshow-vdev=OBS Virtual Camera', ':dshow-adev=none', ':live-caching=100')
$media = [LibVLCSharp.Shared.Media]::new($lib, 'dshow://', [LibVLCSharp.Shared.FromType]::FromLocation, [string[]]$opts)
$mp.Media = $media; $media.Dispose(); $mp.Hwnd = $video.Handle
[void]$mp.Play()
$until = (Get-Date).AddSeconds($WarmSec); while ((Get-Date) -lt $until) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
$p = [Diagnostics.Process]::GetCurrentProcess()
$t0 = $p.TotalProcessorTime.TotalMilliseconds; $w0 = Get-Date
$until = (Get-Date).AddSeconds($MeasureSec); while ((Get-Date) -lt $until) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
$p.Refresh(); $cpu = ($p.TotalProcessorTime.TotalMilliseconds - $t0) / ((Get-Date) - $w0).TotalMilliseconds * 100
"timerMs=$TimerMs  scratch consumer CPU {0,6:N1} % of one core | state $($mp.State)" -f $cpu
[Environment]::Exit(0)
