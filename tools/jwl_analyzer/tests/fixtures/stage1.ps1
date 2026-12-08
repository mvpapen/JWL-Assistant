# Fixture for Stage 1 behaviours (runspace scope, immediate vs deferred calls, duplicates, Add-Type, area inference).
# Parsed only, never executed.
function Log([string]$m) { Write-Host $m }
function Helper { 'h' }

# --- runspaces: two AddScript blocks on the same $ps share one runspace; $code is traced; the wrapper forwards a block
function Start-Worker {
    $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
    $ps = [System.Management.Automation.PowerShell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript({
            function Local-Fn { 'l' }
            $script:onlyInRunspace = 1
            Start-Sleep -Milliseconds 800
            Local-Fn
            Helper
        })
    [void]$ps.AddScript({ param($x) Local-Fn })
    $code = { Start-Sleep 2; Add-Type -TypeDefinition 'public class W {}' }
    [void]$ps.AddScript($code.ToString())
}
function Invoke-Wrapped([scriptblock]$Block) { $p = [powershell]::Create(); [void]$p.AddScript($Block.ToString()) }
function Use-Wrapper { Invoke-Wrapped { Start-Sleep -Milliseconds 700 } }

# --- immediate vs deferred calls
function Show-Form {
    $t = New-Object System.Windows.Forms.Timer
    $t.Add_Tick({ Tick-Work })
    Helper
}
function Tick-Work { Get-Process | Out-Null }

# --- duplicates
function Update-Thing { 'old' }
function Update-Thing { 'new' }
function Same { 1 }
function Same { 1 }
function Guarded { 1 }
if (-not (Get-Command Guarded -ErrorAction SilentlyContinue)) { function Guarded { 1 } }
function Early { 'v1' }
Early
function Early { 'v2' }

# --- area inference (names deliberately match no area pattern)
function Alpha-One { $script:obsA = 1; $script:obsB = $script:obsA; $script:obsC = $script:obsB }
function Beta-Two { $script:obsA = 1; $script:qq1 = 1; $script:qq2 = 2; $script:qq3 = 3; $script:qq4 = 4 }
function Gamma-Three {
    $script:obsA = 1; $script:obsB = 1; $script:obsC = 1
    $script:qq1 = 1; $script:qq2 = 1; $script:qq3 = 1; $script:qq4 = 1; $script:qq5 = 1; $script:qq6 = 1; $script:qq7 = 1
}
function Delta-Four { $script:obsA = 1; $script:obsB = 2 }   # 100% obs but only 2 references

# --- startup reachability: unconditional vs under an if
function Uncond-Target { 1 }
function Cond-Target { 1 }
Uncond-Target
if ($env:SOMETHING) { Cond-Target }

# --- Add-Type: when does each compile run?
if (-not ('TypeA' -as [type])) { Add-Type -TypeDefinition 'public class TypeA {}' }
if ($env:OPT) { Add-Type -TypeDefinition 'public class TypeB {}' }
try { Show-Form } catch { Add-Type -TypeDefinition 'public class TypeC {}' }
Add-Type @"
public class TypeD {}
"@
Add-Type -AssemblyName System.Drawing
Start-Worker
Use-Wrapper
[void][System.Windows.Forms.Application]::Run()
Add-Type -TypeDefinition 'public class AfterLoop {}'
