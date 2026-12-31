# =============================================================================
# JWL Assistant - Mixer module (v7.1.0 split)
# =============================================================================
# Everything the app does with the Behringer X-Air / XR mixer: finding it on the network, OSC send and receive, the meter stream, snapshots, faders, Auto Mode and ducking, and the mixer panel.
# Loaded by the main script with  . (Join-Path $PSScriptRoot 'Mixer\JWL-Mixer.ps1')  so it runs in the main script's scope: every $script: variable and
# function works exactly as before. Build.ps1 inlines this file before ps2exe compiles the app. Generated from the main script by
# tools\Split-Module.ps1 (code moved as it was, nothing edited). Do not rely on $PSScriptRoot / $MyInvocation in here: they describe this
# file when it is loaded by the main script, not the main script itself.
# =============================================================================

# ##INDEX-BEGIN (written by tools\Update-Index.ps1 - do not edit by hand; search for a [TAG] to jump to a section)
# ##
# ## [MIXER-FIND] Finding the mixer
# ##     Discovery by broadcast, ARP and subnet scan, ping, the background discovery and its retries, auto scan.
# ##     Functions: Find-XAirByBroadcast, Find-XrMixer, Test-XAirDevice, Find-XAirByARP, Find-XAirBySubnetScan, Format-XrPad4Bytes, Test-MixerPing
# ##                Get-XrPingOnline, Test-XrDiscoveryRunning, Start-XrDiscoveryBg, Start-XrBroadcastRetry, Stop-XrBroadcastRetry
# ##                Start-AutoScanCheck, Start-AutoScanAsync
# ##
# ## [MIXER-STATUS] Online status
# ##     The XR online / offline state, the status bar and panel labels.
# ##     Functions: Set-XrPanelOnlineLabel, Update-XrStatus
# ##
# ## [MIXER-OSC] OSC messages and faders
# ##     Sending OSC, reading OSC values, fader positions and the fader taper (linear <-> dB).
# ##     Functions: Send-XrOsc, Read-OscString, Read-OscFloatBE, Sync-XrMixerFaders, ConvertTo-LinearFader, ConvertTo-Decibels, Read-XrFaderPosition
# ##                Write-XrFaderPosition
# ##
# ## [MIXER-METERS] Meter stream
# ##     Subscribing to the meters, receiving and decoding the packets, and the level of a channel.
# ##     Functions: Start-XrMeterReceiver, Register-XrMeterSubscription, Stop-XrMeterReceiver, ConvertFrom-XAirMeters, ConvertFrom-XAirMeterBlob
# ##                Update-XrMeterLevelsFromPacket, Receive-XrMeterPackets, Get-XrMeterLevel
# ##
# ## [MIXER-SNAPSHOTS] Snapshots
# ##     Recalling a mixer snapshot and highlighting it in the panel.
# ##     Functions: Sync-SnapPanelHighlight, Restore-XrSnapshot
# ##
# ## [MIXER-AUTO] Auto Mode and ducking
# ##     Auto Mode, its fader display, and lowering the podium mic while media plays.
# ##     Functions: Update-AutoModeFaderDisplay, Start-AutoMode, Stop-AutoMode, Test-MediaAudioActive
# ##
# ## [MIXER-PANEL] Mixer panel
# ##     The mixer panel window: build, size levels, docking with the main window, show and hide.
# ##     Functions: Sync-MixerToShell, Get-XrMixerSizeLevel, Get-XrMixerSizeLetter, Get-XrMixerScale, Get-XrMixerPanelWidth, Get-XrMixerAutoFitScale
# ##                Set-XrMixerSizeLevel, Show-XrMixerSizeMenu, Show-MixerPanel, Hide-MixerPanel
# ##
# ##     [MIXER-STATE]  the start-up variables of this area (blocks labelled 'moved from the main script')
# ##INDEX-END (48 functions in 7 sections)

# ##==========================================================================
# ## [MIXER-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.1.0a, line 7708): $script:_xrNoiseRx ----
# Noise pattern: XR/OSC/meter messages suppressed unless XrDebugLog is enabled
$script:_xrNoiseRx = '(?i)(^OSC |^XR[: ]|^XR12|^Sent /|^Mixer Panel|^METER |^RAW#|/meters/|/xremote|keepalive|meter sub|blob|XR recv|OSC Fader|OSC Debug|Auto-scan|^Auto Mode: (Wave|Tick))'

# ##==========================================================================
# ## [MIXER-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.1.0a, line 9411): $script:XrMeterUdp ... $script:_mixerFaderLabels (11 items) ----
# --------- XR12 OSC Meter Receiver ----------
$script:XrMeterUdp = $null  # UDP client for receiving XR12 meters
$script:XrMeterLevels = @{}  # Cache: channel# => dB value
$script:XrMeterTimer = $null  # Timer to poll for meter packets

# ------- XR Mixer Panel state -------
$script:_mixerPanel = $null   # Form reference (null when closed)
$script:_mixerPanelTimer = $null   # 100ms UI refresh timer
$script:_mixerReopeningForScale = $false   # True while close+reopen cycle for scale change
$script:_mixerUpdating = $false  # Anti-feedback guard for fader sync
$script:_mixerMeterPanels = @()     # Per-channel meter Panel controls (10 entries)
$script:_mixerFaderBars = @()     # Per-channel TrackBar controls (10 entries)
$script:_mixerLevelLabels = @()     # Per-channel meter dB Label controls (10 entries)
$script:_mixerFaderLabels = @()     # Per-channel fader-position dB Label controls (10 entries)

# ##==========================================================================
# ## [MIXER-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.1.0a, line 11293): $script:_mixerOpenScale ----
$script:_mixerOpenScale = 1.0    # Scale at which the mixer panel was last opened

# ##==========================================================================
# ## [MIXER-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.1.0a, line 23749): $XR_SNAPSHOT_PATH ... Find-XAirBySubnetScan (8 items) ----
# ---- XR Family Mixer (ping + OSC) ----
$XR_SNAPSHOT_PATH = "/-snap/load"

# X Air MAC address prefixes (Behringer/Music Group)
$XR_MAC_PREFIXES = @('fc-4d-d4', 'a0-99-9b', '00-1e-37', 'fc:4d:d4', 'a0:99:9b', '00:1e:37')

# NOTE (audit cleanup): Find-XAirByARP and Find-XAirBySubnetScan were each previously defined
# TWICE in this file. PowerShell silently let the later definition (further below) win, so
# these first copies were 100% dead/unreachable AND neither name is ever actually called
# anywhere (only Find-XAirByBroadcast is used for mixer auto-discovery). The dead
# Find-XAirBySubnetScan copy also spawned up to ~240 Start-Job child processes in a loop and
# blocked for 3s - harmless while unreachable, but a real freeze/resource risk if ever
# reactivated. Removed both dead copies; the live versions remain further below.

# ##==========================================================================
# ## [MIXER-FIND] Finding the mixer - Discovery by broadcast, ARP and subnet scan, ping, the background discovery and its retries, auto scan.
# ##==========================================================================

# Fast broadcast discovery — sends OSC to whole subnet, mixer replies with its IP.
# Returns IP string within ~2 s, or $null if no mixer answers.
function Find-XAirByBroadcast {
    param(
        [int]$TimeoutMs = 2000,
        [scriptblock]$ProgressCallback = $null,
        [ref]$CancelToken = $null
    )
    $udp = $null
    try {
        $udp = New-Object System.Net.Sockets.UdpClient 0   # bind to OS-assigned local port
        $udp.EnableBroadcast = $true
        $udp.Client.ReceiveTimeout = 100   # short per-poll so we can loop & DoEvents

        # OSC /info  (12 bytes) — standard X-Air info request, port 10024
        $oscInfo = [byte[]](0x2F, 0x69, 0x6E, 0x66, 0x6F, 0x00, 0x00, 0x00, 0x2C, 0x00, 0x00, 0x00)
        # OSC /xinfo (12 bytes) — X32-style discovery, port 10023
        $oscXinfo = [byte[]](0x2F, 0x78, 0x69, 0x6E, 0x66, 0x6F, 0x00, 0x00, 0x2C, 0x00, 0x00, 0x00)

        $ep24 = New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Broadcast, 10024)
        $ep23 = New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Broadcast, 10023)
        try { [void]$udp.Send($oscInfo, $oscInfo.Length, $ep24) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Find-XAirByBroadcast #1' "Mixer: ignored error in Find-XAirByBroadcast #1 - $($_.Exception.Message)" 300 } }
        try { [void]$udp.Send($oscXinfo, $oscXinfo.Length, $ep23) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Find-XAirByBroadcast #2' "Mixer: ignored error in Find-XAirByBroadcast #2 - $($_.Exception.Message)" 300 } }

        if ($ProgressCallback) { & $ProgressCallback '255.255.255.255 (broadcast)' 0 }

        $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
        while ((Get-Date) -lt $deadline) {
            if ($CancelToken -and $CancelToken.Value) { return $null }
            [System.Windows.Forms.Application]::DoEvents()
            try {
                if ($udp.Available -gt 0) {
                    $remoteEP = New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Any, 0)
                    $data = $udp.Receive([ref]$remoteEP)
                    if ($data -and $data.Length -gt 0) {
                        return $remoteEP.Address.ToString()
                    }
                }
            }
            catch { break }
            Start-Sleep -Milliseconds 50
        }
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Find-XAirByBroadcast #3' "Mixer: ignored error in Find-XAirByBroadcast #3 - $($_.Exception.Message)" 300 } }
    finally { try { $udp.Close() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Find-XAirByBroadcast #4' "Mixer: ignored error in Find-XAirByBroadcast #4 - $($_.Exception.Message)" 300 } } }
    return $null
}

# Real X-Air discovery: checks saved IP, then UDP broadcast (no subnet scan).
# The X-Air always replies to broadcast /info — no slow fallback needed.
function Find-XrMixer {
    param(
        [string]$StartIP = "",
        [scriptblock]$ProgressCallback = $null,
        [ref]$CancelToken = $null
    )

    try {
        # ── Step 1: Check saved IP directly ──────────────────────────────────────
        $savedIP = if (-not [string]::IsNullOrWhiteSpace($StartIP)) { $StartIP } else {
            try { [string]$script:Cfg.XR.MixerIP } catch { "" }
        }

        if (-not [string]::IsNullOrWhiteSpace($savedIP)) {
            Log "Step 1: testing saved IP $savedIP..."
            if ($script:sbLeft -and -not $script:sbLeft.IsDisposed) {
                $script:sbLeft.Text = "Testing saved IP $savedIP..."
            }
            if ($ProgressCallback) { & $ProgressCallback $savedIP 5 }
            [System.Windows.Forms.Application]::DoEvents()
            if (Test-MixerPing -Ip $savedIP) {
                Log "✓ X-Air still at saved IP $savedIP"
                return $savedIP
            }
            Log "Saved IP $savedIP not responding — trying broadcast..."
        }

        # ── Step 2: UDP broadcast (up to 3 attempts, 3 s each) ───────────────────
        # X-Air always replies to OSC /info broadcast. Covers DHCP reassignment.
        Log 'Step 2: UDP broadcast discovery (up to 3 attempts)...'
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            if ($CancelToken -and $CancelToken.Value) { Log 'Scan cancelled'; return $null }
            if ($script:sbLeft -and -not $script:sbLeft.IsDisposed) {
                $script:sbLeft.Text = "Broadcast attempt $attempt/3..."
            }
            if ($ProgressCallback) { & $ProgressCallback "Broadcast $attempt/3" ([int](10 + $attempt * 28)) }
            Log "Broadcast attempt $attempt/3..."
            $broadcastIP = Find-XAirByBroadcast -TimeoutMs 3000 -ProgressCallback $ProgressCallback -CancelToken $CancelToken
            if ($broadcastIP) {
                Log "✓ Found X-Air via broadcast at $broadcastIP"
                return $broadcastIP
            }
        }

        Log '✗ No X-Air mixer found (saved IP not responding, broadcast had no reply)'
        return $null
    }
    catch {
        Log "Scan error: $_"
        return $null
    }
}

# Test if device is actually an X-Air mixer using multiple validation methods
function Test-XAirDevice {
    param(
        [string]$IP,
        [ref]$CancelToken = $null
    )
    
    if ([string]::IsNullOrWhiteSpace($IP)) { return $false }
    
    # Check for cancellation at the start of each device test
    if ($CancelToken -and $CancelToken.Value) { return $false }
    
    # Don't test obviously wrong IPs
    $invalidIPs = @("127.0.0.1", "localhost", "192.168.1.1", "192.168.0.1", "192.168.4.1", "10.0.0.1")
    if ($invalidIPs -contains $IP) { return $false }
    
    try {
        # OSC-ONLY validation - send actual OSC message and wait for response
        # This prevents false positives from routers/devices with web interfaces
        $udpClient = New-Object System.Net.Sockets.UdpClient
        try {
            $udpClient.Connect($IP, 10024)
            
            # Send OSC "/info" command to request device info
            $oscMessage = @(47, 105, 110, 102, 111, 0, 0, 0)  # "/info" in OSC format
            [void]$udpClient.Send($oscMessage, $oscMessage.Length)
            
            # Set short timeout for response
            $udpClient.Client.ReceiveTimeout = 500  # 500ms timeout
            $endpoint = New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Any, 0)
            
            try {
                $response = $udpClient.Receive([ref]$endpoint)
                if ($response -and $response.Length -gt 0) {
                    # Got OSC response = this IS an X-Air device
                    return $true
                }
            }
            catch {
                # No response or timeout = not an X-Air device
                return $false
            }
        }
        finally {
            try { $udpClient.Close() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Test-XAirDevice #1' "Mixer: ignored error in Test-XAirDevice #1 - $($_.Exception.Message)" 300 } }
        }
        
        return $false
    }
    catch {
        return $false
    }
}

# X Air MAC address prefixes (Behringer/Music Group)
$XR_MAC_PREFIXES = @('fc-4d-d4', 'a0-99-9b', '00-1e-37')

function Find-XAirByARP {
    try {
        # Populate ARP table by pinging broadcast
        $adapter = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'Virtual|Loopback' } | Select-Object -First 1
        if ($adapter) {
            $ip = Get-NetIPAddress -InterfaceIndex $adapter.InterfaceIndex -AddressFamily IPv4 | Select-Object -First 1
            if ($ip) {
                $subnet = $ip.IPAddress.Substring(0, $ip.IPAddress.LastIndexOf('.')) + '.255'
                $null = Test-Connection $subnet -Count 1 -Quiet -ErrorAction SilentlyContinue
                Start-Sleep -Milliseconds 300
            }
        }

        # Parse ARP table
        $arp = arp -a
        foreach ($line in $arp) {
            foreach ($prefix in $XR_MAC_PREFIXES) {
                if ($line -match $prefix) {
                    $parts = $line -split '\s+' | Where-Object { $_ -ne '' }
                    if ($parts.Count -ge 2) {
                        $foundIp = $parts[0]
                        if ($foundIp -match '^\d+\.\d+\.\d+\.\d+$') {
                            return $foundIp
                        }
                    }
                }
            }
        }
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Find-XAirByARP #1' "Mixer: ignored error in Find-XAirByARP #1 - $($_.Exception.Message)" 300 } }
    return $null
}

function Find-XAirBySubnetScan {
    param([string]$subnet)
    
    if ([string]::IsNullOrWhiteSpace($subnet)) {
        # Auto-detect subnet from active adapter
        try {
            $adapter = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'Virtual|Loopback' } | Select-Object -First 1
            if ($adapter) {
                $ip = Get-NetIPAddress -InterfaceIndex $adapter.InterfaceIndex -AddressFamily IPv4 | Select-Object -First 1
                if ($ip) {
                    $subnet = $ip.IPAddress.Substring(0, $ip.IPAddress.LastIndexOf('.'))
                }
            }
        }
        catch { return $null }
    }
    
    if ([string]::IsNullOrWhiteSpace($subnet)) { return $null }
    
    try {
        # Quick ping sweep of common X Air addresses first
        $commonHosts = @(222, 1, 100, 10, 50, 200)
        foreach ($hostIP in $commonHosts) {
            $testIp = "$subnet.$hostIP"
            if (Test-Connection $testIp -Count 1 -Quiet -TimeoutSeconds 1 -ErrorAction SilentlyContinue) {
                # Try OSC handshake on port 10024
                try {
                    $udp = New-Object System.Net.Sockets.UdpClient
                    $udp.Client.ReceiveTimeout = 500
                    $udp.Connect($testIp, 10024)
                    $udp.Close()
                    return $testIp
                }
                catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Find-XAirBySubnetScan #1' "Mixer: ignored error in Find-XAirBySubnetScan #1 - $($_.Exception.Message)" 300 } }
            }
        }
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Find-XAirBySubnetScan #2' "Mixer: ignored error in Find-XAirBySubnetScan #2 - $($_.Exception.Message)" 300 } }
    return $null
}

# ---- moved from the main script (v7.1.0a, line 24002): Format-XrPad4Bytes ... ConvertFrom-XAirMeterBlob (26 items) ----
# One-time helper (moved OUT of Send-XrOsc to avoid nested re-definitions)
function Format-XrPad4Bytes {
    param([byte[]]$Bytes)
    $pad = (4 - ($Bytes.Length % 4)) % 4
    if ($pad -gt 0) { return ($Bytes + (New-Object byte[] $pad)) }
    return $Bytes
}

function Test-MixerPing {
    param([string]$Ip)
    if ([string]::IsNullOrWhiteSpace($Ip)) { return $false }
    
    # Don't consider these IPs as valid XR mixers
    $invalidIPs = @("127.0.0.1", "localhost", "192.168.1.1", "192.168.0.1", "192.168.4.1", "10.0.0.1")
    if ($invalidIPs -contains $Ip) { return $false }
    
    # Use OSC validation instead of ping to prevent false positives
    # This will only return true for actual X-Air mixers
    try {
        $udpClient = New-Object System.Net.Sockets.UdpClient
        try {
            $udpClient.Connect($Ip, 10024)
            
            # Send OSC "/info" command
            $oscMessage = @(47, 105, 110, 102, 111, 0, 0, 0)  # "/info" in OSC format
            [void]$udpClient.Send($oscMessage, $oscMessage.Length)
            
            # Short timeout for status check
            $udpClient.Client.ReceiveTimeout = 300
            $endpoint = New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Any, 0)
            
            try {
                $response = $udpClient.Receive([ref]$endpoint)
                return ($response -and $response.Length -gt 0)
            }
            catch {
                return $false  # No OSC response = not an X-Air mixer
            }
        }
        finally {
            try { $udpClient.Close() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Test-MixerPing #1' "Mixer: ignored error in Test-MixerPing #1 - $($_.Exception.Message)" 300 } }
        }
    }
    catch {
        return $false
    }
}

# Prevent overlapping timer ticks
$script:_xrBusy = $false

# ── Non-blocking mixer checks ─────────────────────────────────────────────
# Nothing below ever waits for the network on the window thread: a missing mixer used to freeze the app
# (0.3 s per status tick, 9 s per scan, 1.5 s per broadcast retry).

# Online check without waiting: every call reads any /info replies that arrived since the last call and sends a new
# /info. Returns $true (a reply came in the last 4 s), $false, or $null right after the IP changed (not known yet).
$script:_xrPing = @{ Udp = $null; Ip = ''; LastPong = [datetime]::MinValue; Started = [datetime]::MinValue }
function Get-XrPingOnline([string]$Ip) {
    if ([string]::IsNullOrWhiteSpace($Ip)) { return $false }
    if (@("127.0.0.1", "localhost", "192.168.1.1", "192.168.0.1", "192.168.4.1", "10.0.0.1") -contains $Ip) { return $false }
    $p = $script:_xrPing
    try {
        if (-not $p.Udp -or $p.Ip -ne $Ip) {
            try { if ($p.Udp) { $p.Udp.Close() } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Get-XrPingOnline #1' "Mixer: ignored error in Get-XrPingOnline #1 - $($_.Exception.Message)" 300 } }
            $u = New-Object System.Net.Sockets.UdpClient 0
            # Ignore "port unreachable" replies (they would make the next Receive throw)
            try { [void]$u.Client.IOControl(-1744830452, [byte[]](0, 0, 0, 0), $null) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Get-XrPingOnline #2' "Mixer: ignored error in Get-XrPingOnline #2 - $($_.Exception.Message)" 300 } }
            $p.Udp = $u; $p.Ip = $Ip; $p.LastPong = [datetime]::MinValue; $p.Started = [datetime]::Now
        }
        $u = $p.Udp
        for ($i = 0; $i -lt 20 -and $u.Available -gt 0; $i++) {
            try {
                $ep = New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Any, 0)
                $d = $u.Receive([ref]$ep)
                if ($d -and $d.Length -gt 0 -and $ep.Address.ToString() -eq $Ip) { $p.LastPong = [datetime]::Now }
            }
            catch { break }
        }
        $msg = [byte[]](47, 105, 110, 102, 111, 0, 0, 0)
        try { [void]$u.Send($msg, $msg.Length, $Ip, 10024) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Get-XrPingOnline #3' "Mixer: ignored error in Get-XrPingOnline #3 - $($_.Exception.Message)" 300 } }
    }
    catch { return $false }
    if (([datetime]::Now - $p.LastPong).TotalSeconds -le 4) { return $true }
    if (([datetime]::Now - $p.Started).TotalSeconds -lt 3.5) { return $null }
    return $false
}

# Mixer discovery in a background runspace: tests the saved IP, then UDP broadcast ($Attempts x $TimeoutMs).
# $OnDone is called on the window thread with the found IP (or $null) and how it was found.
$script:_xrDisc = $null
function Test-XrDiscoveryRunning { return [bool]($script:_xrDisc -and -not $script:_xrDisc.Async.IsCompleted) }
function Start-XrDiscoveryBg {
    param([string]$SavedIp = '', [int]$Attempts = 3, [int]$TimeoutMs = 3000, [scriptblock]$OnDone = $null)
    if (Test-XrDiscoveryRunning) { return $false }
    try {
        $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
        $rs.Open()
        $ps = [System.Management.Automation.PowerShell]::Create(); $ps.Runspace = $rs
        [void]$ps.AddScript({
                param($savedIp, $attempts, $timeoutMs)
                $bad = @("127.0.0.1", "localhost", "192.168.1.1", "192.168.0.1", "192.168.4.1", "10.0.0.1")
                if ($savedIp -and -not ($bad -contains $savedIp)) {
                    $u = $null
                    try {
                        $u = New-Object System.Net.Sockets.UdpClient
                        $u.Connect($savedIp, 10024)
                        $m = [byte[]](47, 105, 110, 102, 111, 0, 0, 0)
                        [void]$u.Send($m, $m.Length)
                        $u.Client.ReceiveTimeout = 600
                        $ep = New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Any, 0)
                        $r = $u.Receive([ref]$ep)
                        if ($r -and $r.Length -gt 0) { return @{ Ip = $savedIp; Via = 'saved IP' } }
                    }
                    catch {}
                    finally { try { $u.Close() } catch {} }
                }
                $oscInfo = [byte[]](0x2F, 0x69, 0x6E, 0x66, 0x6F, 0x00, 0x00, 0x00, 0x2C, 0x00, 0x00, 0x00)
                $oscXinfo = [byte[]](0x2F, 0x78, 0x69, 0x6E, 0x66, 0x6F, 0x00, 0x00, 0x2C, 0x00, 0x00, 0x00)
                for ($a = 1; $a -le $attempts; $a++) {
                    $u = $null
                    try {
                        $u = New-Object System.Net.Sockets.UdpClient 0
                        $u.EnableBroadcast = $true
                        try { [void]$u.Client.IOControl(-1744830452, [byte[]](0, 0, 0, 0), $null) } catch {}
                        try { [void]$u.Send($oscInfo, $oscInfo.Length, (New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Broadcast, 10024))) } catch {}
                        try { [void]$u.Send($oscXinfo, $oscXinfo.Length, (New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Broadcast, 10023))) } catch {}
                        $deadline = (Get-Date).AddMilliseconds($timeoutMs)
                        while ((Get-Date) -lt $deadline) {
                            if ($u.Available -gt 0) {
                                $ep = New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Any, 0)
                                try { $d = $u.Receive([ref]$ep); if ($d -and $d.Length -gt 0) { return @{ Ip = $ep.Address.ToString(); Via = "broadcast (attempt $a)" } } } catch {}
                            }
                            Start-Sleep -Milliseconds 50
                        }
                    }
                    catch {}
                    finally { try { $u.Close() } catch {} }
                }
                return $null
            }).AddArgument($SavedIp).AddArgument($Attempts).AddArgument($TimeoutMs)
        $d = @{ PS = $ps; RS = $rs; Async = $ps.BeginInvoke(); OnDone = $OnDone; Started = Get-Date }
        $script:_xrDisc = $d
        $t = New-Object System.Windows.Forms.Timer
        $t.Interval = 200
        $d.Timer = $t
        $t.Add_Tick({
                $d = $script:_xrDisc
                if (-not $d) { $this.Stop(); $this.Dispose(); return }
                if (-not $d.Async.IsCompleted) { return }
                $this.Stop(); $this.Dispose()
                $ip = $null; $via = ''
                try {
                    $res = $d.PS.EndInvoke($d.Async)
                    if ($res -and $res.Count -gt 0 -and $res[0]) { $ip = [string]$res[0].Ip; $via = [string]$res[0].Via }
                }
                catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-XrDiscoveryBg (t Tick) #1' "Mixer: ignored error in Start-XrDiscoveryBg (t Tick) #1 - $($_.Exception.Message)" 300 } }
                try { $d.PS.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-XrDiscoveryBg (t Tick) #2' "Mixer: ignored error in Start-XrDiscoveryBg (t Tick) #2 - $($_.Exception.Message)" 300 } }
                try { $d.RS.Close(); $d.RS.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-XrDiscoveryBg (t Tick) #3' "Mixer: ignored error in Start-XrDiscoveryBg (t Tick) #3 - $($_.Exception.Message)" 300 } }
                $script:_xrDisc = $null
                if ($d.OnDone) { try { & $d.OnDone $ip $via } catch { Log "XR discovery: result handler error: $_" } }
            })
        $t.Start()
        return $true
    }
    catch { Log "XR discovery: could not start - $_"; return $false }
}

# After a failed scan: one background broadcast every 2 s until the mixer answers (never blocks the window)
function Start-XrBroadcastRetry {
    if ($script:_xrBroadcastRetryTimer) { return }
    $script:_xrRetryBusy = $false
    $script:_xrRetryCount = 0
    $script:_xrBroadcastRetryTimer = New-Object System.Windows.Forms.Timer
    $script:_xrBroadcastRetryTimer.Interval = 2000
    $script:_xrBroadcastRetryTimer.Add_Tick({
            if (-not $script:Cfg.XR.XRMixerEnabled) { Stop-XrBroadcastRetry; return }
            if ($script:IsScanning -or (Test-XrDiscoveryRunning)) { return }
            $script:_xrRetryCount++
            [void](Start-XrDiscoveryBg -SavedIp '' -Attempts 1 -TimeoutMs 1500 -OnDone {
                    param($ip, $via)
                    if ($ip) {
                        $script:Cfg.XR.MixerIP = $ip
                        try { Save-Settings | Out-Null } catch {}
                        Log "Broadcast retry: Found X-Air at $ip — saved"
                        if ($script:sbLeft -and -not $script:sbLeft.IsDisposed) { $script:sbLeft.Text = "Broadcast retry: Found X-Air at $ip" }
                        try { if ($script:_mixLblIP -and -not $script:_mixLblIP.IsDisposed) { $script:_mixLblIP.Text = $ip; $script:_mixLblIP.ForeColor = [System.Drawing.Color]::FromArgb(80, 220, 80) } } catch {}
                        Stop-XrBroadcastRetry
                    }
                    elseif ($script:_xrRetryCount % 20 -eq 1) {
                        Log "Broadcast retry: no reply (attempt $($script:_xrRetryCount))"
                    }
                })
        })
    $script:_xrBroadcastRetryTimer.Start()
}
function Stop-XrBroadcastRetry {
    if ($script:_xrBroadcastRetryTimer) {
        try { $script:_xrBroadcastRetryTimer.Stop(); $script:_xrBroadcastRetryTimer.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-XrBroadcastRetry #1' "Mixer: ignored error in Stop-XrBroadcastRetry #1 - $($_.Exception.Message)" 300 } }
        $script:_xrBroadcastRetryTimer = $null
    }
    $script:_xrRetryBusy = $false
    $script:_xrRetryCount = 0
}

# ##==========================================================================
# ## [MIXER-STATUS] Online status - The XR online / offline state, the status bar and panel labels.
# ##==========================================================================

function Set-XrPanelOnlineLabel([bool]$online, [string]$ip) {
    # The IP label in the mixer panel follows the mixer: green IP when online, red "offline" when not
    try {
        $l = $script:_mixLblIP
        if (-not $l -or $l.IsDisposed -or $script:IsScanning) { return }
        if ($online) { $txt = $ip; $c = [System.Drawing.Color]::FromArgb(80, 220, 80) }
        else { $txt = $(if ($ip) { "$ip offline" } else { 'No mixer' }); $c = [System.Drawing.Color]::FromArgb(220, 80, 80) }
        if ($l.Text -ne $txt) { $l.Text = $txt }
        if ($l.ForeColor -ne $c) { $l.ForeColor = $c }
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Set-XrPanelOnlineLabel #1' "Mixer: ignored error in Set-XrPanelOnlineLabel #1 - $($_.Exception.Message)" 300 } }
}

$script:_xrWasOnline = $false           # tracks previous online state for fader re-sync on reconnect
$script:_xrOfflineSince = $null         # datetime when mixer went offline (null = was online)
$script:_xrRuntimeScanDone = $false     # prevents repeated re-scans per offline period
$script:_xrBroadcastRetryTimer = $null  # periodic 2s broadcast retry after auto-scan fails
$script:_xrRetryBusy = $false           # prevents overlapping broadcast retry ticks
$script:_xrRetryCount = 0              # suppresses log spam (only logs every 20 ticks)

function Update-XrStatus {
    if ($script:_xrBusy) { return }
    $script:_xrBusy = $true
    try {
        $xrEnabled = [bool]$script:Cfg.XR.XRMixerEnabled

        # Read from Settings (never hard-coded)
        $ip = try { [string]$script:Cfg.XR.MixerIP } catch { "" }
        $port = try { [int]   $script:Cfg.XR.OscPort } catch { 0 }

        # If status label isn't ready or disposed, bail quietly
        if (-not $sbXR -or ($sbXR -and $sbXR.IsDisposed)) { return }

        # Hide XR status when XR mixer feature is disabled in Settings.
        $sbXR.Visible = $xrEnabled
        if (-not $xrEnabled) {
            $script:_xrWasOnline = $false
            $script:_xrOfflineSince = $null
            return
        }

        # Reachability by IP only (UDP has no handshake) - never waits: replies are collected on the next tick
        $ipOk = Get-XrPingOnline $ip
        if ($null -eq $ipOk) { return }   # IP just changed: not known yet

        if (-not $ipOk) {
            $sbXR.Text = "XR: Offline"
            $sbXR.Image = $bmpRed
            try { if ($script:_mixerPanel -and -not $script:_mixerPanel.IsDisposed) { $script:_mixerPanel.Text = "XR Mixer Panel  |  $ip  |  XR: Offline ✗" } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Update-XrStatus #1' "Mixer: ignored error in Update-XrStatus #1 - $($_.Exception.Message)" 300 } }
            Set-XrPanelOnlineLabel $false $ip

            # Track when it first went offline
            if ($script:_xrWasOnline) {
                Log "Mixer went offline — waiting to reconnect..."
                $script:_xrOfflineSince = [datetime]::Now
                $script:_xrRuntimeScanDone = $false
            }
            $script:_xrWasOnline = $false

            # Re-scan once after 10s offline (gives mixer time to boot/get IP)
            if (-not $script:_xrRuntimeScanDone -and
                $script:_xrOfflineSince -and
                ([datetime]::Now - $script:_xrOfflineSince).TotalSeconds -ge 10 -and
                $script:Cfg.XR.XRMixerEnabled) {
                $script:_xrRuntimeScanDone = $true
                Log "Mixer offline 10s — running background scan..."
                try { Start-AutoScanAsync } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Update-XrStatus #2' "Mixer: ignored error in Update-XrStatus #2 - $($_.Exception.Message)" 300 } }
            }
            return
        }

        # IP is reachable — if just reconnected, re-read real fader positions from mixer
        $justReconnected = -not $script:_xrWasOnline
        $script:_xrWasOnline = $true
        $script:_xrOfflineSince = $null      # reset offline timer
        $script:_xrRuntimeScanDone = $false  # allow scan on next offline period
        Set-XrPanelOnlineLabel $true $ip
        # Stop broadcast retry timer — mixer is back online
        if ($script:_xrBroadcastRetryTimer) { Stop-XrBroadcastRetry }
        if ($justReconnected) {
            Log "Mixer reconnected ✓ — syncing faders"
            # The Mixer Panel may have been opened before any mixer IP was known: start the meter receiver now
            if (-not $script:XrMeterUdp) {
                try { if (Start-XrMeterReceiver) { $script:XrMeterTimer.Start(); Log "XR meter receiver started after the mixer came online" } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Update-XrStatus #3' "Mixer: ignored error in Update-XrStatus #3 - $($_.Exception.Message)" 300 } }
            }
            try { Sync-XrMixerFaders } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Update-XrStatus #4' "Mixer: ignored error in Update-XrStatus #4 - $($_.Exception.Message)" 300 } }
        }

        if ($port -ne 10024 -and $port -gt 0) {
            # Warn if using a non-standard port (common XR OSC port is 10024)
            $sbXR.Text = "XR: Online (IP) — Port $port?"
            $sbXR.Image = $bmpOrange
            try { if ($script:_mixerPanel -and -not $script:_mixerPanel.IsDisposed) { $script:_mixerPanel.Text = "XR Mixer Panel  |  $ip  |  XR: Online ✓" } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Update-XrStatus #5' "Mixer: ignored error in Update-XrStatus #5 - $($_.Exception.Message)" 300 } }
        }
        else {
            $sbXR.Text = "XR: Online"
            $sbXR.Image = $bmpGreen
            try { if ($script:_mixerPanel -and -not $script:_mixerPanel.IsDisposed) { $script:_mixerPanel.Text = "XR Mixer Panel  |  $ip  |  XR: Online ✓" } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Update-XrStatus #6' "Mixer: ignored error in Update-XrStatus #6 - $($_.Exception.Message)" 300 } }
        }
    }
    catch {
        try {
            if ($sbXR -and -not $sbXR.IsDisposed) {
                $sbXR.Text = "XR: Offline"
                $sbXR.Image = $bmpRed
            }
        }
        catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Update-XrStatus #7' "Mixer: ignored error in Update-XrStatus #7 - $($_.Exception.Message)" 300 } }
    }
    finally {
        $script:_xrBusy = $false
    }
}

# ##==========================================================================
# ## [MIXER-OSC] OSC messages and faders - Sending OSC, reading OSC values, fader positions and the fader taper (linear <-> dB).
# ##==========================================================================

function Send-XrOsc {
    param(
        [string]$path,
        [Parameter(ValueFromPipeline = $true)]$value
    )
    try {
        $ip = [string]$script:Cfg.XR.MixerIP
        $port = [int]$script:Cfg.XR.OscPort
        
        # Better validation and user guidance
        if ([string]::IsNullOrWhiteSpace($ip) -or $ip -eq "127.0.0.1") { 
            if ($ip -eq "127.0.0.1") {
                throw "Mixer IP is set to localhost (127.0.0.1). Please configure your actual mixer IP address in XR Settings."
            }
            else {
                throw "Mixer IP not configured. Please set your mixer IP address in XR Settings."
            }
        }
        if ($port -lt 1 -or $port -gt 65535) { throw "OSC port out of range: $port" }

        # Debug logging for Zoom fader commands
        if ($path -like "*/ch/09/*") {
            Log "OSC Debug: Sending to $ip`:$port - Path: $path, Value: $value"
        }
        
        # Extra debug for any fader command issues
        if ($path -like "*/mix/fader") {
            Log "OSC Fader: $path -> $value (to $ip`:$port)"
        }

        $udp = New-Object System.Net.Sockets.UdpClient
        $udp.Connect($ip, $port) | Out-Null

        $enc = [Text.Encoding]::ASCII
        $addr = Format-XrPad4Bytes ($enc.GetBytes($path + [char]0))
        
        # Determine if value is int or float and build appropriate message
        $valBytes = $null
        $typeTag = $null
        
        if ($value -is [int]) {
            $typeTag = Format-XrPad4Bytes ($enc.GetBytes(",i" + [char]0))
            $valBytes = [BitConverter]::GetBytes([int]$value)
            if ([BitConverter]::IsLittleEndian) { [Array]::Reverse($valBytes) }
        }
        elseif ($value -is [double] -or $value -is [float] -or $value -is [single]) {
            $typeTag = Format-XrPad4Bytes ($enc.GetBytes(",f" + [char]0))
            $valBytes = [BitConverter]::GetBytes([single]$value)
            if ([BitConverter]::IsLittleEndian) { [Array]::Reverse($valBytes) }
        }
        else {
            throw "Unsupported OSC value type: $($value.GetType().Name)"
        }

        $pkt = New-Object byte[] ($addr.Length + $typeTag.Length + $valBytes.Length)
        [Array]::Copy($addr, 0, $pkt, 0, $addr.Length)
        [Array]::Copy($typeTag, 0, $pkt, $addr.Length, $typeTag.Length)
        [Array]::Copy($valBytes, 0, $pkt, $addr.Length + $typeTag.Length, $valBytes.Length)

        [void]$udp.Send($pkt, $pkt.Length)
        $udp.Close()
        return $true
    }
    catch {
        Log "XR OSC error: $_"
        return $false
    }
}

# ##==========================================================================
# ## [MIXER-METERS] Meter stream - Subscribing to the meters, receiving and decoding the packets, and the level of a channel.
# ##==========================================================================

# Initialize XR12 meter receiver (UDP listener on OSC port)
function Start-XrMeterReceiver {
    try {
        $mixerIP = [string]$script:Cfg.XR.MixerIP
        $mixerPort = [int]$script:Cfg.XR.OscPort   # 10024
        
        if ($script:XrMeterUdp) {
            try { $script:XrMeterUdp.Close() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-XrMeterReceiver #1' "Mixer: ignored error in Start-XrMeterReceiver #1 - $($_.Exception.Message)" 300 } }
        }
        
        # 🔑 CRITICAL: Bind to ANY LOCAL PORT (ephemeral port)
        # XR12 replies to the SOURCE PORT that sent /meters, not to 10024
        # UdpClient(0) lets OS choose a free port - required for X-Air OSC
        $script:XrMeterUdp = New-Object System.Net.Sockets.UdpClient(0)
        $script:XrMeterUdp.Client.ReceiveTimeout = 10
        
        $localPort = $script:XrMeterUdp.Client.LocalEndPoint.Port
        Log "XR12 meter socket bound to LOCAL port $localPort (send to mixer ${mixerIP}:${mixerPort})"
        
        # ---- Send /xremote (required for XR12 OSC) ----
        $xremote = [System.Text.Encoding]::ASCII.GetBytes("/xremote`0")
        while ($xremote.Length % 4) { $xremote += 0 }
        [void]$script:XrMeterUdp.Send($xremote, $xremote.Length, $mixerIP, $mixerPort)
        Log "Sent /xremote"
        
        Start-Sleep -Milliseconds 100
        
        # ---- Test OSC communication by querying a fader ----
        # This verifies the mixer is actually responding to OSC
        $testQuery = [System.Text.Encoding]::ASCII.GetBytes("/ch/01/mix/fader`0")
        while ($testQuery.Length % 4) { $testQuery += 0 }
        try {
            [void]$script:XrMeterUdp.Send($testQuery, $testQuery.Length, $mixerIP, $mixerPort)
            Log "Sent OSC test query (fader read)"
        }
        catch {
            Log "OSC test query failed: $_"
        }
        
        # ---- Subscribe to meter stream ----
        Start-Sleep -Milliseconds 50   # brief pause so /xremote is registered
        try { Register-XrMeterSubscription } catch { Log "Register-XrMeterSubscription call failed: $_" }
        
        # ---- Start /xremote keepalive + meter re-subscription timer ----
        if (-not $script:XrKeepaliveTimer) {
            $script:XrKeepaliveTimer = New-Object System.Windows.Forms.Timer
            $script:XrKeepaliveTimer.Interval = 5000  # Every 5 seconds
            $script:XrKeepaliveTimer.Add_Tick({
                    try {
                        if ($script:XrMeterUdp) {
                            $ip = [string]$script:Cfg.XR.MixerIP
                            $port = [int]$script:Cfg.XR.OscPort
                            # 1) Send /xremote keepalive
                            $xr = [System.Text.Encoding]::ASCII.GetBytes("/xremote`0")
                            while ($xr.Length % 4) { $xr += 0 }
                            [void]$script:XrMeterUdp.Send($xr, $xr.Length, $ip, $port)
                            Write-ThrottledLog "xr-keepalive" "Sent /xremote keepalive" 30
                            # 2) Re-subscribe to meters (X-Air expires subscriptions after ~10s)
                            Register-XrMeterSubscription | Out-Null
                        }
                    }
                    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-XrMeterReceiver (XrKeepaliveTimer Tick) #1' "Mixer: ignored error in Start-XrMeterReceiver (XrKeepaliveTimer Tick) #1 - $($_.Exception.Message)" 300 } }
                })
        }
        $script:XrKeepaliveTimer.Start()
        Log "XR12 keepalive timer started (5s interval)"
        
        return $true
    }
    catch {
        Log "XR12 meter receiver failed: $_"
        return $false
    }
}

# Subscribe to XR12 meters (block 0, channels 1-8)
function Register-XrMeterSubscription {
    try {
        if (-not $script:XrMeterUdp) {
            Log "XR12 meter subscription failed: socket not initialized"
            return $false
        }
        
        # Try every known format for X-Air meter subscription simultaneously.
        # We don't know which firmware/model variant the mixer uses, so we send all of them.
        $ip = [string]$script:Cfg.XR.MixerIP
        $port = [int]$script:Cfg.XR.OscPort
        $enc = [System.Text.Encoding]::ASCII
        
        # --- Format D: /meters ,s /meters/N  (CONFIRMED by Wireshark: what Mixing Station sends) ---
        # Address: "/meters\0"  (8 bytes)
        # TypeTag: ",s\0\0"     (4 bytes)
        # Arg:     "/meters/N\0" padded to 4-byte boundary
        $addrM = [byte[]]@(0x2F, 0x6D, 0x65, 0x74, 0x65, 0x72, 0x73, 0x00)  # "/meters\0"
        $typeS = [byte[]]@(0x2C, 0x73, 0x00, 0x00)                           # ",s\0\0"
        foreach ($bus in @("/meters/1", "/meters/2", "/meters/8")) {
            $argBytes = $enc.GetBytes($bus + [char]0)
            while ($argBytes.Length % 4 -ne 0) { $argBytes += [byte]0 }
            $pkt = $addrM + $typeS + $argBytes
            [void]$script:XrMeterUdp.Send($pkt, $pkt.Length, $ip, $port)
        }

        # --- Format A: /meters ,i <bank>  (xair-remote / Python community) ---
        $addrA = [byte[]]@(0x2F, 0x6D, 0x65, 0x74, 0x65, 0x72, 0x73, 0x00)  # "/meters\0"
        $typeI = [byte[]]@(0x2C, 0x69, 0x00, 0x00)                           # ",i\0\0"
        foreach ($bank in @(0, 1, 2, 3)) {
            $arg = [BitConverter]::GetBytes([int32]$bank)
            if ([BitConverter]::IsLittleEndian) { [Array]::Reverse($arg) }
            $pkt = $addrA + $typeI + $arg
            [void]$script:XrMeterUdp.Send($pkt, $pkt.Length, $ip, $port)
        }
        
        # --- Format B: /meters/N ,ii 0 50  (v5.x original, two-int args) ---
        $typeII = [byte[]]@(0x2C, 0x69, 0x69, 0x00)  # ",ii\0"
        $arg0 = [byte[]]@(0x00, 0x00, 0x00, 0x00)  # int32(0)
        $arg50 = [byte[]]@(0x00, 0x00, 0x00, 0x32)  # int32(50)
        foreach ($bank in @(1, 2, 3)) {
            $ab = $enc.GetBytes("/meters/$bank" + [char]0)
            while ($ab.Length % 4 -ne 0) { $ab += [byte]0 }
            $pkt = $ab + $typeII + $arg0 + $arg50
            [void]$script:XrMeterUdp.Send($pkt, $pkt.Length, $ip, $port)
        }
        
        # --- Format C: /meters/N ,i 50  (single int = rate ms) ---
        foreach ($bank in @(1, 2, 3)) {
            $ab = $enc.GetBytes("/meters/$bank" + [char]0)
            while ($ab.Length % 4 -ne 0) { $ab += [byte]0 }
            $pkt = $ab + $typeI + $arg50
            [void]$script:XrMeterUdp.Send($pkt, $pkt.Length, $ip, $port)
        }
        
        Write-ThrottledLog "xr-sub-sent" "XR12 meter subscriptions sent (4 formats x banks 0-3)" 5
        return $true
    }
    catch {
        Log "XR12 meter subscription error: $_"
        return $false
    }
}

# Stop XR12 meter receiver
function Stop-XrMeterReceiver {
    if ($script:XrKeepaliveTimer) {
        try {
            $script:XrKeepaliveTimer.Stop()
            $script:XrKeepaliveTimer = $null
        }
        catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-XrMeterReceiver #1' "Mixer: ignored error in Stop-XrMeterReceiver #1 - $($_.Exception.Message)" 300 } }
    }
    if ($script:XrMeterUdp) {
        try {
            $script:XrMeterUdp.Close()
            $script:XrMeterUdp = $null
            Log "XR12 meter receiver stopped"
        }
        catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Stop-XrMeterReceiver #2' "Mixer: ignored error in Stop-XrMeterReceiver #2 - $($_.Exception.Message)" 300 } }
    }
}

# ---- OSC Parsing Helpers for XR12 Meters ----

# ##==========================================================================
# ## [MIXER-OSC] OSC messages and faders (continued)
# ##==========================================================================

function Read-OscString {
    param (
        [byte[]]$Bytes,
        [ref]$Offset
    )
    
    $start = $Offset.Value
    while ($Offset.Value -lt $Bytes.Length -and $Bytes[$Offset.Value] -ne 0) {
        $Offset.Value++
    }
    
    $str = [System.Text.Encoding]::ASCII.GetString(
        $Bytes[$start..($Offset.Value - 1)]
    )
    
    # Skip nulls + pad to 4-byte boundary
    while (($Offset.Value % 4) -ne 0) {
        $Offset.Value++
    }
    
    return $str
}

function Read-OscFloatBE {
    param (
        [byte[]]$Bytes,
        [ref]$Offset
    )
    
    $b = $Bytes[$Offset.Value..($Offset.Value + 3)]
    $Offset.Value += 4
    
    if ([BitConverter]::IsLittleEndian) {
        [Array]::Reverse($b)
    }
    
    return [BitConverter]::ToSingle($b, 0)
}

# ##==========================================================================
# ## [MIXER-METERS] Meter stream (continued)
# ##==========================================================================

function ConvertFrom-XAirMeters {
    param ([byte[]]$PacketBytes)
    
    try {
        if ($PacketBytes.Length -lt 16) { return $null }
        
        # Standard OSC: address string at offset 0, null-terminated, padded to 4-byte boundary
        $addrEnd = 0
        while ($addrEnd -lt $PacketBytes.Length -and $PacketBytes[$addrEnd] -ne 0) { $addrEnd++ }
        $addrStr = [System.Text.Encoding]::ASCII.GetString($PacketBytes, 0, $addrEnd)
        
        # Only process /meters/* packets — silently ignore all other OSC messages
        if ($addrStr -notmatch '^/meters') { return $null }
        
        # Type tag starts after null-padded address (rounded up to multiple of 4)
        $typeOffset = $addrEnd + 1
        while ($typeOffset % 4 -ne 0) { $typeOffset++ }
        if (($typeOffset + 1) -ge $PacketBytes.Length) { return $null }
        
        # Expect blob type tag: ',b'
        if ($PacketBytes[$typeOffset] -ne 0x2C -or $PacketBytes[$typeOffset + 1] -ne 0x62) {
            return $null  # Not a blob response — skip silently
        }
        
        # Type tag string ',b\0\0' is 4 bytes; blob length (big-endian int32) follows
        $blobLenOffset = $typeOffset + 4
        if (($blobLenOffset + 3) -ge $PacketBytes.Length) { return $null }
        $lenBytes = $PacketBytes[$blobLenOffset..($blobLenOffset + 3)]
        if ([BitConverter]::IsLittleEndian) { [Array]::Reverse($lenBytes) }
        $blobLen = [BitConverter]::ToInt32($lenBytes, 0)
        
        $dataOffset = $blobLenOffset + 4
        if ($blobLen -le 0 -or ($dataOffset + $blobLen - 1) -ge $PacketBytes.Length) { return $null }
        
        Write-ThrottledLog "xr-blob-len" "XR12 meter blob received: addr=$addrStr  $blobLen bytes" 5
        $blob = $PacketBytes[$dataOffset..($dataOffset + $blobLen - 1)]
        return @{ Address = $addrStr; Blob = $blob }
    }
    catch {
        Log "XR12 parse exception: $_"
        return $null
    }
}

# Decode X-Air meter blob into per-channel dBFS values.
# Confirmed format (Wireshark + log analysis on XR12):
#   Bytes 0-3 : channel count as LITTLE-ENDIAN int32  (e.g. 0x28 00 00 00 = 40)
#   Bytes 4+  : count × signed int16 LITTLE-ENDIAN meter values
#   Conversion: dBFS = rawInt16 / 256.0   (0x8000 = -128 dB = silence floor)
function ConvertFrom-XAirMeterBlob {
    param ([byte[]]$Blob)

    if ($Blob.Length -lt 6) { return @() }

    # Count is LITTLE-ENDIAN int32 (NOT big-endian)
    $count = [BitConverter]::ToInt32($Blob, 0)   # LE is native on x86/x64

    if ($count -le 0 -or $count -gt 128 -or (4 + $count * 2) -gt $Blob.Length) {
        Write-ThrottledLog "xr-blob-bad" "ConvertFrom-XAirMeterBlob: count=$count blobLen=$($Blob.Length)" 5
        return @()
    }

    $meters = @()
    for ($i = 0; $i -lt $count; $i++) {
        $off = 4 + $i * 2
        # Signed int16 LITTLE-ENDIAN
        $raw = [BitConverter]::ToInt16($Blob, $off)
        # Formula confirmed: raw / 256.0 gives dBFS
        $dB = [Math]::Max(-90.0, [Math]::Min(0.0, [double]$raw / 256.0))
        $meters += @{ Peak = $dB; RMS = $dB }
    }

    Write-ThrottledLog "xr-blob-ok" "ConvertFrom-XAirMeterBlob: $count channels decoded" 10
    return $meters
}

# ---- moved from the main script (v7.1.0a, line 24692): Update-XrMeterLevelsFromPacket ... $script:_lastMediaLevel (22 items) ----
function Update-XrMeterLevelsFromPacket([byte[]]$data) {
    # Decodes one /meters/N packet into $script:XrMeterLevels (same rules as before)
    $meterResult = ConvertFrom-XAirMeters $data
    if (-not ($meterResult -and $meterResult.Blob)) { return }
    $channels = ConvertFrom-XAirMeterBlob $meterResult.Blob
    # /meters/1: sequential input pre-fader — index 0=CH1, index 1=CH2, ..., index 8=CH9
    # /meters/2: main LR output — index 0=LR Left (key 17), index 1=LR Right (key 18)
    # /meters/8 and others: skipped — their silent bus values must not overwrite CH1-4
    switch -Regex ($meterResult.Address) {
        '/meters/1' {
            for ($ch = 0; $ch -lt $channels.Count -and $ch -lt 16; $ch++) {
                # Apply +15 dB calibration: XR12 raw pre-fader levels run ~15 dB below display
                $script:XrMeterLevels[$ch + 1] = $channels[$ch].Peak + 15.0
            }
        }
        '/meters/2' {
            if ($channels.Count -ge 1) { $script:XrMeterLevels[17] = $channels[0].Peak + 15.0 }
            if ($channels.Count -ge 2) { $script:XrMeterLevels[18] = $channels[1].Peak + 15.0 }
        }
    }
    Write-ThrottledLog "xr-meter-ok" "XR12 meters OK: $($channels.Count) channels from $($meterResult.Address)" 10
}

# Poll for XR12 meter packets AND fader responses (called by 50ms timer)
function Receive-XrMeterPackets {
    if (-not $script:XrMeterUdp) { return }
    
    try {
        # The mixer sends meter packets faster than they are needed. A compiled helper empties the socket in one go and
        # keeps only the newest packet of each meter bank; just that one is decoded. Everything else (fader replies etc.)
        # goes through the normal handling below. (Receiving and decoding every meter packet in PowerShell used to take
        # up to 20 ms of every 50 ms tick.)
        $latestMeter = New-Object 'System.Collections.Generic.Dictionary[int,byte[]]'
        $others = New-Object 'System.Collections.Generic.List[byte[]]'
        [XrDrain]::Drain($script:XrMeterUdp, 500, $latestMeter, $others)
        foreach ($data in $others) {
            try {
                if ($data.Length -lt 4) { continue }
                
                # UNCONDITIONAL raw hex logging for first 50 received packets
                # This catches meter data even if address parsing fails
                $script:_rawPktCount++
                if ($script:_rawPktCount -le 50) {
                    $hexHead = ($data[0..[Math]::Min(15, $data.Length - 1)] | ForEach-Object { $_.ToString('X2') }) -join ' '
                    Log "RAW#$($script:_rawPktCount) $($data.Length)b: $hexHead"
                }
                
                if ($data.Length -lt 8) { continue }
                
                # --- Parse OSC address from offset 0 ---
                $addrEnd = 0
                while ($addrEnd -lt $data.Length -and $data[$addrEnd] -ne 0) { $addrEnd++ }
                $addr = [System.Text.Encoding]::ASCII.GetString($data, 0, $addrEnd)
                $tOff = $addrEnd + 1; while ($tOff % 4 -ne 0) { $tOff++ }
                if ($tOff -ge $data.Length) { continue }
                
                # Diagnostic: log any received packet address (throttled per address to reduce noise)
                Write-ThrottledLog "xr-rcv-$addr" "XR recv: $addr ($($data.Length)b)" 10
                
                # Raw hex dump for first 2 meter packets so we can verify blob format
                if ($addr -like '/meters/*' -and $script:_meterRawDumpCount -lt 2) {
                    $script:_meterRawDumpCount++
                    $hexStr = ($data | ForEach-Object { $_.ToString("X2") }) -join ' '
                    Log "METER DUMP[$addr] $($data.Length)b: $($hexStr.Substring(0, [Math]::Min(240, $hexStr.Length)))"
                }
                
                # --- Meter blob: /meters/N ,b <blob> ---
                $meterResult = ConvertFrom-XAirMeters $data
                if ($meterResult -and $meterResult.Blob) {
                    $channels = ConvertFrom-XAirMeterBlob $meterResult.Blob
                    # /meters/1: sequential input pre-fader — index 0=CH1, index 1=CH2, ..., index 8=CH9
                    # /meters/2: main LR output — index 0=LR Left (key 17), index 1=LR Right (key 18)
                    # /meters/8 and others: skipped — their silent bus values must not overwrite CH1-4
                    switch -Regex ($meterResult.Address) {
                        '/meters/1' {
                            for ($ch = 0; $ch -lt $channels.Count -and $ch -lt 16; $ch++) {
                                # Apply +15 dB calibration: XR12 raw pre-fader levels run ~15 dB below display
                                $script:XrMeterLevels[$ch + 1] = $channels[$ch].Peak + 15.0
                            }
                        }
                        '/meters/2' {
                            if ($channels.Count -ge 1) { $script:XrMeterLevels[17] = $channels[0].Peak + 15.0 }
                            if ($channels.Count -ge 2) { $script:XrMeterLevels[18] = $channels[1].Peak + 15.0 }
                        }
                        # /meters/8 and others: not stored (prevents overwriting CH1-4 with silent values)
                    }
                    Write-ThrottledLog "xr-meter-ok" "XR12 meters OK: $($channels.Count) channels from $($meterResult.Address)" 10
                    continue
                }
                
                # --- Fader float response: /ch/NN/mix/fader ,f <val>  or  /lr/mix/fader ,f <val> ---
                if ($tOff + 1 -lt $data.Length -and $data[$tOff] -eq 0x2C -and $data[$tOff + 1] -eq 0x66) {
                    $fOff = $tOff + 4  # skip ',f\0\0'
                    if ($fOff + 3 -lt $data.Length) {
                        $fb = $data[$fOff..($fOff + 3)]
                        if ([BitConverter]::IsLittleEndian) { [Array]::Reverse($fb) }
                        $fval = [BitConverter]::ToSingle($fb, 0)
                        
                        if (-not $script:_cachedFaders) { $script:_cachedFaders = @{} }
                        
                        if ($addr -match '^/ch/(\d+)/mix/fader$') {
                            $chNum = [int]$Matches[1]
                            $script:_cachedFaders[$chNum] = $fval
                            # Update mixer panel TrackBar if open
                            if ($script:_mixerPanel -and -not $script:_mixerPanel.IsDisposed -and $chNum -ge 1 -and $chNum -le 9) {
                                $tb = $script:_mixerFaderBars[$chNum - 1]
                                if ($tb -and -not $tb.IsDisposed) {
                                    $tbVal = [Math]::Max(0, [Math]::Min(1000, [int]($fval * 1000)))
                                    $script:_mixerUpdating = $true
                                    try {
                                        $tb.Tag.Value = $tbVal
                                        $tb.Invalidate()
                                        $fl = $script:_mixerFaderLabels[$chNum - 1]
                                        if ($fl -and -not $fl.IsDisposed) {
                                            $fl.Text = if ($fval -lt 0.001) { "-inf" } else { ("{0:F1}" -f [double](ConvertTo-Decibels $fval)) + "dB" }
                                        }
                                    }
                                    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Receive-XrMeterPackets #1' "Mixer: ignored error in Receive-XrMeterPackets #1 - $($_.Exception.Message)" 300 } }
                                    $script:_mixerUpdating = $false
                                }
                                # Sync ON button highlight based on fader position
                                $ob = $script:_mixerOnBtns[$chNum - 1]
                                if ($ob -and -not $ob.IsDisposed) {
                                    $isOn = ($fval -gt 0.001)
                                    $ob.Tag.IsOn = $isOn
                                    if ($isOn) {
                                        $ob.BackColor = $ob.Tag.ColorBright
                                        $ob.ForeColor = [System.Drawing.Color]::White
                                    }
                                    else {
                                        $ob.BackColor = $ob.Tag.ColorDim
                                        $ob.ForeColor = [System.Drawing.Color]::FromArgb(160, 160, 160)
                                    }
                                }
                            }
                        }
                        elseif ($addr -eq '/lr/mix/fader') {
                            $script:_cachedFaders[0] = $fval  # 0 = master LR
                            # Update master TrackBar (index 9)
                            if ($script:_mixerPanel -and -not $script:_mixerPanel.IsDisposed) {
                                $tb = $script:_mixerFaderBars[9]
                                if ($tb -and -not $tb.IsDisposed) {
                                    $tbVal = [Math]::Max(0, [Math]::Min(1000, [int]($fval * 1000)))
                                    $script:_mixerUpdating = $true
                                    try {
                                        $tb.Tag.Value = $tbVal
                                        $tb.Invalidate()
                                        $fl = $script:_mixerFaderLabels[9]
                                        if ($fl -and -not $fl.IsDisposed) {
                                            $fl.Text = if ($fval -lt 0.001) { "-inf" } else { ("{0:F1}" -f [double](ConvertTo-Decibels $fval)) + "dB" }
                                        }
                                    }
                                    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Receive-XrMeterPackets #2' "Mixer: ignored error in Receive-XrMeterPackets #2 - $($_.Exception.Message)" 300 } }
                                    $script:_mixerUpdating = $false
                                }
                                # Sync master ON button highlight based on fader position
                                $ob = $script:_mixerOnBtns[9]
                                if ($ob -and -not $ob.IsDisposed) {
                                    $isOn = ($fval -gt 0.001)
                                    $ob.Tag.IsOn = $isOn
                                    if ($isOn) {
                                        $ob.BackColor = $ob.Tag.ColorBright
                                        $ob.ForeColor = [System.Drawing.Color]::White
                                    }
                                    else {
                                        $ob.BackColor = $ob.Tag.ColorDim
                                        $ob.ForeColor = [System.Drawing.Color]::FromArgb(160, 160, 160)
                                    }
                                }
                            }
                        }
                    }
                    continue
                }
                
                # All other packets (/-snap/load, /-stat/usb, etc.) — silently discard
            }
            catch {
                break  # Timeout = no more data this tick; exit read loop
            }
        }
        # Decode the newest meter packet of each bank (the compiled helper kept only those)
        foreach ($mk in @($latestMeter.Keys)) {
            try { Update-XrMeterLevelsFromPacket $latestMeter[$mk] } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Receive-XrMeterPackets #3' "Mixer: ignored error in Receive-XrMeterPackets #3 - $($_.Exception.Message)" 300 } }
        }
    }
    catch {
        Write-ThrottledLog "xr-meter-error" "XR meter poll error: $_" 10
    }
}

# Get meter level for a specific XR12 channel (1-based channel number)
# NOTE: XR12 OSC meter subscription not working - returns -90 until we solve this
function Get-XrMeterLevel {
    param([int]$channel)
    
    if ($channel -lt 1 -or $channel -gt 32) {
        Log "Get-XrMeterLevel: Invalid channel $channel"
        return -90.0
    }
    
    # Check cached meter value (if XR12 ever sends meters)
    if ($script:XrMeterLevels.Contains($channel)) {
        $level = $script:XrMeterLevels[$channel]
        Write-ThrottledLog "xr-meter-ch$channel" "XR CH${channel} meter = $($level.ToString('F1')) dB" 3
        return $level
    }
    
    # No meter data yet — return silence
    return -90.0
}

# ##==========================================================================
# ## [MIXER-OSC] OSC messages and faders (continued)
# ##==========================================================================

function Sync-XrMixerFaders {
    # Query all channel faders — X-Air "get" = send bare address with NO type tag section
    try {
        $ip = [string]$script:Cfg.XR.MixerIP
        $port = [int]$script:Cfg.XR.OscPort
        if ([string]::IsNullOrWhiteSpace($ip) -or -not $script:XrMeterUdp) { return }
        
        # Channels 1-9
        for ($ch = 1; $ch -le 9; $ch++) {
            $a = "/ch/{0:D2}/mix/fader" -f $ch
            $ab = [System.Text.Encoding]::ASCII.GetBytes($a + [char]0)
            while ($ab.Length % 4 -ne 0) { $ab += [byte]0 }
            [void]$script:XrMeterUdp.Send($ab, $ab.Length, $ip, $port)
        }
        # Master LR
        $ab2 = [System.Text.Encoding]::ASCII.GetBytes("/lr/mix/fader" + [char]0)
        while ($ab2.Length % 4 -ne 0) { $ab2 += [byte]0 }
        [void]$script:XrMeterUdp.Send($ab2, $ab2.Length, $ip, $port)
        
        Log "Mixer Panel: Queried all fader positions from XR12"
    }
    catch { Log "Sync-XrMixerFaders error: $_" }
}

# ##==========================================================================
# ## [MIXER-SNAPSHOTS] Snapshots - Recalling a mixer snapshot and highlighting it in the panel.
# ##==========================================================================

# Update snapshot button highlight in the mixer panel from any caller.
# Brightens the button matching $snapNum and dims all others.
function Sync-SnapPanelHighlight {
    param([int]$snapNum)
    # Track the currently active XR snapshot number globally
    $script:_activeXrSnapshot = $snapNum
    if (-not $script:_snapBtns -or $script:_snapBtns.Count -eq 0) { return }
    if (-not $script:_snapColorMap) { return }
    # Suppress per-button repaints during bulk color update to eliminate flicker
    $snapPnl = try { $script:_snapBtns[0].Parent } catch { $null }
    if ($script:_winMsgAvail -and $snapPnl -and -not $snapPnl.IsDisposed) { [WinMsg]::SuspendDraw($snapPnl.Handle) }
    for ($sai = 0; $sai -lt $script:_snapBtns.Count; $sai++) {
        $sb2 = $script:_snapBtns[$sai]
        if ($sb2 -and -not $sb2.IsDisposed) {
            $isActive = ($sb2.Tag.SnapNum -eq $snapNum)
            $sc2 = [string]$sb2.Tag.Color
            if ($isActive) {
                $script:_activeSnapIdx = $sb2.Tag.Index
                if ($sc2 -and $script:_snapColorMap.Contains($sc2)) {
                    $rc2 = $script:_snapColorMap[$sc2]
                    $sb2.BackColor = [System.Drawing.Color]::FromArgb(
                        [int]([Math]::Min(255, $rc2.R * 1.8)),
                        [int]([Math]::Min(255, $rc2.G * 1.8)),
                        [int]([Math]::Min(255, $rc2.B * 1.8))
                    )
                }
                else {
                    $sb2.BackColor = [System.Drawing.Color]::FromArgb(80, 120, 200)
                }
            }
            else {
                if ($sc2 -and $script:_snapColorMap.Contains($sc2)) {
                    $rc2 = $script:_snapColorMap[$sc2]
                    $sb2.BackColor = [System.Drawing.Color]::FromArgb(
                        [int]($rc2.R / 4), [int]($rc2.G / 4), [int]($rc2.B / 4)
                    )
                }
                else {
                    $sb2.BackColor = [System.Drawing.Color]::FromArgb(45, 45, 45)
                }
            }
            $sb2.ForeColor = if ($isActive) { [System.Drawing.Color]::Black } else { [System.Drawing.Color]::White }
        }
    }
    # Resume drawing — all button color changes repaint in a single batch
    if ($script:_winMsgAvail -and $snapPnl -and -not $snapPnl.IsDisposed) {
        [WinMsg]::ResumeDraw($snapPnl.Handle)
        $snapPnl.Refresh()
    }
}

function Restore-XrSnapshot {
    param([int]$n)
    if ($n -lt 1 -or $n -gt 10) { $n = 1 }
    # Determine Auto Mode snap number before the OSC send
    $autoSnapNum = if ($script:_snapBtns -and $script:_snapBtns.Count -ge 8) { $script:_snapBtns[7].Tag.SnapNum } else { 8 }
    $isAutoSnap = ($script:Cfg.XR.AutoModeEnabled -and ($n -eq $autoSnapNum))
    # Stop Auto Mode immediately whenever we are leaving the Auto Mode snapshot
    if (-not $isAutoSnap) { Stop-AutoMode }
    if (Send-XrOsc $XR_SNAPSHOT_PATH $n) {
        Log "XR: snapshot $n load sent."
        # Update mixer panel highlight immediately
        Sync-SnapPanelHighlight $n
        # After 600ms the mixer has settled — re-read all fader positions into the panel
        $st = New-Object System.Windows.Forms.Timer
        $st.Interval = 600
        $st.Add_Tick({ $this.Stop(); $this.Dispose(); Sync-XrMixerFaders })
        $st.Start()
        # After 850ms start Auto Mode (only for the auto snapshot)
        if ($isAutoSnap) {
            $stAM = New-Object System.Windows.Forms.Timer
            $stAM.Interval = 850
            $stAM.Add_Tick({ $this.Stop(); $this.Dispose(); Start-AutoMode })
            $stAM.Start()
        }
    }
}

# ---- Auto Mode: start, stop, and timer logic ----

# ##==========================================================================
# ## [MIXER-AUTO] Auto Mode and ducking - Auto Mode, its fader display, and lowering the podium mic while media plays.
# ##==========================================================================

function Update-AutoModeFaderDisplay {
    param([int]$ch, [double]$dB)
    # Update mixer panel fader bar visual (ch is 1-based, array is 0-based)
    $idx = $ch - 1
    $fb = $script:_mixerFaderBars[$idx]
    if ($fb -and -not $fb.IsDisposed) {
        $linear = ConvertTo-LinearFader $dB
        $fb.Tag.Value = [int]($linear * 1000)
        $fb.Invalidate()
    }
    $fl = $script:_mixerFaderLabels[$idx]
    if ($fl -and -not $fl.IsDisposed) {
        $fl.Text = if ($dB -le -89.0) { "-inf" } else { ("{0:F1}" -f $dB) + "dB" }
    }
}

function Start-AutoMode {
    try {
        Log "Auto Mode: Starting"
        $script:_autoModeActive = $true
        $script:_autoModeChHoldUntil = @{}
        $script:_autoModeLastDB = @{}
        $script:_autoModeWavePhase = 0.0
        $script:_autoModeWaveTick = 0
        $script:_autoMusicWasPlaying = $false
        # Channel 1 → 0 dB (unity, left running)
        $lin1 = ConvertTo-LinearFader 0.0
        Write-XrFaderPosition 1 $lin1
        Update-AutoModeFaderDisplay 1 0.0
        # Channels 2-9: Media channel stays at 0 dB, others use Auto Mode idle baseline
        $mediaChStart = [int]$script:Cfg.XR.MediaChannel
        $idleLowDB = -30.0
        $idleHighDB = -23.0
        $idleMidDB = ($idleLowDB + $idleHighDB) / 2.0
        $linIdle = ConvertTo-LinearFader $idleMidDB
        for ($am = 2; $am -le 9; $am++) {
            if ($am -eq $mediaChStart) {
                $linMedia = ConvertTo-LinearFader 0.0
                Write-XrFaderPosition $am $linMedia
                Update-AutoModeFaderDisplay $am 0.0
                $script:_autoModeLastDB[$am] = 0.0
            }
            else {
                Write-XrFaderPosition $am $linIdle
                Update-AutoModeFaderDisplay $am $idleMidDB
                $script:_autoModeLastDB[$am] = $idleMidDB
            }
        }
        # Create/start the timer
        if ($script:_autoModeTimer -and -not $script:_autoModeTimer.IsDisposed) {
            $script:_autoModeTimer.Stop(); $script:_autoModeTimer.Dispose()
        }
        $script:_autoModeTimer = New-Object System.Windows.Forms.Timer
        $script:_autoModeTimer.Interval = 100
        $script:_autoModeTimer.Add_Tick({
                try {
                    if (-not $script:_autoModeActive) { $script:_autoModeTimer.Stop(); return }
                    
                    # Guard: ensure config exists before accessing
                    if (-not $script:Cfg -or -not $script:Cfg.XR) { return }
                    
                    $holdMS = [int]$script:Cfg.XR.AutoModeHoldTimeMS
                    $threshDB = -35.0
                    $highDB = 0.0
                    $lowDB = -30.0
                    $waveMaxDB = -23.0
                    $waveMidDB = ($lowDB + $waveMaxDB) / 2.0
                    $waveAmp = ($waveMaxDB - $lowDB) / 2.0
                    $now = Get-Date
                    $mediaCh = [int]$script:Cfg.XR.MediaChannel   # the XR channel labeled "Media"
                    $script:_autoModeWaveTick++
                    $doWave = ($script:_autoModeWaveTick % 2 -eq 0)   # wave writes every 200ms
                    if ($doWave) { $script:_autoModeWavePhase += 0.12 }

                    # Guard: ensure hashtables exist
                    if (-not $script:_autoModeLastDB) { $script:_autoModeLastDB = @{} }
                    if (-not $script:_autoModeChHoldUntil) { $script:_autoModeChHoldUntil = @{} }

                    # ---- Media channel: always pinned at 0 dB while Auto Mode is active ----
                    if ($mediaCh -ge 1 -and $mediaCh -le 30) {
                        $mediaLast = if ($script:_autoModeLastDB.Contains($mediaCh)) { [double]$script:_autoModeLastDB[$mediaCh] } else { -90.0 }
                        if ([Math]::Abs($mediaLast - $highDB) -gt 0.1) {
                            $linHigh = ConvertTo-LinearFader $highDB
                            try { Write-XrFaderPosition $mediaCh $linHigh } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-AutoMode (_autoModeTimer Tick) #1' "Mixer: ignored error in Start-AutoMode (_autoModeTimer Tick) #1 - $($_.Exception.Message)" 300 } }
                            try { Update-AutoModeFaderDisplay $mediaCh $highDB } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-AutoMode (_autoModeTimer Tick) #2' "Mixer: ignored error in Start-AutoMode (_autoModeTimer Tick) #2 - $($_.Exception.Message)" 300 } }
                            $script:_autoModeLastDB[$mediaCh] = $highDB
                        }
                    }

                    for ($am_ch = 2; $am_ch -le 9; $am_ch++) {
                        # Media channel is handled exclusively by music play state above — skip it here
                        if ($am_ch -eq $mediaCh) { continue }

                        $levelDB = try { [double](Get-XrMeterLevel $am_ch) } catch { -90.0 }
                        $holdUntil = if ($script:_autoModeChHoldUntil.Contains($am_ch)) { $script:_autoModeChHoldUntil[$am_ch] } else { $null }
                        $inHold = ($null -ne $holdUntil -and $now -lt $holdUntil)

                        if ($levelDB -gt $threshDB) {
                            # Sound detected — raise to 0 dB and extend hold
                            $script:_autoModeChHoldUntil[$am_ch] = $now.AddMilliseconds($holdMS)
                            $lastDB = if ($script:_autoModeLastDB.Contains($am_ch)) { $script:_autoModeLastDB[$am_ch] } else { $lowDB }
                            if ([Math]::Abs($lastDB - $highDB) -gt 0.4) {
                                try {
                                    $linHigh = ConvertTo-LinearFader $highDB
                                    Write-XrFaderPosition $am_ch $linHigh
                                    Update-AutoModeFaderDisplay $am_ch $highDB
                                    $script:_autoModeLastDB[$am_ch] = $highDB
                                }
                                catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-AutoMode (_autoModeTimer Tick) #3' "Mixer: ignored error in Start-AutoMode (_autoModeTimer Tick) #3 - $($_.Exception.Message)" 300 } }
                            }
                        }
                        elseif ($inHold) {
                            # Hold period active — keep at 0 dB, no write needed
                        }
                        else {
                            # Idle — apply wave animation in the -30 dB to -23 dB range
                            $script:_autoModeChHoldUntil[$am_ch] = $null
                            if ($doWave) {
                                try {
                                    $waveOffset = [Math]::Sin($script:_autoModeWavePhase + ($am_ch - 2) * 0.75) * $waveAmp
                                    $targetDB = $waveMidDB + $waveOffset
                                    $lastDB = if ($script:_autoModeLastDB.Contains($am_ch)) { $script:_autoModeLastDB[$am_ch] } else { $lowDB }
                                    if ([Math]::Abs($lastDB - $targetDB) -gt 0.3) {
                                        $linWave = ConvertTo-LinearFader $targetDB
                                        Write-XrFaderPosition $am_ch $linWave
                                        Update-AutoModeFaderDisplay $am_ch $targetDB
                                        $script:_autoModeLastDB[$am_ch] = $targetDB
                                    }
                                }
                                catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-AutoMode (_autoModeTimer Tick) #4' "Mixer: ignored error in Start-AutoMode (_autoModeTimer Tick) #4 - $($_.Exception.Message)" 300 } }
                            }
                        }
                    }
                }
                catch { Log "Auto Mode timer error: $_" }
            })
        $script:_autoModeTimer.Start()
        Log "Auto Mode: Active — Ch1=0dB, Ch2-9 wave -30..-23dB (Media pinned at 0dB) with auto-raise on input"
    }
    catch { Log "Start-AutoMode error: $_" }
}

function Stop-AutoMode {
    try {
        if (-not $script:_autoModeActive) { return }
        $script:_autoModeActive = $false
        if ($script:_autoModeTimer -and -not $script:_autoModeTimer.IsDisposed) {
            $script:_autoModeTimer.Stop()
            $script:_autoModeTimer.Dispose()
            $script:_autoModeTimer = $null
        }
        $script:_autoModeChHoldUntil = @{}
        $script:_autoModeLastDB = @{}
        Log "Auto Mode: Stopped"
    }
    catch { Log "Stop-AutoMode error: $_" }
}



# ---- Audio Ducking Functions ----

# ##==========================================================================
# ## [MIXER-OSC] OSC messages and faders (continued)
# ##==========================================================================

# Convert dB to linear fader value (0.0 to 1.0) using X Air fader curve
function ConvertTo-LinearFader {
    param([double]$dB)
    if ($dB -le -90) { return 0.0 }
    if ($dB -ge 10) { return 1.0 }
    
    # X Air fader curve: 0.75 = 0 dB (unity gain)
    # Based on empirical testing: 1 dB ≈ 0.01875 linear units below unity
    # Below 0 dB: 0.75 linear range covers 40 dB
    # Above 0 dB: map 0 to +10 dB as 0.75 to 1.0
    
    if ($dB -le 0) {
        # Map dB to linear: 40 dB range for 0.75 linear
        $linear = 0.75 + ($dB / 40.0) * 0.75
    }
    else {
        # Map 0..+10 dB to 0.75..1.0 linear
        $linear = 0.75 + ($dB / 10.0) * 0.25
    }
    
    if ($linear -lt 0.0) { $linear = 0.0 }
    if ($linear -gt 1.0) { $linear = 1.0 }
    return $linear
}

# Convert linear fader value (0.0 to 1.0) to dB using X Air fader curve
function ConvertTo-Decibels {
    param([double]$linear)
    if ($linear -le 0.0) { return -90.0 }
    if ($linear -ge 1.0) { return 10.0 }
    
    # X Air fader curve: 0.75 = 0 dB (unity gain)
    # Inverse: 1 dB ≈ 0.01875 linear units (40 dB range for 0.75 linear)
    
    if ($linear -le 0.75) {
        # Map 0.0..0.75 linear to -40..0 dB
        $dB = (($linear - 0.75) / 0.75) * 40.0
    }
    else {
        # Map 0.75..1.0 linear to 0..+10 dB
        $dB = (($linear - 0.75) / 0.25) * 10.0
    }
    
    return $dB
}

# Read fader position from X Air mixer (returns 0.0-1.0)
function Read-XrFaderPosition {
    param([int]$channel)
    try {
        # For reading, we send a request and would need to listen for response
        # X Air doesn't have a direct query-response mechanism in simple UDP
        # We'll need to cache the last set value or use a subscription
        # For now, return cached value if available
        if ($script:_cachedFaders -and $script:_cachedFaders.Contains($channel)) {
            return $script:_cachedFaders[$channel]
        }
        return 0.75  # Default if not cached
    }
    catch {
        Log "XR: Error reading fader position for channel $channel - $_"
        return 0.75
    }
}

# Write fader position to X Air mixer (0.0-1.0)
function Write-XrFaderPosition {
    param([int]$channel, [double]$linearValue)
    try {
        $oscPath = "/ch/{0:D2}/mix/fader" -f $channel
        if ($linearValue -lt 0.0) { $linearValue = 0.0 }
        if ($linearValue -gt 1.0) { $linearValue = 1.0 }
        
        # Cache the value
        if (-not $script:_cachedFaders) {
            $script:_cachedFaders = @{}
        }
        $script:_cachedFaders[$channel] = $linearValue
        
        if (Send-XrOsc $oscPath $linearValue) {
            Log "XR: Set channel $channel fader to $([math]::Round($linearValue, 3))"
            return $true
        }
        return $false
    }
    catch {
        Log "XR: Error writing fader position for channel $channel - $_"
        return $false
    }
}

# ##==========================================================================
# ## [MIXER-FIND] Finding the mixer (continued)
# ##==========================================================================

# Auto-scan startup check - only scans when XR is offline and auto-scan is enabled
function Start-AutoScanCheck {
    try {
        # Check if current XR IP is working
        $currentIP = [string]$script:Cfg.XR.MixerIP
        
        if ([string]::IsNullOrWhiteSpace($currentIP)) {
            Log "Auto-scan: No XR IP configured, starting scan..."
            Start-AutoScanAsync
            return
        }
        
        # Test current IP
        Log "Auto-scan: Testing current XR IP: $currentIP"
        $isOnline = $false
        try { $isOnline = Test-MixerPing -Ip $currentIP } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Start-AutoScanCheck #1' "Mixer: ignored error in Start-AutoScanCheck #1 - $($_.Exception.Message)" 300 } }
        
        if ($isOnline) {
            Log "Auto-scan: Current XR IP is online, no scan needed"
            return
        }
        
        Log "Auto-scan: Current XR IP is offline, starting scan..."
        Start-AutoScanAsync
    }
    catch {
        Log "Auto-scan check error: $_"
    }
}

# Run auto-scan in background without blocking UI
function Start-AutoScanAsync {
    # Searches for the mixer in the background (saved IP, then broadcast) - the window never waits for the network
    try {
        if ($script:autoScanTimer) {
            $script:autoScanTimer.Stop()
            $script:autoScanTimer.Dispose()
            $script:autoScanTimer = $null
        }
        # Short delay so the UI is fully loaded first
        $script:autoScanTimer = New-Object System.Windows.Forms.Timer
        $script:autoScanTimer.Interval = 2000
        $script:autoScanTimer.Add_Tick({
                try {
                    if ($script:autoScanTimer) {
                        $script:autoScanTimer.Stop()
                        $script:autoScanTimer.Dispose()
                        $script:autoScanTimer = $null
                    }
                    if ($script:IsScanning -or (Test-XrDiscoveryRunning)) { Log 'Auto-scan: skipped — scan already running'; return }
                    $script:IsScanning = $true
                    $saved = try { [string]$script:Cfg.XR.MixerIP } catch { '' }
                    Log "Auto-scan: Searching for X-Air mixer in the background (saved IP '$saved', then broadcast)..."
                    if ($script:sbLeft -and -not $script:sbLeft.IsDisposed) { $script:sbLeft.Text = 'Auto-scanning for X-Air mixer...' }
                    $started = Start-XrDiscoveryBg -SavedIp $saved -Attempts 3 -TimeoutMs 3000 -OnDone {
                        param($foundIP, $via)
                        $script:IsScanning = $false
                        if ($foundIP) {
                            $script:Cfg.XR.MixerIP = $foundIP
                            try { Save-Settings | Out-Null } catch {}
                            Log "Auto-scan: Found and saved X-Air at $foundIP ($via)"
                            if ($script:sbLeft -and -not $script:sbLeft.IsDisposed) { $script:sbLeft.Text = "Auto-scan: Found X-Air at $foundIP" }
                            Stop-XrBroadcastRetry
                        }
                        else {
                            Log 'Auto-scan: No X-Air mixer found (saved IP not responding, broadcast had no reply) — will retry broadcast every 2s'
                            if ($script:sbLeft -and -not $script:sbLeft.IsDisposed) { $script:sbLeft.Text = 'Auto-scan: No X-Air found — retrying...' }
                            if ($script:Cfg.XR.XRMixerEnabled) { Start-XrBroadcastRetry }
                        }
                    }
                    if (-not $started) { $script:IsScanning = $false }
                }
                catch {
                    $script:IsScanning = $false
                    Log "Auto-scan async error: $_"
                    if ($script:sbLeft -and -not $script:sbLeft.IsDisposed) { $script:sbLeft.Text = 'Auto-scan failed' }
                }
            })
        $script:autoScanTimer.Start()
    }
    catch {
        Log "Auto-scan async init error: $_"
        if ($script:autoScanTimer) {
            $script:autoScanTimer.Stop()
            $script:autoScanTimer.Dispose()
            $script:autoScanTimer = $null
        }
    }
}



# ##==========================================================================
# ## [MIXER-AUTO] Auto Mode and ducking (continued)
# ##==========================================================================

# Check if Monitor XR channel level exceeds ducking threshold (via OSC meters)
function Test-MediaAudioActive {
    try {
        if (-not $script:Cfg.XR.DuckingEnabled) { return $false }
        # Read XR meter level for the configured monitor channel (updated every 50ms via OSC)
        $monCh = [int]$script:Cfg.XR.MediaChannel
        $threshDB = [double]$script:Cfg.XR.ThresholdDB
        $levelDB = -90.0
        if ($script:XrMeterLevels.Contains($monCh)) {
            $levelDB = [double]$script:XrMeterLevels[$monCh]
        }
        $audioActive = ($levelDB -gt $threshDB)
        Write-ThrottledLog "xr-duck-check" "XR Duck: CH$monCh = $($levelDB.ToString('F1'))dB  threshold=$($threshDB)dB  active=$audioActive" 5
        return $audioActive
    }
    catch { return $false }
}

# [moved to Zoom\JWL-Zoom.ps1] Test-ZoomAudioActive

# Initialize ducking state variables
$script:_duckingActive = $false
$script:_storedPodiumFader = $null
$script:_storedAllMicFaders = @{}   # hashtable ch# -> stored linear fader (all-mics mode)
$script:_belowThresholdSince = $null
$script:_aboveThresholdSince = $null  # onset delay: when signal first exceeded threshold
$script:_lastMediaLevel = -90.0

# ##==========================================================================
# ## [MIXER-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.1.0a, line 25393): $script:_meterPollCounter ... $script:_rawPktCount (3 items) ----
# Initialize meter poll counter and raw dump diagnostic counter
$script:_meterPollCounter = 0
$script:_meterRawDumpCount = 0
$script:_rawPktCount = 0

# ##==========================================================================
# ## [MIXER-STATE] State variables - the start-up values of this area's $script: variables (timers, runspaces, flags, settings tables).
# ##==========================================================================

# ---- moved from the main script (v7.1.0a, line 26360): $script:_xrSnapshotSentThisMeeting ----
$script:_xrSnapshotSentThisMeeting = $false

# ---- moved from the main script (v7.1.0a, line 28282): Sync-MixerToShell ... Hide-MixerPanel (10 items) ----
# ##==========================================================================
# ## [MIXER-PANEL] Mixer panel - The mixer panel window: build, size levels, docking with the main window, show and hide.
# ##==========================================================================

# Makes the mixer's visible top/bottom edges line up exactly with the visible WPF window (new UI). Works from the
# real on-screen frames, so it is independent of DPI awareness and of how thick each window type's border is.
function Sync-MixerToShell {
    try {
        $m = $script:_mixerPanel; $sw = $script:_wpfShellWindow
        if (-not ($script:NewUiPrimary -and $sw -and $sw.IsVisible -and $m -and -not $m.IsDisposed)) { return }
        $sh = (New-Object System.Windows.Interop.WindowInteropHelper $sw).Handle
        $sv = [JwlFrame]::Visible($sh)
        $mv = [JwlFrame]::Visible($m.Handle)
        $mo = [JwlFrame]::Outer($m.Handle)
        if (-not $sv -or -not $mv -or -not $mo) { return }
        $insTop = $mv[1] - $mo[1]; $insBottom = $mo[3] - $mv[3]
        $newTop = $sv[1] - $insTop
        # Same size as the main window: match its height exactly. Own size (XR mixer selector): keep the mixer's own visible height.
        $visH = if ($script:_mixerOwnH -gt 0) { [int]$script:_mixerOwnH } else { ($sv[3] - $sv[1]) }
        $newH = $visH + $insTop + $insBottom
        if ($script:_mixerOwnH -gt 0) {
            $wa = [System.Windows.Forms.Screen]::FromHandle($m.Handle).WorkingArea
            if ($newTop + $newH -gt $wa.Bottom) { $newTop = [Math]::Max($wa.Top, $wa.Bottom - $newH) }
        }
        if ($m.Top -ne $newTop -or $m.Height -ne $newH) { $m.SetBounds($m.Left, $newTop, $m.Width, $newH) }
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Sync-MixerToShell #1' "Mixer: ignored error in Sync-MixerToShell #1 - $($_.Exception.Message)" 300 } }
}

# ---- XR mixer size selector (S / M / L / Auto Fit) ----
# Independent of the main window's S/M/L. Level: 0 = S (1.0), 1 = M (1.25), 2 = L (1.5) - the same factors as the main app - and 3 = Auto Fit:
# the largest of those that fits to the left of the main window. Until the first choice the mixer follows the main app's level, as it always did.
function Get-XrMixerSizeLevel {
    $raw = $null
    try { $raw = $script:Cfg.XR.MixerSizeLevel } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Get-XrMixerSizeLevel #1' "Mixer: ignored error in Get-XrMixerSizeLevel #1 - $($_.Exception.Message)" 300 } }
    $lv = -1
    if ($null -ne $raw) { try { $lv = [int]$raw } catch { $lv = -1 } }
    if ($lv -lt 0 -or $lv -gt 3) { $lv = if ($null -ne $script:_uiScaleLevel) { [Math]::Min(2, [Math]::Max(0, [int]$script:_uiScaleLevel)) } else { 0 } }
    return $lv
}

function Get-XrMixerSizeLetter([int]$Level) {
    return @('S', 'M', 'L', 'A')[[Math]::Min(3, [Math]::Max(0, $Level))]
}

function Get-XrMixerScale([int]$Level) {
    switch ($Level) { 1 { return 1.25 } 2 { return 1.5 } default { return 1.0 } }   # Auto Fit (3) is decided in Show-MixerPanel
}

# Width of the whole mixer panel at a scale (the same sums as Show-MixerPanel)
function Get-XrMixerPanelWidth([double]$Scale) {
    $margin = [int][Math]::Round(34 * $Scale) + [int][Math]::Round(8 * $Scale)
    return $margin + 9 * [int][Math]::Round(78 * $Scale) + [int][Math]::Round(100 * $Scale) + [int][Math]::Round(150 * $Scale) + [int][Math]::Round(8 * $Scale) + [int][Math]::Round(14 * $Scale)
}

# Auto Fit: the panel sits to the left of the main window, so take the largest size whose width fits in that space (S when none does)
function Get-XrMixerAutoFitScale([int]$MainLeft, $WorkArea, [int]$BaseHeight = 0) {
    $avail = $MainLeft - [int]$WorkArea.Left - 6
    foreach ($s in 1.5, 1.25, 1.0) {
        if ((Get-XrMixerPanelWidth $s) -le $avail -and ($BaseHeight -le 0 -or [int][Math]::Round($BaseHeight * $s) -le [int]$WorkArea.Height)) { return $s }
    }
    return 1.0
}

# A new size was chosen: show the letter at once, remember it, and rebuild the panel at that size (the same close and reopen the main
# app's S/M/L uses; the reopen flag keeps the panel marked as enabled while it is briefly closed).
function Set-XrMixerSizeLevel([int]$Level) {
    if ($Level -lt 0 -or $Level -gt 3) { return }
    $script:Cfg.XR.MixerSizeLevel = $Level
    try { Save-Settings | Out-Null } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Set-XrMixerSizeLevel #1' "Mixer: ignored error in Set-XrMixerSizeLevel #1 - $($_.Exception.Message)" 300 } }
    try { if ($script:_mixBtnSize -and -not $script:_mixBtnSize.IsDisposed) { $script:_mixBtnSize.Text = Get-XrMixerSizeLetter $Level } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Set-XrMixerSizeLevel #2' "Mixer: ignored error in Set-XrMixerSizeLevel #2 - $($_.Exception.Message)" 300 } }
    Log "Mixer size: $(Get-XrMixerSizeLetter $Level) selected"
    if ($script:_mixerPanel -and -not $script:_mixerPanel.IsDisposed) {
        try {
            $script:_mixerReopeningForScale = $true
            Hide-MixerPanel
            $script:_mixSizeReopenTimer = New-Object System.Windows.Forms.Timer
            $script:_mixSizeReopenTimer.Interval = 150
            $script:_mixSizeReopenTimer.Add_Tick({
                    $script:_mixSizeReopenTimer.Stop()
                    $script:_mixSizeReopenTimer.Dispose()
                    $script:_mixerReopeningForScale = $false
                    try { Show-MixerPanel } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Set-XrMixerSizeLevel (_mixSizeReopenTimer Tick) #1' "Mixer: ignored error in Set-XrMixerSizeLevel (_mixSizeReopenTimer Tick) #1 - $($_.Exception.Message)" 300 } }
                })
            $script:_mixSizeReopenTimer.Start()
        }
        catch { $script:_mixerReopeningForScale = $false }
    }
}

# The drop-down under the size button: Small / Medium / Large / Auto Fit. Opens when the mouse enters the button (or on a click) and
# closes when the mouse has been away from both the button and the menu for half a second.
function Show-XrMixerSizeMenu {
    $btn = $script:_mixBtnSize
    if (-not $btn -or $btn.IsDisposed) { return }
    if ($script:_mixSizeMenu -and -not $script:_mixSizeMenu.IsDisposed) {
        if ($script:_mixSizeMenu.Visible) { return }
        try { $script:_mixSizeMenu.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-XrMixerSizeMenu #1' "Mixer: ignored error in Show-XrMixerSizeMenu #1 - $($_.Exception.Message)" 300 } }
    }
    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    $names = @('Small', 'Medium', 'Large', 'Auto Fit')
    $cur = Get-XrMixerSizeLevel
    $backC = if ($script:_mixerDark) { [System.Drawing.Color]::FromArgb(45, 45, 58) } else { [System.Drawing.Color]::FromArgb(245, 245, 250) }
    $foreC = if ($script:_mixerDark) { [System.Drawing.Color]::FromArgb(230, 230, 230) } else { [System.Drawing.Color]::FromArgb(30, 30, 30) }
    $menu.BackColor = $backC; $menu.ForeColor = $foreC
    for ($i = 0; $i -lt 4; $i++) {
        $it = New-Object System.Windows.Forms.ToolStripMenuItem
        $it.Text = $names[$i]
        $it.Tag = $i
        $it.Checked = ($i -eq $cur)
        $it.BackColor = $backC; $it.ForeColor = $foreC
        $it.Add_Click({ param($mi, $ev) Set-XrMixerSizeLevel ([int]$mi.Tag) })
        [void]$menu.Items.Add($it)
    }
    $script:_mixSizeMenu = $menu
    $script:_mixSizeOutSince = $null
    if ($script:_mixSizeHoverTimer) { try { $script:_mixSizeHoverTimer.Stop(); $script:_mixSizeHoverTimer.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-XrMixerSizeMenu #2' "Mixer: ignored error in Show-XrMixerSizeMenu #2 - $($_.Exception.Message)" 300 } } }
    $script:_mixSizeHoverTimer = New-Object System.Windows.Forms.Timer
    $script:_mixSizeHoverTimer.Interval = 250
    $script:_mixSizeHoverTimer.Add_Tick({
            try {
                $m = $script:_mixSizeMenu; $b = $script:_mixBtnSize
                if (-not $m -or $m.IsDisposed -or -not $m.Visible -or -not $b -or $b.IsDisposed) { $script:_mixSizeHoverTimer.Stop(); return }
                $pos = [System.Windows.Forms.Cursor]::Position
                if ($b.RectangleToScreen($b.ClientRectangle).Contains($pos) -or $m.Bounds.Contains($pos)) { $script:_mixSizeOutSince = $null; return }
                if (-not $script:_mixSizeOutSince) { $script:_mixSizeOutSince = Get-Date; return }
                if (((Get-Date) - $script:_mixSizeOutSince).TotalMilliseconds -ge 500) { $script:_mixSizeHoverTimer.Stop(); $m.Close() }
            }
            catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-XrMixerSizeMenu (_mixSizeHoverTimer Tick) #1' "Mixer: ignored error in Show-XrMixerSizeMenu (_mixSizeHoverTimer Tick) #1 - $($_.Exception.Message)" 300 } }
        })
    $menu.Add_Closed({ try { $script:_mixSizeHoverTimer.Stop() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-XrMixerSizeMenu (menu Closed) #1' "Mixer: ignored error in Show-XrMixerSizeMenu (menu Closed) #1 - $($_.Exception.Message)" 300 } } })
    $menu.Show($btn, 0, $btn.Height)
    $script:_mixSizeHoverTimer.Start()
}

function Show-MixerPanel {
    # Bring to front if already open
    if ($script:_mixerPanel -and -not $script:_mixerPanel.IsDisposed) {
        try { $script:_mixerPanel.BringToFront(); $script:_mixerPanel.Activate() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel #1' "Mixer: ignored error in Show-MixerPanel #1 - $($_.Exception.Message)" 300 } }
        return
    }

    $noMixerIp = [string]::IsNullOrWhiteSpace([string]$script:Cfg.XR.MixerIP)
    if ($noMixerIp) {
        # Warn (once per session), but still open the panel so the user can see it; it does nothing until an IP is set.
        # Shown with its own topmost owner: owned by the hidden classic window it opened invisibly and froze the app.
        Log "Mixer Panel: no mixer IP set - opening the panel for show only (faders do nothing until the IP is set)"
        if (-not $script:_mixerNoIpWarned) {
            $script:_mixerNoIpWarned = $true
            [void](Show-AppMessageBox "No mixer IP is set yet, so the Mixer Panel will open for show only - the faders do nothing.`r`n`r`nSet the Mixer IP in Settings > XR Family Mixer control (type it or use Scan); the panel starts working by itself once the mixer answers." "XR Mixer Panel" ([System.Windows.Forms.MessageBoxButtons]::OK) ([System.Windows.Forms.MessageBoxIcon]::Warning))
        }
    }

    # Start XR meter receiver if not already running (needs a mixer IP)
    if (-not $script:XrMeterUdp -and -not $noMixerIp) {
        try {
            if (Start-XrMeterReceiver) {
                $script:XrMeterTimer.Start()
                Log "Mixer Panel: XR meter receiver started"
            }
        }
        catch { Log "Mixer Panel: Could not start meter receiver: $_" }
    }

    # ---- Layout constants (scaled by the XR mixer's own size level S / M / L / Auto Fit, see Get-XrMixerSizeLevel) ----
    $mixLevel = Get-XrMixerSizeLevel
    $sc = Get-XrMixerScale $mixLevel
    $script:_mixerOpenScale = $sc   # Capture scale at open time (used by ResizeEnd handler)
    $CH_W = [int][Math]::Round(78 * $sc)   # input channel strip width
    $MST_W = [int][Math]::Round(100 * $sc)   # master strip width
    $SNAP_W = [int][Math]::Round(150 * $sc)   # snapshot panel width
    $RULER_W = [int][Math]::Round(34 * $sc)   # dB scale ruler width
    $MARGIN = $RULER_W + [int][Math]::Round(8 * $sc)   # left margin includes ruler
    $mainFormH = try { [int]$script:form.Height } catch { 750 }
    $mainLeft = try { [int]$script:form.Left } catch { 400 }
    $mainTop = try { [int]$script:form.Top } catch { 100 }
    # With the new UI the classic form is hidden, so follow the visible WPF window's real on-screen bounds instead
    # (the hidden form's height only matches it by chance and differs between script and installed runs).
    $shellScreenRef = $null
    # The main window's height at 100% (S): the mixer's own height is this value times the mixer's scale, so it grows with its width
    $mainScaleNow = try { [Math]::Max(1.0, [double]$script:_currentUIScale) } catch { 1.0 }
    $mainBaseH = 0
    try {
        $sw = $script:_wpfShellWindow
        if ($script:NewUiPrimary -and $sw -and $sw.IsVisible) {
            $sd = [double](Get-DpiScaleFactor)
            $src = [System.Windows.PresentationSource]::FromVisual($sw)
            if ($src -and $src.CompositionTarget) { $sd = [double]$src.CompositionTarget.TransformToDevice.M22 }
            if ($script:_wpfShellBase) { $mainBaseH = [int][Math]::Round(([double]$script:_wpfShellBase.ChromeH + [double]$script:_wpfShellBase.ContentH) * $sd) }
            $mainFormH = [int][Math]::Round($sw.ActualHeight * $sd)
            $mainLeft = [int][Math]::Round($sw.Left * $sd)
            $mainTop = [int][Math]::Round($sw.Top * $sd)
            $shellScreenRef = New-Object System.Drawing.Point ($mainLeft + 10), ($mainTop + 10)
        }
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel #2' "Mixer: ignored error in Show-MixerPanel #2 - $($_.Exception.Message)" 300 } }
    if ($mainBaseH -le 0) { $mainBaseH = [int][Math]::Round($mainFormH / $mainScaleNow) }
    $fitArea = try {
        if ($shellScreenRef) { [System.Windows.Forms.Screen]::FromPoint($shellScreenRef).WorkingArea }
        else { [System.Windows.Forms.Screen]::FromHandle($script:form.Handle).WorkingArea }
    }
    catch { [System.Drawing.Rectangle]::new(0, 0, 1920, 1080) }
    # Auto Fit only picks one of the fixed sizes (S / M / L): the largest that fits to the left of the main window and on the screen height
    if ($mixLevel -eq 3) {
        $sc = Get-XrMixerAutoFitScale $mainLeft $fitArea $mainBaseH
        $script:_mixerOpenScale = $sc
        $CH_W = [int][Math]::Round(78 * $sc)
        $MST_W = [int][Math]::Round(100 * $sc)
        $SNAP_W = [int][Math]::Round(150 * $sc)
        $RULER_W = [int][Math]::Round(34 * $sc)
        $MARGIN = $RULER_W + [int][Math]::Round(8 * $sc)
    }
    # Height = main window height at 100% x the mixer's own scale (equal to the main window's height when both use the same size);
    # never taller than the screen's work area
    $FRM_H = if ([Math]::Abs($sc - $mainScaleNow) -lt 0.001) { $mainFormH } else { [int][Math]::Round($mainBaseH * $sc) }
    if ($FRM_H -gt $fitArea.Height) { Log "Mixer size: height $FRM_H px is more than the screen work area ($($fitArea.Height) px), limited"; $FRM_H = $fitArea.Height }
    # Tells Sync-MixerToShell to keep this height instead of copying the main window's (0 = same size as the main window)
    $script:_mixerOwnH = if ([Math]::Abs($sc - $mainScaleNow) -lt 0.001) { 0 } else { $FRM_H }
    # Reset any stale saved base so it doesn't override on future opens
    $script:Cfg.XR.MixerPanelBaseH = 0
    $STRIP_H = [Math]::Max([int][Math]::Round(320 * $sc), $FRM_H - [int][Math]::Round(56 * $sc))
    $FRM_W = $MARGIN + 9 * $CH_W + $MST_W + $SNAP_W + [int][Math]::Round(8 * $sc) + [int][Math]::Round(14 * $sc)
    Log "Mixer size: opening at $(Get-XrMixerSizeLetter $mixLevel) scale $sc ; panel $FRM_W x $FRM_H (main window scale $mainScaleNow, height $mainFormH, 100% height $mainBaseH, own height $($script:_mixerOwnH))"

    $MTR_W = [int][Math]::Round(18 * $sc)   # meter bar width
    $BTN_H = [int][Math]::Round(24 * $sc)   # height of per-channel action buttons
    $FADER_TOP = [int][Math]::Round(70 * $sc)   # y where fader starts
    $FADER_H = [Math]::Max([int][Math]::Round(80 * $sc), $STRIP_H - $FADER_TOP - [int][Math]::Round(84 * $sc))

    # Save layout for scroll-handler use (script scope so closures can read them)
    $script:_mpFaderTop = $FADER_TOP
    $script:_mpFaderH = $FADER_H

    # ---- Create form ----
    # Follow the main app's light/dark theme; re-applied live by Set-ThemeFromCfg while open
    $script:_mixerDark = ([string]$script:Cfg.UI.Theme -eq 'Dark')
    $mixerTheme = if ($script:_mixerDark) { $DarkTheme } else { $LightTheme }

    $frmM = New-Object System.Windows.Forms.Form
    $frmM.Text = "XR Mixer Panel"
    $frmM.Font = New-Object System.Drawing.Font('Segoe UI', [float](9.0 * $sc))
    $frmM.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::SizableToolWindow
    $frmM.ControlBox = $false   # hides the X button; close only via main app
    # Enable double buffering on the mixer form to eliminate flicker during repaints
    try {
        $frmM.GetType().GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'NonPublic,Instance').SetValue($frmM, $true)
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel #3' "Mixer: ignored error in Show-MixerPanel #3 - $($_.Exception.Message)" 300 } }
    $frmM.Size = [System.Drawing.Size]::new($FRM_W, $FRM_H)
    $frmM.MinimumSize = [System.Drawing.Size]::new([int][Math]::Round(640 * $sc), [int][Math]::Round(400 * $sc))
    $frmM.ShowInTaskbar = $false
    $frmM.BackColor = $mixerTheme.Back
    $frmM.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual

    # Compute position BEFORE Show() so WinForms honours Manual StartPosition
    $workArea = try {
        if ($shellScreenRef) { [System.Windows.Forms.Screen]::FromPoint($shellScreenRef).WorkingArea }
        else { [System.Windows.Forms.Screen]::FromHandle($script:form.Handle).WorkingArea }
    }
    catch { [System.Drawing.Rectangle]::new(0, 0, 1920, 1080) }
    $panelX = [Math]::Max($workArea.Left, $mainLeft - $FRM_W - 6)
    $panelY = [Math]::Max($workArea.Top, [Math]::Min($mainTop, $workArea.Bottom - $FRM_H))
    $frmM.Location = [System.Drawing.Point]::new($panelX, $panelY)

    $script:_mixerPanel = $frmM
    $script:_mixerMeterPanels = New-Object object[] 10
    $script:_mixerFaderBars = New-Object object[] 10
    $script:_mixerLevelLabels = New-Object object[] 10
    $script:_mixerFaderLabels = New-Object object[] 10
    $script:_meterPeakDB = [double[]](@(-90.0) * 10)   # peak-hold per strip, reset on open
    $script:_meterRmsLin = [double[]](@(0.0) * 10)     # RMS EMA (linear power), reset on open

    # Cached meter brushes (fixed colors) — reused across all Paint ticks to avoid a GDI leak
    # from allocating new SolidBrush objects on every ~100ms repaint of every strip
    if ($script:_meterBrushes) { foreach ($mb in $script:_meterBrushes.Values) { try { $mb.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel #4' "Mixer: ignored error in Show-MixerPanel #4 - $($_.Exception.Message)" 300 } } } }
    $script:_meterBrushes = @{
        BgBlack   = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(12, 12, 12))
        BgRed     = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(63, 17, 17))
        BgYellow  = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(57, 55, 9))
        BgGreen   = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(11, 55, 20))
        BarRed    = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(210, 40, 40))
        BarYellow = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(220, 200, 0))
        BarGreen  = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(0, 200, 80))
    }

    # ---- Resolve labels from config ----
    $chLabels = @("Ch 1", "Ch 2", "Ch 3", "Ch 4", "Ch 5", "Ch 6", "Ch 7", "Ch 8", "Ch 9")
    if ($script:Cfg.XR.MixerChannelLabels -and $script:Cfg.XR.MixerChannelLabels.Count -ge 9) {
        for ($ci = 0; $ci -lt 9; $ci++) { $chLabels[$ci] = [string]$script:Cfg.XR.MixerChannelLabels[$ci] }
    }
    $masterLabel = if ($script:Cfg.XR.MixerMasterLabel) { [string]$script:Cfg.XR.MixerMasterLabel } else { "Master" }

    $snapLabels = @("", "", "", "", "", "", "", "")
    $snapNums = @(1, 2, 3, 4, 5, 6, 7, 8)
    $snapColors = @("", "", "", "", "", "", "", "")
    if ($script:Cfg.XR.MixerSnapLabels -and $script:Cfg.XR.MixerSnapLabels.Count -gt 0) {
        $cntSL = [Math]::Min(8, $script:Cfg.XR.MixerSnapLabels.Count)
        for ($ci = 0; $ci -lt $cntSL; $ci++) { $snapLabels[$ci] = [string]$script:Cfg.XR.MixerSnapLabels[$ci] }
    }
    if ($script:Cfg.XR.MixerSnapNumbers -and $script:Cfg.XR.MixerSnapNumbers.Count -gt 0) {
        $cntSN = [Math]::Min(8, $script:Cfg.XR.MixerSnapNumbers.Count)
        for ($ci = 0; $ci -lt $cntSN; $ci++) { $snapNums[$ci] = [int]$script:Cfg.XR.MixerSnapNumbers[$ci] }
    }
    if ($script:Cfg.XR.MixerSnapColors -and $script:Cfg.XR.MixerSnapColors.Count -gt 0) {
        $cntSC = [Math]::Min(8, $script:Cfg.XR.MixerSnapColors.Count)
        for ($ci = 0; $ci -lt $cntSC; $ci++) { $snapColors[$ci] = [string]$script:Cfg.XR.MixerSnapColors[$ci] }
    }

    # ---- Strip role color + mute button references (for pair-connector ovals) ----
    $script:_stripRoleColors = @{}
    $script:_mixerMuteButtons = New-Object object[] 10
    $script:_mixerOnBtns = New-Object object[] 10
    $script:_masterFaderLocked = $true   # Master fader locked by default
    $script:_mixerStripPanels = @()   # Strip background Panels - re-themed live, unlike name tags/meters

    # ---- Build 9 input channel strips + 1 master strip ----
    for ($i = 0; $i -lt 10; $i++) {
        $isM = ($i -eq 9)
        $ch = $i + 1   # OSC channel 1-9; 10 = master placeholder
        $sw = if ($isM) { $MST_W } else { $CH_W }
        $sx = if ($isM) { $MARGIN + 9 * $CH_W } else { $MARGIN + $i * $CH_W }

        # Divider line before master
        if ($isM) {
            $div = New-Object System.Windows.Forms.Label
            $div.Location = [System.Drawing.Point]::new(($sx - 2), 2)
            $div.Size = [System.Drawing.Size]::new(2, $STRIP_H + 10)
            $div.BackColor = [System.Drawing.Color]::FromArgb(90, 90, 90)
            $frmM.Controls.Add($div)
        }

        # Strip background panel
        $pSt = New-Object System.Windows.Forms.Panel
        $pSt.Location = [System.Drawing.Point]::new($sx, 4)
        $pSt.Size = [System.Drawing.Size]::new($sw, $STRIP_H)
        $pSt.BackColor = if ($script:_mixerDark) {
            if ($isM) { [System.Drawing.Color]::FromArgb(38, 38, 52) } else { [System.Drawing.Color]::FromArgb(42, 42, 42) }
        }
        else {
            if ($isM) { [System.Drawing.Color]::FromArgb(210, 210, 226) } else { [System.Drawing.Color]::FromArgb(222, 222, 222) }
        }
        $pSt.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
        $pSt.Tag = if ($isM) { 'master' } else { 'strip' }
        $frmM.Controls.Add($pSt)
        $script:_mixerStripPanels += $pSt

        # Channel label (TextBox — read-only by default; right-click to edit)
        $tbL = New-Object System.Windows.Forms.TextBox
        $tbL.Text = if ($isM) { $masterLabel } else { $chLabels[$i] }
        $tbL.Size = [System.Drawing.Size]::new(($sw - 6), 20)
        $tbL.Location = [System.Drawing.Point]::new(3, 4)
        $tbL.BorderStyle = [System.Windows.Forms.BorderStyle]::None
        $tbL.BackColor = [System.Drawing.Color]::FromArgb(55, 55, 68)
        $tbL.ForeColor = if ($isM) { [System.Drawing.Color]::LightYellow } else { [System.Drawing.Color]::White }
        $tbL.Font = New-Object System.Drawing.Font("Segoe UI", 7.5, [System.Drawing.FontStyle]::Bold)
        $tbL.TextAlign = [System.Windows.Forms.HorizontalAlignment]::Center
        $tbL.ReadOnly = $true      # locked until right-click
        $tbL.TabStop = $false      # don't receive focus via Tab or on form open
        $tbL.Cursor = [System.Windows.Forms.Cursors]::Default
        $tbL.Tag = $i
        # Right-click: unlock for editing
        $tbL.Add_MouseDown({
                param($s, $e)
                if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Right) {
                    $s.ReadOnly = $false
                    $s.Cursor = [System.Windows.Forms.Cursors]::IBeam
                    $s.BackColor = [System.Drawing.Color]::FromArgb(75, 75, 95)
                    $s.Focus() | Out-Null
                    $s.SelectAll()
                }
            })
        $tbL.Add_LostFocus({
                param($s, $e)
                # Save if we were in edit mode
                if (-not $s.ReadOnly) {
                    $ii = [int]$s.Tag
                    if ($ii -lt 9) {
                        $arr = $script:Cfg.XR.MixerChannelLabels
                        if (-not $arr -or $arr.Count -lt 9) { $arr = "Ch 1", "Ch 2", "Ch 3", "Ch 4", "Ch 5", "Ch 6", "Ch 7", "Ch 8", "Ch 9" }
                        $arr[$ii] = $s.Text
                        $script:Cfg.XR.MixerChannelLabels = $arr
                    }
                    else { $script:Cfg.XR.MixerMasterLabel = $s.Text }
                    try { Save-Settings | Out-Null } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (tbL LostFocus) #1' "Mixer: ignored error in Show-MixerPanel (tbL LostFocus) #1 - $($_.Exception.Message)" 300 } }
                }
                # Restore locked appearance
                $s.ReadOnly = $true
                $s.Cursor = [System.Windows.Forms.Cursors]::Default
                $s.BackColor = [System.Drawing.Color]::FromArgb(55, 55, 68)
            })
        $pSt.Controls.Add($tbL)

        # Meter level label (dBFS reading)
        $lblLvl = New-Object System.Windows.Forms.Label
        $lblLvl.Text = if ($isM) { "L/R" } else { "-∞" }
        $lblLvl.Size = [System.Drawing.Size]::new(($sw - 6), 16)
        $lblLvl.Location = [System.Drawing.Point]::new(3, 26)
        $lblLvl.ForeColor = [System.Drawing.Color]::FromArgb(160, 230, 160)
        $lblLvl.BackColor = [System.Drawing.Color]::Transparent
        $lblLvl.Font = New-Object System.Drawing.Font("Consolas", 7)
        $lblLvl.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
        $pSt.Controls.Add($lblLvl)
        $lblLvl.Visible = [bool]$script:Cfg.XR.ShowLevelLabels
        $script:_mixerLevelLabels[$i] = $lblLvl

        # Role label above fader (right-click to edit text + color)
        $roleLabel = New-Object System.Windows.Forms.Label
        $roleLabel.Size = [System.Drawing.Size]::new(($sw - 6), $BTN_H)
        $roleLabel.Location = [System.Drawing.Point]::new(3, 44)
        $roleLabel.BorderStyle = [System.Windows.Forms.BorderStyle]::None
        $roleLabel.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
        $roleLabel.Font = New-Object System.Drawing.Font("Segoe UI", 7.5, [System.Drawing.FontStyle]::Bold)
        $roleLabel.Cursor = [System.Windows.Forms.Cursors]::Hand
        $roleLabel.Tag = $i   # strip index
        # Load saved label + color
        $savedRoleText = ""
        $savedRoleColor = ""
        if ($script:Cfg.XR.MixerRoleLabels -and $script:Cfg.XR.MixerRoleLabels.Count -gt $i) { $savedRoleText = [string]$script:Cfg.XR.MixerRoleLabels[$i] }
        if ($script:Cfg.XR.MixerRoleColors -and $script:Cfg.XR.MixerRoleColors.Count -gt $i) { $savedRoleColor = [string]$script:Cfg.XR.MixerRoleColors[$i] }
        $roleLabel.Text = $savedRoleText
        # Apply saved color
        $script:_roleLabelColors = if (-not $script:_roleLabelColors) { @{} } else { $script:_roleLabelColors }
        $colorMap = @{
            "Red"     = [System.Drawing.Color]::FromArgb(160, 40, 40)
            "Blue"    = [System.Drawing.Color]::FromArgb(30, 80, 180)
            "Green"   = [System.Drawing.Color]::FromArgb(30, 140, 50)
            "Yellow"  = [System.Drawing.Color]::FromArgb(180, 160, 0)
            "Magenta" = [System.Drawing.Color]::FromArgb(160, 40, 160)
            "Cyan"    = [System.Drawing.Color]::FromArgb(0, 150, 170)
            "White"   = [System.Drawing.Color]::FromArgb(200, 200, 200)
        }
        if ($savedRoleColor -and $colorMap.Contains($savedRoleColor)) {
            $roleLabel.BackColor = $colorMap[$savedRoleColor]
            $roleLabel.ForeColor = if ($savedRoleColor -eq "Yellow" -or $savedRoleColor -eq "White") { [System.Drawing.Color]::Black } else { [System.Drawing.Color]::White }
        }
        else {
            $roleLabel.BackColor = [System.Drawing.Color]::FromArgb(45, 45, 58)
            $roleLabel.ForeColor = [System.Drawing.Color]::FromArgb(210, 210, 210)
        }
        # Right-click: flash + show edit context menu
        $roleLabel.Add_MouseDown({
                param($rlSender, $rlEvt)
                if ($rlEvt.Button -ne [System.Windows.Forms.MouseButtons]::Right) { return }
                $rlIdx = [int]$rlSender.Tag
                $script:_rlEditCtrl = $rlSender
                $script:_rlEditIdx = $rlIdx
                # Flash: toggle bright white 3 times
                $script:_rlFlashOrigBack = $rlSender.BackColor
                $script:_rlFlashOrigFore = $rlSender.ForeColor
                $flashTimer = New-Object System.Windows.Forms.Timer
                $flashTimer.Interval = 80
                $script:_rlFlashCount = 0
                $flashTimer.Add_Tick({
                        $script:_rlFlashCount++
                        if ($script:_rlFlashCount % 2 -eq 1) {
                            $script:_rlEditCtrl.BackColor = [System.Drawing.Color]::White
                            $script:_rlEditCtrl.ForeColor = [System.Drawing.Color]::Black
                        }
                        else {
                            $script:_rlEditCtrl.BackColor = $script:_rlFlashOrigBack
                            $script:_rlEditCtrl.ForeColor = $script:_rlFlashOrigFore
                        }
                        if ($script:_rlFlashCount -ge 6) { $this.Stop(); $this.Dispose() }
                    })
                $flashTimer.Start()
                # Show inline edit panel (label + color in one session, like snapshot edit)
                if ($script:_roleLabelEditPnl -and -not $script:_roleLabelEditPnl.IsDisposed) {
                    $curTxt = $rlSender.Text
                    if ([string]::IsNullOrWhiteSpace($curTxt)) { $curTxt = "Label" }
                    $script:_rlEditTB.Text = $curTxt
                    $rlCurColor = ""
                    if ($script:Cfg.XR.MixerRoleColors -and $script:Cfg.XR.MixerRoleColors.Count -gt $rlIdx) {
                        $rlCurColor = [string]$script:Cfg.XR.MixerRoleColors[$rlIdx]
                    }
                    $script:_roleLabelEditPnl.Tag = @{ ActiveIdx = $rlIdx; SelectedColor = $rlCurColor }
                    # Highlight matching color swatch
                    foreach ($rlSw in $script:_roleLabelEditPnl.Controls) {
                        if ($rlSw -is [System.Windows.Forms.Panel] -and $rlSw.Tag -is [string]) {
                            $rlSw.BorderStyle = if ([string]$rlSw.Tag -eq $rlCurColor) {
                                [System.Windows.Forms.BorderStyle]::Fixed3D
                            }
                            else { [System.Windows.Forms.BorderStyle]::FixedSingle }
                        }
                    }
                    # Position panel below the clicked label, clamped to mixer form
                    $ptScr = $rlSender.PointToScreen([System.Drawing.Point]::new(0, 0))
                    $ptCli = $script:_mixerPanel.PointToClient($ptScr)
                    $rlPx = $ptCli.X
                    $rlPy = $ptCli.Y + $rlSender.Height + 2
                    if (($rlPx + $script:_roleLabelEditPnl.Width) -gt ($script:_mixerPanel.ClientSize.Width - 4)) {
                        $rlPx = $script:_mixerPanel.ClientSize.Width - $script:_roleLabelEditPnl.Width - 4
                    }
                    if (($rlPy + $script:_roleLabelEditPnl.Height) -gt ($script:_mixerPanel.ClientSize.Height - 4)) {
                        $rlPy = $ptCli.Y - $script:_roleLabelEditPnl.Height - 2
                    }
                    if ($rlPx -lt 0) { $rlPx = 0 }
                    if ($rlPy -lt 0) { $rlPy = 0 }
                    $script:_roleLabelEditPnl.Location = [System.Drawing.Point]::new($rlPx, $rlPy)
                    $script:_roleLabelEditPnl.BringToFront()
                    $script:_roleLabelEditPnl.Visible = $true
                    $script:_rlEditTB.Focus()
                    $script:_rlEditTB.SelectAll()
                }
            })
        $pSt.Controls.Add($roleLabel)
        $roleLabel.Add_Paint({
                param($bSr, $pe)
                $g = $pe.Graphics
                $rc = $bSr.ClientRectangle
                if ($rc.Width -le 0 -or $rc.Height -le 0) { return }
                $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
                $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
                $base = $bSr.BackColor
                $topC = [System.Drawing.Color]::FromArgb(
                    [Math]::Min(255, $base.R + 70), [Math]::Min(255, $base.G + 70), [Math]::Min(255, $base.B + 70))
                $botC = [System.Drawing.Color]::FromArgb(
                    [Math]::Max(0, $base.R - 35), [Math]::Max(0, $base.G - 35), [Math]::Max(0, $base.B - 35))
                $lgb = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
                    $rc, $topC, $botC, [System.Drawing.Drawing2D.LinearGradientMode]::Vertical)
                $g.FillRectangle($lgb, $rc); $lgb.Dispose()
                $sH = [Math]::Max(1, [Math]::Min($rc.Height - 1, [int]($rc.Height * 0.42)))
                $sR = [System.Drawing.Rectangle]::new(0, 0, $rc.Width, $sH)
                $shin = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
                    $sR,
                    [System.Drawing.Color]::FromArgb(80, 255, 255, 255),
                    [System.Drawing.Color]::FromArgb(0, 255, 255, 255),
                    [System.Drawing.Drawing2D.LinearGradientMode]::Vertical)
                $g.FillRectangle($shin, $sR); $shin.Dispose()
                $pen2 = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(50, 50, 50), 1)
                $g.DrawRectangle($pen2, 0, 0, $rc.Width - 1, $rc.Height - 1); $pen2.Dispose()
                $sf2 = New-Object System.Drawing.StringFormat
                $sf2.Alignment = [System.Drawing.StringAlignment]::Center
                $sf2.LineAlignment = [System.Drawing.StringAlignment]::Center
                $sb3 = New-Object System.Drawing.SolidBrush($bSr.ForeColor)
                $g.DrawString($bSr.Text, $bSr.Font, $sb3,
                    [System.Drawing.RectangleF]::new(0, 0, $rc.Width, $rc.Height), $sf2)
                $sb3.Dispose(); $sf2.Dispose()
            })

        # Fader position label (below fader)
        $lblFdr = New-Object System.Windows.Forms.Label
        # Fall back to 0.0 (fader bottom = -inf) when offline — never show 0 dB while disconnected
        $initLinear = if (-not $isM) { try { [double](Read-XrFaderPosition $ch) } catch { 0.0 } } else { 0.0 }
        $initDB = try { [double](ConvertTo-Decibels $initLinear) } catch { 0.0 }
        $lblFdr.Text = if ($initLinear -lt 0.001) { "-inf" } else { ("{0:F1}" -f $initDB) + "dB" }
        $lblFdr.Size = [System.Drawing.Size]::new(($sw - 6), 16)
        $lblFdr.Location = [System.Drawing.Point]::new(3, ($FADER_TOP + $FADER_H + $BTN_H * 2 + 8))
        $lblFdr.ForeColor = [System.Drawing.Color]::FromArgb(200, 200, 200)
        $lblFdr.BackColor = [System.Drawing.Color]::Transparent
        $lblFdr.Font = New-Object System.Drawing.Font("Consolas", 7)
        $lblFdr.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
        $pSt.Controls.Add($lblFdr)
        $script:_mixerFaderLabels[$i] = $lblFdr

        # Meter panel (left portion of fader area)
        $mW2 = if ($isM) { ($MTR_W * 2 + 2) } else { $MTR_W }
        $pM = New-Object System.Windows.Forms.Panel
        $pM.Location = [System.Drawing.Point]::new(3, $FADER_TOP)
        $pM.Size = [System.Drawing.Size]::new($mW2, $FADER_H)
        $pM.BackColor = [System.Drawing.Color]::FromArgb(12, 12, 12)
        $pM.Tag = $i
        Enable-OwnerDrawDoubleBuffer $pM
        $pM.Add_Paint({
                param($s2, $e2)
                $ii2 = [int]$s2.Tag
                $isM2 = ($ii2 -eq 9)
                $g2 = $e2.Graphics
                # Dimmed zone background: near-black (>+8), red (+8..-7), yellow (-7..-18), green (below -18)
                $g2.Clear([System.Drawing.Color]::FromArgb(12, 12, 12))
                $_bgH = $s2.Height; $_bgW = $s2.Width
                $_bgTopPad = 0                              # no gap — red zone starts at top of panel
                $_bgBlkY = [int]($_bgH * 0.05)             # +8 dB boundary
                $_bgRedY = [int]($_bgH * 0.355)            # -7 dB boundary
                $_bgYelY = [int]($_bgH * 0.52)             # -18 dB boundary
                $g2.FillRectangle($script:_meterBrushes.BgBlack, 0, $_bgTopPad, $_bgW, ([Math]::Max(0, $_bgBlkY - $_bgTopPad)))
                $g2.FillRectangle($script:_meterBrushes.BgRed, 0, $_bgBlkY, $_bgW, ([Math]::Max(0, $_bgRedY - $_bgBlkY)))
                $g2.FillRectangle($script:_meterBrushes.BgYellow, 0, $_bgRedY, $_bgW, ([Math]::Max(0, $_bgYelY - $_bgRedY)))
                $g2.FillRectangle($script:_meterBrushes.BgGreen, 0, $_bgYelY, $_bgW, ($_bgH - $_bgYelY))

                # Shared helper: draw a single vertical bar given dBFS value
                # Scale matches ruler: +10 dB at top, -70 dB at bottom (80 dB span)
                $drawBar = {
                    param([System.Drawing.Graphics]$gx, [double]$dBFS, [int]$xOff, [int]$barW, [int]$barH)
                    # dBFS is already calibrated (+15 applied at source in XrMeterLevels)
                    $dB = [Math]::Min(10.0, $dBFS)
                    # Two-segment linear scale: top 25% = +10..0 dB, bottom 75% = 0..-50 dB
                    # 0 dB sits at exactly 25% from top — same as fader unity mark
                    $pct = if ($dB -ge 10.0) { 1.0 } elseif ($dB -gt 0.0) { 0.75 + ($dB / 10.0) * 0.25 } elseif ($dB -gt -50.0) { 0.75 * (1.0 + $dB / 50.0) } else { 0.0 }
                    $fillH = [int]($pct * $barH)
                    if ($fillH -le 0) { return }
                    $fillY = $barH - $fillH
                    # Thresholds (display dB): near-black >+8, red >-7, yellow >-18, green otherwise
                    $blkY = [int]($barH * 0.05)     # 1.0 - (0.75 + (8/10)*0.25)  = 0.05
                    $redY = [int]($barH * 0.355)    # 1.0 - 0.75*(1 - 7/50)       = 0.355
                    $yelY = [int]($barH * 0.52)     # 1.0 - 0.75*(1 - 18/50)      = 0.52
                    $dy = $fillY
                    if ($dy -lt $blkY) {
                        $hh = [Math]::Min($blkY, $barH) - $dy
                        $gx.FillRectangle($script:_meterBrushes.BgBlack, $xOff, $dy, $barW, $hh)
                        $dy = $blkY
                    }
                    if ($dy -lt $redY) {
                        $hh = [Math]::Min($redY, $barH) - $dy
                        $gx.FillRectangle($script:_meterBrushes.BarRed, $xOff, $dy, $barW, $hh)
                        $dy = $redY
                    }
                    if ($dy -lt $yelY) {
                        $hh = [Math]::Min($yelY, $barH) - $dy
                        $gx.FillRectangle($script:_meterBrushes.BarYellow, $xOff, $dy, $barW, $hh)
                        $dy = $yelY
                    }
                    if ($dy -lt $barH) {
                        $gx.FillRectangle($script:_meterBrushes.BarGreen, $xOff, $dy, $barW, ($barH - $dy))
                    }
                }

                if (-not $isM2) {
                    $dBFS2 = try { [double](Get-XrMeterLevel ($ii2 + 1)) } catch { -90.0 }
                    # Update peak hold — reset when signal drops below -50 dB (silence)
                    if ($dBFS2 -le -50.0) { $script:_meterPeakDB[$ii2] = -90.0 }
                    elseif ($dBFS2 -gt $script:_meterPeakDB[$ii2]) { $script:_meterPeakDB[$ii2] = $dBFS2 }
                    # Update RMS EMA (α=0.93 → ~1.4 s time constant at 100 ms ticks)
                    $script:_meterRmsLin[$ii2] = 0.93 * $script:_meterRmsLin[$ii2] + 0.07 * [Math]::Pow(10.0, $dBFS2 / 10.0)
                    & $drawBar $g2 $dBFS2 0 $s2.Width $s2.Height
                    # Draw RMS line — thin white, slower-moving perceived loudness indicator
                    $rmsDB2 = 10.0 * [Math]::Log10([Math]::Max(1e-12, $script:_meterRmsLin[$ii2]))
                    if ($rmsDB2 -gt -89.0) {
                        $rmsC2 = [Math]::Min(10.0, $rmsDB2)
                        $rmsPct2 = if ($rmsC2 -ge 10.0) { 1.0 } elseif ($rmsC2 -gt 0.0) { 0.75 + ($rmsC2 / 10.0) * 0.25 } elseif ($rmsC2 -gt -50.0) { 0.75 * (1.0 + $rmsC2 / 50.0) } else { 0.0 }
                        $rmsY2 = [Math]::Max(0, [Math]::Min($s2.Height - 1, $s2.Height - [int](($rmsPct2 - 0.10) * $s2.Height)))
                        $rmsPen2 = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(18, 18, 18), 2)
                        $g2.DrawLine($rmsPen2, 0, $rmsY2, $s2.Width - 1, $rmsY2)
                        $rmsPen2.Dispose()
                    }
                    # Draw peak-hold line (color matches bar: near-black >+8, red >-7, yellow >-18, green otherwise)
                    $pkDB2 = $script:_meterPeakDB[$ii2]
                    if ($pkDB2 -gt -89.0) {
                        $pkDB2c = [Math]::Min(10.0, $pkDB2)
                        $pkPct2 = if ($pkDB2c -ge 10.0) { 1.0 } elseif ($pkDB2c -gt 0.0) { 0.75 + ($pkDB2c / 10.0) * 0.25 } elseif ($pkDB2c -gt -50.0) { 0.75 * (1.0 + $pkDB2c / 50.0) } else { 0.0 }
                        $pkY2 = [Math]::Max(0, [Math]::Min($s2.Height - 2, $s2.Height - [int]($pkPct2 * $s2.Height)))
                        $pkCol2 = if ($pkDB2 -gt 8.0) { [System.Drawing.Color]::FromArgb(12, 12, 12) } elseif ($pkDB2 -gt -7.0) { [System.Drawing.Color]::FromArgb(210, 40, 40) } elseif ($pkDB2 -gt -18.0) { [System.Drawing.Color]::FromArgb(220, 200, 0) } else { [System.Drawing.Color]::FromArgb(0, 200, 80) }
                        $pkPen2 = New-Object System.Drawing.Pen($pkCol2, 2)
                        $g2.DrawLine($pkPen2, 0, $pkY2, $s2.Width - 1, $pkY2)
                        $pkPen2.Dispose()
                    }
                }
                else {
                    # Master: two side-by-side bars showing peak across all 9 input channels
                    # /meters/2 index 0+1 are CH1/CH2 post-fader, NOT the main LR bus,
                    # so we compute the true peak from all channels already tracked.
                    $hw = [int](($s2.Width - 2) / 2)
                    $masterPeak = -90.0
                    for ($cm = 1; $cm -le 9; $cm++) {
                        $cv = try { [double](Get-XrMeterLevel $cm) } catch { -90.0 }
                        if ($cv -gt $masterPeak) { $masterPeak = $cv }
                    }
                    # Update master peak hold — reset when all channels drop below -50 dB
                    if ($masterPeak -le -50.0) { $script:_meterPeakDB[9] = -90.0 }
                    elseif ($masterPeak -gt $script:_meterPeakDB[9]) { $script:_meterPeakDB[9] = $masterPeak }
                    # Update master RMS EMA
                    $script:_meterRmsLin[9] = 0.93 * $script:_meterRmsLin[9] + 0.07 * [Math]::Pow(10.0, $masterPeak / 10.0)
                    & $drawBar $g2 $masterPeak 0         $hw $s2.Height
                    & $drawBar $g2 $masterPeak ($hw + 2) $hw $s2.Height
                    # Draw master RMS line
                    $rmsDBM = 10.0 * [Math]::Log10([Math]::Max(1e-12, $script:_meterRmsLin[9]))
                    if ($rmsDBM -gt -89.0) {
                        $rmsMc = [Math]::Min(10.0, $rmsDBM)
                        $rmsMpct = if ($rmsMc -ge 10.0) { 1.0 } elseif ($rmsMc -gt 0.0) { 0.75 + ($rmsMc / 10.0) * 0.25 } elseif ($rmsMc -gt -50.0) { 0.75 * (1.0 + $rmsMc / 50.0) } else { 0.0 }
                        $rmsMy = [Math]::Max(0, [Math]::Min($s2.Height - 1, $s2.Height - [int](($rmsMpct - 0.10) * $s2.Height)))
                        $rmsMpen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(18, 18, 18), 2)
                        $g2.DrawLine($rmsMpen, 0, $rmsMy, $s2.Width - 1, $rmsMy)
                        $rmsMpen.Dispose()
                    }
                    # Draw master peak-hold line (color: near-black >+8, red >-7, yellow >-18, green otherwise)
                    $pkM = $script:_meterPeakDB[9]
                    if ($pkM -gt -89.0) {
                        $pkMc = [Math]::Min(10.0, $pkM)
                        $pkMpct = if ($pkMc -ge 10.0) { 1.0 } elseif ($pkMc -gt 0.0) { 0.75 + ($pkMc / 10.0) * 0.25 } elseif ($pkMc -gt -50.0) { 0.75 * (1.0 + $pkMc / 50.0) } else { 0.0 }
                        $pkMy = [Math]::Max(0, [Math]::Min($s2.Height - 2, $s2.Height - [int]($pkMpct * $s2.Height)))
                        $pkColM = if ($pkM -gt 8.0) { [System.Drawing.Color]::FromArgb(12, 12, 12) } elseif ($pkM -gt -7.0) { [System.Drawing.Color]::FromArgb(210, 40, 40) } elseif ($pkM -gt -18.0) { [System.Drawing.Color]::FromArgb(220, 200, 0) } else { [System.Drawing.Color]::FromArgb(0, 200, 80) }
                        $pkPenM = New-Object System.Drawing.Pen($pkColM, 2)
                        $g2.DrawLine($pkPenM, 0, $pkMy, $s2.Width - 1, $pkMy)
                        $pkPenM.Dispose()
                    }
                }
            })
        $pSt.Controls.Add($pM)
        $script:_mixerMeterPanels[$i] = $pM

        # Custom rectangular fader Panel (owner-drawn, replaces TrackBar)
        $fbX = $mW2 + 5
        $fbW = [Math]::Max(22, $sw - $fbX - 2)
        # Handle color: use role label color if set, otherwise default blue
        $fdrHandleColor = [System.Drawing.Color]::FromArgb(30, 100, 200)
        if ($savedRoleColor -and $colorMap.Contains($savedRoleColor)) {
            $fdrHandleColor = $colorMap[$savedRoleColor]
        }
        $tb = New-Object System.Windows.Forms.Panel
        $tb.Location = [System.Drawing.Point]::new($fbX, $FADER_TOP)
        $tb.Size = [System.Drawing.Size]::new($fbW, $FADER_H)
        $tb.BackColor = [System.Drawing.Color]::FromArgb(28, 28, 28)
        $tb.TabStop = $true
        $tb.Cursor = [System.Windows.Forms.Cursors]::SizeNS
        Enable-OwnerDrawDoubleBuffer $tb
        $tb.Tag = @{
            Index          = $i
            Value          = [Math]::Max(0, [Math]::Min(1000, [int]($initLinear * 1000)))
            HandleColor    = $fdrHandleColor
            HasCustomColor = [bool]($savedRoleColor -and $colorMap.Contains($savedRoleColor))
            Dragging       = $false
            DragStartY     = 0
            DragStartVal   = 0
        }
        $tb.Add_MouseEnter({ $args[0].Focus() })
        $tb.Add_Paint({
                param($pSr, $pEv)
                $g = $pEv.Graphics
                $w = $pSr.Width
                $h = $pSr.Height
                $td = $pSr.Tag
                $val = [double]$td.Value   # 0..1000
                $hH = 34                  # handle height px (taller)
                $numW = 13                  # px reserved on left for dB labels
                # --- dB scale ruler labels & tick marks (left zone) ---
                $sf = New-Object System.Drawing.Font("Consolas", 5)
                $tp = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(55, 55, 55), 1)
                $dbMarks = @(
                    @{ Label = "+10"; dB = 10.0 },
                    @{ Label = " +5"; dB = 5.0 },
                    @{ Label = "  0"; dB = 0.0 },
                    @{ Label = " -5"; dB = -5.0 },
                    @{ Label = "-10"; dB = -10.0 },
                    @{ Label = "-15"; dB = -15.0 },
                    @{ Label = "-20"; dB = -20.0 },
                    @{ Label = "-25"; dB = -25.0 },
                    @{ Label = "-30"; dB = -30.0 },
                    @{ Label = "-35"; dB = -35.0 },
                    @{ Label = "-40"; dB = -40.0 },
                    @{ Label = "-50"; dB = -50.0 }
                )
                foreach ($mk in $dbMarks) {
                    $dBval = [double]$mk.dB
                    $linFdr = if ($dBval -ge 10.0) { 1.0 } elseif ($dBval -gt 0.0) { 0.75 + ($dBval / 10.0) * 0.25 } elseif ($dBval -gt -50.0) { 0.75 * (1.0 + $dBval / 50.0) } else { 0.0 }
                    # Align tick to fader handle center: same formula as handle paint (travel = h-hH-2, center = hY + hH/2)
                    $y = 1 + [int]((1.0 - $linFdr) * ($h - $hH - 2)) + [int]($hH / 2)
                    $isZero = ($mk.Label.Trim() -eq "0")
                    $col = if ($isZero) { [System.Drawing.Color]::FromArgb(220, 200, 0) } else { [System.Drawing.Color]::FromArgb(90, 90, 90) }
                    $br = New-Object System.Drawing.SolidBrush($col)
                    $ly = [Math]::Min($y, $h - 1)
                    $g.DrawLine($tp, $numW, $ly, $w, $ly)
                    $textY = [Math]::Max(0, [Math]::Min($h - 7, $y - 3))
                    $g.DrawString($mk.Label, $sf, $br, 0, $textY)
                    try { $br.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (tb Paint) #1' "Mixer: ignored error in Show-MixerPanel (tb Paint) #1 - $($_.Exception.Message)" 300 } }
                }
                try { $sf.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (tb Paint) #2' "Mixer: ignored error in Show-MixerPanel (tb Paint) #2 - $($_.Exception.Message)" 300 } }
                try { $tp.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (tb Paint) #3' "Mixer: ignored error in Show-MixerPanel (tb Paint) #3 - $($_.Exception.Message)" 300 } }
                # --- Handle Y: value 1000 = top, 0 = bottom ---
                $travel = $h - $hH - 2
                $hY = 1 + [int]( (1.0 - $val / 1000.0) * $travel )
                $cY = $hY + [int]($hH / 2)
                # --- Groove split: above handle = dim, below handle = bright ---
                $gW = 4; $gX = $numW + [int](($w - $numW - $gW) / 2)
                if ($td.HasCustomColor) {
                    $hc = $td.HandleColor
                    $grooveTopColor = [System.Drawing.Color]::FromArgb(
                        [Math]::Max(0, [int]($hc.R * 0.345)),
                        [Math]::Max(0, [int]($hc.G * 0.345)),
                        [Math]::Max(0, [int]($hc.B * 0.345))
                    )
                    $grooveBottomColor = [System.Drawing.Color]::FromArgb(
                        [Math]::Min(255, [int]($hc.R * 1.15)),
                        [Math]::Min(255, [int]($hc.G * 1.15)),
                        [Math]::Min(255, [int]($hc.B * 1.15))
                    )
                }
                else {
                    $grooveTopColor = [System.Drawing.Color]::FromArgb(80, 80, 80)
                    $grooveBottomColor = [System.Drawing.Color]::FromArgb(185, 185, 185)
                }
                $grooveTopY = 2
                $grooveBottomY = [Math]::Max($grooveTopY, [Math]::Min($h - 2, $cY))
                $grooveBottomEnd = $h - 2
                if ($grooveBottomY -gt $grooveTopY) {
                    $gBrTop = [System.Drawing.SolidBrush]::new($grooveTopColor)
                    $g.FillRectangle($gBrTop, $gX, $grooveTopY, $gW, ($grooveBottomY - $grooveTopY))
                    $gBrTop.Dispose()
                }
                if ($grooveBottomEnd -gt $grooveBottomY) {
                    # Fade zone: dim at handle, brightens over ~10dB (~30px) downward
                    $fadePixels = [Math]::Min(150, ($grooveBottomEnd - $grooveBottomY))
                    $fadeEnd = $grooveBottomY + $fadePixels
                    if ($fadePixels -gt 1) {
                        $fadeRect = [System.Drawing.Rectangle]::new($gX, $grooveBottomY, $gW, $fadePixels)
                        $fadeBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
                            $fadeRect,
                            $grooveTopColor,
                            $grooveBottomColor,
                            [System.Drawing.Drawing2D.LinearGradientMode]::Vertical)
                        $g.FillRectangle($fadeBrush, $fadeRect)
                        $fadeBrush.Dispose()
                    }
                    else {
                        $gBrFade = [System.Drawing.SolidBrush]::new($grooveBottomColor)
                        $g.FillRectangle($gBrFade, $gX, $grooveBottomY, $gW, $fadePixels)
                        $gBrFade.Dispose()
                    }
                    # Solid bright section below the fade zone
                    if ($grooveBottomEnd -gt $fadeEnd) {
                        $gBrBottom = [System.Drawing.SolidBrush]::new($grooveBottomColor)
                        $g.FillRectangle($gBrBottom, $gX, $fadeEnd, $gW, ($grooveBottomEnd - $fadeEnd))
                        $gBrBottom.Dispose()
                    }
                }
                # --- Handle: 3D gradient with shine ---
                $hRect2 = [System.Drawing.Rectangle]::new($numW, $hY, $w - $numW - 2, $hH)
                $hBase = $td.HandleColor
                $hTopC = [System.Drawing.Color]::FromArgb([Math]::Min(255, $hBase.R + 70), [Math]::Min(255, $hBase.G + 70), [Math]::Min(255, $hBase.B + 70))
                $hBotC = [System.Drawing.Color]::FromArgb([Math]::Max(0, $hBase.R - 35), [Math]::Max(0, $hBase.G - 35), [Math]::Max(0, $hBase.B - 35))
                $hLgb = New-Object System.Drawing.Drawing2D.LinearGradientBrush($hRect2, $hTopC, $hBotC, [System.Drawing.Drawing2D.LinearGradientMode]::Vertical)
                $g.FillRectangle($hLgb, $hRect2); $hLgb.Dispose()
                $hSH = [Math]::Max(1, [int]($hH * 0.42))
                $hSR = [System.Drawing.Rectangle]::new($numW, $hY, $w - $numW - 2, $hSH)
                $hShin = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
                    $hSR,
                    [System.Drawing.Color]::FromArgb(80, 255, 255, 255),
                    [System.Drawing.Color]::FromArgb(0, 255, 255, 255),
                    [System.Drawing.Drawing2D.LinearGradientMode]::Vertical)
                $g.FillRectangle($hShin, $hSR); $hShin.Dispose()
                # Handle border
                $bPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(50, 50, 50), 1)
                $g.DrawRectangle($bPen, $numW, $hY, $w - $numW - 3, $hH - 1)
                $bPen.Dispose()
                # White horizontal center line
                $lPen = New-Object System.Drawing.Pen([System.Drawing.Color]::White, 2)
                $g.DrawLine($lPen, $numW + 2, $cY, $w - 4, $cY)
                $lPen.Dispose()
            })
        if ($isM) { $tb.Cursor = [System.Windows.Forms.Cursors]::No }
        $tb.Add_MouseDown({
                param($mSr, $mEv)
                if ($mEv.Button -ne [System.Windows.Forms.MouseButtons]::Left) { return }
                if ($mSr.Tag.Index -eq 9 -and $script:_masterFaderLocked) { return }
                $td = $mSr.Tag; $td.Dragging = $true
                $td.DragStartY = $mEv.Y; $td.DragStartVal = $td.Value
                $mSr.Capture = $true
            })
        $tb.Add_MouseMove({
                param($mSr, $mEv)
                $td = $mSr.Tag
                if (-not $td.Dragging) { return }
                $hH = 34; $travel = $mSr.Height - $hH - 2
                if ($travel -le 0) { return }
                $dy = $mEv.Y - $td.DragStartY
                $newVal = [Math]::Max(0, [Math]::Min(1000, $td.DragStartVal - [int]($dy * 1000.0 / $travel)))
                $td.Value = $newVal
                $mSr.Invalidate()
                if ($script:_mixerUpdating) { return }
                $ii = $td.Index; $linear = $newVal / 1000.0
                if ($ii -lt 9) { Write-XrFaderPosition ($ii + 1) $linear }
                else { try { Send-XrOsc "/lr/mix/fader" ([single]$linear) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (tb MouseMove) #1' "Mixer: ignored error in Show-MixerPanel (tb MouseMove) #1 - $($_.Exception.Message)" 300 } } }
                $fl = $script:_mixerFaderLabels[$ii]
                if ($fl -and -not $fl.IsDisposed) {
                    $fl.Text = if ($linear -lt 0.001) { "-inf" } else { ("{0:F1}" -f [double](ConvertTo-Decibels $linear)) + "dB" }
                }
            })
        $tb.Add_MouseUp({
                param($mSr, $mEv)
                $mSr.Tag.Dragging = $false; $mSr.Capture = $false
            })
        $tb.Add_MouseWheel({
                param($mSr, $mEv)
                $td = $mSr.Tag
                if ($td.Index -eq 9 -and $script:_masterFaderLocked) { return }
                $delta = if ($mEv.Delta -gt 0) { 30 } else { -30 }
                $newVal = [Math]::Max(0, [Math]::Min(1000, $td.Value + $delta))
                $td.Value = $newVal; $mSr.Invalidate()
                if ($script:_mixerUpdating) { return }
                $ii = $td.Index; $linear = $newVal / 1000.0
                if ($ii -lt 9) { Write-XrFaderPosition ($ii + 1) $linear }
                else { try { Send-XrOsc "/lr/mix/fader" ([single]$linear) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (tb MouseWheel) #1' "Mixer: ignored error in Show-MixerPanel (tb MouseWheel) #1 - $($_.Exception.Message)" 300 } } }
                $fl = $script:_mixerFaderLabels[$ii]
                if ($fl -and -not $fl.IsDisposed) {
                    $fl.Text = if ($linear -lt 0.001) { "-inf" } else { ("{0:F1}" -f [double](ConvertTo-Decibels $linear)) + "dB" }
                }
            })
        $pSt.Controls.Add($tb)
        $script:_mixerFaderBars[$i] = $tb

        # Unity (0 dB) marker line — at linear 0.75 → Value 250 = 25% from top
        $unityPct = 0.25   # 1.0 - 0.75 = 0.25 (inverted mapping)
        $unityY = $FADER_TOP + [int]($unityPct * $FADER_H)
        $uLine = New-Object System.Windows.Forms.Label
        $uLine.Location = [System.Drawing.Point]::new(($fbX - 2), $unityY)
        $uLine.Size = [System.Drawing.Size]::new(4, 2)
        $uLine.BackColor = [System.Drawing.Color]::FromArgb(200, 200, 0)
        $pSt.Controls.Add($uLine)

        # Buttons below fader
        # --- ON toggle button (was Solo/Dim) ---
        # OFF state: dimmed version of the label color (or grey if no color)
        # ON  state: bright label color; sends fader to 0 dB (linear 0.75)
        # OFF click: sends fader to -inf (linear 0.0)
        $onBtnColorBright = if ($savedRoleColor -and $colorMap.Contains($savedRoleColor)) {
            $colorMap[$savedRoleColor]
        }
        else {
            [System.Drawing.Color]::FromArgb(30, 100, 200)   # default blue
        }
        $onBtnColorDim = [System.Drawing.Color]::FromArgb(
            [int]($onBtnColorBright.R / 4),
            [int]($onBtnColorBright.G / 4),
            [int]($onBtnColorBright.B / 4)
        )
        $btnBot1 = New-Object System.Windows.Forms.Button
        $btnBot1.Size = [System.Drawing.Size]::new(($sw - 6), $BTN_H)
        $btnBot1.Location = [System.Drawing.Point]::new(3, ($FADER_TOP + $FADER_H + 4))
        $btnBot1.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $btnBot1.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(80, 80, 80)
        $btnBot1.FlatAppearance.BorderSize = 0
        $btnBot1.BackColor = $onBtnColorDim
        $btnBot1.ForeColor = [System.Drawing.Color]::FromArgb(160, 160, 160)
        $btnBot1.Font = New-Object System.Drawing.Font("Segoe UI", 7.5, [System.Drawing.FontStyle]::Bold)
        $btnBot1.Text = if ($isM) { "* LOCK" } else { "ON" }
        $btnBot1.Tag = @{
            Index       = $i
            IsOn        = $false
            ColorBright = $onBtnColorBright
            ColorDim    = $onBtnColorDim
            IsM         = $isM
        }
        $btnBot1.Add_Click({
                param($bSr, $bEv)
                $bt = $bSr.Tag
                # Master strip: left-click when unlocked → re-lock; ignore when already locked
                if ($bt.IsM) {
                    if (-not $script:_masterFaderLocked) {
                        $script:_masterFaderLocked = $true
                        $bSr.BackColor = $bt.ColorDim
                        $bSr.ForeColor = [System.Drawing.Color]::FromArgb(160, 160, 160)
                        $bSr.Text = "* LOCK"
                        $fbCtrl = $script:_mixerFaderBars[9]
                        if ($fbCtrl -and -not $fbCtrl.IsDisposed) {
                            $fbCtrl.Cursor = [System.Windows.Forms.Cursors]::No
                        }
                    }
                    return
                }
                $bt.IsOn = -not $bt.IsOn
                $ii = $bt.Index
                if ($bt.IsOn) {
                    # Turn ON: bright color, fader to 0 dB (linear 0.75)
                    $bSr.BackColor = $bt.ColorBright
                    $bSr.ForeColor = [System.Drawing.Color]::White
                    $linearVal = [single]0.75   # 0 dB on X-Air curve
                    if ($ii -lt 9) {
                        Write-XrFaderPosition ($ii + 1) $linearVal
                        $fbCtrl = $script:_mixerFaderBars[$ii]
                        if ($fbCtrl -and -not $fbCtrl.IsDisposed) {
                            $fbCtrl.Tag.Value = 750; $fbCtrl.Invalidate()
                        }
                        $fl = $script:_mixerFaderLabels[$ii]
                        if ($fl -and -not $fl.IsDisposed) { $fl.Text = "0.0dB" }
                    }
                    else {
                        try { Send-XrOsc "/lr/mix/fader" $linearVal } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (btnBot1 Click) #1' "Mixer: ignored error in Show-MixerPanel (btnBot1 Click) #1 - $($_.Exception.Message)" 300 } }
                        $fbCtrl = $script:_mixerFaderBars[9]
                        if ($fbCtrl -and -not $fbCtrl.IsDisposed) {
                            $fbCtrl.Tag.Value = 750; $fbCtrl.Invalidate()
                        }
                        $fl = $script:_mixerFaderLabels[9]
                        if ($fl -and -not $fl.IsDisposed) { $fl.Text = "0.0dB" }
                    }
                }
                else {
                    # Turn OFF: dim color, fader to -inf (linear 0.0)
                    $bSr.BackColor = $bt.ColorDim
                    $bSr.ForeColor = [System.Drawing.Color]::FromArgb(160, 160, 160)
                    $linearVal = [single]0.0
                    if ($ii -lt 9) {
                        Write-XrFaderPosition ($ii + 1) $linearVal
                        $fbCtrl = $script:_mixerFaderBars[$ii]
                        if ($fbCtrl -and -not $fbCtrl.IsDisposed) {
                            $fbCtrl.Tag.Value = 0; $fbCtrl.Invalidate()
                        }
                        $fl = $script:_mixerFaderLabels[$ii]
                        if ($fl -and -not $fl.IsDisposed) { $fl.Text = "-inf" }
                    }
                    else {
                        try { Send-XrOsc "/lr/mix/fader" $linearVal } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (btnBot1 Click) #2' "Mixer: ignored error in Show-MixerPanel (btnBot1 Click) #2 - $($_.Exception.Message)" 300 } }
                        $fbCtrl = $script:_mixerFaderBars[9]
                        if ($fbCtrl -and -not $fbCtrl.IsDisposed) {
                            $fbCtrl.Tag.Value = 0; $fbCtrl.Invalidate()
                        }
                        $fl = $script:_mixerFaderLabels[9]
                        if ($fl -and -not $fl.IsDisposed) { $fl.Text = "-inf" }
                    }
                }
            })
        $btnBot1.Add_MouseDown({
                param($bSr, $bEv)
                if (-not $bSr.Tag.IsM) { return }
                if ($bEv.Button -eq [System.Windows.Forms.MouseButtons]::Right) {
                    $script:_masterFaderLocked = $false
                    $bt = $bSr.Tag
                    $bSr.BackColor = $bt.ColorBright
                    $bSr.ForeColor = [System.Drawing.Color]::White
                    $bSr.Text = "OPEN"
                    $fbCtrl = $script:_mixerFaderBars[9]
                    if ($fbCtrl -and -not $fbCtrl.IsDisposed) {
                        $fbCtrl.Cursor = [System.Windows.Forms.Cursors]::SizeNS
                    }
                }
            })
        $btnBot1.Add_Paint({
                param($bSr, $pe)
                $g = $pe.Graphics
                $rc = $bSr.ClientRectangle
                if ($rc.Width -le 0 -or $rc.Height -le 0) { return }
                $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
                $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
                $base = $bSr.BackColor
                $topC = [System.Drawing.Color]::FromArgb(
                    [Math]::Min(255, $base.R + 70), [Math]::Min(255, $base.G + 70), [Math]::Min(255, $base.B + 70))
                $botC = [System.Drawing.Color]::FromArgb(
                    [Math]::Max(0, $base.R - 35), [Math]::Max(0, $base.G - 35), [Math]::Max(0, $base.B - 35))
                $lgb = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
                    $rc, $topC, $botC, [System.Drawing.Drawing2D.LinearGradientMode]::Vertical)
                $g.FillRectangle($lgb, $rc); $lgb.Dispose()
                $sH = [Math]::Max(1, [Math]::Min($rc.Height - 1, [int]($rc.Height * 0.42)))
                $sR = [System.Drawing.Rectangle]::new(0, 0, $rc.Width, $sH)
                $shin = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
                    $sR,
                    [System.Drawing.Color]::FromArgb(80, 255, 255, 255),
                    [System.Drawing.Color]::FromArgb(0, 255, 255, 255),
                    [System.Drawing.Drawing2D.LinearGradientMode]::Vertical)
                $g.FillRectangle($shin, $sR); $shin.Dispose()
                $pen2 = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(50, 50, 50), 1)
                $g.DrawRectangle($pen2, 0, 0, $rc.Width - 1, $rc.Height - 1); $pen2.Dispose()
                $sf2 = New-Object System.Drawing.StringFormat
                $sf2.Alignment = [System.Drawing.StringAlignment]::Center
                $sf2.LineAlignment = [System.Drawing.StringAlignment]::Center
                $sb3 = New-Object System.Drawing.SolidBrush($bSr.ForeColor)
                $g.DrawString($bSr.Text, $bSr.Font, $sb3,
                    [System.Drawing.RectangleF]::new(0, 0, $rc.Width, $rc.Height), $sf2)
                $sb3.Dispose(); $sf2.Dispose()
            })
        $pSt.Controls.Add($btnBot1)
        $script:_mixerOnBtns[$i] = $btnBot1

        # --- M-Mute momentary button (was FX/Mute) ---
        # Hold to mute the channel via OSC /ch/NN/mix/on 0; release to unmute (on=1)
        $mmBtnColorBright = if ($savedRoleColor -and $colorMap.Contains($savedRoleColor)) {
            $colorMap[$savedRoleColor]
        }
        else {
            [System.Drawing.Color]::FromArgb(30, 100, 200)
        }
        $mmBtnColorDim = [System.Drawing.Color]::FromArgb(
            [int]($mmBtnColorBright.R / 4),
            [int]($mmBtnColorBright.G / 4),
            [int]($mmBtnColorBright.B / 4)
        )
        $btnBot2 = New-Object System.Windows.Forms.Button
        $btnBot2.Size = [System.Drawing.Size]::new(($sw - 6), $BTN_H)
        $btnBot2.Location = [System.Drawing.Point]::new(3, ($FADER_TOP + $FADER_H + $BTN_H + 6))
        $btnBot2.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $btnBot2.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(80, 80, 80)
        $btnBot2.FlatAppearance.BorderSize = 0
        $btnBot2.BackColor = $mmBtnColorDim
        $btnBot2.ForeColor = [System.Drawing.Color]::FromArgb(160, 160, 160)
        $btnBot2.Font = New-Object System.Drawing.Font("Segoe UI", 7.5, [System.Drawing.FontStyle]::Bold)
        $btnBot2.Text = "M-Mute"
        $btnBot2.Tag = @{
            Index       = $i
            ColorBright = $mmBtnColorBright
            ColorDim    = $mmBtnColorDim
        }
        $btnBot2.Add_MouseDown({
                param($bSr, $bEv)
                if ($bEv.Button -ne [System.Windows.Forms.MouseButtons]::Left) { return }
                $bt = $bSr.Tag
                $ii = $bt.Index
                # Bright color = active / muting
                $bSr.BackColor = $bt.ColorBright
                $bSr.ForeColor = [System.Drawing.Color]::White
                # Send mute: /ch/NN/mix/on = 0  (or /lr/mix/on = 0 for master)
                if ($ii -lt 9) {
                    try { Send-XrOsc ("/ch/{0:D2}/mix/on" -f ($ii + 1)) ([int]0) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (btnBot2 MouseDown) #1' "Mixer: ignored error in Show-MixerPanel (btnBot2 MouseDown) #1 - $($_.Exception.Message)" 300 } }
                }
                else {
                    try { Send-XrOsc "/lr/mix/on" ([int]0) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (btnBot2 MouseDown) #2' "Mixer: ignored error in Show-MixerPanel (btnBot2 MouseDown) #2 - $($_.Exception.Message)" 300 } }
                }
            })
        $btnBot2.Add_MouseUp({
                param($bSr, $bEv)
                if ($bEv.Button -ne [System.Windows.Forms.MouseButtons]::Left) { return }
                $bt = $bSr.Tag
                $ii = $bt.Index
                # Dim color = inactive / unmuted
                $bSr.BackColor = $bt.ColorDim
                $bSr.ForeColor = [System.Drawing.Color]::FromArgb(160, 160, 160)
                # Send unmute: /ch/NN/mix/on = 1  (or /lr/mix/on = 1 for master)
                if ($ii -lt 9) {
                    try { Send-XrOsc ("/ch/{0:D2}/mix/on" -f ($ii + 1)) ([int]1) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (btnBot2 MouseUp) #1' "Mixer: ignored error in Show-MixerPanel (btnBot2 MouseUp) #1 - $($_.Exception.Message)" 300 } }
                }
                else {
                    try { Send-XrOsc "/lr/mix/on" ([int]1) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (btnBot2 MouseUp) #2' "Mixer: ignored error in Show-MixerPanel (btnBot2 MouseUp) #2 - $($_.Exception.Message)" 300 } }
                }
            })
        # Safety: if mouse leaves while held, unmute so channel doesn't stay muted
        $btnBot2.Add_MouseLeave({
                param($bSr, $bEv)
                $bt = $bSr.Tag
                # Only restore if button is currently in bright (active/muted) state
                if ($bSr.BackColor.R -eq $bt.ColorBright.R -and
                    $bSr.BackColor.G -eq $bt.ColorBright.G -and
                    $bSr.BackColor.B -eq $bt.ColorBright.B) {
                    $ii = $bt.Index
                    $bSr.BackColor = $bt.ColorDim
                    $bSr.ForeColor = [System.Drawing.Color]::FromArgb(160, 160, 160)
                    if ($ii -lt 9) {
                        try { Send-XrOsc ("/ch/{0:D2}/mix/on" -f ($ii + 1)) ([int]1) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (btnBot2 MouseLeave) #1' "Mixer: ignored error in Show-MixerPanel (btnBot2 MouseLeave) #1 - $($_.Exception.Message)" 300 } }
                    }
                    else {
                        try { Send-XrOsc "/lr/mix/on" ([int]1) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (btnBot2 MouseLeave) #2' "Mixer: ignored error in Show-MixerPanel (btnBot2 MouseLeave) #2 - $($_.Exception.Message)" 300 } }
                    }
                }
            })
        $btnBot2.Add_Paint({
                param($bSr, $pe)
                $g = $pe.Graphics
                $rc = $bSr.ClientRectangle
                if ($rc.Width -le 0 -or $rc.Height -le 0) { return }
                $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
                $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
                $base = $bSr.BackColor
                $topC = [System.Drawing.Color]::FromArgb(
                    [Math]::Min(255, $base.R + 70), [Math]::Min(255, $base.G + 70), [Math]::Min(255, $base.B + 70))
                $botC = [System.Drawing.Color]::FromArgb(
                    [Math]::Max(0, $base.R - 35), [Math]::Max(0, $base.G - 35), [Math]::Max(0, $base.B - 35))
                $lgb = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
                    $rc, $topC, $botC, [System.Drawing.Drawing2D.LinearGradientMode]::Vertical)
                $g.FillRectangle($lgb, $rc); $lgb.Dispose()
                $sH = [Math]::Max(1, [Math]::Min($rc.Height - 1, [int]($rc.Height * 0.42)))
                $sR = [System.Drawing.Rectangle]::new(0, 0, $rc.Width, $sH)
                $shin = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
                    $sR,
                    [System.Drawing.Color]::FromArgb(80, 255, 255, 255),
                    [System.Drawing.Color]::FromArgb(0, 255, 255, 255),
                    [System.Drawing.Drawing2D.LinearGradientMode]::Vertical)
                $g.FillRectangle($shin, $sR); $shin.Dispose()
                $pen2 = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(50, 50, 50), 1)
                $g.DrawRectangle($pen2, 0, 0, $rc.Width - 1, $rc.Height - 1); $pen2.Dispose()
                $sf2 = New-Object System.Drawing.StringFormat
                $sf2.Alignment = [System.Drawing.StringAlignment]::Center
                $sf2.LineAlignment = [System.Drawing.StringAlignment]::Center
                $sb3 = New-Object System.Drawing.SolidBrush($bSr.ForeColor)
                $g.DrawString($bSr.Text, $bSr.Font, $sb3,
                    [System.Drawing.RectangleF]::new(0, 0, $rc.Width, $rc.Height), $sf2)
                $sb3.Dispose(); $sf2.Dispose()
            })
        $pSt.Controls.Add($btnBot2)
        # Store references for pair-connector ovals
        $script:_mixerMuteButtons[$i] = $btnBot2
        $script:_stripRoleColors[$i] = $savedRoleColor
    }

    # ---- Pair connector ovals between adjacent same-color M-Mute buttons ----
    $connDotSize = 16
    $connY = 4 + $FADER_TOP + $FADER_H + $BTN_H + 6 + [int]($BTN_H / 2) - [int]($connDotSize / 2)
    for ($pi = 0; $pi -lt 9; $pi++) {
        $colA = if ($script:_stripRoleColors.Contains($pi)) { $script:_stripRoleColors[$pi] }     else { "" }
        $colB = if ($script:_stripRoleColors.Contains($pi + 1)) { $script:_stripRoleColors[$pi + 1] } else { "" }
        if ([string]::IsNullOrEmpty($colA) -or $colA -ne $colB) { continue }
        # Build a bright version of the shared color (amplify x1.8, cap at 255)
        $rawC = $colorMap[$colA]
        $connColor = [System.Drawing.Color]::FromArgb(
            [int]([Math]::Min(255, $rawC.R * 1.8)),
            [int]([Math]::Min(255, $rawC.G * 1.8)),
            [int]([Math]::Min(255, $rawC.B * 1.8))
        )
        $connX = $MARGIN + ($pi + 1) * $CH_W - [int]($connDotSize / 2)
        $connPnl = New-Object System.Windows.Forms.Panel
        $connPnl.Location = [System.Drawing.Point]::new($connX, $connY)
        $connPnl.Size = [System.Drawing.Size]::new($connDotSize, $connDotSize)
        $connPnl.BackColor = [System.Drawing.Color]::FromArgb(28, 28, 28)
        $connPnl.Cursor = [System.Windows.Forms.Cursors]::Hand
        $connPnl.Tag = @{
            ChA       = $pi
            ChB       = $pi + 1
            ConnColor = $connColor
            Held      = $false
            BtnA      = $script:_mixerMuteButtons[$pi]
            BtnB      = $script:_mixerMuteButtons[$pi + 1]
        }
        $connPnl.Add_Paint({
                param($cs, $ce)
                $ce.Graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
                $br = New-Object System.Drawing.SolidBrush($cs.Tag.ConnColor)
                $ce.Graphics.FillEllipse($br, 1, 1, $cs.Width - 2, $cs.Height - 2)
                $br.Dispose()
            })
        $connPnl.Add_MouseDown({
                param($cs, $ce)
                if ($ce.Button -ne [System.Windows.Forms.MouseButtons]::Left) { return }
                $ct = $cs.Tag
                $ct.Held = $true
                # Light up both M-Mute buttons
                $bA = $ct.BtnA; $bB = $ct.BtnB
                if ($bA -and -not $bA.IsDisposed) { $bA.BackColor = $bA.Tag.ColorBright; $bA.ForeColor = [System.Drawing.Color]::White }
                if ($bB -and -not $bB.IsDisposed) { $bB.BackColor = $bB.Tag.ColorBright; $bB.ForeColor = [System.Drawing.Color]::White }
                try { Send-XrOsc ("/ch/{0:D2}/mix/on" -f ($ct.ChA + 1)) ([int]0) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (connPnl MouseDown) #1' "Mixer: ignored error in Show-MixerPanel (connPnl MouseDown) #1 - $($_.Exception.Message)" 300 } }
                try { Send-XrOsc ("/ch/{0:D2}/mix/on" -f ($ct.ChB + 1)) ([int]0) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (connPnl MouseDown) #2' "Mixer: ignored error in Show-MixerPanel (connPnl MouseDown) #2 - $($_.Exception.Message)" 300 } }
            })
        $connPnl.Add_MouseUp({
                param($cs, $ce)
                if ($ce.Button -ne [System.Windows.Forms.MouseButtons]::Left) { return }
                $ct = $cs.Tag
                $ct.Held = $false
                # Dim both M-Mute buttons
                $bA = $ct.BtnA; $bB = $ct.BtnB
                if ($bA -and -not $bA.IsDisposed) { $bA.BackColor = $bA.Tag.ColorDim; $bA.ForeColor = [System.Drawing.Color]::FromArgb(160, 160, 160) }
                if ($bB -and -not $bB.IsDisposed) { $bB.BackColor = $bB.Tag.ColorDim; $bB.ForeColor = [System.Drawing.Color]::FromArgb(160, 160, 160) }
                try { Send-XrOsc ("/ch/{0:D2}/mix/on" -f ($ct.ChA + 1)) ([int]1) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (connPnl MouseUp) #1' "Mixer: ignored error in Show-MixerPanel (connPnl MouseUp) #1 - $($_.Exception.Message)" 300 } }
                try { Send-XrOsc ("/ch/{0:D2}/mix/on" -f ($ct.ChB + 1)) ([int]1) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (connPnl MouseUp) #2' "Mixer: ignored error in Show-MixerPanel (connPnl MouseUp) #2 - $($_.Exception.Message)" 300 } }
            })
        $connPnl.Add_MouseLeave({
                param($cs, $ce)
                $ct = $cs.Tag
                if (-not $ct.Held) { return }
                $ct.Held = $false
                # Dim both M-Mute buttons (safety restore)
                $bA = $ct.BtnA; $bB = $ct.BtnB
                if ($bA -and -not $bA.IsDisposed) { $bA.BackColor = $bA.Tag.ColorDim; $bA.ForeColor = [System.Drawing.Color]::FromArgb(160, 160, 160) }
                if ($bB -and -not $bB.IsDisposed) { $bB.BackColor = $bB.Tag.ColorDim; $bB.ForeColor = [System.Drawing.Color]::FromArgb(160, 160, 160) }
                try { Send-XrOsc ("/ch/{0:D2}/mix/on" -f ($ct.ChA + 1)) ([int]1) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (connPnl MouseLeave) #1' "Mixer: ignored error in Show-MixerPanel (connPnl MouseLeave) #1 - $($_.Exception.Message)" 300 } }
                try { Send-XrOsc ("/ch/{0:D2}/mix/on" -f ($ct.ChB + 1)) ([int]1) } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (connPnl MouseLeave) #2' "Mixer: ignored error in Show-MixerPanel (connPnl MouseLeave) #2 - $($_.Exception.Message)" 300 } }
            })
        $frmM.Controls.Add($connPnl)
        $connPnl.BringToFront()
    }

    # ---- dB scale ruler (left side, aligned with faders) ----
    $pRuler = New-Object System.Windows.Forms.Panel
    $pRuler.Location = [System.Drawing.Point]::new(2, $FADER_TOP)
    $pRuler.Size = [System.Drawing.Size]::new(($RULER_W - 2), $FADER_H)
    $pRuler.BackColor = [System.Drawing.Color]::FromArgb(22, 22, 22)
    $pRuler.Tag = $FADER_H
    $pRuler.Add_Paint({
            param($prs, $pre)
            $rH = $prs.Height   # use actual runtime height, same as fader panels
            $gr = $pre.Graphics
            $gr.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::None
            $gr.Clear([System.Drawing.Color]::FromArgb(22, 22, 22))
            $sf = New-Object System.Drawing.Font("Consolas", 6)
            $tp = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(60, 60, 60), 1)
            # Two-segment linear dB scale — 0 dB at 25% from top (matches fader unity)
            # Top 25% = +10 to 0 dB ; Bottom 75% = 0 to -50 dB ; marks every 5 dB
            $dbMarks = @(
                @{ Label = "+10"; dB = 10.0 },
                @{ Label = " +5"; dB = 5.0 },
                @{ Label = "  0"; dB = 0.0 },
                @{ Label = " -5"; dB = -5.0 },
                @{ Label = "-10"; dB = -10.0 },
                @{ Label = "-15"; dB = -15.0 },
                @{ Label = "-20"; dB = -20.0 },
                @{ Label = "-25"; dB = -25.0 },
                @{ Label = "-30"; dB = -30.0 },
                @{ Label = "-35"; dB = -35.0 },
                @{ Label = "-40"; dB = -40.0 },
                @{ Label = "-50"; dB = -50.0 }
            )
            $hH = 34   # must match fader handle height
            foreach ($mk in $dbMarks) {
                $dBval = [double]$mk.dB
                $linFdr = if ($dBval -ge 10.0) { 1.0 } elseif ($dBval -gt 0.0) { 0.75 + ($dBval / 10.0) * 0.25 } elseif ($dBval -gt -50.0) { 0.75 * (1.0 + $dBval / 50.0) } else { 0.0 }
                # Identical formula to fader ruler: align to handle center
                $y = 1 + [int]((1.0 - $linFdr) * ($rH - $hH - 2)) + [int]($hH / 2)
                $isZero = ($mk.Label.Trim() -eq "0")
                $col = if ($isZero) { [System.Drawing.Color]::FromArgb(220, 200, 0) } else { [System.Drawing.Color]::FromArgb(130, 130, 130) }
                $br = New-Object System.Drawing.SolidBrush($col)
                $ly = [Math]::Min($y, $rH - 1)
                $gr.DrawLine($tp, 0, $ly, $prs.Width, $ly)
                $textY = [Math]::Max(0, [Math]::Min($rH - 10, $y - 4))
                $gr.DrawString($mk.Label, $sf, $br, 0, $textY)
                try { $br.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (pRuler Paint) #1' "Mixer: ignored error in Show-MixerPanel (pRuler Paint) #1 - $($_.Exception.Message)" 300 } }
            }
            try { $sf.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (pRuler Paint) #2' "Mixer: ignored error in Show-MixerPanel (pRuler Paint) #2 - $($_.Exception.Message)" 300 } }
            try { $tp.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (pRuler Paint) #3' "Mixer: ignored error in Show-MixerPanel (pRuler Paint) #3 - $($_.Exception.Message)" 300 } }
        })
    # $frmM.Controls.Add($pRuler)   # ruler hidden: does not align with fader strips

    # ---- Role-label inline edit panel (shared overlay, floats over fader strips on right-click) ----
    $rlEditPnlW = 160
    $rlEditPnlH = 80
    $script:_roleLabelEditPnl = New-Object System.Windows.Forms.Panel
    $script:_roleLabelEditPnl.Size = [System.Drawing.Size]::new($rlEditPnlW, $rlEditPnlH)
    $script:_roleLabelEditPnl.BackColor = [System.Drawing.Color]::FromArgb(32, 32, 54)
    $script:_roleLabelEditPnl.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $script:_roleLabelEditPnl.Visible = $false
    $script:_roleLabelEditPnl.Tag = @{ ActiveIdx = -1; SelectedColor = "" }
    # Text box for label name
    $script:_rlEditTB = New-Object System.Windows.Forms.TextBox
    $script:_rlEditTB.Size = [System.Drawing.Size]::new(($rlEditPnlW - 6), 22)
    $script:_rlEditTB.Location = [System.Drawing.Point]::new(3, 3)
    $script:_rlEditTB.BackColor = [System.Drawing.Color]::FromArgb(50, 50, 75)
    $script:_rlEditTB.ForeColor = [System.Drawing.Color]::White
    $script:_rlEditTB.Font = New-Object System.Drawing.Font("Segoe UI", 9)
    $script:_rlEditTB.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $script:_roleLabelEditPnl.Controls.Add($script:_rlEditTB)
    # Color swatches row: no-color (dark) + 7 named colors
    $rlColorDefs = @(
        @{ Key = ""; Color = [System.Drawing.Color]::FromArgb(55, 55, 72) }
        @{ Key = "Red"; Color = [System.Drawing.Color]::FromArgb(160, 40, 40) }
        @{ Key = "Blue"; Color = [System.Drawing.Color]::FromArgb(30, 80, 180) }
        @{ Key = "Green"; Color = [System.Drawing.Color]::FromArgb(30, 140, 50) }
        @{ Key = "Yellow"; Color = [System.Drawing.Color]::FromArgb(180, 160, 0) }
        @{ Key = "Magenta"; Color = [System.Drawing.Color]::FromArgb(160, 40, 160) }
        @{ Key = "Cyan"; Color = [System.Drawing.Color]::FromArgb(0, 150, 170) }
        @{ Key = "White"; Color = [System.Drawing.Color]::FromArgb(200, 200, 200) }
    )
    $rlSwSize = 17
    $rlSwStartX = [int](($rlEditPnlW - $rlColorDefs.Count * $rlSwSize) / 2)
    $rlSwY = 30
    foreach ($rlCd in $rlColorDefs) {
        $rlSwatch = New-Object System.Windows.Forms.Panel
        $rlSwatch.Size = [System.Drawing.Size]::new($rlSwSize, $rlSwSize)
        $rlSwatch.Location = [System.Drawing.Point]::new($rlSwStartX, $rlSwY)
        $rlSwatch.BackColor = $rlCd.Color
        $rlSwatch.Cursor = [System.Windows.Forms.Cursors]::Hand
        $rlSwatch.Tag = $rlCd.Key
        $rlSwatch.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
        $rlSwatch.Add_Click({
                param($rsS, $rsE)
                $selK = [string]$rsS.Tag
                $script:_roleLabelEditPnl.Tag.SelectedColor = $selK
                foreach ($rlSw2 in $script:_roleLabelEditPnl.Controls) {
                    if ($rlSw2 -is [System.Windows.Forms.Panel] -and $rlSw2.Tag -is [string]) {
                        $rlSw2.BorderStyle = if ([string]$rlSw2.Tag -eq $selK) {
                            [System.Windows.Forms.BorderStyle]::Fixed3D
                        }
                        else { [System.Windows.Forms.BorderStyle]::FixedSingle }
                    }
                }
            })
        $script:_roleLabelEditPnl.Controls.Add($rlSwatch)
        $rlSwStartX += $rlSwSize
    }
    # Save button
    $rlSaveBtn = New-Object System.Windows.Forms.Button
    $rlSaveBtn.Text = "Save"
    $rlSaveBtn.Size = [System.Drawing.Size]::new(64, 22)
    $rlSaveBtn.Location = [System.Drawing.Point]::new(3, 53)
    $rlSaveBtn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $rlSaveBtn.BackColor = [System.Drawing.Color]::FromArgb(20, 90, 40)
    $rlSaveBtn.ForeColor = [System.Drawing.Color]::White
    $rlSaveBtn.Font = New-Object System.Drawing.Font("Segoe UI", 8)
    $rlSaveBtn.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(50, 150, 80)
    $rlSaveBtn.Add_Click({
            param($rlSS, $rlSE)
            $rlTag = $script:_roleLabelEditPnl.Tag
            $rlIdx2 = [int]$rlTag.ActiveIdx
            if ($rlIdx2 -lt 0) { return }
            $rlNewText = [string]$script:_rlEditTB.Text
            $rlNewColor = [string]$rlTag.SelectedColor
            # Update the role label control live
            if ($script:_rlEditCtrl -and -not $script:_rlEditCtrl.IsDisposed) {
                $script:_rlEditCtrl.Text = $rlNewText
                $rlCMap = @{
                    "Red"     = [System.Drawing.Color]::FromArgb(160, 40, 40)
                    "Blue"    = [System.Drawing.Color]::FromArgb(30, 80, 180)
                    "Green"   = [System.Drawing.Color]::FromArgb(30, 140, 50)
                    "Yellow"  = [System.Drawing.Color]::FromArgb(180, 160, 0)
                    "Magenta" = [System.Drawing.Color]::FromArgb(160, 40, 160)
                    "Cyan"    = [System.Drawing.Color]::FromArgb(0, 150, 170)
                    "White"   = [System.Drawing.Color]::FromArgb(200, 200, 200)
                }
                if ($rlNewColor -and $rlCMap.Contains($rlNewColor)) {
                    $script:_rlEditCtrl.BackColor = $rlCMap[$rlNewColor]
                    $script:_rlEditCtrl.ForeColor = if ($rlNewColor -eq "Yellow" -or $rlNewColor -eq "White") { [System.Drawing.Color]::Black } else { [System.Drawing.Color]::White }
                }
                else {
                    $script:_rlEditCtrl.BackColor = [System.Drawing.Color]::FromArgb(45, 45, 58)
                    $script:_rlEditCtrl.ForeColor = [System.Drawing.Color]::FromArgb(210, 210, 210)
                }
                $script:_rlEditCtrl.Invalidate()
            }
            # Persist label
            $rlArrL = $script:Cfg.XR.MixerRoleLabels
            if (-not $rlArrL -or $rlArrL.Count -lt 10) { $rlArrL = @("", "", "", "", "", "", "", "", "", "") }
            $rlArrL[$rlIdx2] = $rlNewText
            $script:Cfg.XR.MixerRoleLabels = $rlArrL
            # Persist color
            $rlArrC = $script:Cfg.XR.MixerRoleColors
            if (-not $rlArrC -or $rlArrC.Count -lt 10) { $rlArrC = @("", "", "", "", "", "", "", "", "", "") }
            $rlArrC[$rlIdx2] = $rlNewColor
            $script:Cfg.XR.MixerRoleColors = $rlArrC
            try { Save-Settings | Out-Null } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (rlSaveBtn Click) #1' "Mixer: ignored error in Show-MixerPanel (rlSaveBtn Click) #1 - $($_.Exception.Message)" 300 } }
            $script:_roleLabelEditPnl.Visible = $false
        })
    # Cancel button
    $rlCancelBtn = New-Object System.Windows.Forms.Button
    $rlCancelBtn.Text = "X"
    $rlCancelBtn.Size = [System.Drawing.Size]::new(32, 22)
    $rlCancelBtn.Location = [System.Drawing.Point]::new(69, 53)
    $rlCancelBtn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $rlCancelBtn.BackColor = [System.Drawing.Color]::FromArgb(90, 22, 22)
    $rlCancelBtn.ForeColor = [System.Drawing.Color]::White
    $rlCancelBtn.Font = New-Object System.Drawing.Font("Segoe UI", 8)
    $rlCancelBtn.Add_Click({ param($rlCc, $rlCe) $script:_roleLabelEditPnl.Visible = $false })
    $script:_roleLabelEditPnl.Controls.Add($rlSaveBtn)
    $script:_roleLabelEditPnl.Controls.Add($rlCancelBtn)
    $frmM.Controls.Add($script:_roleLabelEditPnl)

    # ---- Snapshot panel (8 configurable buttons) ----
    $spX = $MARGIN + 9 * $CH_W + $MST_W + 6
    $pSnap = New-Object System.Windows.Forms.Panel
    $pSnap.Location = [System.Drawing.Point]::new($spX, 4)
    $pSnap.Size = [System.Drawing.Size]::new(($SNAP_W - 4), $STRIP_H)
    $pSnap.BackColor = if ($script:_mixerDark) { [System.Drawing.Color]::FromArgb(26, 26, 44) } else { [System.Drawing.Color]::FromArgb(212, 212, 226) }
    $pSnap.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $frmM.Controls.Add($pSnap)
    $script:_mixerSnapPanel = $pSnap

    $lblSH = New-Object System.Windows.Forms.Label
    $lblSH.Text = "Snapshots"
    $lblSH.Size = [System.Drawing.Size]::new([int][Math]::Round(80 * $sc), 20)
    $lblSH.Location = [System.Drawing.Point]::new(4, 4)
    # Bug fix: this was hardcoded to LightGray regardless of theme, so in light mode it was
    # near-invisible against the light snapshot-panel background set just above.
    $lblSH.ForeColor = if ($script:_mixerDark) { [System.Drawing.Color]::LightGray } else { [System.Drawing.Color]::FromArgb(30, 30, 30) }
    $lblSH.Font = New-Object System.Drawing.Font("Segoe UI", 8, [System.Drawing.FontStyle]::Bold)
    $lblSH.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $pSnap.Controls.Add($lblSH)

    # Scan button — top-right corner of snapshot panel
    $scanBtnW = [int][Math]::Round(52 * $sc)
    $btnMixScan = New-Object System.Windows.Forms.Button
    $btnMixScan.Text = "Scan"
    $btnMixScan.Size = [System.Drawing.Size]::new($scanBtnW, 20)
    $btnMixScan.Location = [System.Drawing.Point]::new(($SNAP_W - 4 - $scanBtnW - 2), 4)
    $btnMixScan.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnMixScan.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(80, 80, 130)
    $btnMixScan.FlatAppearance.BorderSize = 1
    $btnMixScan.BackColor = [System.Drawing.Color]::FromArgb(35, 55, 95)
    $btnMixScan.ForeColor = [System.Drawing.Color]::FromArgb(160, 200, 255)
    $btnMixScan.Font = New-Object System.Drawing.Font("Segoe UI", 7, [System.Drawing.FontStyle]::Bold)
    $pSnap.Controls.Add($btnMixScan)

    # XR mixer size selector: immediately LEFT of Scan. ONE letter (S / M / L / A); hovering (or clicking) opens Small / Medium / Large / Auto Fit.
    $sizeBtnW = [Math]::Max(20, [int][Math]::Round(22 * $sc))
    $btnMixSize = New-Object System.Windows.Forms.Button
    $btnMixSize.Text = Get-XrMixerSizeLetter (Get-XrMixerSizeLevel)
    $btnMixSize.Size = [System.Drawing.Size]::new($sizeBtnW, 20)
    $btnMixSize.Location = [System.Drawing.Point]::new(($btnMixScan.Left - $sizeBtnW - 3), 4)
    $btnMixSize.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnMixSize.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(80, 80, 130)
    $btnMixSize.FlatAppearance.BorderSize = 1
    $btnMixSize.BackColor = [System.Drawing.Color]::FromArgb(35, 55, 95)
    $btnMixSize.ForeColor = [System.Drawing.Color]::FromArgb(160, 200, 255)
    $btnMixSize.Font = New-Object System.Drawing.Font("Segoe UI", 7, [System.Drawing.FontStyle]::Bold)
    $btnMixSize.Padding = [System.Windows.Forms.Padding]::Empty
    $pSnap.Controls.Add($btnMixSize)
    # Handlers run after Show-MixerPanel has returned, when its locals no longer exist: keep a script-scope reference.
    $script:_mixBtnSize = $btnMixSize
    $btnMixSize.Add_MouseEnter({ try { Show-XrMixerSizeMenu } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (btnMixSize MouseEnter) #1' "Mixer: ignored error in Show-MixerPanel (btnMixSize MouseEnter) #1 - $($_.Exception.Message)" 300 } } })
    $btnMixSize.Add_Click({ try { Show-XrMixerSizeMenu } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (btnMixSize Click) #1' "Mixer: ignored error in Show-MixerPanel (btnMixSize Click) #1 - $($_.Exception.Message)" 300 } } })
    # The "Snapshots" title must not run under the new button; if its text does not fit in the space left, the title is dropped (only a caption)
    $lblSH.Width = [Math]::Max(10, $btnMixSize.Left - 8)
    try { if ([System.Windows.Forms.TextRenderer]::MeasureText($lblSH.Text, $lblSH.Font).Width -gt $lblSH.Width) { $lblSH.Visible = $false } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel #5' "Mixer: ignored error in Show-MixerPanel #5 - $($_.Exception.Message)" 300 } }

    # IP label — shows current mixer IP below the header row
    $lblMixIP = New-Object System.Windows.Forms.Label
    $lblMixIP.Text = if (-not [string]::IsNullOrWhiteSpace($script:Cfg.XR.MixerIP)) { $script:Cfg.XR.MixerIP } else { "No IP set" }
    $lblMixIP.Size = [System.Drawing.Size]::new(($SNAP_W - 14), 14)
    $lblMixIP.Location = [System.Drawing.Point]::new(4, 25)
    $lblMixIP.ForeColor = [System.Drawing.Color]::FromArgb(100, 180, 255)
    $lblMixIP.Font = New-Object System.Drawing.Font("Segoe UI", 7)
    $lblMixIP.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $pSnap.Controls.Add($lblMixIP)
    # Handlers run after Show-MixerPanel has returned, when its locals no longer exist: keep script-scope references.
    $script:_mixBtnScan = $btnMixScan
    $script:_mixLblIP = $lblMixIP

    # Scan button click — runs Find-XrMixer (saved IP + broadcast only) and updates IP
    $btnMixScan.Add_Click({
            # Runs in the background (saved IP, then broadcast): the window keeps working while it searches
            $btnMixScan = $script:_mixBtnScan; $lblMixIP = $script:_mixLblIP
            if ($script:IsScanning -or (Test-XrDiscoveryRunning)) { return }
            $script:IsScanning = $true
            try {
                if ($btnMixScan -and -not $btnMixScan.IsDisposed) {
                    $btnMixScan.Text = "..."
                    $btnMixScan.BackColor = [System.Drawing.Color]::FromArgb(120, 80, 0)
                    $btnMixScan.ForeColor = [System.Drawing.Color]::Orange
                }
                if ($lblMixIP -and -not $lblMixIP.IsDisposed) {
                    $lblMixIP.Text = "Scanning..."
                    $lblMixIP.ForeColor = [System.Drawing.Color]::Orange
                }
            }
            catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (btnMixScan Click) #1' "Mixer: ignored error in Show-MixerPanel (btnMixScan Click) #1 - $($_.Exception.Message)" 300 } }
            $saved = try { [string]$script:Cfg.XR.MixerIP } catch { '' }
            Log "Mixer panel scan: searching in the background (saved IP '$saved', then broadcast)..."
            $started = Start-XrDiscoveryBg -SavedIp $saved -Attempts 3 -TimeoutMs 3000 -OnDone {
                param($foundIP, $via)
                $script:IsScanning = $false
                $btnMixScan = $script:_mixBtnScan; $lblMixIP = $script:_mixLblIP; $frmM = $script:_mixerPanel
                try {
                    if ($btnMixScan -and -not $btnMixScan.IsDisposed) {
                        $btnMixScan.Text = "Scan"
                        $btnMixScan.BackColor = [System.Drawing.Color]::FromArgb(35, 55, 95)
                        $btnMixScan.ForeColor = [System.Drawing.Color]::FromArgb(160, 200, 255)
                    }
                }
                catch {}
                if ($foundIP) {
                    $script:Cfg.XR.MixerIP = $foundIP
                    try { Save-Settings | Out-Null } catch {}
                    Log "Mixer panel scan: found X-Air at $foundIP ($via)"
                    Stop-XrBroadcastRetry
                    try {
                        if ($lblMixIP -and -not $lblMixIP.IsDisposed) {
                            $lblMixIP.Text = $foundIP
                            $lblMixIP.ForeColor = [System.Drawing.Color]::FromArgb(80, 220, 80)
                        }
                    }
                    catch {}
                    try { if ($frmM -and -not $frmM.IsDisposed) { $frmM.Text = "XR Mixer Panel  |  $foundIP  |  XR: Online ✓" } } catch {}
                }
                else {
                    Log 'Mixer panel scan: no X-Air mixer found'
                    try {
                        if ($lblMixIP -and -not $lblMixIP.IsDisposed) {
                            $lblMixIP.Text = "Not found — retrying..."
                            $lblMixIP.ForeColor = [System.Drawing.Color]::FromArgb(220, 80, 80)
                        }
                    }
                    catch {}
                    # Keep looking in the background so the panel updates by itself when the mixer appears
                    if ($script:Cfg.XR.XRMixerEnabled -and -not $script:_xrBroadcastRetryTimer) {
                        Start-XrBroadcastRetry
                        Log 'Scan: mixer not found — broadcast retry started (every 2s)'
                    }
                }
            }
            if (-not $started) {
                $script:IsScanning = $false
                try { if ($btnMixScan -and -not $btnMixScan.IsDisposed) { $btnMixScan.Text = "Scan" } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (btnMixScan Click) #2' "Mixer: ignored error in Show-MixerPanel (btnMixScan Click) #2 - $($_.Exception.Message)" 300 } }
            }
        })

    # Color palette (same as role labels)
    $script:_snapColorMap = @{
        "Red"     = [System.Drawing.Color]::FromArgb(160, 40, 40)
        "Blue"    = [System.Drawing.Color]::FromArgb(30, 80, 180)
        "Green"   = [System.Drawing.Color]::FromArgb(30, 140, 50)
        "Yellow"  = [System.Drawing.Color]::FromArgb(180, 160, 0)
        "Magenta" = [System.Drawing.Color]::FromArgb(160, 40, 160)
        "Cyan"    = [System.Drawing.Color]::FromArgb(0, 150, 170)
        "White"   = [System.Drawing.Color]::FromArgb(200, 200, 200)
    }
    $script:_snapColorNames = @("Red", "Blue", "Green", "Yellow", "Magenta", "Cyan", "White")

    $snapBtnW = $SNAP_W - 16                                         # 134 px
    $snapBtnH = [Math]::Max(34, [int](($STRIP_H - 44) / 8))          # evenly fills height (adjusted for IP row)
    $snapBtnAreaH = $snapBtnH - 4                                        # rendered button height

    # Build 8 snap buttons (gray by default, colored + titled after config)
    $script:_snapBtns = @()
    for ($si = 0; $si -lt 8; $si++) {
        $bY = 42 + $si * $snapBtnH
        $sColor = $snapColors[$si]
        $sTitle = $snapLabels[$si]
        $sNum = $snapNums[$si]

        if ($sColor -and $script:_snapColorMap.Contains($sColor)) {
            $rawSC = $script:_snapColorMap[$sColor]
            $sBg = [System.Drawing.Color]::FromArgb(
                [int]($rawSC.R / 4), [int]($rawSC.G / 4), [int]($rawSC.B / 4)
            )
        }
        else {
            $sBg = [System.Drawing.Color]::FromArgb(45, 45, 45)
        }

        $sBtn = New-Object System.Windows.Forms.Button
        $sBtn.Size = [System.Drawing.Size]::new($snapBtnW, $snapBtnAreaH)
        $sBtn.Location = [System.Drawing.Point]::new(6, ($bY + 2))
        $sBtn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $sBtn.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(70, 70, 90)
        $sBtn.FlatAppearance.BorderSize = 0
        $sBtn.BackColor = $sBg
        $sBtn.ForeColor = [System.Drawing.Color]::White
        $sBtn.Text = $sTitle
        $sBtn.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
        $sBtn.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
        $sBtn.Tag = @{ Index = $si; Title = $sTitle; SnapNum = $sNum; Color = $sColor }
        $sBtn.Add_Paint({
                param($bSr, $pe)
                $g = $pe.Graphics
                $rc = $bSr.ClientRectangle
                if ($rc.Width -le 0 -or $rc.Height -le 0) { return }
                $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
                $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
                $base = $bSr.BackColor
                $topC = [System.Drawing.Color]::FromArgb(
                    [Math]::Min(255, $base.R + 70), [Math]::Min(255, $base.G + 70), [Math]::Min(255, $base.B + 70))
                $botC = [System.Drawing.Color]::FromArgb(
                    [Math]::Max(0, $base.R - 35), [Math]::Max(0, $base.G - 35), [Math]::Max(0, $base.B - 35))
                $lgb = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
                    $rc, $topC, $botC, [System.Drawing.Drawing2D.LinearGradientMode]::Vertical)
                $g.FillRectangle($lgb, $rc); $lgb.Dispose()
                $sH = [Math]::Max(1, [Math]::Min($rc.Height - 1, [int]($rc.Height * 0.42)))
                $sR = [System.Drawing.Rectangle]::new(0, 0, $rc.Width, $sH)
                $shin = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
                    $sR,
                    [System.Drawing.Color]::FromArgb(80, 255, 255, 255),
                    [System.Drawing.Color]::FromArgb(0, 255, 255, 255),
                    [System.Drawing.Drawing2D.LinearGradientMode]::Vertical)
                $g.FillRectangle($shin, $sR); $shin.Dispose()
                $pen2 = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(50, 50, 50), 1)
                $g.DrawRectangle($pen2, 0, 0, $rc.Width - 1, $rc.Height - 1); $pen2.Dispose()
                $sf2 = New-Object System.Drawing.StringFormat
                $sf2.Alignment = [System.Drawing.StringAlignment]::Center
                $sf2.LineAlignment = [System.Drawing.StringAlignment]::Center
                $sb3 = New-Object System.Drawing.SolidBrush($bSr.ForeColor)
                $g.DrawString($bSr.Text, $bSr.Font, $sb3,
                    [System.Drawing.RectangleF]::new(0, 0, $rc.Width, $rc.Height), $sf2)
                $sb3.Dispose(); $sf2.Dispose()
            })
        $script:_snapBtns += $sBtn
        $pSnap.Controls.Add($sBtn)
    }

    # ---- Shared edit overlay (shown on 2-sec right-click hold) ----
    $snapEditH = 106
    $script:_snapEditPnl = New-Object System.Windows.Forms.Panel
    $script:_snapEditPnl.Size = [System.Drawing.Size]::new($snapBtnW, $snapEditH)
    $script:_snapEditPnl.BackColor = [System.Drawing.Color]::FromArgb(32, 32, 54)
    $script:_snapEditPnl.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $script:_snapEditPnl.Visible = $false
    $script:_snapEditPnl.Tag = @{ ActiveIndex = -1; SelectedColor = "" }

    # A – Title text box
    $script:_snapTitleTB = New-Object System.Windows.Forms.TextBox
    $script:_snapTitleTB.Size = [System.Drawing.Size]::new(($snapBtnW - 4), 20)
    $script:_snapTitleTB.Location = [System.Drawing.Point]::new(2, 3)
    $script:_snapTitleTB.BackColor = [System.Drawing.Color]::FromArgb(50, 50, 75)
    $script:_snapTitleTB.ForeColor = [System.Drawing.Color]::White
    $script:_snapTitleTB.Font = New-Object System.Drawing.Font("Segoe UI", 8)
    $script:_snapTitleTB.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $script:_snapEditPnl.Controls.Add($script:_snapTitleTB)

    # B – Snapshot number selector
    $script:_snapNumUD = New-Object System.Windows.Forms.NumericUpDown
    $script:_snapNumUD.Minimum = 1
    $script:_snapNumUD.Maximum = 10
    $script:_snapNumUD.Size = [System.Drawing.Size]::new(56, 20)
    $script:_snapNumUD.Location = [System.Drawing.Point]::new(2, 27)
    $script:_snapNumUD.BackColor = [System.Drawing.Color]::FromArgb(48, 48, 70)
    $script:_snapNumUD.ForeColor = [System.Drawing.Color]::White
    $script:_snapNumUD.Font = New-Object System.Drawing.Font("Segoe UI", 8)
    $script:_snapEditPnl.Controls.Add($script:_snapNumUD)

    $snapNumLbl = New-Object System.Windows.Forms.Label
    $snapNumLbl.Text = "Snapshot #"
    $snapNumLbl.Size = [System.Drawing.Size]::new(($snapBtnW - 62), 20)
    $snapNumLbl.Location = [System.Drawing.Point]::new(60, 29)
    $snapNumLbl.ForeColor = [System.Drawing.Color]::LightGray
    $snapNumLbl.Font = New-Object System.Drawing.Font("Segoe UI", 7.5)
    $script:_snapEditPnl.Controls.Add($snapNumLbl)

    # C – Color swatches (7, centered)
    $snapSwSize = 17
    $snapSwStartX = [int](($snapBtnW - 7 * $snapSwSize) / 2)
    $snapSwY = 52
    foreach ($snapCN in $script:_snapColorNames) {
        $swP = New-Object System.Windows.Forms.Panel
        $swP.Size = [System.Drawing.Size]::new($snapSwSize, $snapSwSize)
        $swP.Location = [System.Drawing.Point]::new($snapSwStartX, $snapSwY)
        $swP.BackColor = $script:_snapColorMap[$snapCN]
        $swP.Cursor = [System.Windows.Forms.Cursors]::Hand
        $swP.Tag = $snapCN
        $swP.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
        $swP.Add_Click({
                param($sws, $swe)
                $selC = [string]$sws.Tag
                $script:_snapEditPnl.Tag.SelectedColor = $selC
                foreach ($c2 in $script:_snapEditPnl.Controls) {
                    if ($c2 -is [System.Windows.Forms.Panel] -and
                        $c2.Tag -is [string] -and
                        $snapColorNames -contains [string]$c2.Tag) {
                        $c2.BorderStyle = if ([string]$c2.Tag -eq $selC) {
                            [System.Windows.Forms.BorderStyle]::Fixed3D
                        }
                        else {
                            [System.Windows.Forms.BorderStyle]::FixedSingle
                        }
                    }
                }
            })
        $script:_snapEditPnl.Controls.Add($swP)
        $snapSwStartX += $snapSwSize
    }

    # Save button
    $snapSaveBtn = New-Object System.Windows.Forms.Button
    $snapSaveBtn.Text = "Save"
    $snapSaveBtn.Size = [System.Drawing.Size]::new(64, 22)
    $snapSaveBtn.Location = [System.Drawing.Point]::new(2, 76)
    $snapSaveBtn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $snapSaveBtn.BackColor = [System.Drawing.Color]::FromArgb(20, 90, 40)
    $snapSaveBtn.ForeColor = [System.Drawing.Color]::White
    $snapSaveBtn.Font = New-Object System.Drawing.Font("Segoe UI", 8)
    $snapSaveBtn.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(50, 150, 80)
    $snapSaveBtn.Add_Click({
            param($ss, $se)
            $et = $script:_snapEditPnl.Tag
            $idx = [int]$et.ActiveIndex
            if ($idx -lt 0) { return }
            $newTitle = [string]$script:_snapTitleTB.Text
            $newNum = [int]$script:_snapNumUD.Value
            $newColor = [string]$et.SelectedColor

            # Persist to config
            $arrL = $script:Cfg.XR.MixerSnapLabels
            $arrN = $script:Cfg.XR.MixerSnapNumbers
            $arrC = $script:Cfg.XR.MixerSnapColors
            if (-not $arrL -or $arrL.Count -lt 8) { $arrL = @("", "", "", "", "", "", "", "") }
            if (-not $arrN -or $arrN.Count -lt 8) { $arrN = @(1, 2, 3, 4, 5, 6, 7, 8) }
            if (-not $arrC -or $arrC.Count -lt 8) { $arrC = @("", "", "", "", "", "", "", "") }
            $arrL[$idx] = $newTitle
            $arrN[$idx] = $newNum
            $arrC[$idx] = $newColor
            $script:Cfg.XR.MixerSnapLabels = $arrL
            $script:Cfg.XR.MixerSnapNumbers = $arrN
            $script:Cfg.XR.MixerSnapColors = $arrC
            try { Save-Settings | Out-Null } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (snapSaveBtn Click) #1' "Mixer: ignored error in Show-MixerPanel (snapSaveBtn Click) #1 - $($_.Exception.Message)" 300 } }

            # Update button appearance
            $btn = $script:_snapBtns[$idx]
            $btn.Tag.Title = $newTitle
            $btn.Tag.SnapNum = $newNum
            $btn.Tag.Color = $newColor
            $btn.Text = $newTitle
            if ($newColor -and $script:_snapColorMap.Contains($newColor)) {
                $rawSX = $script:_snapColorMap[$newColor]
                $btn.BackColor = [System.Drawing.Color]::FromArgb(
                    [int]($rawSX.R / 4), [int]($rawSX.G / 4), [int]($rawSX.B / 4)
                )
            }
            else {
                $btn.BackColor = [System.Drawing.Color]::FromArgb(45, 45, 45)
            }
            $btn.ForeColor = [System.Drawing.Color]::White
            $btn.Invalidate()
            $script:_snapEditPnl.Visible = $false
        })

    # Cancel button
    $snapCancelBtn = New-Object System.Windows.Forms.Button
    $snapCancelBtn.Text = "X"
    $snapCancelBtn.Size = [System.Drawing.Size]::new(32, 22)
    $snapCancelBtn.Location = [System.Drawing.Point]::new(68, 76)
    $snapCancelBtn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $snapCancelBtn.BackColor = [System.Drawing.Color]::FromArgb(90, 22, 22)
    $snapCancelBtn.ForeColor = [System.Drawing.Color]::White
    $snapCancelBtn.Font = New-Object System.Drawing.Font("Segoe UI", 8)
    $snapCancelBtn.Add_Click({ param($sc, $se) $script:_snapEditPnl.Visible = $false })

    $script:_snapEditPnl.Controls.Add($snapSaveBtn)
    $script:_snapEditPnl.Controls.Add($snapCancelBtn)
    $pSnap.Controls.Add($script:_snapEditPnl)

    # Right-click hold (2 s) timer → open edit overlay
    $script:_snapHoldTimer = New-Object System.Windows.Forms.Timer
    $script:_snapHoldTimer.Interval = 2000
    $script:_snapHoldTimer.Tag = -1   # index of button being held
    $script:_snapHoldTimer.Add_Tick({
            $script:_snapHoldTimer.Stop()
            $idx = [int]$script:_snapHoldTimer.Tag
            if ($idx -lt 0) { return }

            $btn = $script:_snapBtns[$idx]
            $editY = $btn.Location.Y - 2
            $maxY = $script:_snapEditPnl.Parent.Height - $script:_snapEditPnl.Height - 4
            if ($editY -gt $maxY) { $editY = $maxY }
            if ($editY -lt 28) { $editY = 28 }
            $script:_snapEditPnl.Location = [System.Drawing.Point]::new($btn.Location.X, $editY)

            # Populate controls from current button state
            $script:_snapEditPnl.Tag.ActiveIndex = $idx
            $script:_snapEditPnl.Tag.SelectedColor = [string]$btn.Tag.Color
            $script:_snapTitleTB.Text = [string]$btn.Tag.Title
            $script:_snapNumUD.Value = [Math]::Max(1, [Math]::Min(10, [int]$btn.Tag.SnapNum))

            # Highlight matching swatch
            $curC = [string]$btn.Tag.Color
            foreach ($c2 in $script:_snapEditPnl.Controls) {
                if ($c2 -is [System.Windows.Forms.Panel] -and
                    $c2.Tag -is [string] -and
                    $script:_snapColorNames -contains [string]$c2.Tag) {
                    $c2.BorderStyle = if ([string]$c2.Tag -eq $curC) {
                        [System.Windows.Forms.BorderStyle]::Fixed3D
                    }
                    else {
                        [System.Windows.Forms.BorderStyle]::FixedSingle
                    }
                }
            }

            $script:_snapEditPnl.Visible = $true
            $script:_snapEditPnl.BringToFront()
            $script:_snapTitleTB.Focus()
        })

    # Attach mouse handlers to all 8 snap buttons
    foreach ($sBtn in $script:_snapBtns) {
        $sBtn.Add_MouseDown({
                param($bs, $be)
                if ($be.Button -ne [System.Windows.Forms.MouseButtons]::Right) { return }
                # Toggle: right-click while overlay open → close it
                if ($script:_snapEditPnl.Visible) { $script:_snapEditPnl.Visible = $false; return }
                $script:_snapHoldTimer.Tag = $bs.Tag.Index
                $script:_snapHoldTimer.Start()
            })
        $sBtn.Add_MouseUp({
                param($bs, $be)
                if ($be.Button -eq [System.Windows.Forms.MouseButtons]::Right) {
                    $script:_snapHoldTimer.Stop(); return
                }
                # Left-click = load snapshot (only if a title is configured)
                if ($be.Button -ne [System.Windows.Forms.MouseButtons]::Left) { return }
                if ($script:_snapEditPnl.Visible) { return }
                $t = $bs.Tag
                if ([string]::IsNullOrEmpty($t.Title)) { return }
                # Auto Mode guard: button index 7 (snap #8) requires Auto Mode enabled in settings
                if ($t.Index -eq 7 -and -not $script:Cfg.XR.AutoModeEnabled) {
                    [System.Windows.Forms.MessageBox]::Show(
                        $script:form,
                        "Auto Mode is not enabled.`n`nTo use this snapshot, please:`n  1. Enable 'Enable Auto Mode' in XR Mixer Settings`n  2. Make sure Snapshot 8 on your X-Air mixer is set up for Auto Mode",
                        "Auto Mode Not Enabled",
                        [System.Windows.Forms.MessageBoxButtons]::OK,
                        [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                    return
                }
                Restore-XrSnapshot $t.SnapNum
                Log "Mixer Panel: Snapshot $($t.SnapNum) ('$($t.Title)') loaded"
            })
        $sBtn.Add_MouseLeave({
                param($bs, $be)
                $script:_snapHoldTimer.Stop()
            })
    }

    # ---- Meter + level refresh timer (100 ms) ----
    $script:_mixerPanelTimer = New-Object System.Windows.Forms.Timer
    $script:_mixerPanelTimer.Interval = 100
    $script:_mixerPanelTimer.Add_Tick({
            try {
                if (-not $script:_mixerPanel -or $script:_mixerPanel.IsDisposed) {
                    $script:_mixerPanelTimer.Stop(); return
                }

                # Invalidate all meter panels so Paint handlers redraw
                for ($ti = 0; $ti -lt 10; $ti++) {
                    $mp = $script:_mixerMeterPanels[$ti]
                    if ($mp -and -not $mp.IsDisposed) { $mp.Invalidate() }
                }

                # Update input channel level labels
                for ($ti = 0; $ti -lt 9; $ti++) {
                    $dBt = try { [double](Get-XrMeterLevel ($ti + 1)) } catch { -90.0 }
                    $ll = $script:_mixerLevelLabels[$ti]
                    if ($ll -and -not $ll.IsDisposed) {
                        $txt = if ($dBt -le -89.0) { "-inf" } else { ("{0:F0}" -f $dBt) + "dB" }
                        if ($ll.Text -ne $txt) { $ll.Text = $txt }
                    }
                }

                # ---- Limiter: fire when fader is between -0.5 dB and +10 dB and input exceeds threshold ----
                if ($script:Cfg.XR.LimiterEnabled) {
                    $limThreshDB = [double]$script:Cfg.XR.LimiterThresholdDB
                    $limSnapMS = [int]$script:Cfg.XR.LimiterSnapBackSec * 1000
                    $limNow = Get-Date
                    for ($li = 0; $li -lt 9; $li++) {
                        $limCh = $li + 1
                        # Skip channel if still in cooldown
                        $limCool = $script:_limiterChCoolUntil[$limCh]
                        if ($null -ne $limCool -and $limNow -lt $limCool) { continue }
                        # Get current fader position from cache
                        $limLinear = if ($script:_cachedFaders -and $script:_cachedFaders.Contains($limCh)) { [double]$script:_cachedFaders[$limCh] } else { 0.75 }
                        $limFaderDB = [double](ConvertTo-Decibels $limLinear)
                        # Only act if fader is between -0.5 dB and +10 dB,
                        # UNLESS a snap-back is already pending (limiter previously fired and
                        # reduced the fader to -3 dB — that value is below -0.5 dB so without
                        # this exception the snap-back elseif block would never be reached)
                        if (($limFaderDB -lt -0.5 -or $limFaderDB -gt 10.0) -and -not $script:_limiterPreValue.Contains($limCh)) { continue }
                        # Check pre-fader input level
                        $limLevelDB = try { [double](Get-XrMeterLevel $limCh) } catch { -90.0 }
                        if ($limLevelDB -gt $limThreshDB) {
                            # Store pre-reduction fader value the first time limiter fires on this channel
                            if (-not $script:_limiterPreValue.Contains($limCh)) {
                                $script:_limiterPreValue[$limCh] = $limLinear
                            }
                            $script:_limiterBelowSince.Remove($limCh)
                            $limNewLinear = ConvertTo-LinearFader -3.0
                            Write-XrFaderPosition $limCh $limNewLinear
                            # Update visual
                            $liFb = $script:_mixerFaderBars[$li]
                            if ($liFb -and -not $liFb.IsDisposed) {
                                $liFb.Tag.Value = [int]($limNewLinear * 1000); $liFb.Invalidate()
                            }
                            $liFl = $script:_mixerFaderLabels[$li]
                            if ($liFl -and -not $liFl.IsDisposed) { $liFl.Text = "-3.0dB" }
                            # 3 second cooldown before firing again on same channel
                            $script:_limiterChCoolUntil[$limCh] = $limNow.AddMilliseconds(3000)
                            Log "Limiter: Ch$limCh input $([Math]::Round($limLevelDB,1)) dB exceeded $limThreshDB dB — fader reduced to -3 dB"
                        }
                        elseif ($script:_limiterPreValue.Contains($limCh)) {
                            # Level is below threshold and we have a stored pre-reduction value — track snap-back timer
                            if (-not $script:_limiterBelowSince.Contains($limCh)) {
                                $script:_limiterBelowSince[$limCh] = $limNow
                            }
                            elseif (($limNow - $script:_limiterBelowSince[$limCh]).TotalMilliseconds -ge $limSnapMS) {
                                # Snap fader back to original value
                                $limRestoreLinear = [double]$script:_limiterPreValue[$limCh]
                                Write-XrFaderPosition $limCh $limRestoreLinear
                                $limRestoreDB = [Math]::Round([double](ConvertTo-Decibels $limRestoreLinear), 1)
                                # Update visual
                                $liFb = $script:_mixerFaderBars[$li]
                                if ($liFb -and -not $liFb.IsDisposed) {
                                    $liFb.Tag.Value = [int]($limRestoreLinear * 1000); $liFb.Invalidate()
                                }
                                $liFl = $script:_mixerFaderLabels[$li]
                                if ($liFl -and -not $liFl.IsDisposed) { $liFl.Text = "${limRestoreDB}dB" }
                                $script:_limiterPreValue.Remove($limCh)
                                $script:_limiterBelowSince.Remove($limCh)
                                Log "Limiter: Ch$limCh level below threshold for $($script:Cfg.XR.LimiterSnapBackSec)s — fader restored to ${limRestoreDB} dB"
                            }
                        }
                    }
                }

                # Update master level label — same source as bar graph: peak of all 9 input channels
                $ll9 = $script:_mixerLevelLabels[9]
                if ($ll9 -and -not $ll9.IsDisposed) {
                    $mDB9 = -90.0
                    for ($cm9 = 1; $cm9 -le 9; $cm9++) {
                        $cv9 = try { [double](Get-XrMeterLevel $cm9) } catch { -90.0 }
                        if ($cv9 -gt $mDB9) { $mDB9 = $cv9 }
                    }
                    $txt9 = if ($mDB9 -le -89.0) { "-inf" } else { ("{0:F0}" -f $mDB9) + "dB" }
                    if ($ll9.Text -ne $txt9) { $ll9.Text = $txt9 }
                }
            }
            catch { Log "MixerPanel timer error: $_" }
        })
    $script:_mixerPanelTimer.Start()

    # ---- Cleanup when panel is closed ----
    $frmM.Add_FormClosed({
            try {
                if ($script:_mixerPanelTimer) {
                    $script:_mixerPanelTimer.Stop()
                    $script:_mixerPanelTimer.Dispose()
                    $script:_mixerPanelTimer = $null
                }
                if ($script:_meterBrushes) {
                    foreach ($mb in $script:_meterBrushes.Values) { try { $mb.Dispose() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (frmM FormClosed) #1' "Mixer: ignored error in Show-MixerPanel (frmM FormClosed) #1 - $($_.Exception.Message)" 300 } } }
                    $script:_meterBrushes = $null
                }
                $script:_mixerPanel = $null
                $script:_mixBtnScan = $null; $script:_mixLblIP = $null; $script:_mixBtnSize = $null
                try { if ($script:_mixSizeMenu -and -not $script:_mixSizeMenu.IsDisposed) { $script:_mixSizeMenu.Close() } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (frmM FormClosed) #2' "Mixer: ignored error in Show-MixerPanel (frmM FormClosed) #2 - $($_.Exception.Message)" 300 } }
                # Only save MixerPanelEnabled=$false when the USER closes the panel,
                # NOT when the main app is exiting (it would overwrite the saved $true)
                if (-not $script:_appExiting -and -not $script:_mixerReopeningForScale) {
                    $script:Cfg.XR.MixerPanelEnabled = $false
                    try { Save-Settings | Out-Null } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (frmM FormClosed) #3' "Mixer: ignored error in Show-MixerPanel (frmM FormClosed) #3 - $($_.Exception.Message)" 300 } }
                    try { if ($script:chkMixerPanel -and -not $script:chkMixerPanel.IsDisposed) { $script:chkMixerPanel.Checked = $false } } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (frmM FormClosed) #4' "Mixer: ignored error in Show-MixerPanel (frmM FormClosed) #4 - $($_.Exception.Message)" 300 } }
                }
            }
            catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (frmM FormClosed) #5' "Mixer: ignored error in Show-MixerPanel (frmM FormClosed) #5 - $($_.Exception.Message)" 300 } }
        })

    # Show without owner first so WinForms cannot override the Manual size/position.
    # Then assign Owner after Show() — Windows uses it to pin the mixer to the same
    # virtual desktop as the main form without affecting layout.
    $frmM.Show()
    $frmM.Owner = $script:form
    # Save mixer size when user resizes it
    $frmM.Add_ResizeEnd({
            # Mixer height always matches main form — nothing to save on resize
        })
    # Re-apply location after Show() to guarantee WinForms honours it
    $frmM.Location = [System.Drawing.Point]::new($panelX, $panelY)
    Sync-MixerToShell
    $frmM.BringToFront()
    $frmM.Activate()
    # Deep repaint after layout settles so all custom-drawn controls colour correctly
    $repaintTimer = New-Object System.Windows.Forms.Timer
    $repaintTimer.Interval = 120
    $repaintTimer.Add_Tick({
            $this.Stop(); $this.Dispose()
            $frmM = $script:_mixerPanel
            try { Sync-MixerToShell } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (repaintTimer Tick) #1' "Mixer: ignored error in Show-MixerPanel (repaintTimer Tick) #1 - $($_.Exception.Message)" 300 } }
            try {
                if ($frmM -and -not $frmM.IsDisposed) {
                    $frmM.Invalidate($true)
                    $frmM.Update()
                }
            }
            catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (repaintTimer Tick) #2' "Mixer: ignored error in Show-MixerPanel (repaintTimer Tick) #2 - $($_.Exception.Message)" 300 } }
        })
    $repaintTimer.Start()
    # Set XR status in title bar (deferred 50 ms so form renders first)
    $xrTitleInitTimer = New-Object System.Windows.Forms.Timer
    $xrTitleInitTimer.Interval = 50
    $xrTitleInitTimer.Add_Tick({
            $this.Stop(); $this.Dispose()
            $frmM = $script:_mixerPanel
            try {
                $titIP = try { [string]$script:Cfg.XR.MixerIP } catch { "" }
                # Uses the status the background check already knows (no network wait here)
                $online = [bool]$script:_xrWasOnline
                Set-XrPanelOnlineLabel $online $titIP
                if ($frmM -and -not $frmM.IsDisposed) {
                    $frmM.Text = if ($online) { "XR Mixer Panel  |  $titIP  |  XR: Online ✓" } else { "XR Mixer Panel  |  $titIP  |  XR: Offline ✗" }
                }
            }
            catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel (xrTitleInitTimer Tick) #1' "Mixer: ignored error in Show-MixerPanel (xrTitleInitTimer Tick) #1 - $($_.Exception.Message)" 300 } }
        })
    $xrTitleInitTimer.Start()
    # Apply dark title bar via DWM (Windows 10 1903+ / Windows 11)
    try {
        if (-not ([System.Management.Automation.PSTypeName]'DwmDarkTitle').Type) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public class DwmDarkTitle {
    [DllImport("dwmapi.dll")]
    public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);
}
'@
        }
        $dwmDark = [int]$script:_mixerDark
        [DwmDarkTitle]::DwmSetWindowAttribute($frmM.Handle, 20, [ref]$dwmDark, 4) | Out-Null
    }
    catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Show-MixerPanel #6' "Mixer: ignored error in Show-MixerPanel #6 - $($_.Exception.Message)" 300 } }
    # Fetch actual fader positions from mixer as soon as panel opens
    $st0 = New-Object System.Windows.Forms.Timer
    $st0.Interval = 300
    $st0.Add_Tick({ $this.Stop(); $this.Dispose(); Sync-XrMixerFaders })
    $st0.Start()
}
function Hide-MixerPanel {
    if ($script:_mixerPanel -and -not $script:_mixerPanel.IsDisposed) {
        try { $script:_mixerPanel.Close() } catch { if (${function:Write-ThrottledLog}) { Write-ThrottledLog 'catch Hide-MixerPanel #1' "Mixer: ignored error in Hide-MixerPanel #1 - $($_.Exception.Message)" 300 } }
    }
}

