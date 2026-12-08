param([string]$Script)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Core
$txt = [IO.File]::ReadAllText($Script)
$tok = $null; $err = $null
$ast = [System.Management.Automation.Language.Parser]::ParseInput($txt, [ref]$tok, [ref]$err)
$d = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Register-XrMeterSubscription' }, $true)
. ([scriptblock]::Create($d.Extent.Text))
function Log($m) { }
function Write-ThrottledLog($k, $m, $s) { }
# a local listener so the sends go somewhere real (no ICMP errors)
$rx = New-Object System.Net.Sockets.UdpClient(0); $port = ([System.Net.IPEndPoint]$rx.Client.LocalEndPoint).Port
$rx.Client.ReceiveBufferSize = 4MB
$script:XrMeterUdp = New-Object System.Net.Sockets.UdpClient
$script:Cfg = [pscustomobject]@{ XR = [pscustomobject]@{ MixerIP = '127.0.0.1'; OscPort = $port } }
for ($i = 0; $i -lt 20; $i++) { [void](Register-XrMeterSubscription) }   # warm-up (JIT, type load)
$n = 400
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$cpu0 = [System.Diagnostics.Process]::GetCurrentProcess().TotalProcessorTime.TotalMilliseconds
for ($i = 0; $i -lt $n; $i++) { [void](Register-XrMeterSubscription) }
$sw.Stop()
$cpu1 = [System.Diagnostics.Process]::GetCurrentProcess().TotalProcessorTime.TotalMilliseconds
$perCall = $sw.Elapsed.TotalMilliseconds / $n; $perCallCpu = ($cpu1 - $cpu0) / $n
"PowerShell $($PSVersionTable.PSVersion) ($($PSVersionTable.PSEdition))"
"Register-XrMeterSubscription: {0:N2} ms wall / {1:N2} ms CPU per call ({2} calls, 13 UDP packets each)" -f $perCall, $perCallCpu, $n
"at the real timer rate of 20 calls/s: {0:N1}% of one core on the UI thread (CPU), {1:N1} ms of the UI thread blocked per second" -f ($perCallCpu * 20 / 10), ($perCall * 20)
"at one call per 5 s (keepalive only): {0:N3}% of one core" -f ($perCallCpu / 5000 * 100)
$rx.Close(); $script:XrMeterUdp.Close()
