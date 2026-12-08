param([string]$RunDir, [int]$MaxMinutes = 120)
# Event recorder for the live tests of v7.0.23c: appends timestamped, filtered lines from the app log, the newest OBS log and obs-virtualcam.txt.
$appLogPath = { "$env:APPDATA\JWL-OBS-Assistant\logs\app_{0}.log" -f (Get-Date -f 'yyyyMMdd') }
$out = Join-Path $RunDir 'events.log'
function E([string]$src, [string]$m) { Add-Content $out ('{0} [{1}] {2}' -f (Get-Date -f 'HH:mm:ss.fff'), $src, $m) }
function Read-Tail([string]$path, [ref]$pos) {
    try {
        $fs = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite')
        if ($pos.Value -gt $fs.Length) { $pos.Value = 0 }
        $fs.Seek($pos.Value, 'Begin') | Out-Null
        $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8); $t = $sr.ReadToEnd(); $pos.Value = $fs.Position; $sr.Dispose(); $fs.Dispose(); return $t
    } catch { return '' }
}
$appPat = 'camera format|camera preview|camera feed|camera media|Virtual Camera|UI stall|Auto Toggle|Auto started|OCR state|OBS status|OBS: |Connect-Obs|Auto-connect: (SUCCESS|attempt)|rror|ail|xception|Session (started|ended)|Ready \(v|Zoom (status|participant)|PTZ|Auto Frame|Closing|Slow tick'
$obsPat = 'Virtual output|output resolution|fps:\s+\d+/|video settings reset|Shutting down|Command Line|Virtual Camera'
$appPos = 0; $appFile = ''; $obsPos = 0; $obsFile = ''; $vcTxt = ''
$deadline = (Get-Date).AddMinutes($MaxMinutes)
E 'events' 'recorder started'
while ((Get-Date) -lt $deadline -and -not (Test-Path (Join-Path $RunDir 'STOP'))) {
    $al = & $appLogPath
    if ($al -ne $appFile) { $appFile = $al; $appPos = if (Test-Path $al) { (Get-Item $al).Length } else { 0 } }
    foreach ($ln in ((Read-Tail $appFile ([ref]$appPos)) -split "`r?`n")) { if ($ln -and $ln -notmatch '^\[[\d:]+\] (XR |OSC |Mixer Panel)' -and $ln -match $appPat) { E 'app' $ln.Substring(0, [math]::Min(230, $ln.Length)) } }
    $of = Get-ChildItem "$env:APPDATA\obs-studio\logs" -ErrorAction SilentlyContinue | sort LastWriteTime -desc | select -First 1
    if ($of -and $of.FullName -ne $obsFile) { $obsFile = $of.FullName; $obsPos = if ($script:obsSeen) { 0 } else { $of.Length }; $script:obsSeen = $true; E 'obs' "now following OBS log $($of.Name) from byte $obsPos" }
    if ($obsFile) { foreach ($ln in ((Read-Tail $obsFile ([ref]$obsPos)) -split "`r?`n")) { if ($ln -and $ln -match $obsPat) { E 'obs' $ln.Substring(0, [math]::Min(200, $ln.Length)) } } }
    $obsRunning = [bool](Get-Process obs64 -ErrorAction SilentlyContinue)
    if ($obsRunning -ne $script:lastObsRunning) { E 'obs' "obs64 process running = $obsRunning"; $script:lastObsRunning = $obsRunning }
    try { $f = "$env:APPDATA\obs-virtualcam.txt"; $t = '{0} (mtime {1})' -f (Get-Content $f -TotalCount 1), (Get-Item $f).LastWriteTime.ToString('HH:mm:ss'); if ($t -ne $vcTxt) { E 'file' "obs-virtualcam.txt = $t"; $vcTxt = $t } } catch {}
    Start-Sleep -Milliseconds 500
}
E 'events' 'recorder stopped'
