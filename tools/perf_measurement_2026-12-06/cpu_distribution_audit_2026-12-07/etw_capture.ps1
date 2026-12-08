param([string]$OutDir, [int]$Seconds = 240, [int]$ProfIntUnits = 50000)
# ELEVATED kernel ETW capture (read-only observation): thread/process/loader events plus sampled-profile events (which logical processor each running thread
# was on). Sampling interval is raised from 1 ms to 5 ms to keep the trace small and restored to 1 ms at the end. Nothing in the app or its scheduling is changed.
New-Item -ItemType Directory $OutDir -Force | Out-Null
$log = Join-Path $OutDir 'etw_capture.log'
function L([string]$m) { $s = '{0} {1}' -f (Get-Date -f 'HH:mm:ss.fff'), $m; Add-Content $log $s }
$id = [Security.Principal.WindowsIdentity]::GetCurrent(); $adm = (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
L "elevated=$adm user=$($id.Name)"
if (-not $adm) { L 'NOT ELEVATED - abort'; return }
(& xperf -stop 2>&1) | % { L "pre-stop: $_" }
(& xperf -setprofint $ProfIntUnits 2>&1) | % { L "setprofint $ProfIntUnits : $_" }
$etl = Join-Path $OutDir 'kernel.etl'
(& xperf -on PROC_THREAD+LOADER+PROFILE -BufferSize 1024 -MinBuffers 64 -MaxBuffers 256 -f $etl 2>&1) | % { L "xperf -on: $_" }
$t0 = Get-Date; Set-Content (Join-Path $OutDir 'etw_started.txt') ($t0.ToString('HH:mm:ss.fff'))
L "capture started; running $Seconds s"
Start-Sleep -Seconds $Seconds
$merged = Join-Path $OutDir 'merged.etl'
(& xperf -d $merged 2>&1) | % { L "xperf -d: $_" }
(& xperf -setprofint 10000 2>&1) | % { L "restore profint 10000: $_" }
L ("done; merged size {0:N1} MB" -f ((Get-Item $merged -ErrorAction SilentlyContinue).Length / 1MB))
Set-Content (Join-Path $OutDir 'etw_done.txt') (Get-Date -f 'HH:mm:ss.fff')
