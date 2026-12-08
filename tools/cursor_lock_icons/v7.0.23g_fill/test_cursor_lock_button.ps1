param([string]$Script, [string]$OutPng)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Drawing, System.Windows.Forms
Add-Type -TypeDefinition 'public static class JwlMouseLock { public static bool Running = true; public static bool HotkeyOk = true; public static bool Blocked = true; }'
$txt = [IO.File]::ReadAllText($Script)
# real button XAML from the script
$m = [regex]::Match($txt, '(?s)<Button x:Name="CursorLockBtn".*?</Button>')
if (-not $m.Success) { throw 'button xaml not found' }
$btnXaml = $m.Value
$sm = [regex]::Match($txt, '(?s)<Style x:Key="Row3ButtonStyle".*?</Style>')
if (-not $sm.Success) { throw 'style not found' }
# real functions and data from the script
$tok = $null; $err = $null
$ast = [System.Management.Automation.Language.Parser]::ParseInput($txt, [ref]$tok, [ref]$err)
foreach ($fn in 'Get-CursorLockIcon', 'Update-WpfShellMouseLockButton', 'ConvertTo-WpfBrush') {
    $d = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fn }, $true)
    if (-not $d) { throw "function $fn not found" }
    . ([scriptblock]::Create($d.Extent.Text))
}
$a = $txt.IndexOf('$script:_cursorLockIconB64 = @{'); $b = $txt.IndexOf('$script:_cursorLockIcons = @{}')
if ($a -lt 0 -or $b -lt $a) { throw 'icon data not found' }
. ([scriptblock]::Create($txt.Substring($a, $b - $a) + '$script:_cursorLockIcons = @{}'))
function Log($m) { "LOG: $m" }

$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" SizeToContent="WidthAndHeight" WindowStyle="None" ShowInTaskbar="False" Background="#F0F0F0" Left="-3000" Top="-3000">
  <Window.Resources>$($sm.Value)</Window.Resources>
  <StackPanel Orientation="Horizontal" Margin="8" x:Name="RowHost">
    <Button Width="46" Height="32" Margin="4,0" Content="JW"/>
    $btnXaml
    <Border Width="46" Height="32" Margin="4,0" Visibility="Hidden" IsHitTestVisible="False"/>
    <Button Width="46" Height="32" Margin="4,0" Background="#C80000" Content="X"/>
  </StackPanel>
</Window>
"@
$script:Cfg = [pscustomobject]@{ UI = [pscustomobject]@{ MouseLockEnabled = $true } }
$res = @()
foreach ($state in 'locked', 'free', 'fallback') {
    $win = [System.Windows.Markup.XamlReader]::Parse($xaml)
    $win.Show()
    $root = $win.Content
    $script:_wpfShellWindow = $win
    $script:_mouseLockOn = ($state -ne 'free')
    if ($state -eq 'fallback') { $script:_cursorLockIcons = @{ locked = $null; free = $null } }
    Update-WpfShellMouseLockButton
    $win.UpdateLayout()
    $vis = @{}
    foreach ($n in 'CursorLockImgLocked', 'CursorLockImgFree', 'CursorLockFallback', 'CursorLockSlash') { $vis[$n] = [string]$win.FindName($n).Visibility }
    $btn = $win.FindName('CursorLockBtn')
    $img = $win.FindName('CursorLockImgLocked'); $img2 = $win.FindName('CursorLockImgFree')
    $res += [pscustomobject]@{ State = $state; Locked = $vis.CursorLockImgLocked; Free = $vis.CursorLockImgFree; Fallback = $vis.CursorLockFallback; Slash = $vis.CursorLockSlash; LockedSrc = [bool]$img.Source; FreeSrc = [bool]$img2.Source; Tip = [string]$btn.ToolTip; Bg = [string]$btn.Background }
    $scale = 4
    $host1 = $win.Content
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap -ArgumentList ([int]($host1.ActualWidth * $scale)), ([int]($host1.ActualHeight * $scale)), ([double](96 * $scale)), ([double](96 * $scale)), ([System.Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($host1)
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $p = $OutPng -replace '\.png$', "_$state.png"
    $fs = [IO.File]::Create($p); $enc.Save($fs); $fs.Dispose()
    $win.Close()
}
$res | Format-List | Out-String
