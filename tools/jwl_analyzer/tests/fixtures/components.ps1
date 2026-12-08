# Component-analysis fixture: a miniature app with XR, Zoom and OBS parts and the traps found in the real script.
# Parsed only, never executed. Line numbers are asserted by tests/test_architecture.py: edit with care.

$script:Cfg = @{ XR = @{ MixerIP = '10.0.0.5'; OscPort = 10024; Ducking = $true }; Zoom = @{ JoinName = 'x'; HoldMs = 3 }; OBS = @{ SceneMed = 'Media' } }
$script:_xrBusy = $false
$script:_lastProgramScene = ''
$script:XrLevels = @{}
$script:ZoomRaised = $false
$script:Form = $null

function Log([string]$m) { Add-Content -Path 'log.txt' -Value $m }

# ---------------------------------------------------------------- XR
function Send-XrOsc {
    param($path, $value)
    $ip = [string]$script:Cfg.XR.MixerIP
    $u = New-Object System.Net.Sockets.UdpClient
    $u.Connect($ip, [int]$script:Cfg.XR.OscPort)
    $b = [Text.Encoding]::ASCII.GetBytes($path)
    [void]$u.Send($b, $b.Length)
    $u.Close()
}
function Set-XrFader { Send-XrOsc '/ch/01/mix/fader' 0.5 }
function ConvertTo-XrDb { param($x) [math]::Log10($x) }
function Start-XrReceiver { $script:_xrBusy = $true; $script:XrLevels['a'] = 1; Send-XrOsc '/meters' 1; Send-XrOsc '/xremote' 1 }
function Stop-XrReceiver { $script:_xrBusy = $false; Log 'stopped' }
function Helper-OnlyXr { $script:_xrBusy = $false }
function Update-XrStatus { Helper-OnlyXr; Start-XrReceiver; $script:StatusText = 'online'; $p = $PSScriptRoot; $f = { 1 }.GetNewClosure() }
function Read-XrSettings { $script:Cfg.XR.Ducking }
function Test-MixerPing { Send-XrOsc '/xinfo' 1 }

# ---------------------------------------------------------------- OBS
function Invoke-ObsRequest { param($t) $t }
function Set-ObsScene { Invoke-ObsRequest 'SetCurrentProgramScene'; $script:_lastProgramScene = 'x'; Set-XrFader }

# ---------------------------------------------------------------- Zoom
function Join-ZoomMeeting {
    $n = New-Object System.Windows.Automation.PropertyCondition($p, 'Zoom Meeting')
    Start-Process 'zoom.exe'
    $script:ZoomRaised = $true
}
function Get-ZoomLevel { if ($script:ZoomRaised) { $script:XrLevels['a'] } }
function Read-ZoomName { $script:Cfg.Zoom.JoinName }
function Show-ZoomWebPage { $script:ZoomFactor = 1.5 }
function Show-Banner { $x = 'Zoom Meeting' }
function Test-MixerPing { Send-XrOsc '/xinfo' 2 }

# ---------------------------------------------------------------- second block of XR code, after unrelated code
function Unrelated-Thing { $script:StatusText = 'ordinary application code writes it too' }
function Hide-MixerPanel { Stop-XrReceiver }
function Show-MixerPanel { Send-XrOsc '/lr/mix/fader' 0.1; Send-XrOsc '/lr/mix/on' 1; $script:btnXrScan = New-Object System.Windows.Forms.Button; $script:_scanDlg = New-Object System.Windows.Forms.Panel }

# ---------------------------------------------------------------- local timers that reuse one name
function Start-XrTimer { $t = New-Object System.Windows.Forms.Timer; $t.Interval = 50; $t.Add_Tick({ Set-XrFader }); $t.Start() }
function Start-ZoomTimer { $t = New-Object System.Windows.Forms.Timer; $t.Interval = 75; $t.Add_Tick({ Join-ZoomMeeting }); $t.Start() }
$script:XrTimer = New-Object System.Windows.Forms.Timer
$script:XrTimer.Interval = 1500

# ---------------------------------------------------------------- top-level handlers
$btnZoomJoin.Add_Click({
    Join-ZoomMeeting
    Get-ZoomLevel
})
$timerBridge.Add_Tick({
    Send-XrOsc '/ch/09/mix/fader' 0.1
    Send-XrOsc '/lr/mix/fader' 0.2
    Join-ZoomMeeting
    Get-ZoomLevel
})
$timerDuck.Add_Tick({
    Set-XrFader
    Set-XrFader
    Set-XrFader
    Only-DuckHelper
})
$timerOrchestrate.Add_Tick({
    Set-XrFader
    Join-ZoomMeeting
    Set-ObsScene
    Start-Music
    Stop-Music
    Show-Banner
    Log 'x'
})
$timerXrObs.Add_Tick({
    Set-XrFader
    Set-XrFader
    Invoke-ObsRequest 'GetVersion'
    Set-ObsScene
})
$script:Form.Add_FormClosing({
    Stop-XrReceiver
    $script:XrTimer.Stop()
})

# only an XR handler calls this, and it is not named for XR: it joins XR once that handler has
function Only-DuckHelper { 1 }

# a big one-sided XR handler that also orchestrates four unrelated features: it must stay in main
function Other-A { 1 }
function Other-B { 1 }
function Other-C { 1 }
function Other-D { 1 }
$timerBigXr.Add_Tick({
    Set-XrFader
    Set-XrFader
    Set-XrFader
    Set-XrFader
    Set-XrFader
    Set-XrFader
    Set-XrFader
    Set-XrFader
    Set-XrFader
    Other-A
    Other-B
    Other-C
    Other-D
})

# a hub: real boundary evidence for BOTH XR and Zoom, so it belongs to neither; its private helper must not be pulled in
function Hub-Fn {
    Send-XrOsc '/ch/02/mix/fader' 0.1
    Send-XrOsc '/ch/03/mix/fader' 0.1
    $a = 'Zoom Meeting'
    $b = 'Zoom Meeting'
    Hub-Callee
}
function Hub-Callee { 1 }
