# Fixture for Stage 3 reliability classification: confidence, unknown-call propagation, file vocabulary.
# Parsed only, never executed. One Case-* function per rule.

function Log([string]$m) { Add-Content -Path 'log.txt' -Value $m }
function Dup-Members { $a.Foo(); $a.Foo(); $a.Add_Click({ 1 }); try { 1 } catch { $err.Bar() }; [System.Weird.Thing]::Frobnicate() }
function Invoke-ObsRequest([string]$RequestType, [hashtable]$RequestData) { if (-not $RequestType) { throw 'x' }; $true }

# --- unknown calls must never be treated as harmless
function Odd-Command { Invoke-OddVendorThing -X 1 }                       # a command the analyzer does not recognise
function Odd-Member { [System.Weird.Thing]::Frobnicate() }                # a .NET member it does not recognise
function Plain-Helper { $x = 1 }                                          # nothing external
function Hop-Two { Odd-Command }
function Hop-A { Hop-B }
function Hop-B { Hop-C }
function Hop-C { Hop-D }
function Hop-D { Invoke-OddVendorThing }                                  # four calls below the try: beyond the 2-hop limit

function Case-DirectUnknown { try { Invoke-OddVendorThing } catch { } }   # unclassified / uncertain / medium
function Case-HelperUnknownCommand { try { Odd-Command } catch { } }      # unclassified: the helper hides an unknown command
function Case-HelperUnknownMember { try { Odd-Member } catch { } }        # unclassified: the helper hides an unknown member
function Case-HelperUnknownTwoHops { try { Hop-Two } catch { } }          # unclassified: found two calls down
function Case-HelperUnknownTooDeep { try { Hop-A } catch { } }            # internal-call: beyond the depth limit (documented limitation)
function Case-HelperPlain { try { Plain-Helper } catch { } }              # internal-call / inferred / low
function Pure-Helper { $g = [guid]::NewGuid(); $ok = $d.CheckAccess() }   # documented pure lookups
function Io-Helper { $w.Flush() }                                         # I/O: deliberately not in the vocabulary
function Case-HelperPureLookup { try { Pure-Helper } catch { } }          # internal-call / low: nothing unknown
function Case-HelperIoUnknown { try { Io-Helper } catch { } }             # unclassified: Flush is not assumed harmless
function Catch-Unknown { try { Get-Date } catch { Invoke-OddVendorThing } }          # the unknown call is error handling, not what the helper does
function Case-HelperCatchOnlyUnknown { try { Catch-Unknown } catch { } }              # internal-call: calls inside a helper's catch do not count
function Case-UnknownDocumented { try { Invoke-OddVendorThing } catch { <# ignored on purpose #> } }   # a comment lowers severity, but it must stay listed for review
function Case-ObsHandledOther { try { Invoke-ObsRequest 'GetVersion' @{} } catch { $script:ObsFailed = $true } }   # handled in an unrecognised way: uncertain

# --- file-system vocabulary
function Case-FileWrite { try { [System.IO.File]::WriteAllText('a', 'b') } catch { } }          # file-write / confirmed / medium
function Case-FileMove { try { [System.IO.File]::Move('a', 'b') } catch { } }                    # file-write / confirmed / medium
function Case-FileRead { try { $t = [System.IO.File]::ReadAllText('a') } catch { } }             # query / confirmed / low
function Case-PathHelper { try { $n = [System.IO.Path]::GetFileNameWithoutExtension('a.b') } catch { } }   # pure-expression / confirmed / low
function Save-Thing { [System.IO.File]::WriteAllText('a', 'b') }
function Case-FileWriteViaHelper { try { Save-Thing } catch { } }                                # file-write via a helper / confirmed / medium

# --- confidence
function Send-Thing { try { $udp.Send($b, 1) } catch { } }               # network-action, primitive in the try: confirmed / high
function Find-Thing { try { $udp.Send($b, 1) } catch { } }               # a find-style function: probe / inferred / low
function Set-ObsThing { Write-Output 1 }                                  # OBS area + action verb, but no primitive in its body
function Case-NameOnly { try { Set-ObsThing } catch { } }                # obs-action by name only: name-only / medium
function Logs-Itself { try { $udp.Send($b, 1) } catch { Log "failed $_" } }
function Case-CalleeLogs { try { Logs-Itself } catch { } }               # redundant / info, carries operator_visibility

# --- OBS confidence: literal request, dynamic request, trace depth limit
function Case-ObsLiteral { try { Invoke-ObsRequest 'SetCurrentProgramScene' @{} } catch { } }   # confirmed
function Case-ObsDynamic { try { Invoke-ObsRequest $o.Stop @{} } catch { } }                      # inferred (dynamic request type)
function Case-ObsLogged { try { Invoke-ObsRequest 'StartRecord' @{} } catch { Log "x $_" } }     # confirmed, operator_visibility unverified
function Chain-1 { Chain-2 }
function Chain-2 { Chain-3 }
function Chain-3 { Chain-4 }
function Chain-4 { Chain-5 }
function Chain-5 { Chain-6 }
function Chain-6 { Invoke-ObsRequest 'SetCurrentProgramScene' @{} }                               # six callers deep, no catch anywhere
function Chain-Top { Chain-1 }
$b3.Add_Click({ Chain-Top })
