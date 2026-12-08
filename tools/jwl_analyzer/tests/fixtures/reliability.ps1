# Fixture for Stage 2 (reliability analysis). Parsed only, never executed.
# Every Case-* function exercises one classification rule.

function Log([string]$m) { Add-Content -Path 'log.txt' -Value $m }   # the logger itself writes a file

# --- primitives and wrappers ------------------------------------------------------------------
function Invoke-ObsRequest([string]$RequestType, [hashtable]$RequestData) {
    if (-not $RequestType) { throw 'no request type' }   # throws, never logs
    $true
}
function Send-XrOsc {   # logs its own failure and returns $false
    try { $u = New-Object System.Net.Sockets.UdpClient; $u.Connect('1.2.3.4', 10024); [void]$u.Send($b, 1) }
    catch { Log "osc failed: $_"; return $false }
}
function Send-XrRaw { $u = New-Object System.Net.Sockets.UdpClient; $u.Connect('1.2.3.4', 10024); [void]$u.Send($b, 1) }   # throws
function Get-ObsLiveScene { try { (Invoke-ObsRequest 'GetCurrentProgramScene' @{}).name } catch { $null } }          # swallows (default)
function Get-ObsInputs { try { Invoke-ObsRequest 'GetInputList' @{} } catch { @() } }                                # swallows (default @())
function Set-ObsLive { try { Invoke-ObsRequest 'SetCurrentProgramScene' @{ sceneName = 'x' } } catch { Log "scene failed: $_" } }   # logs
function Get-Rethrown { try { Invoke-ObsRequest 'GetVersion' @{} } catch { throw } }                                 # rethrows
function Get-Plain { Invoke-ObsRequest 'GetVersion' @{} }                                                            # throws (propagates)
function Get-PlainCaller { Get-Plain }                                                                               # throws (propagates)
function Helper-Plain { 'h' }
function Start-ZoomThing { $script:q = 1 }
function Run-CatchWrite { try { 1 } catch { Set-Content 'e' 'x' } }                                                  # the write is error handling

# --- JWL001 / JWL002: what the try does, and whether the callee already logs -----------------------
function Case-Redundant { try { Send-XrOsc } catch {} }                    # callee logs: info
function Case-RedundantObs { try { Set-ObsLive } catch {} }                # callee logs: info
function Case-MixerUnlogged { try { Send-XrRaw } catch {} }                # mixer send that nobody logs: high
function Case-FileWrite { try { Set-Content 'a' 'b' } catch {} }           # medium
function Case-Probe { try { $u.Connect('1.2.3.4', 1); [void]$u.Send($b, 1); $r = $u.Receive([ref]$ep) } catch {} }   # request/reply probe: low
function Find-Probe { try { [void]$u.Send($b, 1) } catch {} }              # send inside a find-style function: low
function Case-NetSend { try { [void]$u.Send($b, 1) } catch {} }            # network send: high
function Case-SendKeys { try { [System.Windows.Forms.SendKeys]::Send('x') } catch {} }   # keystrokes, not network: medium
function Case-Cleanup { try { $t.Stop() } catch {} }                       # low
function Case-UiProp { try { $btn.Text = 'x' } catch {} }                  # low
function Case-UiaRead { try { $n = $el.FindFirst(1, $c) } catch {} }       # low
function Case-Internal { try { Helper-Plain } catch {} }                   # no external effect found: low
function Case-Pure { try { $x = [int]$y } catch {} }                       # low
function Case-Unknown { try { $obj.DoSomethingWeird() } catch {} }         # cannot judge: medium
function Case-Typed { try { Set-Content 'a' 'b' } catch [System.IO.IOException] {} }   # typed: one step lower
function Case-Commented { try { Set-Content 'a' 'b' } catch { <# intentional #> } }    # documented: one step lower
function Case-NameOnly { try { Start-ZoomThing } catch {} }                # action inferred from the name only: medium
function Case-LogOnly { try { Log 'x' } catch {} }                         # Log's own file write must not count: low
function Case-CatchWrites { try { Run-CatchWrite } catch {} }              # error handling in the callee must not count: low
function Case-DefaultCatch { try { Invoke-ObsRequest 'SetCurrentProgramScene' @{} } catch { return $false } }   # JWL002, high

# --- JWL010: what happens to an OBS request failure -----------------------------------------------
function Case-ObsLost { try { Invoke-ObsRequest 'SetCurrentProgramScene' @{} | Out-Null } catch {} }              # lost, live-output: high
function Case-ObsPersistentLost { try { Invoke-ObsRequest 'SetCurrentSceneTransition' @{} } catch {} }            # lost, persistent: high
function Case-ObsLogged { try { [void](Invoke-ObsRequest 'StartRecord' @{}) } catch { Log "failed $_" } }         # logged: info
function Case-ObsQueryLost { try { $x = Invoke-ObsRequest 'GetVersion' @{} } catch {} }                           # lost, query: low
function Case-ObsBatch { try { Invoke-ObsRequest 'SetCurrentSceneTransition' @{}; Invoke-ObsRequest 'SetCurrentSceneTransitionDuration' @{} } catch {} }   # two in one silent try
function Stop-ThingForExit {   # exit path
    try { Invoke-ObsRequest $o.Stop @{} } catch {}
    try { $st = Invoke-ObsRequest $o.Status @{} } catch {}
}
function Case-ObsViaCaller { Invoke-ObsRequest 'StopRecord' @{} }                                                  # unprotected here ...
function Case-SafeCaller { try { Case-ObsViaCaller } catch { Log "x $_" } }                                         # ... but its only caller logs
function Case-HandlerReq { Invoke-ObsRequest 'StartStream' @{} }                                                   # unprotected ...
$btn.Add_Click({ Case-HandlerReq })                                                                                 # ... called from a handler
function Case-FinallyOnly { try { Invoke-ObsRequest 'GetVersion' @{} } finally { $t.Stop() } }                     # finally does not catch: uncaught
function Case-HandlerInTry { try { $b2.Add_Click({ Invoke-ObsRequest 'StartRecord' @{} }) } catch { Log "x $_" } }  # the try does not protect a later click: uncaught

# --- 'other-action' requests (medium on their own): escalation is visible
function Case-ObsOtherSingle { try { Invoke-ObsRequest 'OpenInputPropertiesDialog' @{} } catch {} }                # medium
function Case-ObsOtherBatch { try { Invoke-ObsRequest 'OpenInputPropertiesDialog' @{}; Invoke-ObsRequest 'OpenSourceProjector' @{} } catch {} }   # two in one silent try: high
function Close-AllThing { try { Invoke-ObsRequest 'OpenInputPropertiesDialog' @{} } catch {} }                    # exit path: high

# --- a socket used to ask a question is a query, not a mixer action
function Get-XrPingOnline { $u = New-Object System.Net.Sockets.UdpClient; $u.Connect('1.2.3.4', 10024); [void]$u.Send($b, 1) }
function Case-PingStatus { try { Get-XrPingOnline } catch {} }                                                      # read-style callee: low
