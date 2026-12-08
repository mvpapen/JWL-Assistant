param([string]$RunDir, [string]$Which = 'series', [switch]$Csv)
# Parses thread_modules output files (series_*.txt or main_*.txt) into one table.
# UI thread = busiest managed thread (coreclr.dll under PowerShell 7, clr.dll under Windows PowerShell 5.1).
function Parse([string]$f) {
    $t = Get-Content $f -Raw
    $o = [ordered]@{ File = (Split-Path $f -Leaf) }
    if ($t -match 'WINDOW (\S+) -> (\S+)') { $o.Start = $Matches[1]; $o.End = $Matches[2] }
    $o.Total = 0.0; if ($t -match 'process CPU over \d+ s: ([\d.]+)') { $o.Total = [double]$Matches[1] }
    $rows = @(); foreach ($ln in ($t -split "`r?`n")) { if ($ln -match '^\s*(\d+)\s+([\d.]+)\s+(.*?)\s*(\S+\.(?:dll|exe)|\(JIT / dynamic\)|\(unreadable\))\s*$') { $rows += [pscustomobject]@{ Tid = $Matches[1]; Cpu = [double]$Matches[2]; Mod = $Matches[4] } } }
    $o.VCam = [math]::Round((($rows | ? { $_.Mod -like 'obs-virtualcam*' } | measure Cpu -Sum).Sum), 1)
    $o.LibVLC = [math]::Round((($rows | ? { $_.Mod -eq 'msvcrt.dll' } | measure Cpu -Sum).Sum), 1)
    $o.WPF = [math]::Round((($rows | ? { $_.Mod -like 'wpfgfx*' } | measure Cpu -Sum).Sum), 1)
    $o.GPUdrv = [math]::Round((($rows | ? { $_.Mod -eq 'nvwgf2umx.dll' } | measure Cpu -Sum).Sum), 1)
    $mg = @($rows | ? { $_.Mod -in 'clr.dll', 'coreclr.dll' } | sort Cpu -desc)
    $o.UI = if ($mg.Count) { $mg[0].Cpu } else { 0 }
    $o.ManagedAll = [math]::Round((($mg | measure Cpu -Sum).Sum), 1)
    [pscustomobject]$o
}
$rows = Get-ChildItem $RunDir -Filter "$Which*.txt" | sort Name | % { Parse $_.FullName }
$rows | ft File, Start, End, Total, UI, ManagedAll, VCam, LibVLC, WPF, GPUdrv -auto | Out-String -Width 200
