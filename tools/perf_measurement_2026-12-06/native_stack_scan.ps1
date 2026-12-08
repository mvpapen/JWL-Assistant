param([int]$ProcessId, [int]$ThreadId, [int]$Words = 4096)
# Poor-man's native stack scan of a blocked thread: suspend, read the stack, resolve values that point into loaded modules to the nearest export name.
Add-Type @"
using System; using System.Collections.Generic; using System.IO; using System.Runtime.InteropServices; using System.Text;
public static class StackScan {
  [DllImport("kernel32.dll")] static extern IntPtr OpenThread(uint a, bool i, uint tid);
  [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint a, bool i, uint pid);
  [DllImport("kernel32.dll")] static extern uint SuspendThread(IntPtr h);
  [DllImport("kernel32.dll")] static extern int ResumeThread(IntPtr h);
  [DllImport("kernel32.dll")] static extern bool GetThreadContext(IntPtr h, IntPtr ctx);
  [DllImport("kernel32.dll")] static extern bool ReadProcessMemory(IntPtr p, IntPtr addr, byte[] buf, int n, out IntPtr read);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  public static ulong[] Stack(uint pid, uint tid, int words, out ulong rsp) {
    rsp = 0; IntPtr ht = OpenThread(0x2 | 0x8 | 0x40, false, tid); IntPtr hp = OpenProcess(0x10 | 0x400, false, pid);
    if (ht == IntPtr.Zero || hp == IntPtr.Zero) return new ulong[0];
    IntPtr ctx = Marshal.AllocHGlobal(1232 + 16); long a = ((long)ctx + 15) & ~15L; IntPtr c = (IntPtr)a;
    for (int i = 0; i < 1232; i++) Marshal.WriteByte(c, i, 0);
    Marshal.WriteInt32(c, 0x30, 0x10001 | 0x2 | 0x1);   // CONTEXT_CONTROL | CONTEXT_INTEGER
    SuspendThread(ht);
    ulong[] res = new ulong[0];
    try {
      if (GetThreadContext(ht, c)) {
        rsp = (ulong)Marshal.ReadInt64(c, 0x98);
        byte[] buf = new byte[words * 8]; IntPtr rd;
        if (ReadProcessMemory(hp, (IntPtr)(long)rsp, buf, buf.Length, out rd)) { int n = (int)rd / 8; res = new ulong[n]; for (int i = 0; i < n; i++) res[i] = BitConverter.ToUInt64(buf, i * 8); }
      }
    } finally { ResumeThread(ht); CloseHandle(ht); CloseHandle(hp); Marshal.FreeHGlobal(ctx); }
    return res;
  }
  public static SortedDictionary<uint, string> Exports(string path) {
    var d = new SortedDictionary<uint, string>();
    try {
      byte[] b = File.ReadAllBytes(path); int pe = BitConverter.ToInt32(b, 0x3C); int opt = pe + 24; bool is64 = BitConverter.ToUInt16(b, opt) == 0x20B;
      int dirOff = opt + (is64 ? 112 : 96); uint expRva = BitConverter.ToUInt32(b, dirOff); if (expRva == 0) return d;
      int nsec = BitConverter.ToUInt16(b, pe + 6); int secOff = opt + BitConverter.ToUInt16(b, pe + 20);
      Func<uint, int> r2o = rva => { for (int i = 0; i < nsec; i++) { int s = secOff + i * 40; uint va = BitConverter.ToUInt32(b, s + 12), vs = BitConverter.ToUInt32(b, s + 8), raw = BitConverter.ToUInt32(b, s + 20); if (rva >= va && rva < va + Math.Max(vs, 1)) return (int)(rva - va + raw); } return -1; };
      int e = r2o(expRva); int nNames = BitConverter.ToInt32(b, e + 24); uint fnRva = BitConverter.ToUInt32(b, e + 28), namesRva = BitConverter.ToUInt32(b, e + 32), ordRva = BitConverter.ToUInt32(b, e + 36);
      int fo = r2o(fnRva), no = r2o(namesRva), oo = r2o(ordRva);
      for (int i = 0; i < nNames; i++) {
        int nameOff = r2o(BitConverter.ToUInt32(b, no + i * 4)); int sb = nameOff; while (b[sb] != 0) sb++;
        string nm = Encoding.ASCII.GetString(b, nameOff, sb - nameOff); ushort ord = BitConverter.ToUInt16(b, oo + i * 2); uint rva = BitConverter.ToUInt32(b, fo + ord * 4);
        if (!d.ContainsKey(rva)) d[rva] = nm;
      }
    } catch { }
    return d;
  }
}
"@
$p = Get-Process -Id $ProcessId
$mods = @(); foreach ($m in $p.Modules) { try { $mods += [pscustomobject]@{ Name = $m.ModuleName; Path = $m.FileName; Base = [uint64]$m.BaseAddress.ToInt64(); End = [uint64]($m.BaseAddress.ToInt64() + $m.ModuleMemorySize) } } catch {} }
$rsp = [uint64]0
$stack = [StackScan]::Stack([uint32]$ProcessId, [uint32]$ThreadId, $Words, [ref]$rsp)
"RSP = 0x{0:X}; read {1} stack words" -f $rsp, $stack.Length
$cache = @{}
$i = 0
foreach ($v in $stack) {
    $m = $mods | ? { $v -ge $_.Base -and $v -lt $_.End } | select -First 1
    if ($m) {
        if (-not $cache.ContainsKey($m.Name)) { $cache[$m.Name] = [StackScan]::Exports($m.Path) }
        $rva = [uint32]($v - $m.Base); $best = $null; foreach ($k in $cache[$m.Name].Keys) { if ($k -le $rva) { $best = $k } else { break } }
        $sym = if ($best -ne $null -and ($rva - $best) -lt 0x4000) { '{0}+0x{1:X}' -f $cache[$m.Name][$best], ($rva - $best) } else { 'RVA 0x{0:X}' -f $rva }
        "[{0,4}] {1}!{2}" -f $i, $m.Name, $sym
    }
    $i++
}
