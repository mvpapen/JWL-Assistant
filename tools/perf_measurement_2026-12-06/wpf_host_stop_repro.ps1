param([string]$Mode = 'sync', [string]$Tag = 'x', [string]$OutDir, [int]$HoldSec = 5, [int]$Left = -4000)
# Scratch repro of the preview-reconnect deadlock. Builds the preview like Start-WpfShellCameraPreview does:
# WPF Window -> Border -> WindowsFormsHost -> rounded WinForms Panel -> video Panel (LibVLC Hwnd), message loop = WinForms Application.Run, a WinForms Timer drives the test.
#   Mode 'sync'  : MediaPlayer.Stop() on the UI thread (what v7.0.23c did)           -> expected to deadlock sometimes
#   Mode 'async' : Stop() as a one-shot thread-pool task, finished on a later tick (v7.0.23d) -> must never block the UI thread
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing, WindowsFormsIntegration
$vlcDir = "$env:APPDATA\JWL-OBS-Assistant\vlc"; Add-Type -Path (Join-Path $vlcDir 'LibVLCSharp.dll'); [LibVLCSharp.Shared.Core]::Initialize((Join-Path $vlcDir 'native'))
$title = "REPRO_${Mode}_$Tag"
$result = Join-Path $OutDir "result_${Mode}_$Tag.txt"
$form = New-Object System.Windows.Forms.Form; $form.ShowInTaskbar = $false; $form.Opacity = 0; $form.StartPosition = 'Manual'; $form.Location = [System.Drawing.Point]::new(-5000, -5000); $form.Size = [System.Drawing.Size]::new(50, 50)
$win = New-Object System.Windows.Window; $win.Title = $title; $win.WindowStyle = 'None'; $win.ShowInTaskbar = $false; $win.Left = $Left; $win.Top = 100; $win.Width = 560; $win.Height = 320; $win.ShowActivated = $false; if ($Left -ge 0) { $win.Topmost = $true }
$hb = New-Object System.Windows.Controls.Border; $win.Content = $hb
$panel = New-Object System.Windows.Forms.Panel; $panel.BackColor = [System.Drawing.Color]::Black
$panel.Add_SizeChanged({ param($p, $e) try { $w = $p.Width; $h = $p.Height; if ($w -lt 40 -or $h -lt 40) { return }; $d = 22; $gp = New-Object System.Drawing.Drawing2D.GraphicsPath; $gp.AddArc(0, 0, $d, $d, 180, 90); $gp.AddArc($w - $d, 0, $d, $d, 270, 90); $gp.AddArc($w - $d, $h - $d, $d, $d, 0, 90); $gp.AddArc(0, $h - $d, $d, $d, 90, 90); $gp.CloseFigure(); $p.Region = New-Object System.Drawing.Region($gp); $gp.Dispose() } catch {} })
$video = New-Object System.Windows.Forms.Panel; $video.Dock = 'None'; $video.BackColor = [System.Drawing.Color]::Black; $panel.Controls.Add($video)
$panel.Add_SizeChanged({ param($p, $e) try { $video.SetBounds(-20, 0, $p.ClientSize.Width + 40, $p.ClientSize.Height) } catch {} })
$wfh = New-Object System.Windows.Forms.Integration.WindowsFormsHost; $wfh.Child = $panel; $hb.Child = $wfh
$win.Show()
$lib = [LibVLCSharp.Shared.LibVLC]::new($false, [string[]]@('--vout=direct3d9'))
$mp = [LibVLCSharp.Shared.MediaPlayer]::new($lib); $mp.AspectRatio = '16:9'
function New-Media { [LibVLCSharp.Shared.Media]::new($lib, 'dshow://', [LibVLCSharp.Shared.FromType]::FromLocation, [string[]]@(':dshow-vdev=OBS Virtual Camera', ':dshow-adev=none', ':live-caching=100')) }
function Start-StopAsync($Player) { $act = [System.Delegate]::CreateDelegate([Action], $Player, 'Stop'); [System.Threading.Tasks.Task]::Run([Action]$act) }
$m = New-Media; $mp.Media = $m; $m.Dispose(); $mp.Hwnd = $video.Handle; [void]$mp.Play()
$script:t0 = Get-Date; $script:phase = 'hold'; $script:task = $null; $script:stopStart = $null; $script:uiTicks = 0; $script:maxGapMs = 0; $script:lastTick = Get-Date
# a fast ticker proves the UI thread keeps pumping (in async mode it must never stall)
$fast = New-Object System.Windows.Forms.Timer; $fast.Interval = 50
$fast.Add_Tick({ $script:uiTicks++; $g = ((Get-Date) - $script:lastTick).TotalMilliseconds; if ($g -gt $script:maxGapMs) { $script:maxGapMs = $g }; $script:lastTick = Get-Date })
$fast.Start()
$tm = New-Object System.Windows.Forms.Timer; $tm.Interval = 500
$tm.Add_Tick({
        try {
            if ($script:phase -eq 'hold' -and ((Get-Date) - $script:t0).TotalSeconds -ge $HoldSec) {
                $script:stopStart = Get-Date
                if ($Mode -eq 'sync') {
                    'about to call Stop() on the UI thread' | Set-Content "$OutDir\progress_${Mode}_$Tag.txt"
                    $mp.Stop()
                    $m2 = New-Media; $mp.Media = $m2; $m2.Dispose(); [void]$mp.Play()
                    $script:phase = 'after'; $script:doneAt = Get-Date
                }
                else { $script:task = Start-StopAsync $mp; $script:phase = 'stopping' }
            }
            elseif ($script:phase -eq 'stopping' -and $script:task.IsCompleted) {
                $m2 = New-Media; $mp.Media = $m2; $m2.Dispose(); [void]$mp.Play()
                $script:phase = 'after'; $script:doneAt = Get-Date
            }
            elseif ($script:phase -eq 'after' -and ((Get-Date) - $script:doneAt).TotalSeconds -ge 4) {
                $w = ''; $h = ''; try { foreach ($t in $mp.Media.Tracks) { if ($t.TrackType -eq [LibVLCSharp.Shared.TrackType]::Video) { $w = $t.Data.Video.Width; $h = $t.Data.Video.Height } } } catch {}
                $disp = 0; try { $disp = $mp.Media.Statistics.DisplayedPictures } catch {}
                "OK mode=$Mode stop+reopen took {0:N0} ms; track after = {1}x{2}; pictures displayed since reopen = {3}; UI ticks={4}; longest UI gap={5:N0} ms; player state={6}" -f (($script:doneAt - $script:stopStart).TotalMilliseconds), $w, $h, $disp, $script:uiTicks, $script:maxGapMs, $mp.State | Set-Content $result
                [Environment]::Exit(0)
            }
        }
        catch { "ERROR $_" | Set-Content $result; [Environment]::Exit(1) }
    })
$tm.Start()
[System.Windows.Forms.Application]::Run($form)
