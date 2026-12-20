param([string]$Script = 'C:\Users\mvpap\OneDrive\Documents\GitHub\JWL-Assistant\JWL+OBS Assistant v7.0.26n.ps1')

# Tests the blind-check diagnostic (v7.0.26l): the helper's per-window output, its parsing, the app's own per-window line, and the wait
# for the app's line before the automatic restart. The real code is taken from the script; Zoom is not needed.
$t = $null; $e = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Script, [ref]$t, [ref]$e)
if ($e.Count) { throw "parse errors: $($e.Count)" }
$FD = [System.Management.Automation.Language.FunctionDefinitionAst]
foreach ($n in 'Step-ZoomBlindCheck', 'New-ZoomProbe', 'Read-ZoomProbe', 'Start-ZoomBlindProbe') {
    $f = $ast.Find({ param($x) $x -is $FD -and $x.Name -eq $n }, $true); if (-not $f) { throw "$n not found" }
    . ([scriptblock]::Create($f.Extent.Text))
}
$text = $ast.Extent.Text
$pass = 0; $fail = 0
function Check($name, $got, $want) { if ("$got" -eq "$want") { $script:pass++; "PASS  $name" } else { $script:fail++; "FAIL  $name  got=[$got] want=[$want]" } }

# --- helper code: diag flag, syntax, and a real run
$script:captured = $null
function Start-Process { param($FilePath, $ArgumentList, $WindowStyle, $RedirectStandardOutput, [switch]$PassThru) $script:captured = $ArgumentList; return $null }
function decode($args2) { $i = [array]::IndexOf($args2, '-EncodedCommand'); return [System.Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($args2[$i + 1])) }
[void](New-ZoomProbe)
$plain = decode $script:captured
[void](New-ZoomProbe -Diag)
$diagCode = decode $script:captured
Check 'normal probe keeps the diagnostic off'      ($plain -match '\$diag = 0') 'True'
Check 'diagnostic probe switches it on'            ($diagCode -match '\$diag = 1' -and $diagCode -notmatch '\$diag = 0') 'True'
$pe = $null; [void][System.Management.Automation.Language.Parser]::ParseInput($diagCode, [ref]$null, [ref]$pe)
Check 'diagnostic helper code has no syntax errors' $pe.Count 0
Remove-Item Function:\Start-Process
$tmpCode = Join-Path ([IO.Path]::GetTempPath()) ("jwl_diagtest_{0}.ps1" -f [guid]::NewGuid().ToString('N'))
[IO.File]::WriteAllText($tmpCode, $diagCode, (New-Object System.Text.UTF8Encoding($true)))
$run = & pwsh -NoProfile -NonInteractive -STA -File $tmpCode 2>&1 | Out-String
Remove-Item $tmpCode -ErrorAction SilentlyContinue
Check 'real run prints ELEMENTS='                  ($run -match '(?m)^ELEMENTS=\d+') 'True'
Check 'real run prints JOIN='                      ($run -match '(?m)^JOIN=[01]') 'True'
Check 'real run prints a WIN= line'                ($run -match '(?m)^WIN=') 'True'
Check 'real run prints WINDOWS='                   ($run -match '(?m)^WINDOWS=\d+') 'True'

# --- the comparison helper: minimized window, no redirected output, result written to the file by the helper itself
$script:capturedStyle = $null; $script:capturedRedirect = 'unset'
function Start-Process { param($FilePath, $ArgumentList, $WindowStyle, $RedirectStandardOutput, [switch]$PassThru) $script:captured = $ArgumentList; $script:capturedStyle = $WindowStyle; $script:capturedRedirect = $RedirectStandardOutput; return $null }
$vp = New-ZoomProbe -Diag -Visible
$vcode = decode $script:captured
Check 'second helper: minimized window'           $script:capturedStyle 'Minimized'
Check 'second helper: no redirected output'       ([string]::IsNullOrEmpty($script:capturedRedirect)) 'True'
Check 'second helper: writes its own result file' ($vcode -match [regex]::Escape("`$outFile = '$($vp.File)'")) 'True'
$vpe = $null; [void][System.Management.Automation.Language.Parser]::ParseInput($vcode, [ref]$null, [ref]$vpe)
Check 'second helper: no syntax errors'           $vpe.Count 0
[void](New-ZoomProbe -Diag)
Check 'first helper: still hidden with redirected output' ("$($script:capturedStyle)/" + (-not [string]::IsNullOrEmpty($script:capturedRedirect))) 'Hidden/True'
Remove-Item Function:\Start-Process

# --- parsing of a finished probe
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("jwl_diagtest_{0}.txt" -f [guid]::NewGuid().ToString('N'))
[IO.File]::WriteAllText($tmp, "ELEMENTS=60`r`nJOIN=0`r`nWIN=hwnd=0x1A elements=60 tools=1 offscreen=0 size=800x600 ; hwnd=0x2B elements=5 tools=0 offscreen=0 size=300x200`r`n")
$r = Read-ZoomProbe $tmp
Check 'parsed: elements'                           $r.Elements 60
Check 'parsed: both windows kept'                  ($r.Windows -match '0x1A elements=60 tools=1.*; hwnd=0x2B elements=5') 'True'
Check 'parsed: the file is removed'                (Test-Path $tmp) 'False'
[IO.File]::WriteAllText($tmp, "ELEMENTS=5`r`nWINDOWS=2`r`nJOIN=0`r`n")
Check 'parsed: number of meeting windows'          (Read-ZoomProbe $tmp).WinCount 2
[IO.File]::WriteAllText($tmp, "ELEMENTS=70`r`nJOIN=1`r`n")
$r2 = Read-ZoomProbe $tmp
Check 'normal output: no windows text'             ([string]$r2.Windows) ''
Check 'normal output: join still read'             $r2.Join 'True'

# --- the app's own block (the real text) run against two real top-level windows
$a = $text.IndexOf('# Diagnostic (asked for by the blind check')
$z = $text.IndexOf('if (-not $anyPanes) { return @{ Found = $false; Reason = "no_panes', $a)
Check 'the status scan contains the diagnostic block' ($a -gt 0 -and $z -gt $a) 'True'
$block = $text.Substring($a, $z - $a)
$tmp2 = Join-Path ([IO.Path]::GetTempPath()) ("jwl_diagtest_{0}.ps1" -f [guid]::NewGuid().ToString('N'))
$harness = @'
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$root = [System.Windows.Automation.AutomationElement]::RootElement
$nameProp = [System.Windows.Automation.AutomationElement]::NameProperty
$treeScopeSubtree = [System.Windows.Automation.TreeScope]::Subtree
$all = $root.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition)
$winList = New-Object System.Collections.Generic.List[object]
for ($i = 0; $i -lt [Math]::Min(2, $all.Count); $i++) { $winList.Add($all.Item($i)) }
$zoomWin = $winList[0]
$Sh = [hashtable]::Synchronized(@{ WinDiag = $true })
'@ + "`r`n" + $block + @'

"FLAG=$($Sh.WinDiag)"
"DIAG=$winDiag"
$Sh.WinDiag = $false; $winDiag = 'unchanged'
'@
[IO.File]::WriteAllText($tmp2, $harness, (New-Object System.Text.UTF8Encoding($true)))
$out = & pwsh -NoProfile -NonInteractive -STA -File $tmp2 2>&1 | Out-String
Remove-Item $tmp2 -ErrorAction SilentlyContinue
Check 'app block: the request flag is cleared'     ($out -match 'FLAG=False') 'True'
Check 'app block: describes the windows (handle, elements, tools, offscreen, size)' ($out -match 'DIAG=hwnd=\S+ elements=\S+ tools=\S+ offscreen=\S+ size=\d+x\d+') 'True'
Check 'app block: the chosen window is marked'     ($out -match 'CHOSEN') 'True'

# --- the restart waits for the app's own line (up to 25 s)
function Log($m) { $script:logs.Add([string]$m) }
function Write-ThrottledLog($k, $m, $s) { $script:logs.Add([string]$m) }
$script:logs = New-Object System.Collections.Generic.List[string]
$script:restarts = 0
function Restart-AppForZoom { $script:restarts++; return $true }
function Send-ZoomParticipantsKey { }
function Show-ZoomBlindNotice { }
function Read-ZoomProbe($File) { return @{ Elements = 90; Join = $false; Windows = 'hwnd=0x1 elements=90 tools=1 offscreen=0 size=10x10' } }
function Case([bool]$flag) {
    $script:logs.Clear(); $script:restarts = 0
    $script:_zoomHealthStart = Get-Date
    $script:_zoomColdGate = @{ Active = $false; Since = $null }
    $script:_zoomRelaunched = $false
    $script:_autoJoinShared = @{ NoResend = $false }
    $script:_statusShared = @{ WinDiag = $flag }
    $script:_zoomBlind = @{ Proc = (New-Object psobject -Property @{ HasExited = $true }); File = 'x'; StartedAt = (Get-Date); LastAt = [DateTime]::MinValue; Confirms = 0; Alerted = $false; EverRead = $false; PendingN = -1; PendingAt = [DateTime]::MinValue }
}
Case $true
Step-ZoomBlindCheck
Check 'helper answered, app line still missing: no restart yet'  $script:restarts 0
Check 'the helper line is logged at once'          ($script:logs -join '|' -match 'a separate check sees these Zoom windows: hwnd=0x1') 'True'
Step-ZoomBlindCheck
Check 'still waiting on the next call'             $script:restarts 0
$script:_statusShared.WinDiag = $false
Step-ZoomBlindCheck
Check 'app line written: the restart goes ahead'   $script:restarts 1
Case $true
Step-ZoomBlindCheck
$script:_zoomBlind.PendingAt = (Get-Date).AddSeconds(-30)
Step-ZoomBlindCheck
Check 'no app line after 25 s: the restart goes ahead anyway' $script:restarts 1
Case $false
Step-ZoomBlindCheck
Check 'no diagnostic requested: restarts at once'  $script:restarts 1

# --- the comparison helper (Proc2): logged when it finishes, and the restart waits for it
function Read-ZoomProbe($File) { if ($File -eq 'f2') { return @{ Elements = 61; Join = $false; Windows = 'hwnd=0x9 elements=61' } } return @{ Elements = 90; Join = $false; Windows = 'hwnd=0x1 elements=90 tools=1 offscreen=0 size=10x10' } }
Case $false
$script:_zoomBlind.Proc2 = (New-Object psobject -Property @{ HasExited = $false }); $script:_zoomBlind.File2 = 'f2'; $script:_zoomBlind.StartedAt2 = Get-Date
Step-ZoomBlindCheck
Check 'second helper still running: the restart waits'     $script:restarts 0
$script:_zoomBlind.Proc2 = (New-Object psobject -Property @{ HasExited = $true })
Step-ZoomBlindCheck
Check 'second helper finished: its result is logged'      ($script:logs -join '|' -match 'second helper started in a minimized window sees 61 elements: hwnd=0x9') 'True'
Check 'second helper finished: the restart goes ahead'    $script:restarts 1
Case $false
$script:_zoomBlind.Proc2 = (New-Object psobject -Property @{ HasExited = $false }); $script:_zoomBlind.File2 = 'f2'; $script:_zoomBlind.StartedAt2 = (Get-Date).AddSeconds(-70)
$killed = $false
Step-ZoomBlindCheck
Check 'second helper stuck for over 60 s is dropped'       ($null -eq $script:_zoomBlind.Proc2) 'True'

"RESULT: $pass passed, $fail failed"
