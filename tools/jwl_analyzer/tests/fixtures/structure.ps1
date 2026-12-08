# Structure fixture: call graph, metrics, variable kinds, handlers, areas, refactoring boundaries. Parsed only.

# --- call graph
function Cyc-A { Cyc-B }
function Cyc-B { Cyc-A }
function Dead-High { 1 }
function Dead-Low { 1 }
$note = 'Dead-Low is referenced from a string'
function Dead-Self { Dead-Self }
function Alive { 1 }
Alive

# --- metrics: 1 + if/elseif (2) + foreach + while + catch + -and + switch (2 clauses) = 9; deepest nest = 2
function Cx-Simple { 1 }
function Cx-Branchy {
    if ($a) { 1 } elseif ($b) { 2 } else { 3 }
    foreach ($i in 1..2) { while ($j) { 1 } }
    try { 1 } catch { 2 }
    $x = $a -and $b
    switch ($z) { 1 { 1 } 2 { 2 } }
}

# --- variable access kinds
function Var-Writer { $script:Shared = 2; $script:Counter++; $script:Obj.Name = 'x'; $script:List[0] = 1; $local = 1 }
function Var-Reader { $v = $script:Shared; $n = $script:Obj.Name; $c = $script:Counter }
$script:Shared = 1

# --- handlers and runspaces
function Ev-Register {
    Register-ObjectEvent -InputObject $t -EventName Elapsed -Action { Handler-Fn }
    $t.Add_Tick({ Handler-Fn })
    Start-Job { 1 } | Out-Null
}
function Handler-Fn { 1 }

# --- calls inside loops
function Loop-Caller { foreach ($i in 1..3) { Loop-Target }; Loop-Target }
function Loop-Target { 1 }

# --- areas and a refactoring boundary (module: xr_mixer)
function Set-ObsThing { Send-XrFirst; Send-XrFirst; $script:XrBoth = 1; $script:XrOutWrite = 1; $null = $script:XrInWrite; $null = $script:XrReadOnly; $null = $script:btnXr }
function Send-XrFirst { Send-XrSecond; Get-ConfigValue; $script:XrBoth = 2; $null = $script:XrOutWrite; $script:XrInWrite = 1; $null = $script:XrReadOnly; $script:XrPrivate = 1; $null = $script:btnXr; $udp = New-Object System.Net.Sockets.UdpClient }
function Send-XrSecond { $script:XrPrivate = 2; $btn.Add_Click({ 1 }); $ps.AddScript({ 1 }) }
function Get-ConfigValue { 1 }
