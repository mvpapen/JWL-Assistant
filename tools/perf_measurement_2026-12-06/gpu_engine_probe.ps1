param([int]$ProcessId, [int]$Seconds = 30)
# GPU engine utilization per process and engine type, sampled once a second (Windows "GPU Engine" counters), plus memory / thread count
$set = Get-Counter -ListSet 'GPU Engine' -ErrorAction SilentlyContinue
if (-not $set) { "GPU Engine counters not available"; exit }
$obs = (Get-Process obs64 -ErrorAction SilentlyContinue | select -First 1).Id
$zoom = @(Get-Process Zoom -ErrorAction SilentlyContinue | % { $_.Id })
$p = Get-Process -Id $ProcessId
"app PID ${ProcessId}: threads $($p.Threads.Count), working set $([int]($p.WorkingSet64/1MB)) MB, private $([int]($p.PrivateMemorySize64/1MB)) MB at start"
$acc = @{}
$samples = Get-Counter '\GPU Engine(*)\Utilization Percentage' -SampleInterval 1 -MaxSamples $Seconds
foreach ($s in $samples) {
    foreach ($c in $s.CounterSamples) {
        if ($c.InstanceName -match 'pid_(\d+)_.*engtype_(.+)$') {
            $pid2 = [int]$Matches[1]; $eng = $Matches[2]
            $who = if ($pid2 -eq $ProcessId) { 'JWL Assistant (pwsh)' } elseif ($pid2 -eq $obs) { 'OBS' } elseif ($zoom -contains $pid2) { 'Zoom' } else { $null }
            if ($who) { $k = "$who|$eng"; if (-not $acc.ContainsKey($k)) { $acc[$k] = 0.0 }; $acc[$k] += $c.CookedValue }
        }
    }
}
$p.Refresh(); "app at end: threads $($p.Threads.Count), working set $([int]($p.WorkingSet64/1MB)) MB, private $([int]($p.PrivateMemorySize64/1MB)) MB"
"GPU utilization averaged over $Seconds s (percent of that engine; summed over the process's engine instances):"
$acc.GetEnumerator() | sort Name | % { $a = $_.Value / $Seconds; if ($a -ge 0.05) { "  {0,-40} {1,6:N2} %" -f ($_.Name -replace '\|', '  engine: '), $a } }
$tot3d = ($acc.GetEnumerator() | ? { $_.Name -like 'JWL*|3D' } | measure Value -Sum).Sum / $Seconds
$dec = ($acc.GetEnumerator() | ? { $_.Name -like 'JWL*|VideoDecode' } | measure Value -Sum).Sum / $Seconds
"JWL Assistant: 3D engine {0:N2} %, VideoDecode engine {1:N2} %" -f $tot3d, $dec

