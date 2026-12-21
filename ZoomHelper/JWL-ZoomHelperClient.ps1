<#
  Client for JWL-ZoomHelper.ps1: starts the helper as a child process, sends it requests and restarts it when it
  stops answering. Dot-source this file; it has no other dependencies and works in Windows PowerShell and PowerShell 7.

    . .\JWL-ZoomHelperClient.ps1
    $r = Invoke-JwlZoomHelper -Type participants
    if ($r.ok) { $r.participants } else { $r.error }
    Stop-JwlZoomHelper

  Every call blocks until the helper answers or the timeout passes: call it from a background runspace, not a UI thread.
  A helper that does not answer in time is killed (a stuck UI Automation call would block every later request); the next call
  starts a fresh one. That fresh process is also the cure for a reader that has gone blind.
#>

$script:JwlZoomHelper = [pscustomobject]@{
    Proc = $null; OutTask = $null; ErrTask = $null; NextId = 1; Starts = 0; LogLines = (New-Object System.Collections.Generic.List[string])
    ScriptPath = $(if ($PSScriptRoot) { Join-Path $PSScriptRoot 'JWL-ZoomHelper.ps1' } else { $null }); OnLog = $null
}

function Write-JwlZoomHelperLog([string]$line) {
    $h = $script:JwlZoomHelper
    if ($h.LogLines.Count -ge 200) { $h.LogLines.RemoveAt(0) }
    $h.LogLines.Add($line)
    if ($h.OnLog) { try { & $h.OnLog $line } catch {} }
}

# Moves what the helper wrote on stderr (its own log lines) into the log. The reader is asynchronous, so nothing blocks.
function Receive-JwlZoomHelperLog {
    $h = $script:JwlZoomHelper
    if (-not $h.Proc) { return }
    for ($i = 0; $i -lt 50; $i++) {
        if (-not $h.ErrTask) { $h.ErrTask = $h.Proc.StandardError.ReadLineAsync() }
        if (-not $h.ErrTask.IsCompleted) { return }
        $line = $h.ErrTask.Result
        $h.ErrTask = $null
        if ($null -eq $line) { return }
        if ($line.Trim()) { Write-JwlZoomHelperLog $line }
    }
}

# One stdout line, waiting at most $Ms: @{ Line }, @{ Timeout = $true } or @{ Eof = $true }
function Read-JwlZoomHelperLine([int]$Ms) {
    $h = $script:JwlZoomHelper
    if (-not $h.OutTask) { $h.OutTask = $h.Proc.StandardOutput.ReadLineAsync() }
    if (-not $h.OutTask.Wait([Math]::Max(0, $Ms))) { return @{ Timeout = $true } }
    $line = $h.OutTask.Result
    $h.OutTask = $null
    if ($null -eq $line) { return @{ Eof = $true } }
    return @{ Line = $line }
}

function Stop-JwlZoomHelper {
    $h = $script:JwlZoomHelper
    $p = $h.Proc
    $h.Proc = $null; $h.OutTask = $null; $h.ErrTask = $null
    if (-not $p) { return }
    try { if (-not $p.HasExited) { $p.StandardInput.Close(); if (-not $p.WaitForExit(500)) { $p.Kill() } } } catch { try { $p.Kill() } catch {} }
    try { $p.Dispose() } catch {}
}

function Test-JwlZoomHelperRunning {
    $p = $script:JwlZoomHelper.Proc
    try { return [bool]($p -and -not $p.HasExited) } catch { return $false }
}

# One log line per app run (the first helper to start; the guard is a process-wide variable, shared by every scan runspace) with what is needed to
# understand a log from another PC: helper / Zoom / Windows versions and the start time (a start of several seconds is the first-run compile).
# The ping only lists windows and reads Zoom's file version, it does not use UI Automation.
function Write-JwlZoomHelperEnvironment([int]$StartMs) {
    try {
        if ([Environment]::GetEnvironmentVariable('JWL_ZOOMHELPER_ENV', 'Process')) { return }
        [Environment]::SetEnvironmentVariable('JWL_ZOOMHELPER_ENV', '1', 'Process')
        $win = ''
        try { $v = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'; $win = "Windows $($v.DisplayVersion) build $($v.CurrentBuild).$($v.UBR)" } catch {}
        $r = Invoke-JwlZoomHelper -Type ping -TimeoutSec 10 -Retry 0
        if ($r.ok) {
            $zoom = if (-not $r.zoomRunning) { 'not running yet' } elseif ($r.zoomVersion) { [string]$r.zoomVersion } else { 'version unknown' }
            Write-JwlZoomHelperLog "environment: helper $($r.helperVersion) (protocol $($r.protocol)), Zoom $zoom, $win, first start $StartMs ms"
        }
        else { Write-JwlZoomHelperLog "environment: the helper did not answer a ping ($($r.error)), $win, first start $StartMs ms" }
    }
    catch {}
}

# Starts the helper and waits for its ready line (the first start compiles it: a few seconds).
# Returns @{ ok; error; detail; ms }
function Start-JwlZoomHelper {
    param(
        [string]$ScriptPath,
        [int]$StartTimeoutSec = 60,
        [scriptblock]$OnLog
    )
    $h = $script:JwlZoomHelper
    if ($ScriptPath) { $h.ScriptPath = $ScriptPath }
    if ($OnLog) { $h.OnLog = $OnLog }
    if (Test-JwlZoomHelperRunning) { return @{ ok = $true } }
    Stop-JwlZoomHelper
    $watch = [Diagnostics.Stopwatch]::StartNew()

    $exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'   # the helper needs Windows PowerShell 5.1
    if (-not (Test-Path -LiteralPath $h.ScriptPath)) { return @{ ok = $false; error = 'helper-script-missing'; detail = $h.ScriptPath } }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $h.ScriptPath + '"'
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    try { $h.Proc = [System.Diagnostics.Process]::Start($psi) }
    catch { return @{ ok = $false; error = 'powershell-not-found'; detail = "$($_.Exception.Message)" } }
    $h.Proc.StandardInput.AutoFlush = $true
    $h.Starts++

    # Lines before the ready line are PowerShell's own output (why it stopped, if it does)
    $startOutput = New-Object System.Collections.Generic.List[string]
    while ($true) {
        $left = $StartTimeoutSec * 1000 - [int]$watch.ElapsedMilliseconds
        $r = Read-JwlZoomHelperLine $left
        if ($r.Timeout) { Stop-JwlZoomHelper; return @{ ok = $false; error = 'helper-start-timeout'; ms = [int]$watch.ElapsedMilliseconds } }
        if ($r.Eof) {
            Receive-JwlZoomHelperLog
            $code = try { $h.Proc.WaitForExit(500) | Out-Null; $h.Proc.ExitCode } catch { $null }
            $detail = "exit code $code | " + (($startOutput + $h.LogLines | Select-Object -Last 5) -join ' | ')
            Stop-JwlZoomHelper
            return @{ ok = $false; error = 'helper-exited'; detail = $detail; ms = [int]$watch.ElapsedMilliseconds }
        }
        $msg = $null
        try { $msg = $r.Line | ConvertFrom-Json } catch { }
        if ($msg -and $msg.PSObject.Properties['ready']) {
            if ($msg.ready -eq $true) {
                $readyMs = [int]$watch.ElapsedMilliseconds
                Write-JwlZoomHelperEnvironment $readyMs
                if (-not (Test-JwlZoomHelperRunning)) { return @{ ok = $false; error = 'helper-timeout'; detail = 'no answer to the first ping'; ms = $readyMs } }
                Receive-JwlZoomHelperLog
                return @{ ok = $true; ms = $readyMs; version = $msg.version; helperVersion = $msg.helperVersion }
            }
            Stop-JwlZoomHelper
            return @{ ok = $false; error = [string]$msg.error; detail = [string]$msg.detail; ms = [int]$watch.ElapsedMilliseconds }
        }
        $startOutput.Add($r.Line)
    }
}

# Sends one request. Returns the helper's reply as an object (ok, error, elapsedMs, ...). Never throws.
# Helper trouble comes back as ok = $false with error = helper-timeout | helper-exited | a start failure's error.
function Invoke-JwlZoomHelper {
    param(
        [Parameter(Mandatory)][string]$Type,
        [hashtable]$Params = @{},
        [int]$TimeoutSec = 20,
        [string]$RawLine,      # sent as it is (protocol tests)
        [int]$Retry = 1        # restarts and sends again this many times after a timeout or a helper that ended
    )
    $h = $script:JwlZoomHelper
    $last = $null
    for ($attempt = 0; $attempt -le $Retry; $attempt++) {
        if (-not (Test-JwlZoomHelperRunning)) {
            $s = Start-JwlZoomHelper
            if (-not $s.ok) { return [pscustomobject]@{ ok = $false; error = $s.error; detail = $s.detail } }
        }
        $id = $h.NextId++
        if ($PSBoundParameters.ContainsKey('RawLine')) { $line = $RawLine }
        else {
            $req = @{ type = $Type; id = $id }
            foreach ($k in $Params.Keys) { $req[$k] = $Params[$k] }
            $line = ConvertTo-Json -Compress -InputObject $req
            # Pure ASCII on the wire: the pipe's encoding is the console's, not necessarily UTF-8
            $line = [regex]::Replace($line, '[^\x00-\x7F]', [System.Text.RegularExpressions.MatchEvaluator] { param($m) '\u{0:x4}' -f [int][char]$m.Value })
        }
        try { $h.Proc.StandardInput.WriteLine($line) }
        catch { Stop-JwlZoomHelper; $last = [pscustomobject]@{ ok = $false; error = 'helper-exited' }; continue }

        $watch = [Diagnostics.Stopwatch]::StartNew()
        $reply = $null
        while ($null -eq $reply) {
            $r = Read-JwlZoomHelperLine ($TimeoutSec * 1000 - [int]$watch.ElapsedMilliseconds)
            if ($r.Timeout) {
                Write-JwlZoomHelperLog "No answer to '$Type' in ${TimeoutSec}s: stopping the helper"
                Receive-JwlZoomHelperLog
                Stop-JwlZoomHelper
                $last = [pscustomobject]@{ ok = $false; error = 'helper-timeout' }
                break
            }
            if ($r.Eof) {
                Receive-JwlZoomHelperLog
                Stop-JwlZoomHelper
                $last = [pscustomobject]@{ ok = $false; error = 'helper-exited' }
                break
            }
            $msg = $null
            try { $msg = $r.Line | ConvertFrom-Json } catch { Write-JwlZoomHelperLog $r.Line; continue }
            # A late answer to an earlier request is not ours
            if ($PSBoundParameters.ContainsKey('RawLine') -or $msg.id -eq $id) { $reply = $msg }
        }
        Receive-JwlZoomHelperLog
        if ($reply) { return $reply }
    }
    return $last
}
