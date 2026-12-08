# Fixture for the analyzer tests. Never executed; parsed only.
$script:Cfg = @{ A = 1 }
$script:Counter = 0

function Log([string]$m) { Write-Host $m }

function Connect-Obs {
    try { Invoke-WebRequest -Uri 'http://localhost:4455' | Out-Null } catch {}
    $script:Counter = 1
}

function Show-Mixer {
    try { $script:sock.Close() } catch {}
    $script:Counter++
    $btn = New-Object System.Windows.Forms.Button
    $btn.Add_Click({ Start-Sleep -Milliseconds 800; Log 'x' })
    $t = New-Object System.Windows.Forms.Timer
    $t.Add_Tick({ Get-Process | Out-Null; Update-Thing })
}

function Update-Thing { $x = $script:Cfg.A }
function Unused-Helper { 'never called' }
function Dup { 1 }
function Dup { 2 }

function Outer {
    function Inner { 'inner' }
    Inner
}

Connect-Obs
if ($env:X) { function New-Object { Microsoft.PowerShell.Utility\New-Object @args } }
$code = @'
using System;
public class Foo { }
'@
Add-Type -TypeDefinition $code
