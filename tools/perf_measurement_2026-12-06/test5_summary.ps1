param([string]$RunDir)
# Summarises Test 5: per-window CPU for the real app (control) and the twin.
function Parse([string]$f) {
    $t = Get-Content $f -Raw
    $o = [ordered]@{}
    $o.Total = 0.0; if ($t -match 'process CPU over \d+ s: ([\d.]+)') { $o.Total = [double]$Matches[1] }
    $rows = @(); foreach ($ln in ($t -split "`r?`n")) { if ($ln -match '^\s*(\d+)\s+([\d.]+)\s+(.*?)\s*(\S+\.(?:dll|exe)|\(JIT / dynamic\)|\(unreadable\))\s*$') { $rows += [pscustomobject]@{ Tid = $Matches[1]; Cpu = [double]$Matches[2]; Mod = $Matches[4] } } }
    $o.VCam = [math]::Round((($rows | ? { $_.Mod -like 'obs-virtualcam*' } | measure Cpu -Sum).Sum), 1)
    $o.LibVLC = [math]::Round((($rows | ? { $_.Mod -eq 'msvcrt.dll' } | measure Cpu -Sum).Sum), 1)
    $o.WPF = [math]::Round((($rows | ? { $_.Mod -like 'wpfgfx*' } | measure Cpu -Sum).Sum), 1)
    $o.GPUdrv = [math]::Round((($rows | ? { $_.Mod -eq 'nvwgf2umx.dll' } | measure Cpu -Sum).Sum), 1)
    $mg = @($rows | ? { $_.Mod -in 'clr.dll', 'coreclr.dll' } | sort Cpu -desc)
    $o.UI = if ($mg.Count) { $mg[0].Cpu } else { 0 }
    [pscustomobject]$o
}
function Gpu([string]$f) { $t = Get-Content $f -Raw; $m = [regex]::Match($t, '3D engine ([\d.]+) %, VideoDecode engine ([\d.]+) %'); if ($m.Success) { "3D $($m.Groups[1].Value) / dec $($m.Groups[2].Value)" } else { '?' } }
foreach ($who in 'app', 'twin') {
    "=== $who"
    foreach ($w in 'before', 'after', 'after2') { $r = Parse (Join-Path $RunDir "${w}_$who.txt"); "{0,-7} total {1,6} | VCam {2,5} | LibVLC {3,5} | UI/main thread {4,5} | WPF {5,4} | GPUdrv {6,4} | GPU {7}" -f $w, $r.Total, $r.VCam, $r.LibVLC, $r.UI, $r.WPF, $r.GPUdrv, (Gpu (Join-Path $RunDir "gpu_${w}_$who.txt")) }
}
