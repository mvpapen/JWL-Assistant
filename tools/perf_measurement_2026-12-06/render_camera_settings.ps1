param([string]$Script = 'C:\Users\mvpap\OneDrive\Documents\GitHub\JWL-Assistant\JWL+OBS Assistant v7.0.23e.ps1', [string]$Out)
# Renders the REAL "Live Camera Preview" settings block (extracted from the script) the way the Settings dialog hosts it:
# dialog font Segoe UI Semibold 10, AutoScaleMode None (no control scaling), real rendering DPI of this process.
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[void][System.Windows.Forms.Application]::EnableVisualStyles()
$text = [IO.File]::ReadAllText($Script)
$marker = "`$secBuild['CamPreview'] = {"
$start = $text.IndexOf($marker); $end = $text.IndexOf('}   # end of page: Live Camera Preview', $start)
if ($start -lt 0 -or $end -lt 0) { throw 'block not found' }
$body = $text.Substring($start + $marker.Length, $end - $start - $marker.Length)
function Pt([int]$x, [int]$y) { New-Object System.Drawing.Point $x, $y }
function Sz([int]$w, [int]$h) { New-Object System.Drawing.Size $w, $h }
function Step-SettingsPump {}
function Show-CameraPickerDialog { $null }
function Show-InfoPopup { }
function Log { }
$script:Cfg = [pscustomobject]@{ OBS = [pscustomobject]@{ PreviewUseCamera = $true; PreviewCameraName = 'OBS Virtual Camera' } }
$form = New-Object System.Windows.Forms.Form; $form.Text = 'Settings (scratch render of the real block)'
$form.Font = New-Object System.Drawing.Font('Segoe UI Semibold', [single]10); $form.AutoScaleMode = 'None'
$form.ClientSize = Sz 830 330; $form.StartPosition = 'Manual'; $form.Location = Pt 100 100
$panel = New-Object System.Windows.Forms.Panel; $panel.Dock = 'Fill'; $panel.AutoScroll = $true; $form.Controls.Add($panel)
$dlg = $form; $y = 10
$sb = [scriptblock]::Create($body); & $sb
$form.Show(); [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 500; [System.Windows.Forms.Application]::DoEvents()
$grp = $panel.Controls | ? { $_ -is [System.Windows.Forms.GroupBox] } | select -First 1
$g = [System.Drawing.Graphics]::FromHwnd($form.Handle); "rendering DPI: $($g.DpiX); group size $($grp.Size.Width)x$($grp.Size.Height); controls $($grp.Controls.Count)"
$last = $grp.Controls | sort Bottom | select -Last 1
"last label bottom $($last.Bottom), group height $($grp.Height) -> margin $($grp.Height - $last.Bottom)"
foreach ($c in $grp.Controls) { if ($c -is [System.Windows.Forms.Label]) { "label top {0,3} bottom {1,3} h {2,3} w {3,3} | {4}" -f $c.Top, $c.Bottom, $c.Height, $c.Width, $c.Text.Substring(0, [math]::Min(55, $c.Text.Length)) } }
$form.ClientSize = Sz 830 ([int]($grp.Bottom + 30)); [System.Windows.Forms.Application]::DoEvents()
$bmp = New-Object System.Drawing.Bitmap $form.ClientSize.Width, $form.ClientSize.Height
$form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle 0, 0, $bmp.Width, $bmp.Height)); $bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png); $form.Close()
