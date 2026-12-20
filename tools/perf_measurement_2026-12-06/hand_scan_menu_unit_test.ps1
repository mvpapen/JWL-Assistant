param([string]$Script = 'C:\Users\mvpap\OneDrive\Documents\GitHub\JWL-Assistant\JWL+OBS Assistant v7.0.26d change hand alertmenu and media button.ps1')

# Tests the Hand Alert A-dot choices (green FAST / red SLOW / grey PAUSED / schedule) and the Media / PIP layout of the new UI.
# The real functions and the real shell XAML are taken from the script; Zoom, OBS and the rest of the app are not involved.
$t = $null; $e = $null
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Script, [ref]$t, [ref]$e)
if ($e.Count) { throw "parse errors: $($e.Count)" }
$FD = [System.Management.Automation.Language.FunctionDefinitionAst]
$AS = [System.Management.Automation.Language.AssignmentStatementAst]
function Get-Fn([string]$Name) { $f = $ast.Find({ param($n) $n -is $FD -and $n.Name -eq $Name }, $true); if (-not $f) { throw "function $Name not found" }; return $f }
foreach ($n in 'Get-HandScanMode', 'Update-HandScanMode', 'Switch-HandScanOverride', 'Set-HandScanOverride', 'Get-HandScanChoices', 'New-HandScanDotBitmap', 'Show-HandScanModeMenu') { . ([scriptblock]::Create((Get-Fn $n).Extent.Text)) }
# only the script's own top-level definition of the schedule table (assignments inside functions are not state set-up)
foreach ($a in $ast.FindAll({ param($n) $n -is $AS -and $n.Left.Extent.Text -eq '$script:_handSchedule' -and $n.Parent -is [System.Management.Automation.Language.NamedBlockAst] }, $true)) { Invoke-Expression $a.Extent.Text }
$script:_handForceMode = ''; $script:_handScanMode = 'FAST'; $script:_handModeAt = [DateTime]::MinValue; $script:_autoHandShown = $false
$script:_autoHandPrev = @{}

# --- stand-ins for the rest of the app
$script:enabled = $true
$script:fakeStart = $null
$script:logs = New-Object System.Collections.Generic.List[string]
function Test-AutoHandAlertEnabled { return $script:enabled }
function Get-NextMeeting($now) { return $now.AddHours(1) }
function Get-RunningMeetingStart($now, $live) { return $script:fakeStart }
function Log($m) { $script:logs.Add([string]$m) }
function Write-ThrottledLog($k, $m, $s) { $script:logs.Add([string]$m) }
function Update-WpfShellRow3Buttons { $script:rowRefresh = 1 + [int]$script:rowRefresh }
$btnHandAlert = $null

$pass = 0; $fail = 0
function Check($name, $got, $want) { if ("$got" -eq "$want") { $script:pass++; "PASS  $name" } else { $script:fail++; "FAIL  $name  got=[$got] want=[$want]" } }

$wed = [datetime]'2026-12-09 19:00:00'   # a Wednesday: weekday table, FAST from minute 15 to 26
function Mode($minute) { $script:fakeStart = $wed; return (Get-HandScanMode $wed.AddMinutes($minute)) }

# --- the schedule alone (no manual choice)
$script:_handForceMode = ''
Check 'schedule: minute 20 -> FAST'            (Mode 20) 'FAST'
Check 'schedule: minute 5 -> IDLE (paused)'    (Mode 5) 'IDLE'
$script:fakeStart = $null
Check 'schedule: no live meeting -> SLOW'      (Get-HandScanMode $wed) 'SLOW'

# --- weekday second FAST range: minutes 60..94 (35 minutes), then paused again; the weekend is unchanged
Check 'weekday: minute 26 -> FAST (first range end)'   (Mode 26) 'FAST'
Check 'weekday: minute 27 -> IDLE (between ranges)'    (Mode 27) 'IDLE'
Check 'weekday: minute 59 -> IDLE (just before)'       (Mode 59) 'IDLE'
Check 'weekday: minute 60 -> FAST (second range start)' (Mode 60) 'FAST'
Check 'weekday: minute 94 -> FAST (35th minute)'       (Mode 94) 'FAST'
Check 'weekday: minute 95 -> IDLE (second range over)' (Mode 95) 'IDLE'
Check 'weekday: why names the minute'                  $script:_handModeWhy 'minute 95 of the weekday meeting'
$sun = [datetime]'2026-12-13 10:00:00'
$script:fakeStart = $sun
Check 'weekend: minute 60 -> FAST (own range 45..109)' (Get-HandScanMode $sun.AddMinutes(60)) 'FAST'
Check 'weekend: minute 20 -> IDLE (no weekday range)'  (Get-HandScanMode $sun.AddMinutes(20)) 'IDLE'
Check 'weekend: minute 110 -> IDLE'                    (Get-HandScanMode $sun.AddMinutes(110)) 'IDLE'

# --- manual choice wins over the schedule
Set-HandScanOverride 'IDLE'
Check 'grey A: forced PAUSED inside the fast minutes'      (Mode 20) 'IDLE'
$script:_autoHandPrev = @{ 'x' = 'Someone' }
Check 'grey A: even while a hand is up'                    (Mode 20) 'IDLE'
$script:_autoHandPrev = @{}
Check 'grey A: why = manual choice'                        $script:_handModeWhy 'manual choice'
Set-HandScanOverride 'SLOW'
Check 'red A: forced SLOW inside the fast minutes'         (Mode 20) 'SLOW'
Set-HandScanOverride 'FAST'
Check 'green A: forced FAST outside the fast minutes'      (Mode 5) 'FAST'
$script:fakeStart = $null
Check 'green A: forced FAST with no live meeting'          (Get-HandScanMode $wed) 'FAST'
Set-HandScanOverride ''
Check 'schedule again: minute 5 -> IDLE'                   (Mode 5) 'IDLE'
Check 'invalid choice is ignored'                          ((Set-HandScanOverride 'BOGUS'), $script:_handForceMode -join '|') '|'

# --- left click: FAST on, any choice off
$script:_handForceMode = ''
Switch-HandScanOverride; Check 'left-click from schedule -> FAST'        $script:_handForceMode 'FAST'
Switch-HandScanOverride; Check 'left-click again -> back to the schedule' $script:_handForceMode ''
Set-HandScanOverride 'IDLE'
Switch-HandScanOverride; Check 'left-click while grey A -> back to the schedule' $script:_handForceMode ''

# --- master switch off: nothing can be chosen, mode is OFF
$script:enabled = $false
Set-HandScanOverride 'FAST'; Check 'master off: choice ignored' $script:_handForceMode ''
Check 'master off: mode OFF' (Get-HandScanMode $wed) 'OFF'
$script:enabled = $true

# --- the choices and their colours (the same colours the dot uses)
$ch = Get-HandScanChoices
Check 'four choices in order green, red, grey, schedule' (($ch | ForEach-Object { "$($_.Mode)" }) -join ',') 'FAST,SLOW,IDLE,'
Check 'colours: green / red / grey' (($ch | Where-Object { $_.Rgb } | ForEach-Object { $_.Rgb -join '.' }) -join ' ') '0.170.60 224.32.32 128.128.128'
$dotText = (Get-Fn 'Update-WpfShellRow3Buttons').Extent.Text
Check 'dot colours match the menu (red 224,32,32; grey 128,128,128; green 0,170,60)' (($dotText -match 'FromArgb\(224, 32, 32\)') -and ($dotText -match 'FromArgb\(128, 128, 128\)') -and ($dotText -match 'FromArgb\(0, 170, 60\)')) 'True'
$bm = New-HandScanDotBitmap @(0, 170, 60)
Check 'classic menu picture is 16x16'                    "$($bm.Width)x$($bm.Height)" '16x16'; $bm.Dispose()

# --- wiring in the script text
$stop = (Get-Fn 'Stop-AutoHandAlertMonitor').Extent.Text
Check 'switching Auto Hand Alert off clears the choice'   ($stop -match "_handForceMode = ''") 'True'
Check 'the scan timer still pauses in IDLE'               ((Get-Fn 'Start-AutoHandAlertMonitor').Extent.Text -match "handMode -eq 'IDLE'") 'True'
$all = $ast.Extent.Text
Check 'WPF dot: right-click opens the menu'               ($all -match '(?s)HandAutoDot.{0,900}Add_MouseRightButtonUp.{0,300}Show-HandScanModeMenu') 'True'
Check 'classic dot: right-click opens the menu'           ($all -match 'Show-HandScanModeMenu -Classic') 'True'
Check 'no leftover _handForceFast'                        ($all -match '_handForceFast') 'False'

# --- Media / PIP layout (real XAML)
$L = $all -split "`r?`n"
$ti = -1; for ($i = 0; $i -lt $L.Count; $i++) { if ($L[$i] -match 'Title="JWL\+OBS Assistant - WPF Shell Preview') { $ti = $i; break } }
$xs = $ti - 2; $xe = -1; for ($i = $ti; $i -lt $L.Count; $i++) { if ($L[$i] -match '^"@\s*$') { $xe = $i - 1; break } }
$xaml = ($L[$xs..$xe] -join "`n")
$doc = [xml]$xaml
$nsm = New-Object System.Xml.XmlNamespaceManager($doc.NameTable); $nsm.AddNamespace('x', 'http://schemas.microsoft.com/winfx/2006/xaml')
$media = $doc.SelectSingleNode("//*[@x:Name='MediaBtn']", $nsm); $pip = $doc.SelectSingleNode("//*[@x:Name='PipBtn']", $nsm)
Check 'Media and PIP are separate buttons in one horizontal panel' (($media.ParentNode -eq $pip.ParentNode) -and ($media.ParentNode.GetAttribute('Orientation') -eq 'Horizontal')) 'True'
Check 'PIP is to the right of Media'                      (@($media.ParentNode.ChildNodes | ForEach-Object { $_.GetAttribute('x:Name') }) -join ',') 'MediaBtn,PipBtn'
Check 'Media is 40 x 32 (icon just fits)'                 "$($media.GetAttribute('Width'))x$($media.GetAttribute('Height'))" '40x32'
Check 'PIP has the same size as Media'                    "$($pip.GetAttribute('Width'))x$($pip.GetAttribute('Height'))" '40x32'
Check 'PIP stays hidden until enabled in Settings'        $pip.GetAttribute('Visibility') 'Collapsed'

# --- the real WPF controls and menu (shown off-screen for a moment)
try {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing
    $w = [System.Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $doc))
    $w.WindowStartupLocation = 'Manual'; $w.Left = -32000; $w.Top = -32000; $w.ShowInTaskbar = $false
    $w.Show()
    $script:_wpfShellWindow = $w
    Check 'WPF: Media and PIP are 40 x 32 controls' "$($w.FindName('MediaBtn').Width)x$($w.FindName('PipBtn').Width)" '40x40'
    $w.FindName('HandAutoDot').Visibility = 'Visible'
    $script:_handForceMode = ''
    $menu = Show-HandScanModeMenu
    $labels = @($menu.Items | Where-Object { $_ -is [System.Windows.Controls.MenuItem] } | ForEach-Object { ($_.Header.Children | Where-Object { $_ -is [System.Windows.Controls.TextBlock] } | Select-Object -First 1).Text })
    Check 'WPF menu: 4 choices + 1 separator'             "$(@($labels).Count)+$(@($menu.Items | Where-Object { $_ -is [System.Windows.Controls.Separator] }).Count)" '4+1'
    Check 'WPF menu: texts'                               (($labels | ForEach-Object { ($_ -replace '\s+\S$', '').Trim() }) -join ' | ') ('Green A - FAST scanning | Red A - SLOW scanning (one scan every 10 s) | Grey A - PAUSED (no scanning) | Follow the meeting schedule (automatic)')
    Check 'WPF menu: schedule is ticked when nothing is chosen' ($labels[3] -match [char]0x2714) 'True'
    $menu.IsOpen = $false
    Set-HandScanOverride 'IDLE'
    $menu = Show-HandScanModeMenu
    $labels = @($menu.Items | Where-Object { $_ -is [System.Windows.Controls.MenuItem] } | ForEach-Object { ($_.Header.Children | Where-Object { $_ -is [System.Windows.Controls.TextBlock] } | Select-Object -First 1).Text })
    Check 'WPF menu: grey A is ticked after choosing it'  (($labels | ForEach-Object { [bool]($_ -match [char]0x2714) }) -join ',') 'False,False,True,False'
    # click "Red A"
    $red = @($menu.Items | Where-Object { $_ -is [System.Windows.Controls.MenuItem] })[1]
    $red.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.MenuItem]::ClickEvent)))
    Check 'WPF menu: clicking red A sets SLOW'            $script:_handForceMode 'SLOW'
    Check 'WPF menu: the shell buttons are refreshed'     ([int]$script:rowRefresh -ge 1) 'True'
    $menu.IsOpen = $false
    $auto = @(Show-HandScanModeMenu)[0].Items | Where-Object { $_ -is [System.Windows.Controls.MenuItem] } | Select-Object -Last 1
    $auto.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.MenuItem]::ClickEvent)))
    Check 'WPF menu: "Follow the schedule" clears the choice' "[$($script:_handForceMode)]" '[]'
    $w.Close()
}
catch { $script:fail++; "FAIL  WPF part threw: $($_.Exception.Message)" }

"RESULT: $pass passed, $fail failed"
