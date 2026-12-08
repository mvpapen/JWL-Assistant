param([int]$ProcessId, [int]$ThreadId, [int]$Seconds = 30, [int]$IntervalMs = 8)
Add-Type @"
using System; using System.Collections.Generic; using System.Diagnostics; using System.Runtime.InteropServices; using System.Threading;
public static class RipSampler {
  [DllImport("kernel32.dll")] static extern IntPtr OpenThread(uint a, bool i, uint tid);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  [DllImport("kernel32.dll")] static extern uint SuspendThread(IntPtr h);
  [DllImport("kernel32.dll")] static extern int ResumeThread(IntPtr h);
  [DllImport("kernel32.dll")] static extern bool GetThreadContext(IntPtr h, IntPtr ctx);
  [DllImport("winmm.dll")] static extern uint timeBeginPeriod(uint ms);
  [DllImport("winmm.dll")] static extern uint timeEndPeriod(uint ms);
  public static ulong[] Run(uint tid, int seconds, int intervalMs, out double avgSuspendUs) {
    var list = new List<ulong>(); avgSuspendUs = 0;
    IntPtr h = OpenThread(0x2 | 0x8 | 0x40, false, tid); if (h == IntPtr.Zero) return list.ToArray();
    IntPtr raw = Marshal.AllocHGlobal(1232 + 16); IntPtr ctx = new IntPtr((raw.ToInt64() + 15) & ~15L);
    timeBeginPeriod(1);
    var sw = Stopwatch.StartNew(); double totalUs = 0; long next = 0; int n = 0;
    while (sw.Elapsed.TotalSeconds < seconds) {
      long now = sw.ElapsedMilliseconds; if (now < next) { Thread.Sleep(1); continue; } next = now + intervalMs;
      long t0 = Stopwatch.GetTimestamp();
      if (SuspendThread(h) != 0xFFFFFFFF) {
        Marshal.WriteInt32(ctx, 0x30, 0x100001);   // CONTEXT_CONTROL
        if (GetThreadContext(h, ctx)) list.Add((ulong)Marshal.ReadInt64(ctx, 0xF8));   // Rip
        ResumeThread(h);
      }
      totalUs += (Stopwatch.GetTimestamp() - t0) * 1e6 / Stopwatch.Frequency; n++;
    }
    timeEndPeriod(1); CloseHandle(h); Marshal.FreeHGlobal(raw);
    avgSuspendUs = n > 0 ? totalUs / n : 0; return list.ToArray();
  }
}
"@
$p = Get-Process -Id $ProcessId
$mods = @(); foreach ($m in $p.Modules) { try { $mods += [pscustomobject]@{ Name = $m.ModuleName; Path = $m.FileName; Base = [uint64][int64]$m.BaseAddress; End = [uint64][int64]$m.BaseAddress + [uint64]$m.ModuleMemorySize } } catch {} }
# export table reader: nearest exported name at or below an address inside a system DLL
$exp = @{}
function Get-Exports($path) {
    $b = [IO.File]::ReadAllBytes($path); $pe = [BitConverter]::ToInt32($b, 0x3C); $opt = $pe + 24
    $magic = [BitConverter]::ToUInt16($b, $opt); $ddOff = if ($magic -eq 0x20b) { $opt + 112 } else { $opt + 96 }
    $expRva = [BitConverter]::ToUInt32($b, $ddOff); if ($expRva -eq 0) { return @() }
    $nsec = [BitConverter]::ToUInt16($b, $pe + 6); $optSize = [BitConverter]::ToUInt16($b, $pe + 20); $sec = $opt + $optSize
    function Rva2Off($rva) { for ($i = 0; $i -lt $nsec; $i++) { $s = $sec + 40 * $i; $va = [BitConverter]::ToUInt32($b, $s + 12); $vs = [BitConverter]::ToUInt32($b, $s + 8); $raw = [BitConverter]::ToUInt32($b, $s + 20); if ($rva -ge $va -and $rva -lt $va + [math]::Max($vs, 1)) { return [int]($rva - $va + $raw) } }; -1 }
    $eo = Rva2Off $expRva; $nNames = [BitConverter]::ToInt32($b, $eo + 24); $fnRva = [BitConverter]::ToUInt32($b, $eo + 28); $nameRva = [BitConverter]::ToUInt32($b, $eo + 32); $ordRva = [BitConverter]::ToUInt32($b, $eo + 36)
    $fo = Rva2Off $fnRva; $no = Rva2Off $nameRva; $oo = Rva2Off $ordRva; $list = New-Object System.Collections.Generic.List[object]
    for ($i = 0; $i -lt $nNames; $i++) {
        $nOff = Rva2Off ([BitConverter]::ToUInt32($b, $no + 4 * $i)); $end = $nOff; while ($b[$end] -ne 0) { $end++ }
        $nm = [Text.Encoding]::ASCII.GetString($b, $nOff, $end - $nOff); $ord = [BitConverter]::ToUInt16($b, $oo + 2 * $i); $rva = [BitConverter]::ToUInt32($b, $fo + 4 * $ord)
        [void]$list.Add([pscustomobject]@{ Rva = [uint64]$rva; Name = $nm })
    }
    @($list | sort Rva)
}
function NameAt($mod, $rip) {
    if (-not $exp.ContainsKey($mod.Name)) { $exp[$mod.Name] = try { Get-Exports $mod.Path } catch { @() } }
    $off = [uint64]($rip - $mod.Base); $best = $null
    foreach ($e in $exp[$mod.Name]) { if ($e.Rva -le $off) { $best = $e } else { break } }
    if ($best) { "$($mod.Name)!$($best.Name)" } else { $mod.Name }
}
"sampling UI thread $ThreadId of PID $ProcessId for $Seconds s (about $([int](1000/$IntervalMs)) samples/s, each pauses the thread for tens of microseconds)..."
$avg = 0.0; $samples = [RipSampler]::Run([uint32]$ThreadId, $Seconds, $IntervalMs, [ref]$avg)
"samples: $($samples.Count); average pause per sample: $([math]::Round($avg, 0)) us (= $([math]::Round($avg * 1000 / $IntervalMs / 1000, 2)) % duty)"
$sysMods = 'win32u.dll', 'ntdll.dll', 'user32.dll', 'gdi32.dll', 'gdi32full.dll', 'kernelbase.dll', 'kernel32.dll', 'combase.dll', 'ole32.dll', 'msctf.dll', 'uxtheme.dll', 'comctl32.dll'
$cnt = @{}
foreach ($rip in $samples) {
    $m = $mods | ? { $rip -ge $_.Base -and $rip -lt $_.End } | select -First 1
    $key = if (-not $m) { '(JIT-compiled managed code / dynamic)' } elseif ($sysMods -contains $m.Name.ToLower()) { NameAt $m $rip } else { $m.Name }
    if ($cnt.ContainsKey($key)) { $cnt[$key]++ } else { $cnt[$key] = 1 }
}
$idle = ($cnt.GetEnumerator() | ? { $_.Key -match 'NtUserMsgWaitForMultipleObjectsEx|NtUserGetMessage|NtUserPeekMessage$|NtWaitForSingleObject|NtWaitForMultipleObjects|NtDelayExecution|NtUserWaitMessage|ZwWaitFor|NtWaitForAlertByThreadId|NtUserRealWaitMessageEx' } | measure Value -Sum).Sum
"samples where the thread was waiting (idle in the message loop / sleeping): {0} = {1:N1} %" -f $idle, ($idle * 100 / $samples.Count)
"--- where the thread was (share of all samples):"
$cnt.GetEnumerator() | sort Value -desc | select -First 28 | % { "{0,6:N1} %  {1}" -f ($_.Value * 100 / $samples.Count), $_.Key }
