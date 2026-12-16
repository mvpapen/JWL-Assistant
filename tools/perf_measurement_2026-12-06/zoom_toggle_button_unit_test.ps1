param([string]$Script = 'C:\Users\mvpap\OneDrive\Documents\GitHub\JWL-Assistant\JWL+OBS Assistant v7.0.26f.ps1')

# Toggle Zoom button (v7.0.26e): left click toggles Zoom at once and stops Auto Toggle without asking; right click opens the menu.
# The real functions are taken from the script; the Zoom window helper (PSw34), OBS and the rest of the app are stand-ins.
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$t = $null; $e = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Script, [ref]$t, [ref]$e)
if ($e.Count) { throw "parse errors: $($e.Count)" }
$FD = [System.Management.Automation.Language.FunctionDefinitionAst]
function Get-Fn([string]$Name) { $f = $ast.Find({ param($n) $n -is $FD -and $n.Name -eq $Name }, $true); if (-not $f) { throw "function $Name not found" }; return $f }

Add-Type -TypeDefinition @'
using System;
public static class PSw34 {
    public struct RECT { public int Left, Top, Right, Bottom; }
    public static IntPtr MediaWin = IntPtr.Zero;
    public static bool Equal = false;
    public static IntPtr FindZoomMediaWindow() { return MediaWin; }
    public static bool GetWindowRect(IntPtr h, ref RECT r) { return true; }
    public static bool EqualRect(RECT a, RECT b) { return Equal; }
    public static bool IsIconic(IntPtr h) { return false; }
    public static IntPtr FindZoomMainWindow() { return IntPtr.Zero; }
    public static void ForceSetForeground(IntPtr h) { }
}
'@

# the real functions; the real MessageBox calls are replaced by a recorder so no window can open during the test
$boxText = [regex]::Escape('[System.Windows.Forms.MessageBox]::Show(')
foreach ($n in 'Get-ZoomScansRunning', 'Stop-AutoToggleForZoomToggle', 'Invoke-ZoomToggleToMonitor', 'Show-ZoomToggleMenu') {
    $txt = (Get-Fn $n).Extent.Text -replace $boxText, 'Show-FakeBox('
    . ([scriptblock]::Create($txt))
}

# --- stand-ins
$script:calls = New-Object System.Collections.Generic.List[string]
$script:boxes = New-Object System.Collections.Generic.List[string]
function Log($m) { $script:calls.Add("log:$m") }
function Show-FakeBox($a) { $script:boxes.Add([string]$a[1]) }
function Stop-AutoToggle { $script:running = $false; $script:calls.Add('Stop-AutoToggle') }
function Start-AutoToggle { param([switch]$Silent) $script:running = $true; $script:calls.Add("Start-AutoToggle silent=$Silent") }
function Get-ZoomProjectorScreen { return [pscustomobject]@{ Primary = $false; Bounds = [System.Drawing.Rectangle]::new(1920, 0, 1920, 1080) } }
function Get-ZoomTargetRect($hw, $scr) { return (New-Object PSw34+RECT) }
function Show-ZoomOnMonitor($hw, $tr) { $script:calls.Add('Show-ZoomOnMonitor'); if ($script:moveDelayMs) { Start-Sleep -Milliseconds $script:moveDelayMs }; if ($script:throwOnShow) { throw 'boom' } }
function Suspend-ZoomScans([int]$Seconds = 10) { $script:calls.Add("Suspend-ZoomScans $Seconds") }
function Hide-ZoomFromMonitor($hw) { $script:calls.Add('Hide-ZoomFromMonitor') }
function Restore-ZoomFromMonitor { $script:calls.Add('Restore-ZoomFromMonitor'); return $script:restoreOk }
function Invoke-ZoomPhaseOff { $script:calls.Add('Invoke-ZoomPhaseOff') }
function Invoke-ZoomPhaseOn { $script:calls.Add('Invoke-ZoomPhaseOn') }
function Test-JwlMediaFix { }
function Get-ZoomProjectorScreens { return @([pscustomobject]@{ Primary = $true; Bounds = [System.Drawing.Rectangle]::new(0, 0, 1920, 1080) }, [pscustomobject]@{ Primary = $false; Bounds = [System.Drawing.Rectangle]::new(1920, 0, 1920, 1080) }) }
function Save-Settings { return $true }
function Show-WpfAwareMenu($menu, $anchor) { $script:shownMenu = $menu }

$script:form = New-Object System.Windows.Forms.Form
$script:btnZoomToggle = New-Object System.Windows.Forms.Button
$script:sbLeft = [pscustomobject]@{ Text = '' }
$script:Cfg = [pscustomobject]@{ Zoom = [ordered]@{ AutoStartAutoToggleAfterUnproject = $true; ZoomProjectorMonitor = 1 } }

function Reset([bool]$running, [bool]$projected, [bool]$zoomWindow) {
    $script:calls.Clear(); $script:boxes.Clear()
    $script:running = $running; $script:PS_projected = $projected; $script:PSw34Loaded = $true; $script:_zoomToggleBusy = $false
    $script:JwlMediaFixActive = $true      # skips the 1.9 s JWL re-sync wait of the un-project path
    $script:throwOnShow = $false; $script:restoreOk = $true; $script:Cfg.Zoom.AutoStartAutoToggleAfterUnproject = $false; $script:moveDelayMs = 0
    $script:_statusAsyncResult = $null; $script:_autoHandAsync = $null; $script:_waitingRoomAsyncResult = $null; $script:_attendanceAsyncResult = $null
    [PSw34]::MediaWin = $(if ($zoomWindow) { [IntPtr]42 } else { [IntPtr]::Zero }); [PSw34]::Equal = $false
    $script:btnZoomToggle.Enabled = $true; $script:form.Cursor = [System.Windows.Forms.Cursors]::Default
}
function Called($name) { return (@($script:calls | Where-Object { $_ -eq $name }).Count) }
$pass = 0; $fail = 0
function Check($name, $got, $want) { if ("$got" -eq "$want") { $script:pass++; "PASS  $name" } else { $script:fail++; "FAIL  $name  got=[$got] want=[$want]" } }

# --- left click while Auto Toggle runs: stopped at once, no question, Zoom moved
Reset $true $false $true
Invoke-ZoomToggleToMonitor
Check 'running: Auto Toggle is stopped'                 (Called 'Stop-AutoToggle') 1
Check 'running: Zoom is moved to the monitor'           (Called 'Show-ZoomOnMonitor') 1
Check 'running: no message box / dialog'                $script:boxes.Count 0
Check 'running: projected flag set'                     $script:PS_projected $true
Check 'running: stopped before Zoom was moved'          (($script:calls | Where-Object { $_ -in 'Stop-AutoToggle', 'Show-ZoomOnMonitor' }) -join ',') 'Stop-AutoToggle,Show-ZoomOnMonitor'
Check 'running: button enabled again and cursor normal' "$($script:btnZoomToggle.Enabled)/$($script:form.Cursor -eq [System.Windows.Forms.Cursors]::Default)" 'True/True'
# --- Auto Toggle not running: nothing to stop
Reset $false $false $true
Invoke-ZoomToggleToMonitor
Check 'idle: Auto Toggle is not touched'                (Called 'Stop-AutoToggle') 0
Check 'idle: Zoom is moved'                             (Called 'Show-ZoomOnMonitor') 1
# --- no Zoom window: warn, but do not stop Auto Toggle for nothing
Reset $true $false $false
Invoke-ZoomToggleToMonitor
Check 'no Zoom window: warning shown'                   ($script:boxes -join '|') "Zoom meeting window not found.`nJoin a Zoom meeting first."
Check 'no Zoom window: Auto Toggle keeps running'       "$($script:running)/$(Called 'Stop-AutoToggle')" 'True/0'
Check 'no Zoom window: nothing moved'                   (Called 'Show-ZoomOnMonitor') 0
Check 'no Zoom window: button enabled again'            $script:btnZoomToggle.Enabled $true
# --- Zoom already at the target position: hidden again
Reset $true $false $true; [PSw34]::Equal = $true
Invoke-ZoomToggleToMonitor
Check 'already on the monitor: Zoom is hidden from it'  ((Called 'Hide-ZoomFromMonitor'), $script:PS_projected -join '/') '1/False'
# --- projected: left click restores Zoom (un-project); Auto Toggle stopped first, auto-started after
Reset $true $true $true; $script:Cfg.Zoom.AutoStartAutoToggleAfterUnproject = $true
Invoke-ZoomToggleToMonitor
Check 'un-project: Auto Toggle stopped first'           (($script:calls | Where-Object { $_ -in 'Stop-AutoToggle', 'Restore-ZoomFromMonitor', 'Start-AutoToggle silent=True' }) -join ',') 'Stop-AutoToggle,Restore-ZoomFromMonitor,Start-AutoToggle silent=True'
Check 'un-project: projected flag cleared'              $script:PS_projected $false
Reset $true $true $true; $script:restoreOk = $false
Invoke-ZoomToggleToMonitor
Check 'un-project failed: still projected, message in the status bar' "$($script:PS_projected)/$($script:sbLeft.Text -like '*could not move Zoom back*')" 'True/True'
# --- guards
Reset $true $false $true; $script:_zoomToggleBusy = $true
Invoke-ZoomToggleToMonitor
Check 'busy (double click): nothing happens'            "$(Called 'Stop-AutoToggle')/$(Called 'Show-ZoomOnMonitor')/$($script:btnZoomToggle.Enabled)" '0/0/True'
Reset $true $false $true; $script:PSw34Loaded = $false
Invoke-ZoomToggleToMonitor
Check 'helper missing: message, Auto Toggle untouched'  "$($script:boxes.Count)/$(Called 'Stop-AutoToggle')" '1/0'
Reset $true $false $true; $script:throwOnShow = $true
Invoke-ZoomToggleToMonitor
Check 'error while moving: error shown, state released' "$($script:boxes.Count)/$($script:_zoomToggleBusy)/$($script:btnZoomToggle.Enabled)" '1/False/True'

# --- v7.0.26f: scans are paused while Zoom is moved, and one timing line is logged
function Logged($pattern) { return (@($script:calls | Where-Object { $_ -like "log:$pattern" }).Count) }
Reset $true $false $true
Invoke-ZoomToggleToMonitor
Check 'project: background Zoom scans paused for 8 s'          (Called 'Suspend-ZoomScans 8') 1
Check 'project: scans paused BEFORE the window is moved'       (($script:calls | Where-Object { $_ -in 'Suspend-ZoomScans 8', 'Show-ZoomOnMonitor' }) -join ',') 'Suspend-ZoomScans 8,Show-ZoomOnMonitor'
Check 'project: one timing line in the log'                    (Logged 'Toggle Zoom: project took * ms (Zoom window move * ms)*running when it started: none') 1
Reset $true $true $true; $script:JwlMediaFixActive = $false
Invoke-ZoomToggleToMonitor
Check 'restore: scans paused, timing line includes the JWL re-sync' ("$(Called 'Suspend-ZoomScans 8')/$(Logged 'Toggle Zoom: restore took * ms (Zoom window move * ms, JWL display re-sync * ms)*')") '1/1'
Reset $false $false $true; [PSw34]::Equal = $true
Invoke-ZoomToggleToMonitor
Check 'hide: timing line says hide'                            (Logged 'Toggle Zoom: hide took *') 1
Reset $false $false $false
Invoke-ZoomToggleToMonitor
Check 'no Zoom window: scans are NOT paused, no timing line'   "$(Called 'Suspend-ZoomScans 8')/$(Logged 'Toggle Zoom: * took *')" '0/0'
Reset $false $false $true; $script:moveDelayMs = 1700
Invoke-ZoomToggleToMonitor
Check 'slow window move (1.7 s): warning names it'             (Logged 'Toggle Zoom: Zoom was slow to answer the window move (1*ms)*') 1
Reset $false $false $true
Invoke-ZoomToggleToMonitor
Check 'normal window move: no slow-warning'                    (Logged '*was slow to answer*') 0
Reset $false $false $true; $script:_statusAsyncResult = [pscustomobject]@{ IsCompleted = $false }; $script:_attendanceAsyncResult = [pscustomobject]@{ IsCompleted = $false }; $script:_autoHandAsync = [pscustomobject]@{ IsCompleted = $true }
Check 'scans running right now are listed'                     (Get-ZoomScansRunning) 'Status, Attendance'
Invoke-ZoomToggleToMonitor
Check 'the timing line names the running scans'                (Logged '*running when it started: Status, Attendance') 1
Reset $false $false $true; $script:throwOnShow = $true
Invoke-ZoomToggleToMonitor
Check 'error while moving: the timing line is still written'   (Logged 'Toggle Zoom: project took *') 1
Reset $false $false $true
Check 'no scans running -> empty list'                         "[$(Get-ZoomScansRunning)]" '[]'
Reset $true $false $true

# --- the right-click menu
Reset $false $false $true
Show-ZoomToggleMenu
$m = $script:shownMenu
$texts = @($m.Items | Where-Object { $_ -is [System.Windows.Forms.ToolStripMenuItem] } | ForEach-Object { $_.Text })
Check 'menu: opens'                                     ($null -ne $m) 'True'
Check 'menu: the "Stop AutoToggle first" reminder is gone' (@($texts | Where-Object { $_ -match 'Stop AutoToggle first' }).Count) 0
Check 'menu: the Spotlight reminder is still there'     (@($texts | Where-Object { $_ -match 'Spotlight' }).Count) 1
Check 'menu: toggle item and both monitors are there'   ((@($texts | Where-Object { $_ -match 'Toggle Zoom to Monitor' }).Count), (@($texts | Where-Object { $_ -match 'Monitor \d' }).Count) -join '/') '1/2'
# clicking the toggle item runs the same action as a left click
function Invoke-ZoomToggleToMonitor { $script:calls.Add('left-click action') }
$script:calls.Clear()
($m.Items | Where-Object { $_ -is [System.Windows.Forms.ToolStripMenuItem] -and $_.Text -match 'Toggle Zoom to Monitor' }).PerformClick()
Check 'menu: the toggle item runs the same action'      (Called 'left-click action') 1

# --- wiring in the script text
$all = $ast.Extent.Text
Check 'left click on the classic button = toggle (no menu)'   ($all -match '\$script:btnZoomToggle\.Add_Click\(\{ Invoke-ZoomToggleToMonitor \}\)') 'True'
Check 'right click on the classic button = menu'              ($all -match '(?s)btnZoomToggle\.Add_MouseUp\(\{.{0,200}MouseButtons\]::Right.{0,100}Show-ZoomToggleMenu') 'True'
Check 'new UI: right click on the Toggle Zoom button = menu'  ($all -match '(?s)\$window\.FindName\(''ZoomToggleBtn''\).{0,400}Add_MouseRightButtonUp.{0,500}Show-ZoomToggleMenu') 'True'
Check 'new UI: left click still goes to the classic button'   ($all -match "ZoomToggleBtn = 'btnZoomToggle'") 'True'
Check 'no Auto Toggle dialog in the toggle action'            ((Get-Fn 'Invoke-ZoomToggleToMonitor').Extent.Text -match 'ShowDialog|First Stop Auto Toggle|Do you want to stop') 'False'
Check 'classic tooltip: left-click toggles, right-click menu' ($all -match 'SetToolTip\(\$script:btnZoomToggle, "Toggle Zoom: Left-click:.*Right-click: menu') 'True'
Check 'new UI tooltip: left-click toggles, right-click menu'  ($all -match 'ZoomToggleBtn"[^>]*ToolTip="Toggle Zoom - left-click:.*Right-click: menu') 'True'
Check 'old "Click to open menu" wording is gone'              ($all -match 'Click to open menu \(choose monitor') 'False'

"RESULT: $pass passed, $fail failed"
