param([int]$AppPid, [string]$OutDir, [int]$Seconds = 240, [string]$WaitMarker = '')
# Non-elevated, read-only sampler for the CPU distribution audit (one sample per second):
#   threads_per_sec.csv : per-thread CPU time delta (ms) and thread state
#   lp_util.csv         : busy % of every logical processor (NtQuerySystemInformation SystemProcessorPerformanceInformation)
#   procs.csv           : per-process CPU delta (ms) so other load can be identified
#   thread_info.csv    : thread start module, name, ideal processor at start / middle / end
New-Item -ItemType Directory $OutDir -Force | Out-Null
Add-Type @"
using System; using System.Runtime.InteropServices; using System.Text;
public static class CpuAudit {
  [DllImport("ntdll.dll")] static extern int NtQuerySystemInformation(int cls, IntPtr buf, int len, out int ret);
  public static ulong[][] PerLp(int n) {
    int sz = 48 * n; IntPtr p = Marshal.AllocHGlobal(sz); int ret;
    int st = NtQuerySystemInformation(8, p, sz, out ret);
    var r = new ulong[n][];
    for (int i = 0; i < n; i++) { r[i] = new ulong[3]; if (st == 0) { r[i][0] = (ulong)Marshal.ReadInt64(p, i * 48); r[i][1] = (ulong)Marshal.ReadInt64(p, i * 48 + 8); r[i][2] = (ulong)Marshal.ReadInt64(p, i * 48 + 16); } }
    Marshal.FreeHGlobal(p); return r;
  }
  [DllImport("kernel32.dll")] public static extern IntPtr OpenThread(uint a, bool i, uint tid);
  [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);
  [DllImport("ntdll.dll")] static extern int NtQueryInformationThread(IntPtr h, int cls, IntPtr info, int len, out int ret);
  [DllImport("kernel32.dll")] static extern int GetThreadDescription(IntPtr h, out IntPtr name);
  public static string Info(uint tid, out long start, out int ideal) {
    start = 0; ideal = -1; IntPtr h = OpenThread(0x0040 | 0x0400, false, tid); if (h == IntPtr.Zero) h = OpenThread(0x0800, false, tid); if (h == IntPtr.Zero) return "";
    string nm = ""; try { IntPtr n; if (GetThreadDescription(h, out n) >= 0 && n != IntPtr.Zero) nm = Marshal.PtrToStringUni(n); } catch { }
    try { IntPtr a = Marshal.AllocHGlobal(8); int r; if (NtQueryInformationThread(h, 9, a, IntPtr.Size, out r) == 0) start = Marshal.ReadInt64(a); Marshal.FreeHGlobal(a); } catch { }
    try { IntPtr a = Marshal.AllocHGlobal(8); int r; Marshal.WriteInt64(a, 0); if (NtQueryInformationThread(h, 33, a, 4, out r) == 0) ideal = Marshal.ReadByte(a, 2) + 0; Marshal.FreeHGlobal(a); } catch { }
    CloseHandle(h); return nm;
  }
  public static int Ideal(uint tid) { long s; int i; Info(tid, out s, out i); return i; }
}
"@
$nLp = [Environment]::ProcessorCount
if ($WaitMarker) { while (-not (Test-Path $WaitMarker)) { Start-Sleep -Milliseconds 200 } }
$p = Get-Process -Id $AppPid
$mods = @(); foreach ($m in $p.Modules) { try { $mods += [pscustomobject]@{ Name = $m.ModuleName; Base = [int64]$m.BaseAddress; End = [int64]$m.BaseAddress + $m.ModuleMemorySize } } catch {} }
function ModOf($a) { if ($a -eq 0) { return '(unreadable)' }; $m = $mods | ? { $a -ge $_.Base -and $a -lt $_.End } | select -First 1; if ($m) { $m.Name } else { '(JIT / dynamic)' } }
$idealStart = @{}; foreach ($t in $p.Threads) { $idealStart[$t.Id] = [CpuAudit]::Ideal([uint32]$t.Id) }
$thr = New-Object System.Text.StringBuilder; [void]$thr.AppendLine('sec,tid,cpu_ms,state')
$lpf = New-Object System.Text.StringBuilder; [void]$lpf.AppendLine('sec,' + ((0..($nLp - 1) | % { "lp$_" }) -join ','))
$prc = New-Object System.Text.StringBuilder; [void]$prc.AppendLine('sec,pid,name,cpu_ms')
function ThreadSnap { $p.Refresh(); $h = @{}; foreach ($t in $p.Threads) { try { $h[$t.Id] = @{ C = $t.TotalProcessorTime.TotalMilliseconds; S = "$($t.ThreadState)/$($t.WaitReason)" } } catch {} }; $h }
function ProcSnap { $h = @{}; foreach ($q in [Diagnostics.Process]::GetProcesses()) { try { $h[$q.Id] = @{ N = $q.ProcessName; C = $q.TotalProcessorTime.TotalMilliseconds } } catch {} }; $h }
$prevT = ThreadSnap; $prevL = [CpuAudit]::PerLp($nLp); $prevW = [Diagnostics.Stopwatch]::StartNew(); $prevP = ProcSnap
$start = Get-Date; $idealMid = @{}; $allTids = @{}
for ($i = 1; $i -le $Seconds; $i++) {
    $target = $start.AddSeconds($i); $w = ($target - (Get-Date)).TotalMilliseconds; if ($w -gt 0) { Start-Sleep -Milliseconds ([int]$w) }
    $wall = $prevW.Elapsed.TotalMilliseconds; $prevW.Restart()
    $curT = ThreadSnap; $curL = [CpuAudit]::PerLp($nLp)
    foreach ($k in $curT.Keys) { $allTids[$k] = 1; $d = $curT[$k].C - $(if ($prevT.ContainsKey($k)) { $prevT[$k].C } else { $curT[$k].C }); if ($d -gt 0.01) { [void]$thr.AppendLine(('{0},{1},{2:N2},{3}' -f $i, $k, $d, $curT[$k].S)) } }
    $row = @($i); for ($l = 0; $l -lt $nLp; $l++) { $busy = ([double]($curL[$l][1] - $prevL[$l][1]) + [double]($curL[$l][2] - $prevL[$l][2]) - [double]($curL[$l][0] - $prevL[$l][0])) / 1e4; $row += ('{0:N1}' -f ([math]::Max(0, [math]::Min(100, $busy / $wall * 100)))) }
    [void]$lpf.AppendLine(($row -join ','))
    if ($i % 10 -eq 0) { $curP = ProcSnap; foreach ($k in $curP.Keys) { if ($prevP.ContainsKey($k)) { $d = $curP[$k].C - $prevP[$k].C; if ($d -ge 50) { [void]$prc.AppendLine(('{0},{1},{2},{3:N0}' -f $i, $k, $curP[$k].N, $d)) } } }; $prevP = $curP }
    if ($i -eq [int]($Seconds / 2)) { foreach ($k in $curT.Keys) { $idealMid[$k] = [CpuAudit]::Ideal([uint32]$k) } }
    $prevT = $curT; $prevL = $curL
}
$end = Get-Date
$info = New-Object System.Text.StringBuilder; [void]$info.AppendLine('tid,start_module,name,ideal_start,ideal_mid,ideal_end,seconds_with_cpu')
$secWith = @{}; foreach ($ln in ($thr.ToString() -split "`r?`n")) { if ($ln -match '^\d+,(\d+),') { $secWith[$Matches[1]] = 1 + [int]$secWith[$Matches[1]] } }
foreach ($k in $allTids.Keys) { $st = 0L; $id = 0; $nm = [CpuAudit]::Info([uint32]$k, [ref]$st, [ref]$id); [void]$info.AppendLine(('{0},{1},"{2}",{3},{4},{5},{6}' -f $k, (ModOf $st), $nm, $idealStart[$k], $idealMid[$k], $id, [int]$secWith["$k"])) }
$thr.ToString() | Set-Content (Join-Path $OutDir 'threads_per_sec.csv') -Encoding ascii
$lpf.ToString() | Set-Content (Join-Path $OutDir 'lp_util.csv') -Encoding ascii
$prc.ToString() | Set-Content (Join-Path $OutDir 'procs.csv') -Encoding ascii
$info.ToString() | Set-Content (Join-Path $OutDir 'thread_info.csv') -Encoding utf8
@{ AppPid = $AppPid; Start = $start.ToString('HH:mm:ss.fff'); End = $end.ToString('HH:mm:ss.fff'); Seconds = $Seconds; LogicalProcessors = $nLp } | ConvertTo-Json | Set-Content (Join-Path $OutDir 'sampler_meta.json')
Set-Content (Join-Path $OutDir 'sampler_done.txt') (Get-Date -f 'HH:mm:ss.fff')
