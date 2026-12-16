<#
  Zoom UI Automation read-only probe.

  Question it answers: does Zoom's accessibility tree become expensive to read when a microphone changes state?

  READ ONLY. It only reads: window list, element names and row names (UI Automation FindAll / Current.Name / Cached.Name).
  It never clicks, never sends keys, never changes focus, never writes to Zoom, and does not touch JWL Assistant.
  Participant names are NOT written anywhere: only counts and the status words (muted/unmuted, video, active speaker).

  Every -IntervalSec seconds it times four different reads:
    TileRead_ms   - re-reading the one element remembered as "your video tile" (what the app does every 5 s)
    List_ms       - reading the direct rows of the Participants list (the new fallback, and what Hand Alert does)
    Window_ms     - listing Zoom's meeting windows (cheap, for reference)
    FullSearch_ms - the full pane search over the whole meeting window (what the app does after the tile is lost);
                    run every -FullSearchEverySec seconds and whenever the remembered tile went stale (at most every 20 s)
  and records: rows, how many OTHER participants are unmuted, raised hands, your own mic state, number of panes, Zoom CPU %.
  Event lines are printed when your mic, the number of unmuted others, or the stale state of the tile changes.

  Use:   pwsh -File zoom_uia_probe.ps1 -Minutes 10      (or powershell.exe -File ...; stop early with Ctrl+C)
  Output: CSV in %TEMP%\zoom_uia_probe_<time>.csv and a summary at the end (also saved next to the CSV as .txt).
  Suggested test: 2 min with every mic muted, then unmute ONE mic (note the time), talk for 2 min, mute, 2 min again.
  The probe's own reads load Zoom a little; run it with the app's normal scans on for a realistic picture, or closed for a clean one.
#>
param(
    [int]$IntervalSec = 5,
    [int]$FullSearchEverySec = 30,
    [double]$Minutes = 10,
    [string]$DisplayName = '',
    [string]$OutFile = '',
    [switch]$Diagnose   # one-off: list every Zoom top-level window and find where "Meeting tools" really lives (can take 10-30 s), then run as normal
)

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$AE = [System.Windows.Automation.AutomationElement]
$TS = [System.Windows.Automation.TreeScope]
$root = $AE::RootElement
$inv = [System.Globalization.CultureInfo]::InvariantCulture

if (-not $DisplayName) {
    try {
        $cfg = Get-Content (Join-Path $env:APPDATA 'JWL-OBS-Assistant\settings.json') -Raw -ErrorAction Stop | ConvertFrom-Json
        $DisplayName = [string]$cfg.Zoom.JoinDisplayName
    }
    catch { $DisplayName = '' }
}
if ([string]::IsNullOrWhiteSpace($DisplayName)) { throw 'Display name not found in settings.json: run with -DisplayName "<your Zoom name>"' }
if (-not $OutFile) { $OutFile = Join-Path $env:TEMP ("zoom_uia_probe_{0}.csv" -f (Get-Date -Format 'yyyyMMdd_HHmmss')) }

$partRowRx = '(?i)(computer|phone|telephone|dial[- ]?in) audio|audio (muted|unmuted|on|off)|video (on|off)|no video|press tab for more options'
$meMarkRx = '\((?:[^)]*,\s*)?me\)'
$nameCond = New-Object System.Windows.Automation.PropertyCondition($AE::NameProperty, 'Zoom Meeting')
$winType = New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, [System.Windows.Automation.ControlType]::Window)
$winCond = New-Object System.Windows.Automation.AndCondition($nameCond, $winType)
$paneCond = New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, [System.Windows.Automation.ControlType]::Pane)
$itemCond = New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, [System.Windows.Automation.ControlType]::ListItem)

function Get-CachedNames($Parent, $Scope, $Cond) {
    # FindAll with the names fetched in the same call; returns @{ Names = list of names; Count }
    $cr = New-Object System.Windows.Automation.CacheRequest
    $cr.Add($AE::NameProperty)
    $act = $cr.Activate()
    $els = $null
    try { $els = $Parent.FindAll($Scope, $Cond) } finally { $act.Dispose() }
    $names = New-Object System.Collections.Generic.List[string]
    $elList = New-Object System.Collections.Generic.List[object]
    if ($els) {
        for ($i = 0; $i -lt $els.Count; $i++) {
            $n = ''; try { $n = [string]$els.Item($i).Cached.Name } catch { $n = '' }
            $names.Add($n); $elList.Add($els.Item($i))
        }
    }
    return @{ Names = $names; Elements = $elList }
}

function Get-StatusWords([string]$Name) {
    # Only status words, never a person's name
    $w = @()
    if ($Name -match '(?i)\bunmuted\b') { $w += 'unmuted' } elseif ($Name -match '(?i)\bmuted\b') { $w += 'muted' }
    if ($Name -match '(?i)video off') { $w += 'video-off' } elseif ($Name -match '(?i)video on') { $w += 'video-on' }
    if ($Name -match '(?i)active speaker') { $w += 'speaker' }
    return ($w -join '+')
}

$script:tile = $null
$script:list = $null
$script:lastFull = [DateTime]::MinValue
$script:lastDiscover = [DateTime]::MinValue
$script:lastV6 = [DateTime]::MinValue
$script:prev = @{ OwnMic = ''; Others = -1; Stale = $false }
$rows = New-Object System.Collections.Generic.List[object]
$cpuPrev = $null; $cpuPrevAt = $null
$cores = [Environment]::ProcessorCount

function Get-ZoomCpuMs {
    $sum = 0.0
    foreach ($n in 'Zoom', 'CptHost') {
        foreach ($p in @(Get-Process -Name $n -ErrorAction SilentlyContinue)) { try { $sum += $p.TotalProcessorTime.TotalMilliseconds } catch { $sum += 0 } finally { $p.Dispose() } }
    }
    return $sum
}

# Full pane search over the meeting windows (as the app does after the tile is lost). Returns ms, pane count; remembers the tile.
function Invoke-FullSearch($Wins) {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $panes = 0
    $found = $null
    foreach ($w in $Wins) {
        $r = Get-CachedNames $w $TS::Subtree $paneCond
        $panes += $r.Names.Count
        if (-not $found) {
            for ($i = 0; $i -lt $r.Names.Count; $i++) { if ($r.Names[$i] -and $r.Names[$i] -like "*$DisplayName*") { $found = $r.Elements[$i]; break } }
        }
    }
    $sw.Stop()
    if ($found) { $script:tile = $found }
    return @{ Ms = [int]$sw.ElapsedMilliseconds; Panes = $panes; Found = [bool]$found }
}

# The app's "v6" fallback: find the meeting window with a desktop-wide Subtree search and read pane names one by one (no cache request).
# The app has a note that Zoom sometimes shows only an empty window frame to the normal search while this method sees everything.
function Invoke-V6Search {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $panes = 0; $found = $false
    try {
        $w = $root.FindFirst($TS::Subtree, $winCond)
        if ($w) {
            $all = $w.FindAll($TS::Subtree, $paneCond)
            $panes = $all.Count
            for ($i = 0; $i -lt $all.Count; $i++) {
                $n = ''; try { $n = [string]$all.Item($i).Current.Name } catch { $n = '' }
                if ($n -and $n -like "*$DisplayName*") { $script:tile = $all.Item($i); $found = $true; break }
            }
        }
    }
    catch { $found = $false }
    $sw.Stop()
    return @{ Ms = [int]$sw.ElapsedMilliseconds; Panes = $panes; Found = $found }
}

# What kinds of elements the window exposes (counts only; no names)
function Get-TypeCounts($Wins) {
    $parts = @()
    foreach ($w in $Wins) {
        try {
            $els = $w.FindAll($TS::Subtree, [System.Windows.Automation.Condition]::TrueCondition)
            $h = @{}
            for ($i = 0; $i -lt [Math]::Min($els.Count, 2000); $i++) { $t = ''; try { $t = $els.Item($i).Current.ControlType.ProgrammaticName -replace '^ControlType\.', '' } catch { $t = '?' }; $h[$t] = 1 + [int]$h[$t] }
            $parts += ("{0} elements: {1}" -f $els.Count, (($h.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 6 | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ' '))
        }
        catch { $parts += 'unreadable' }
    }
    return ($parts -join ' | ')
}

# Finds the Participants list: the parent of the user's own row ("(me)" mark). Returns ms.
function Invoke-ListDiscovery($Wins) {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    foreach ($w in $Wins) {
        $r = Get-CachedNames $w $TS::Subtree $itemCond
        for ($i = 0; $i -lt $r.Names.Count; $i++) {
            $n = $r.Names[$i]
            if ($n -match $partRowRx -and $n -match $meMarkRx) {
                try { $script:list = [System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($r.Elements[$i]) } catch { $script:list = $null }
                break
            }
        }
        if ($script:list) { break }
    }
    $sw.Stop()
    return [int]$sw.ElapsedMilliseconds
}

function Invoke-Diagnose {
    # Read-only. 1) every top-level window owned by a Zoom process, whatever its name; 2) where the element "Meeting tools" really is.
    Write-Host '--- diagnose 1/2: top-level windows of the Zoom processes (any name) ---' -ForegroundColor Cyan
    $zpids = @()
    foreach ($n in 'Zoom', 'CptHost', 'zCrashReport64', 'ZoomWebviewHost') { foreach ($p in @(Get-Process -Name $n -ErrorAction SilentlyContinue)) { $zpids += $p.Id; $p.Dispose() } }
    Write-Host ("Zoom-related process ids: {0}" -f (($zpids | Sort-Object -Unique) -join ', '))
    $kids = $root.FindAll($TS::Children, [System.Windows.Automation.Condition]::TrueCondition)
    $shown = 0
    for ($i = 0; $i -lt $kids.Count; $i++) {
        $k = $kids.Item($i)
        $kp = 0; try { $kp = $k.Current.ProcessId } catch { continue }
        if ($zpids -notcontains $kp) { continue }
        $shown++
        $b = $k.Current.BoundingRectangle
        $cnt = -1; try { $cnt = $k.FindAll($TS::Subtree, [System.Windows.Automation.Condition]::TrueCondition).Count } catch { $cnt = -1 }
        Write-Host ("  pid={0} class={1} name='{2}' {3}x{4}{5} elements={6}" -f $kp, $k.Current.ClassName, $k.Current.Name, [int]$b.Width, [int]$b.Height, $(if ($k.Current.IsOffscreen) { ' OFFSCREEN' } else { '' }), $cnt)
    }
    if ($shown -eq 0) { Write-Host '  (no top-level Zoom windows visible to this process)' }
    Write-Host '--- diagnose 2/2: desktop-wide search for the element named "Meeting tools" (can take a while) ---' -ForegroundColor Cyan
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $mt = $null
    try { $mt = $root.FindFirst($TS::Subtree, (New-Object System.Windows.Automation.PropertyCondition($AE::NameProperty, 'Meeting tools'))) } catch { $mt = $null }
    $sw.Stop()
    if (-not $mt) { Write-Host ("  not found after {0} ms: Zoom's toolbar is not visible to UI Automation from this process" -f $sw.ElapsedMilliseconds); return }
    Write-Host ("  found after {0} ms. Chain from the element up to the desktop:" -f $sw.ElapsedMilliseconds)
    $cur = $mt
    for ($d = 0; $d -lt 12 -and $cur; $d++) {
        try { Write-Host ("   {0}{1} class={2} name='{3}' pid={4}" -f ('  ' * $d), $cur.Current.ControlType.ProgrammaticName, $cur.Current.ClassName, $cur.Current.Name, $cur.Current.ProcessId) } catch { break }
        try { $cur = [System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($cur) } catch { break }
    }
}

function Write-Summary {
    $out = New-Object System.Collections.Generic.List[string]
    $out.Add("Zoom UIA probe summary  ($($rows.Count) samples, interval $IntervalSec s)")
    $med = { param($v) $s = @($v | Sort-Object); if ($s.Count -eq 0) { return 'n/a' }; if ($s.Count % 2) { return $s[[int](($s.Count - 1) / 2)] } else { return [math]::Round(($s[$s.Count / 2 - 1] + $s[$s.Count / 2]) / 2, 0) } }
    $line = { param($label, $set, $prop) $v = @($set | Where-Object { $null -ne $_.$prop } | ForEach-Object { [double]$_.$prop }); if ($v.Count -eq 0) { return ("{0,-44} n=0" -f $label) }; return ("{0,-44} n={1,3}  median {2,6} ms   max {3,6} ms" -f $label, $v.Count, (& $med $v), [int](($v | Measure-Object -Maximum).Maximum)) }
    $groups = @(
        @{ L = 'all samples'; S = $rows },
        @{ L = 'nobody unmuted (others), you muted'; S = @($rows | Where-Object { $_.Others -eq 0 -and $_.OwnRowMic -ne 'unmuted' }) },
        @{ L = 'you unmuted'; S = @($rows | Where-Object { $_.OwnRowMic -eq 'unmuted' }) },
        @{ L = '1 or more OTHER participants unmuted'; S = @($rows | Where-Object { $_.Others -ge 1 }) }
    )
    foreach ($g in $groups) {
        $out.Add('')
        $out.Add("[$($g.L)]  samples: $(@($g.S).Count)")
        $out.Add('  ' + (& $line 'one-element read (your tile)' $g.S 'TileRead_ms'))
        $out.Add('  ' + (& $line 'Participants list rows read' $g.S 'List_ms'))
        $out.Add('  ' + (& $line 'meeting window list' $g.S 'Window_ms'))
        $out.Add('  ' + (& $line 'full pane search' $g.S 'FullSearch_ms'))
        $cpu = @($g.S | Where-Object { $null -ne $_.ZoomCpuPct } | ForEach-Object { [double]$_.ZoomCpuPct })
        if ($cpu.Count) { $out.Add(("  {0,-42} median {1:N1}%  max {2:N1}%  (of the whole CPU)" -f 'Zoom CPU', (& $med $cpu), ($cpu | Measure-Object -Maximum).Maximum)) }
    }
    $fs = @($rows | Where-Object { $_.FullSearch_ms -ne $null -and $_.Panes -gt 0 })
    if ($fs.Count -ge 2) {
        $out.Add('')
        $out.Add('Full pane search cost per pane (ms): ' + (($fs | ForEach-Object { [math]::Round([double]$_.FullSearch_ms / $_.Panes, 1) } | Measure-Object -Average).Average).ToString('N1', $inv) + '  (panes: ' + (($fs | Measure-Object Panes -Minimum).Minimum) + '-' + (($fs | Measure-Object Panes -Maximum).Maximum) + ')')
    }
    $stale = @($rows | Where-Object { $_.TileStale -eq 'True' }).Count
    $out.Add('')
    $out.Add("Samples where the remembered tile was stale (name no longer yours): $stale")
    $out.Add('')
    $out.Add('How to read it: if "one-element read", "list rows read" and "full pane search" stay about the same whether a mic is open or not, the tree is not')
    $out.Add('more expensive during mic changes; a mic change only costs when it makes the tile stale and triggers a full search. If they rise in the')
    $out.Add('"unmuted" groups, Zoom answers slower while someone talks (check "Zoom CPU" too).')
    $txt = $out -join [Environment]::NewLine
    Write-Host ''
    Write-Host $txt
    try { Set-Content -Path ([IO.Path]::ChangeExtension($OutFile, '.txt')) -Value $txt -Encoding UTF8 } catch { Write-Host "could not save summary: $_" }
}

Write-Host "Zoom UIA probe (read only). Display name: '$DisplayName'. Interval $IntervalSec s, full search every $FullSearchEverySec s, $Minutes min. Ctrl+C stops early."
$isAdmin = $false
try { $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } catch { $isAdmin = $false }
Write-Host "Probe runs as: $(if ($isAdmin) { 'ELEVATED (administrator)' } else { 'normal user (not elevated)' }), PowerShell $($PSVersionTable.PSVersion), apartment $([Threading.Thread]::CurrentThread.GetApartmentState())"
if ($PSVersionTable.PSVersion.Major -ge 7) {
    Write-Host "NOTE: this is PowerShell $($PSVersionTable.PSVersion). JWL Assistant runs in Windows PowerShell 5.1. If the tree looks empty (a few panes only), run: powershell.exe -File `"$PSCommandPath`" -Minutes $Minutes" -ForegroundColor Cyan
}
Write-Host "CSV: $OutFile"
if ($Diagnose) { try { Invoke-Diagnose } catch { Write-Host "diagnose failed: $_" } }
$endAt = (Get-Date).AddMinutes($Minutes)
try {
    while ((Get-Date) -lt $endAt) {
        $cycleStart = Get-Date
        $note = ''
        # --- windows
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $wins = @()
        try { $all = $root.FindAll($TS::Children, $winCond); for ($i = 0; $i -lt $all.Count; $i++) { $wins += $all.Item($i) } } catch { $wins = @() }
        $sw.Stop(); $winMs = [int]$sw.ElapsedMilliseconds
        $row = [ordered]@{ Time = $cycleStart.ToString('HH:mm:ss'); Window_ms = $winMs; Windows = $wins.Count; TileRead_ms = $null; TileStale = ''; TileStatus = ''; List_ms = $null; Rows = $null; Others = $null; Hands = $null; OwnRowMic = ''; FullSearch_ms = $null; Panes = $null; ZoomCpuPct = $null; Note = '' }
        if ($wins.Count -eq 0) {
            $note = 'no-Zoom-meeting-window '
            $script:tile = $null; $script:list = $null
        }
        else {
            # --- the remembered tile: a one-element read
            $stale = $false
            if ($script:tile) {
                $sw.Restart()
                $tn = $null
                try { $tn = [string]$script:tile.Current.Name } catch { $tn = $null }
                $sw.Stop(); $row.TileRead_ms = [int]$sw.ElapsedMilliseconds
                if ($null -eq $tn -or $tn -notlike "*$DisplayName*") { $stale = $true; $script:tile = $null } else { $row.TileStatus = Get-StatusWords $tn }
                $row.TileStale = [string]$stale
            }
            # --- the Participants list rows: direct children read
            if ($script:list) {
                $sw.Restart()
                $r = $null
                try { $r = Get-CachedNames $script:list $TS::Children $itemCond } catch { $r = $null }
                $sw.Stop(); $row.List_ms = [int]$sw.ElapsedMilliseconds
                if ($r -and $r.Names.Count -gt 0) {
                    $row.Rows = $r.Names.Count
                    $others = 0; $hands = 0; $own = ''
                    foreach ($n in $r.Names) {
                        if ($n -match $meMarkRx) { $own = Get-StatusWords $n; continue }
                        if ($n -match '(?i)\bunmuted\b') { $others++ }
                        if ($n -match '(?i)raised hand|hand raised|lower hand') { $hands++ }
                    }
                    $row.Others = $others; $row.Hands = $hands; $row.OwnRowMic = ($own -replace '\+.*$', '')
                }
                else { $script:list = $null; $note += 'list-lost ' }
            }
            # --- full pane search: on schedule, or when the tile is missing/stale (at most every 20 s)
            $sinceFull = ((Get-Date) - $script:lastFull).TotalSeconds
            if ($sinceFull -ge $FullSearchEverySec -or (-not $script:tile -and $sinceFull -ge 20)) {
                $fs = Invoke-FullSearch $wins
                $script:lastFull = Get-Date
                $row.FullSearch_ms = $fs.Ms; $row.Panes = $fs.Panes
                if (-not $fs.Found) {
                    # Say what the meeting window(s) look like, to tell a minimized / mini / half-built window from a closed Participants panel
                    $wi = foreach ($w in $wins) {
                        try { $b = $w.Current.BoundingRectangle; $off = $w.Current.IsOffscreen; "{0}x{1}{2} pid={3} class={4} title='{5}'" -f [int]$b.Width, [int]$b.Height, $(if ($off) { ' OFFSCREEN' } else { '' }), $w.Current.ProcessId, $w.Current.ClassName, $w.Current.Name } catch { 'unreadable' }
                    }
                    $note += "tile-not-found [windows: $($wi -join '; ')] "
                    # Diagnose an (almost) empty tree: element types, and the app's desktop-wide fallback search (at most once a minute)
                    if ($fs.Panes -lt 20) {
                        $note += "[types: $(Get-TypeCounts $wins)] "
                        if (((Get-Date) - $script:lastV6).TotalSeconds -ge 60) {
                            $script:lastV6 = Get-Date
                            $v6 = Invoke-V6Search
                            $note += "[desktop-wide search: $($v6.Ms) ms, $($v6.Panes) panes, tile found=$($v6.Found)] "
                        }
                    }
                }
            }
            if (-not $script:list -and ((Get-Date) - $script:lastDiscover).TotalSeconds -ge 30) {
                $script:lastDiscover = Get-Date
                $dm = Invoke-ListDiscovery $wins
                $note += "list-search=${dm}ms$(if ($script:list) { '(found)' } else { '(not found: open the Participants panel)' }) "
            }
        }
        # --- Zoom CPU share over the last cycle
        $cpuNow = Get-ZoomCpuMs
        if ($null -ne $cpuPrev -and $cpuPrevAt) {
            $wall = ((Get-Date) - $cpuPrevAt).TotalMilliseconds
            if ($wall -ge 1000 -and $cpuNow -ge $cpuPrev) { $row.ZoomCpuPct = [math]::Round((($cpuNow - $cpuPrev) / $wall) * 100.0 / $cores, 2) }
        }
        $cpuPrev = $cpuNow; $cpuPrevAt = Get-Date
        $row.Note = $note.Trim()
        $o = [pscustomobject]$row
        $rows.Add($o)

        # --- event lines
        $ownNow = if ($o.OwnRowMic) { $o.OwnRowMic } else { ($o.TileStatus -replace '\+.*$', '') }
        if ($ownNow -and $ownNow -ne $script:prev.OwnMic) { Write-Host ("{0}  EVENT your mic: {1}" -f $o.Time, $ownNow) -ForegroundColor Yellow; $script:prev.OwnMic = $ownNow }
        if ($null -ne $o.Others -and $o.Others -ne $script:prev.Others) { Write-Host ("{0}  EVENT other participants unmuted: {1}" -f $o.Time, $o.Others) -ForegroundColor Yellow; $script:prev.Others = $o.Others }
        if ($o.TileStale -eq 'True' -and -not $script:prev.Stale) { Write-Host ("{0}  EVENT remembered tile went stale (name no longer yours)" -f $o.Time) -ForegroundColor Magenta }
        if ($o.TileStale -ne '') { $script:prev.Stale = ($o.TileStale -eq 'True') }
        Write-Host ("{0}  tile {1,5} ms  list {2,5} ms ({3} rows, {4} others unmuted)  full {5,5} ms ({6} panes)  zoomCPU {7}%  {8}" -f $o.Time,
            $(if ($null -ne $o.TileRead_ms) { $o.TileRead_ms } else { '-' }), $(if ($null -ne $o.List_ms) { $o.List_ms } else { '-' }),
            $(if ($null -ne $o.Rows) { $o.Rows } else { '-' }), $(if ($null -ne $o.Others) { $o.Others } else { '-' }),
            $(if ($null -ne $o.FullSearch_ms) { $o.FullSearch_ms } else { '-' }), $(if ($null -ne $o.Panes) { $o.Panes } else { '-' }),
            $(if ($null -ne $o.ZoomCpuPct) { $o.ZoomCpuPct.ToString('N1', $inv) } else { '-' }), $o.Note)

        $elapsed = ((Get-Date) - $cycleStart).TotalSeconds
        if ($elapsed -lt $IntervalSec) { Start-Sleep -Milliseconds ([int](($IntervalSec - $elapsed) * 1000)) }
    }
}
finally {
    try { $rows | Export-Csv -Path $OutFile -NoTypeInformation -Encoding UTF8 } catch { Write-Host "could not save CSV: $_" }
    if ($rows.Count -gt 0) { Write-Summary } else { Write-Host 'No samples recorded.' }
}
