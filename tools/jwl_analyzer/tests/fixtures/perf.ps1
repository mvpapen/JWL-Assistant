# Performance and UI-thread fixture (JWL004, JWL101-JWL105). Parsed only, never executed.

# --- JWL102: repeated reads
function Get-ConfigTwice { $a = Get-Content 'a.json'; $b = Get-Content 'a.json'; $c = Get-Content 'b.json' }   # 3 reads, 2 identical
function Read-Once { Get-Content 'a.json' }                                                                    # fine

# --- JWL103: GDI objects in hot paths
function Paint-Leaks { $f.Add_Paint({ $br = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::Red) }) }                 # high
function Paint-Disposes { $f.Add_Paint({ $p = New-Object System.Drawing.Pen ([System.Drawing.Color]::Red) }); $x.Dispose() }       # low
function Loop-Gdi { foreach ($i in 1..3) { $fnt = New-Object System.Drawing.Font('Arial', 9) } }                                    # medium
function Gdi-Once { $fnt = New-Object System.Drawing.Font('Arial', 9) }                                                            # not hot

# --- JWL104: runtime compilation inside functions
function Compile-Each { Add-Type -TypeDefinition 'public class CE {}' }                                                            # medium
function Compile-Guarded { if (-not ('CG' -as [type])) { Add-Type -TypeDefinition 'public class CG {}' } }                         # low
function Load-Assembly { Add-Type -AssemblyName System.Drawing }                                                                   # not a compile

# --- JWL105: synchronous waits and web calls
function Wait-In-Click { $b.Add_Click({ Start-Process notepad -Wait; [void]$p.WaitForExit(); Wait-Process -Id 1 }) }               # high
function Wait-In-Loop { foreach ($i in 1..2) { Wait-Process -Id 1 } }                                                               # medium
function Wait-Plain { Wait-Process -Id 1 }                                                                                          # low
function Web-NoTimeout { Invoke-WebRequest 'http://x' }                                                                             # low
function Web-NoTimeout-Click { $b.Add_Click({ Invoke-RestMethod 'http://x' }) }                                                     # medium
function Web-Timeout { Invoke-WebRequest 'http://x' -TimeoutSec 5 }                                                                 # fine

# --- JWL004: sleeping and message pumping
function Sleep-Click { $b.Add_Click({ Start-Sleep -Milliseconds 800; [System.Windows.Forms.Application]::DoEvents(); [System.Threading.Thread]::Sleep(300) }) }
function Sleep-Click-Short { $b.Add_Click({ Start-Sleep -Milliseconds 50 }) }                                                       # low
function Sleep-Click-Unknown { $b.Add_Click({ Start-Sleep -Milliseconds $n }) }                                                     # medium (unknown duration)
function Sleep-Loop-Long { foreach ($i in 1..3) { Start-Sleep -Milliseconds 500 } }                                                 # medium
function Sleep-Loop-Short { foreach ($i in 1..3) { Start-Sleep -Milliseconds 50 } }                                                 # low
function Sleep-Plain-Long { Start-Sleep -Seconds 2 }                                                                                # low
function Sleep-Plain-Short { Start-Sleep -Milliseconds 10 }                                                                         # info
function Pump-In-Function { [System.Windows.Forms.Application]::DoEvents() }                                                        # medium

# --- JWL101: expensive work in timer-tick paths
function Tick-Direct { $t.Add_Tick({ Get-Process | Out-Null }) }                                                                    # high
function Tick-Reach { $t.Add_Tick({ Tick-Level1 }) }
function Tick-Level1 { Get-Process | Out-Null; Tick-Level2 }                                                                        # depth 1: medium
function Tick-Level2 { Get-Process | Out-Null; Tick-Level3 }                                                                        # depth 2: low
function Tick-Level3 { Get-CimInstance Win32_OperatingSystem | Out-Null; Tick-Level4 }                                              # depth 3: low
function Tick-Level4 { Get-Process | Out-Null }                                                                                     # depth 4: out of range
function Tick-Io { $t.Add_Tick({ Get-Content 'x' | Out-Null }) }                                                                    # io in a tick: medium
function Paint-Io { $f.Add_Paint({ Get-Content 'x' | Out-Null }) }                                                                  # high (paint)
function Click-Heavy { $b.Add_Click({ Get-Process | Out-Null }) }                                                                   # medium
function Click-Io { $b.Add_Click({ Get-Content 'x' | Out-Null }) }                                                                  # not flagged
