using namespace System.Management.Automation.Language

<#
.SYNOPSIS
    Read-only AST extractor for the JWL Assistant Code Analyzer.

.DESCRIPTION
    Parses a PowerShell file with the PowerShell parser (never executes it) and writes a JSON
    document describing functions, calls, variables, try/catch blocks, event handlers,
    here-strings and notable comments.

    The target file is only read. The only file written is -OutFile.
    Keep this file PS 5.1-syntax compatible so -ParseOnly can run under Windows PowerShell 5.1.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Path,
    [Parameter(Mandatory)][string]$OutFile,
    [switch]$ParseOnly
)

$ErrorActionPreference = 'Stop'

function Get-Short([string]$s, [int]$n) {
    if ($null -eq $s) { return '' }
    if ($s.Length -gt ($n * 2)) { $s = $s.Substring(0, $n * 2) }
    $t = ($s -replace '\s+', ' ').Trim()
    if ($t.Length -gt $n) { return $t.Substring(0, $n) }
    return $t
}

function Write-Json($obj, [string]$file) {
    $json = $obj | ConvertTo-Json -Depth 8 -Compress
    [System.IO.File]::WriteAllText($file, $json, (New-Object System.Text.UTF8Encoding($false)))
}

# Context of a node up to its enclosing function or scriptblock: guarding if-conditions, catch/try/loop membership.
function Get-NodeContext($node) {
    $conds = New-Object System.Collections.Generic.List[string]
    $inCatch = $false; $inTry = $false; $inLoop = $false
    $boundary = 'top'
    $child = $node
    $p = $node.Parent
    while ($p) {
        $tn = $p.GetType().Name
        if ($tn -eq 'FunctionDefinitionAst') { $boundary = 'function'; break }
        if ($tn -eq 'ScriptBlockExpressionAst') { $boundary = 'scriptblock'; break }
        if ($tn -eq 'IfStatementAst') {
            foreach ($cl in $p.Clauses) {
                if ($cl.Item2.Extent.StartOffset -le $child.Extent.StartOffset -and $child.Extent.EndOffset -le $cl.Item2.Extent.EndOffset) {
                    $conds.Add((Get-Short $cl.Item1.Extent.Text 90))
                }
            }
        }
        elseif ($tn -eq 'CatchClauseAst') { $inCatch = $true }
        elseif ($tn -eq 'TryStatementAst') { if ($p.Body.Extent.StartOffset -le $child.Extent.StartOffset -and $child.Extent.EndOffset -le $p.Body.Extent.EndOffset) { $inTry = $true } }
        elseif ($tn -eq 'ForEachStatementAst' -or $tn -eq 'ForStatementAst' -or $tn -eq 'WhileStatementAst' -or $tn -eq 'DoWhileStatementAst' -or $tn -eq 'DoUntilStatementAst') { $inLoop = $true }
        $child = $p
        $p = $p.Parent
    }
    return [ordered]@{ conds = @($conds); inCatch = $inCatch; inTry = $inTry; inLoop = $inLoop; boundary = $boundary }
}

# 1 when the node sits under an if/switch/loop/catch/ternary before reaching its function or scriptblock boundary.
function Get-CondFlag($node) {
    $p = $node.Parent
    while ($p) {
        $tn = $p.GetType().Name
        if ($tn -eq 'FunctionDefinitionAst' -or $tn -eq 'ScriptBlockExpressionAst') { return 0 }
        if ($tn -eq 'IfStatementAst' -or $tn -eq 'SwitchStatementAst' -or $tn -eq 'CatchClauseAst' -or $tn -eq 'TernaryExpressionAst' -or $tn -eq 'ForEachStatementAst' -or $tn -eq 'ForStatementAst' -or $tn -eq 'WhileStatementAst' -or $tn -eq 'DoWhileStatementAst' -or $tn -eq 'DoUntilStatementAst') { return 1 }
        $p = $p.Parent
    }
    return 0
}

# What an Add-Type call does: compiles code (typedef/member/positional) or only loads an assembly.
function Get-AddTypeKind($c) {
    $els = $c.CommandElements
    $valueless = @('passthru', 'ignorewarnings')
    $kind = $null; $positional = $null; $skipNext = $false
    for ($i = 1; $i -lt $els.Count; $i++) {
        $e = $els[$i]
        if ($e -is [CommandParameterAst]) {
            $pn = $e.ParameterName.ToLowerInvariant()
            if ('typedefinition'.StartsWith($pn)) { $kind = 'typedef' }
            elseif ('memberdefinition'.StartsWith($pn)) { $kind = 'member' }
            elseif ($pn.Length -ge 2 -and 'assemblyname'.StartsWith($pn)) { $kind = 'assembly' }
            elseif ('path'.StartsWith($pn) -or 'literalpath'.StartsWith($pn)) { if (-not $kind) { $kind = 'assembly' } }
            if (-not $e.Argument -and ($valueless -notcontains $pn)) { $skipNext = $true }
        }
        elseif ($skipNext) { $skipNext = $false }
        else { $positional = $e }
    }
    if (-not $kind -and $positional) {
        $isBareName = ($positional -is [StringConstantExpressionAst]) -and ($positional.Value -notmatch '\s') -and ($positional.Value.Length -lt 200)
        $kind = if ($isBareName) { 'assembly' } else { 'positional' }
    }
    if (-not $kind) { $kind = 'unknown' }
    return $kind
}

$resolved = (Resolve-Path -LiteralPath $Path).Path
$tokens = $null
$errors = $null
$ast = [Parser]::ParseFile($resolved, [ref]$tokens, [ref]$errors)

$errRows = New-Object System.Collections.Generic.List[object]
foreach ($e in $errors) {
    $errRows.Add([ordered]@{
            line    = $e.Extent.StartLineNumber
            column  = $e.Extent.StartColumnNumber
            id      = $e.ErrorId
            message = Get-Short $e.Message 240
            text    = Get-Short $e.Extent.Text 80
        })
}

if ($ParseOnly) {
    Write-Json ([ordered]@{
            schema      = 1
            mode        = 'parse-only'
            psVersion   = $PSVersionTable.PSVersion.ToString()
            parseErrors = $errRows
        }) $OutFile
    return
}

# ---- Pass 1: bucket every node by type (one traversal) --------------------------------------
$all = $ast.FindAll({ $true }, $true)
$text = $ast.Extent.Text
$len = $text.Length

$fnNodes = New-Object System.Collections.Generic.List[object]
$cmdNodes = New-Object System.Collections.Generic.List[object]
$varNodes = New-Object System.Collections.Generic.List[object]
$tryNodes = New-Object System.Collections.Generic.List[object]
$memberNodes = New-Object System.Collections.Generic.List[object]
$loopNodes = New-Object System.Collections.Generic.List[object]
$strNodes = New-Object System.Collections.Generic.List[object]
$decisionNodes = New-Object System.Collections.Generic.List[object]
$nestNodes = New-Object System.Collections.Generic.List[object]
$assignNodes = New-Object System.Collections.Generic.List[object]
$throwNodes = New-Object System.Collections.Generic.List[object]

foreach ($n in $all) {
    switch -CaseSensitive ($n.GetType().Name) {
        'FunctionDefinitionAst' { $fnNodes.Add($n) }
        'AssignmentStatementAst' { $assignNodes.Add($n) }
        'ThrowStatementAst' { $throwNodes.Add($n) }
        'CommandAst' { $cmdNodes.Add($n) }
        'VariableExpressionAst' { $varNodes.Add($n) }
        'TryStatementAst' { $tryNodes.Add($n); $nestNodes.Add($n) }
        'InvokeMemberExpressionAst' { $memberNodes.Add($n) }
        'ForEachStatementAst' { $loopNodes.Add($n); $decisionNodes.Add($n); $nestNodes.Add($n) }
        'ForStatementAst' { $loopNodes.Add($n); $decisionNodes.Add($n); $nestNodes.Add($n) }
        'WhileStatementAst' { $loopNodes.Add($n); $decisionNodes.Add($n); $nestNodes.Add($n) }
        'DoWhileStatementAst' { $loopNodes.Add($n); $decisionNodes.Add($n); $nestNodes.Add($n) }
        'DoUntilStatementAst' { $loopNodes.Add($n); $decisionNodes.Add($n); $nestNodes.Add($n) }
        'IfStatementAst' { $decisionNodes.Add($n); $nestNodes.Add($n) }
        'SwitchStatementAst' { $decisionNodes.Add($n); $nestNodes.Add($n) }
        'CatchClauseAst' { $decisionNodes.Add($n) }
        'TernaryExpressionAst' { $decisionNodes.Add($n) }
        'BinaryExpressionAst' {
            $op = $n.Operator.ToString()
            if ($op -eq 'And' -or $op -eq 'Or' -or $op -eq 'Xor') { $decisionNodes.Add($n) }
        }
        'StringConstantExpressionAst' {
            if ($n.StringConstantType -eq 'SingleQuotedHereString' -or $n.StringConstantType -eq 'DoubleQuotedHereString') { $strNodes.Add($n) }
        }
        'ExpandableStringExpressionAst' {
            if ($n.StringConstantType -eq 'DoubleQuotedHereString') { $strNodes.Add($n) }
        }
    }
}

# ---- Offset maps: enclosing function / handler / loop for any character offset ----------------
# Try statements are numbered in document order (same index as the emitted tryCatches rows).
$tryIdByOffset = @{}
for ($ti = 0; $ti -lt $tryNodes.Count; $ti++) { $tryIdByOffset[$tryNodes[$ti].Extent.StartOffset] = $ti }

# Id of the innermost try (that has catch clauses) whose BODY contains the node, within the same
# function/scriptblock; -1 when nothing in that scope would catch an exception raised by the node.
function Get-TryId($node) {
    $child = $node
    $p = $node.Parent
    while ($p) {
        $tn = $p.GetType().Name
        if ($tn -eq 'FunctionDefinitionAst' -or $tn -eq 'ScriptBlockExpressionAst') { return -1 }
        if ($tn -eq 'TryStatementAst' -and $p.CatchClauses.Count -gt 0 -and [object]::ReferenceEquals($child, $p.Body)) {
            return [int]$tryIdByOffset[$p.Extent.StartOffset]
        }
        $child = $p
        $p = $p.Parent
    }
    return -1
}

# True when the node sits inside a catch clause (a throw there is a rethrow / new error).
function Test-InCatch($node) {
    $p = $node.Parent
    while ($p) {
        $tn = $p.GetType().Name
        if ($tn -eq 'FunctionDefinitionAst' -or $tn -eq 'ScriptBlockExpressionAst') { return $false }
        if ($tn -eq 'CatchClauseAst') { return $true }
        $p = $p.Parent
    }
    return $false
}

# A catch statement that does nothing observable: return/continue/break of a constant, variable or
# empty array/hashtable, or `$null = $_`.
function Test-TrivialValue($x) {
    if ($x -is [ConstantExpressionAst] -or $x -is [VariableExpressionAst] -or $x -is [StringConstantExpressionAst]) { return $true }
    if ($x -is [ArrayExpressionAst]) { return ($x.SubExpression.Statements.Count -eq 0) }
    if ($x -is [HashtableAst]) { return ($x.KeyValuePairs.Count -eq 0) }
    if ($x -is [ParenExpressionAst]) { return $false }
    return $false
}

function Test-TrivialStatement($s) {
    if ($s -is [ReturnStatementAst]) {
        if (-not $s.Pipeline) { return $true }
        return ($s.Pipeline -is [PipelineAst] -and $s.Pipeline.PipelineElements.Count -eq 1 -and $s.Pipeline.PipelineElements[0] -is [CommandExpressionAst] -and (Test-TrivialValue $s.Pipeline.PipelineElements[0].Expression))
    }
    if ($s -is [ContinueStatementAst] -or $s -is [BreakStatementAst]) { return $true }
    if ($s -is [AssignmentStatementAst]) { return ($s.Left -is [VariableExpressionAst] -and $s.Left.VariablePath.UserPath -eq 'null') }
    if ($s -is [PipelineAst] -and $s.PipelineElements.Count -eq 1 -and $s.PipelineElements[0] -is [CommandExpressionAst]) {
        return (Test-TrivialValue $s.PipelineElements[0].Expression)
    }
    return $false
}

$fnMap = New-Object 'int[]' ($len + 1)
$hMap = New-Object 'int[]' ($len + 1)
$loopMap = New-Object 'byte[]' ($len + 1)
[Array]::Fill($fnMap, -1)
[Array]::Fill($hMap, -1)

$fnRows = New-Object System.Collections.Generic.List[object]
$tokStarts = New-Object 'int[]' $tokens.Count
for ($ti = 0; $ti -lt $tokens.Count; $ti++) { $tokStarts[$ti] = $tokens[$ti].Extent.StartOffset }
$skipKinds = @('Comment', 'NewLine', 'LineContinuation', 'EndOfInput')

# Hash of the function body's tokens (comments and layout ignored): equal hashes mean identical code.
function Get-BodyHash($f) {
    $start = $f.Body.Extent.StartOffset
    $end = $f.Body.Extent.EndOffset
    $ix = [Array]::BinarySearch($tokStarts, $start)
    if ($ix -lt 0) { $ix = -bnot $ix }
    $sb = New-Object System.Text.StringBuilder
    while ($ix -lt $tokens.Count -and $tokStarts[$ix] -lt $end) {
        $tk = $tokens[$ix]
        if ($skipKinds -notcontains $tk.Kind.ToString()) { [void]$sb.Append($tk.Text).Append([char]1) }
        $ix++
    }
    $sha = [System.Security.Cryptography.SHA1]::Create()
    return ([BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($sb.ToString()))) -replace '-', '').Substring(0, 16)
}

for ($i = 0; $i -lt $fnNodes.Count; $i++) {
    $f = $fnNodes[$i]
    [Array]::Fill($fnMap, $i, $f.Extent.StartOffset, $f.Extent.EndOffset - $f.Extent.StartOffset)
    $params = @()
    if ($f.Parameters) { $params = @($f.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath }) }
    elseif ($f.Body.ParamBlock) { $params = @($f.Body.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath }) }
    $cond = $false
    $pp = $f.Parent
    while ($pp -and $pp -isnot [FunctionDefinitionAst]) {
        $pn = $pp.GetType().Name
        if ($pn -eq 'IfStatementAst' -or $pn -eq 'TryStatementAst' -or $pn -eq 'SwitchStatementAst' -or $pn -eq 'ForEachStatementAst' -or $pn -eq 'WhileStatementAst' -or $pn -eq 'ForStatementAst' -or $pn -eq 'ScriptBlockExpressionAst') { $cond = $true; break }
        $pp = $pp.Parent
    }
    $fnRows.Add([ordered]@{
            name        = $f.Name
            start       = $f.Extent.StartLineNumber
            end         = $f.Extent.EndLineNumber
            isFilter    = [bool]$f.IsFilter
            conditional = $cond
            cx          = Get-NodeContext $f
            bodyHash    = Get-BodyHash $f
            rs          = -1
            params      = $params
            complexity  = 1
            nesting     = 0
            handlers    = 0
        })
}

foreach ($l in $loopNodes) {
    [Array]::Fill($loopMap, [byte]1, $l.Extent.StartOffset, $l.Extent.EndOffset - $l.Extent.StartOffset)
}

# ---- Scriptblock contexts ---------------------------------------------------------------------
# kind 'ui'       : event handlers (Add_*, Register-ObjectEvent -Action) that run later in this session.
# kind 'runspace' : scriptblocks that run in a separate runspace/job (AddScript, Start-Job, wrappers such
#                   as Invoke-Bounded). Variables and functions of this session are NOT visible there.
$blockRecords = New-Object System.Collections.Generic.List[object]
$seenBlocks = New-Object 'System.Collections.Generic.HashSet[int]'
$groupIds = @{}
$unresolvedScripts = New-Object System.Collections.Generic.List[object]

function Get-GroupId([string]$key) {
    if (-not $groupIds.ContainsKey($key)) { $groupIds[$key] = $groupIds.Count }
    return $groupIds[$key]
}

function Find-ScriptBlockArg($argAst) {
    return $argAst.Find({ param($x) $x -is [ScriptBlockExpressionAst] }, $false)
}

function Add-Block($sb, [string]$control, [string]$evt, $anchor, [string]$kind, [int]$group) {
    if (-not $seenBlocks.Add($sb.Extent.StartOffset)) { return }
    $blockRecords.Add([pscustomobject]@{ sb = $sb; control = $control; event = $evt; anchor = $anchor; kind = $kind; group = $group })
}

# `$x = { ... }` assignments, so `AddScript($x)` / `AddScript($x.ToString())` can be traced to the literal.
$sbAssign = @{}
foreach ($a in $assignNodes) {
    if ($a.Left -is [VariableExpressionAst] -and $a.Right -is [CommandExpressionAst] -and $a.Right.Expression -is [ScriptBlockExpressionAst]) {
        $key = "$($fnMap[$a.Extent.StartOffset])|$($a.Left.VariablePath.UserPath.ToLowerInvariant())"
        if (-not $sbAssign.ContainsKey($key)) { $sbAssign[$key] = New-Object System.Collections.Generic.List[object] }
        $sbAssign[$key].Add($a.Right.Expression)
    }
}

# Returns @{ Block = <ScriptBlockExpressionAst or $null>; Param = <parameter name or $null> }
function Resolve-BlockArg($argAst, $anchor) {
    $x = $argAst
    if ($x -is [InvokeMemberExpressionAst] -and $x.Member.Extent.Text -eq 'ToString' -and $x.Expression -is [VariableExpressionAst]) { $x = $x.Expression }
    if ($x -is [ScriptBlockExpressionAst]) { return @{ Block = $x; Param = $null } }
    if ($x -is [VariableExpressionAst]) {
        $name = $x.VariablePath.UserPath.ToLowerInvariant()
        $fi = $fnMap[$anchor.Extent.StartOffset]
        if ($fi -ge 0 -and (@($fnRows[$fi].params) | Where-Object { $_.ToLowerInvariant() -eq $name })) { return @{ Block = $null; Param = $fnRows[$fi].name } }
        $key = "$fi|$name"
        if ($sbAssign.ContainsKey($key)) {
            $best = $null
            foreach ($cand in $sbAssign[$key]) { if ($cand.Extent.StartOffset -lt $anchor.Extent.StartOffset) { $best = $cand } }
            if (-not $best) { $best = $sbAssign[$key][$sbAssign[$key].Count - 1] }
            return @{ Block = $best; Param = $null }
        }
    }
    return @{ Block = $null; Param = $null }
}

$wrapperFns = @{}   # functions that forward a scriptblock parameter to AddScript (e.g. Invoke-Bounded)
foreach ($m in $memberNodes) {
    if (-not ($m.Member -is [StringConstantExpressionAst]) -or $m.Member.Value -ne 'AddScript' -or -not $m.Arguments) { continue }
    $r = Resolve-BlockArg $m.Arguments[0] $m
    if ($r.Param) { $wrapperFns[$r.Param.ToLowerInvariant()] = $true; continue }
    $receiver = $m.Expression
    $gkey = if ($receiver -is [VariableExpressionAst]) { "$($fnMap[$m.Extent.StartOffset])|$($receiver.VariablePath.UserPath.ToLowerInvariant())" } else { "anon|$($m.Extent.StartOffset)" }
    if ($r.Block) { Add-Block $r.Block $receiver.Extent.Text 'AddScript' $m 'runspace' (Get-GroupId $gkey) }
    else { $unresolvedScripts.Add([ordered]@{ line = $m.Extent.StartLineNumber; fn = $fnMap[$m.Extent.StartOffset]; arg = Get-Short $m.Arguments[0].Extent.Text 60 }) }
}

foreach ($m in $memberNodes) {
    $mn = $null
    if ($m.Member -is [StringConstantExpressionAst]) { $mn = $m.Member.Value }
    if ($mn -and $mn -match '^[Aa]dd_' -and $m.Arguments) {
        foreach ($a in $m.Arguments) {
            $sb = Find-ScriptBlockArg $a
            if ($sb) { Add-Block $sb (Get-Short $m.Expression.Extent.Text 80) $mn $m 'ui' -1; break }
        }
    }
}
foreach ($c in $cmdNodes) {
    $cn = $c.GetCommandName()
    if (-not $cn) { continue }
    $isRunspaceCmd = ($cn -eq 'Start-Job' -or $cn -eq 'Start-ThreadJob' -or $wrapperFns.ContainsKey($cn.ToLowerInvariant()))
    if ($cn -eq 'Register-ObjectEvent' -or $isRunspaceCmd) {
        foreach ($el in $c.CommandElements) {
            $sb = Find-ScriptBlockArg $el
            if ($sb) {
                if ($isRunspaceCmd) { Add-Block $sb (Get-Short $c.Extent.Text 80) $cn $c 'runspace' (Get-GroupId "cmd|$($c.Extent.StartOffset)") }
                else { Add-Block $sb (Get-Short $c.Extent.Text 80) $cn $c 'ui' -1 }
                break
            }
        }
    }
}

# Outer blocks first, so the innermost scriptblock wins in the offset map.
$handlerRows = New-Object System.Collections.Generic.List[object]
$ordered = $blockRecords | Sort-Object { $_.sb.Extent.EndOffset - $_.sb.Extent.StartOffset } -Descending
foreach ($b in $ordered) {
    $idx = $handlerRows.Count
    [Array]::Fill($hMap, $idx, $b.sb.Extent.StartOffset, $b.sb.Extent.EndOffset - $b.sb.Extent.StartOffset)
    $handlerRows.Add([ordered]@{
            id      = $idx
            control = $b.control
            event   = $b.event
            kind    = $b.kind
            group   = $b.group
            line    = $b.anchor.Extent.StartLineNumber
            sbLine  = $b.sb.Extent.StartLineNumber
            end     = $b.sb.Extent.EndLineNumber
            fn      = $fnMap[$b.anchor.Extent.StartOffset]
        })
}
for ($i = 0; $i -lt $fnRows.Count; $i++) {
    $hid = $hMap[$fnNodes[$i].Extent.StartOffset]
    if ($hid -ge 0 -and $handlerRows[$hid].kind -eq 'runspace') { $fnRows[$i].rs = $handlerRows[$hid].group }
}

# ---- Function metrics -------------------------------------------------------------------------
foreach ($d in $decisionNodes) {
    $fi = $fnMap[$d.Extent.StartOffset]
    if ($fi -lt 0) { continue }
    $inc = 1
    $tn = $d.GetType().Name
    if ($tn -eq 'IfStatementAst') { $inc = $d.Clauses.Count }
    elseif ($tn -eq 'SwitchStatementAst') { $inc = [Math]::Max(1, $d.Clauses.Count) }
    $fnRows[$fi].complexity += $inc
}
$nestTypes = @('IfStatementAst', 'SwitchStatementAst', 'TryStatementAst', 'ForEachStatementAst', 'ForStatementAst', 'WhileStatementAst', 'DoWhileStatementAst', 'DoUntilStatementAst')
foreach ($n in $nestNodes) {
    $fi = $fnMap[$n.Extent.StartOffset]
    if ($fi -lt 0) { continue }
    $depth = 1
    $p = $n.Parent
    while ($p -and $p -isnot [FunctionDefinitionAst]) {
        if ($nestTypes -contains $p.GetType().Name) { $depth++ }
        $p = $p.Parent
    }
    if ($depth -gt $fnRows[$fi].nesting) { $fnRows[$fi].nesting = $depth }
}
foreach ($h in $handlerRows) { if ($h.fn -ge 0 -and $h.kind -eq 'ui') { $fnRows[$h.fn].handlers++ } }

# ---- Calls ------------------------------------------------------------------------------------
$callRows = New-Object System.Collections.Generic.List[object]
foreach ($c in $cmdNodes) {
    $off = $c.Extent.StartOffset
    $name = $c.GetCommandName()
    $dyn = $false
    if (-not $name) { $name = '<dynamic>'; $dyn = $true }
    $row = [ordered]@{
        name = $name
        line = $c.Extent.StartLineNumber
        fn   = $fnMap[$off]
        h    = $hMap[$off]
        loop = [int]$loopMap[$off]
        cd   = Get-CondFlag $c
        ic   = [int](Test-InCatch $c)
        tr   = Get-TryId $c
        text = Get-Short $c.Extent.Text 200
    }
    if ($dyn) { $row.dynamic = $true }
    if ($c.InvocationOperator -eq 'Dot') { $row.dot = $true }
    if ($name -eq 'Add-Type') {
        $row.at = Get-AddTypeKind $c
        $row.cx = Get-NodeContext $c
    }
    $callRows.Add($row)
}

# ---- Member invocations of interest (cleanup, construction, IO) -------------------------------
$memberRows = New-Object System.Collections.Generic.List[object]
# Every distinct member call per function (including ones the vocabulary may not know), so that unfamiliar
# calls inside helper functions can be reported instead of assumed harmless.
$memberCallRows = New-Object System.Collections.Generic.List[object]
$memberCallSeen = New-Object 'System.Collections.Generic.HashSet[string]'
# Per-try aggregates of what the try body does directly (not inside a nested try with its own catch).
$tryMembers = @{}
$tryPropSets = @{}
foreach ($m in $memberNodes) {
    if ($m.Member -isnot [StringConstantExpressionAst]) { continue }
    $mn = $m.Member.Value
    $mtr = Get-TryId $m
    if ($mtr -ge 0 -and $mn -notmatch '^[Aa]dd_') {
        if (-not $tryMembers.ContainsKey($mtr)) { $tryMembers[$mtr] = New-Object System.Collections.Generic.List[string] }
        $tryMembers[$mtr].Add(("{0}.{1}" -f (Get-Short $m.Expression.Extent.Text 40), $mn))
    }
    $target = Get-Short $m.Expression.Extent.Text 80
    if ($mn -notmatch '^[Aa]dd_') {
        $moff = $m.Extent.StartOffset
        if ($memberCallSeen.Add(("{0}|{1}|{2}.{3}|{4}" -f $fnMap[$moff], $hMap[$moff], $target, $mn, [int](Test-InCatch $m)))) {
            $memberCallRows.Add([ordered]@{
                    member = $mn
                    target = $target
                    line   = $m.Extent.StartLineNumber
                    fn     = $fnMap[$moff]
                    h      = $hMap[$moff]
                    ic     = [int](Test-InCatch $m)
                })
        }
    }
    $keep = $false
    if ($mn -in 'Dispose', 'Close', 'new', 'Stop', 'Start', 'DoEvents', 'Sleep', 'WaitForExit', 'WaitOne', 'Wait', 'GetResult', 'Run', 'ShowDialog', 'Send', 'SendTo', 'SendAsync', 'Connect', 'ConnectAsync', 'Receive', 'ReceiveAsync', 'Kill', 'PerformClick') { $keep = $true }
    elseif ($m.Static -and $target -match 'IO\.|File\]|Directory\]|Registry|Process\]|Http|Path\]') { $keep = $true }
    if (-not $keep) { continue }
    $off = $m.Extent.StartOffset
    $memberRows.Add([ordered]@{
            member = $mn
            static = [bool]$m.Static
            target = $target
            line   = $m.Extent.StartLineNumber
            fn     = $fnMap[$off]
            h      = $hMap[$off]
            loop   = [int]$loopMap[$off]
            tr     = $mtr
        })
}
foreach ($a in $assignNodes) {
    if ($a.Left -is [MemberExpressionAst] -or $a.Left -is [IndexExpressionAst]) {
        $atr = Get-TryId $a
        if ($atr -ge 0) { $tryPropSets[$atr] = 1 + [int]$tryPropSets[$atr] }
    }
}

# ---- Throw statements (explicit errors raised by the script) ---------------------------------
$throwRows = New-Object System.Collections.Generic.List[object]
foreach ($th in $throwNodes) {
    $off = $th.Extent.StartOffset
    $throwRows.Add([ordered]@{
            line    = $th.Extent.StartLineNumber
            fn      = $fnMap[$off]
            h       = $hMap[$off]
            tr      = Get-TryId $th
            inCatch = Test-InCatch $th
        })
}

# ---- Variables --------------------------------------------------------------------------------
$skipVars = @('_', 'null', 'true', 'false', 'args', 'this', 'psitem', 'input', 'error', 'matches', 'psboundparameters', 'pscmdlet', 'pscommandpath', 'psscriptroot', 'myinvocation', 'host', 'pid', 'pwd', 'home', 'lastexitcode', 'erroractionpreference', 'verbosepreference', 'progresspreference', 'sender', 'eventargs', 'event', 'foreach', 'switch', 'psversiontable', 'env')

function Get-VarKind($v) {
    $cur = $v
    $p = $v.Parent
    $viaMember = $false
    while ($p) {
        if ($p -is [MemberExpressionAst] -and $p.Expression -eq $cur) { $viaMember = $true; $cur = $p; $p = $p.Parent; continue }
        if ($p -is [IndexExpressionAst] -and $p.Target -eq $cur) { $viaMember = $true; $cur = $p; $p = $p.Parent; continue }
        if ($p -is [ConvertExpressionAst] -and $p.Child -eq $cur) {
            if ($p.Type.TypeName.Name -eq 'ref') { return 'readwrite' }
            $cur = $p; $p = $p.Parent; continue
        }
        if ($p -is [ArrayLiteralAst]) { $cur = $p; $p = $p.Parent; continue }
        if ($p -is [ParenExpressionAst]) { $cur = $p; $p = $p.Parent; continue }
        break
    }
    if ($p -is [AssignmentStatementAst] -and $p.Left -eq $cur) {
        if ($viaMember) { return 'mutate' }
        if ($p.Operator -eq 'Equals') { return 'write' }
        return 'readwrite'
    }
    if ($p -is [UnaryExpressionAst] -and $cur -eq $v) {
        $op = $p.TokenKind.ToString()
        if ($op -like '*PlusPlus' -or $op -like '*MinusMinus') { return 'readwrite' }
    }
    if ($p -is [ForEachStatementAst] -and $p.Variable -eq $v) { return 'write' }
    return 'read'
}

$varRowsAll = New-Object System.Collections.Generic.List[object]
$topAssigned = New-Object 'System.Collections.Generic.HashSet[string]'
foreach ($v in $varNodes) {
    $vp = $v.VariablePath
    if ($vp.IsDriveQualified) { continue }
    $uname = ($vp.UserPath -replace '^(?i)(script|global|local|private|using):', '').ToLowerInvariant()
    if ($skipVars -contains $uname) { continue }
    $scope = 'none'
    if ($vp.IsScript) { $scope = 'script' }
    elseif ($vp.IsGlobal) { $scope = 'global' }
    elseif ($vp.IsPrivate) { $scope = 'private' }
    elseif ($vp.IsLocal) { $scope = 'local' }
    $off = $v.Extent.StartOffset
    $kind = Get-VarKind $v
    $fi = $fnMap[$off]
    $hi = $hMap[$off]
    if ($scope -eq 'none' -and $fi -lt 0 -and $hi -lt 0 -and ($kind -ne 'read')) { [void]$topAssigned.Add($uname) }
    $varRowsAll.Add([ordered]@{ name = $uname; scope = $scope; kind = $kind; line = $v.Extent.StartLineNumber; fn = $fi; h = $hi })
}
# Keep script/global variables, plus unscoped variables that are assigned at script top level
# (those behave like script-scope variables when read inside functions).
$varRows = New-Object System.Collections.Generic.List[object]
foreach ($r in $varRowsAll) {
    if ($r.scope -eq 'script' -or $r.scope -eq 'global') { $varRows.Add($r) }
    elseif ($r.scope -eq 'none' -and $topAssigned.Contains($r.name)) { $varRows.Add($r) }
}

# ---- Try/catch --------------------------------------------------------------------------------
$tryRows = New-Object System.Collections.Generic.List[object]
for ($ti = 0; $ti -lt $tryNodes.Count; $ti++) {
    $t = $tryNodes[$ti]
    $off = $t.Extent.StartOffset
    $catches = New-Object System.Collections.Generic.List[object]
    $catchAll = $false
    foreach ($cc in $t.CatchClauses) {
        $types = @($cc.CatchTypes | ForEach-Object { $_.TypeName.FullName })
        if ($types.Count -eq 0 -or ($types | Where-Object { $_ -in 'System.Exception', 'Exception', 'System.Object', 'object' })) { $catchAll = $true }
        $ctext = $cc.Body.Extent.Text
        $ccmds = @($cc.Body.FindAll({ param($x) $x -is [CommandAst] }, $false) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ } | Select-Object -Unique -First 12)
        $cmem = @($cc.Body.FindAll({ param($x) $x -is [InvokeMemberExpressionAst] }, $false) | ForEach-Object { "{0}.{1}" -f (Get-Short $_.Expression.Extent.Text 40), $_.Member.Extent.Text } | Select-Object -Unique -First 10)
        $cthrow = ($cc.Body.FindAll({ param($x) $x -is [ThrowStatementAst] }, $false).Count -gt 0)
        $trivial = $true
        foreach ($st in $cc.Body.Statements) { if (-not (Test-TrivialStatement $st)) { $trivial = $false; break } }
        $catches.Add([ordered]@{
                empty      = ($cc.Body.Statements.Count -eq 0)
                trivial    = ($cc.Body.Statements.Count -gt 0 -and $trivial)
                nstmts     = $cc.Body.Statements.Count
                hasComment = ($ctext -match '#')
                types      = $types
                cmds       = $ccmds
                members    = $cmem
                throws     = $cthrow
                text       = Get-Short $ctext 100
            })
    }
    $cmds = @($t.Body.FindAll({ param($x) $x -is [CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ } | Select-Object -Unique -First 12)
    $tmem = @()
    if ($tryMembers.ContainsKey($ti)) { $tmem = @($tryMembers[$ti] | Select-Object -Unique -First 14) }
    # Is this try a top-level statement of its function's body (and how many statements does that body have)?
    $fnTop = $false; $fnStmts = 0
    $nb = $t.Parent
    if ($nb -is [NamedBlockAst] -and $nb.Parent -is [ScriptBlockAst] -and $nb.Parent.Parent -is [FunctionDefinitionAst]) { $fnTop = $true; $fnStmts = $nb.Statements.Count }
    $tryRows.Add([ordered]@{
            id       = $ti
            line     = $t.Extent.StartLineNumber
            end      = $t.Extent.EndLineNumber
            fn       = $fnMap[$off]
            h        = $hMap[$off]
            loop     = [int]$loopMap[$off]
            finally  = [bool]$t.Finally
            catchAll = $catchAll
            fnTop    = $fnTop
            fnStmts  = $fnStmts
            catches  = $catches
            cmds     = $cmds
            members  = $tmem
            propSets = [int]$tryPropSets[$ti]
            body     = Get-Short $t.Body.Extent.Text 300
        })
}

# ---- Here-strings -----------------------------------------------------------------------------
$hereRows = New-Object System.Collections.Generic.List[object]
foreach ($s in $strNodes) {
    $off = $s.Extent.StartOffset
    $hereRows.Add([ordered]@{
            line = $s.Extent.StartLineNumber
            end  = $s.Extent.EndLineNumber
            kind = $s.StringConstantType.ToString()
            len  = $s.Extent.Text.Length
            fn   = $fnMap[$off]
            head = Get-Short $s.Value 300
        })
}

# ---- Notable comments -------------------------------------------------------------------------
$commentRows = New-Object System.Collections.Generic.List[object]
foreach ($tk in $tokens) {
    if ($tk.Kind -eq 'Comment' -and $tk.Text -match '\b(TODO|FIXME|HACK|XXX)\b') {
        $commentRows.Add([ordered]@{ line = $tk.Extent.StartLineNumber; fn = $fnMap[$tk.Extent.StartOffset]; text = Get-Short $tk.Text 200 })
    }
}

Write-Json ([ordered]@{
        schema            = 4
        mode              = 'full'
        psVersion         = $PSVersionTable.PSVersion.ToString()
        file              = $resolved
        lineCount         = $ast.Extent.EndLineNumber
        parseErrors       = $errRows
        functions         = $fnRows
        handlers          = $handlerRows
        unresolvedScripts = $unresolvedScripts
        calls             = $callRows
        members     = $memberRows
        memberCalls = $memberCallRows
        throws            = $throwRows
        variables   = $varRows
        tryCatches  = $tryRows
        hereStrings = $hereRows
        comments    = $commentRows
    }) $OutFile
