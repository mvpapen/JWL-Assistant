param([int]$ProcessId, [int]$Seconds = 30)
Add-Type @"
using System; using System.Runtime.InteropServices; using System.Text;
public static class Thr {
  [DllImport("kernel32.dll")] public static extern IntPtr OpenThread(uint access, bool inherit, uint tid);
  [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);
  [DllImport("ntdll.dll")] public static extern int NtQueryInformationThread(IntPtr h, int cls, out IntPtr info, int len, out int ret);
  [DllImport("kernel32.dll")] public static extern int GetThreadDescription(IntPtr h, out IntPtr name);
  public static string Info(uint tid, out long start) {
    start = 0; IntPtr h = OpenThread(0x0040 | 0x0400, false, tid);   // QUERY_INFORMATION | QUERY_LIMITED_INFORMATION
    if (h == IntPtr.Zero) h = OpenThread(0x0800, false, tid);
    if (h == IntPtr.Zero) return "";
    string nm = ""; try { IntPtr n; if (GetThreadDescription(h, out n) >= 0 && n != IntPtr.Zero) nm = Marshal.PtrToStringUni(n); } catch {}
    try { IntPtr a; int r; if (NtQueryInformationThread(h, 9, out a, IntPtr.Size, out r) == 0) start = a.ToInt64(); } catch {}
    CloseHandle(h); return nm;
  }
}
"@
$p = Get-Process -Id $ProcessId
$mods = @(); foreach ($m in $p.Modules) { try { $mods += [pscustomobject]@{ Name = $m.ModuleName; Base = [int64]$m.BaseAddress; End = [int64]$m.BaseAddress + $m.ModuleMemorySize } } catch {} }
function ModOf($a) { if ($a -eq 0) { return '(unreadable)' }; $m = $mods | ? { $a -ge $_.Base -and $a -lt $_.End } | select -First 1; if ($m) { $m.Name } else { '(JIT / dynamic)' } }
function Snap { $p.Refresh(); $h = @{}; foreach ($t in $p.Threads) { try { $h[$t.Id] = $t.TotalProcessorTime.TotalMilliseconds } catch {} }; @{ T = Get-Date; H = $h; Total = $p.TotalProcessorTime.TotalMilliseconds } }
$a = Snap; Start-Sleep -Seconds $Seconds; $b = Snap; $wall = ($b.T - $a.T).TotalMilliseconds
"process CPU over $([int]($wall/1000)) s: $([math]::Round(($b.Total - $a.Total) / $wall * 100, 1)) % of one core"
$rows = foreach ($id in $b.H.Keys) { $d = ($b.H[$id] - $(if ($a.H.ContainsKey($id)) { $a.H[$id] } else { 0 })) / $wall * 100; if ($d -lt 0.3) { continue }; $st = 0L; $name = [Thr]::Info([uint32]$id, [ref]$st); [pscustomobject]@{ Thread = $id; CpuPct = [math]::Round($d, 1); Name = $name; StartIn = (ModOf $st) } }
$rows | sort CpuPct -desc | ft -auto | out-string
"--- CPU by start module:"
$rows | group StartIn | % { [pscustomobject]@{ StartModule = $_.Name; Threads = $_.Count; CpuPct = [math]::Round(($_.Group | measure CpuPct -Sum).Sum, 1) } } | sort CpuPct -desc | ft -auto | out-string
