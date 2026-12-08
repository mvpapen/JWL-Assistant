#Requires -Modules @{ ModuleName = 'Pester'; RequiredVersion = '6.2.0' }
<#
    Pester tests for the facts the PowerShell AST extractor emits for Stage 2 (reliability analysis):
    which try would catch an exception, what each catch does, explicit throws, and calls inside catch blocks.
    The extractor only parses the fixture; nothing is executed.
#>

BeforeAll {
    $script:Extractor = Join-Path $PSScriptRoot '..\jwl_analyzer\extract_ast.ps1'
    $script:Fixture = Join-Path $PSScriptRoot 'fixtures\reliability.ps1'
    $out = Join-Path ([System.IO.Path]::GetTempPath()) ("jwl_pester_{0}.json" -f [guid]::NewGuid().ToString('N'))
    & $script:Extractor -Path $script:Fixture -OutFile $out
    $script:Data = Get-Content -LiteralPath $out -Raw | ConvertFrom-Json
    Remove-Item -LiteralPath $out -Force

    $script:FnIdx = @{}
    for ($i = 0; $i -lt $script:Data.functions.Count; $i++) { $script:FnIdx[$script:Data.functions[$i].name] = $i }

    function script:TryOf([string]$fn) { @($script:Data.tryCatches | Where-Object { $_.fn -eq $script:FnIdx[$fn] }) }
    function script:CallsOf([string]$fn, [string]$name) { @($script:Data.calls | Where-Object { $_.fn -eq $script:FnIdx[$fn] -and $_.name -eq $name }) }
}

Describe 'extractor output' {
    It 'uses the reliability schema and parses cleanly' {
        $script:Data.schema | Should -Be 4
        $script:Data.parseErrors.Count | Should -Be 0
    }
    It 'numbers try statements by their index in tryCatches' {
        for ($i = 0; $i -lt $script:Data.tryCatches.Count; $i++) { $script:Data.tryCatches[$i].id | Should -Be $i }
    }
}

Describe 'every member call (memberCalls)' {
    BeforeAll {
        $out = Join-Path ([System.IO.Path]::GetTempPath()) ("jwl_pester_{0}.json" -f [guid]::NewGuid().ToString('N'))
        & $script:Extractor -Path (Join-Path $PSScriptRoot 'fixtures\confidence.ps1') -OutFile $out
        $script:Conf = Get-Content -LiteralPath $out -Raw | ConvertFrom-Json
        Remove-Item -LiteralPath $out -Force
        $script:DupIdx = (0..($script:Conf.functions.Count - 1) | Where-Object { $script:Conf.functions[$_].name -eq 'Dup-Members' })
        $script:DupRows = @($script:Conf.memberCalls | Where-Object { $_.fn -eq $script:DupIdx })
    }
    It 'keeps members that the filtered members list drops' {
        ($script:DupRows | Where-Object member -eq 'Frobnicate').Count | Should -Be 1
        ($script:Conf.members | Where-Object member -eq 'Frobnicate').Count | Should -Be 0
    }
    It 'lists each distinct call once per function' {
        ($script:DupRows | Where-Object member -eq 'Foo').Count | Should -Be 1
    }
    It 'leaves out Add_ event registrations' {
        ($script:DupRows | Where-Object member -like 'Add_*').Count | Should -Be 0
    }
    It 'marks calls inside a catch block' {
        ($script:DupRows | Where-Object member -eq 'Bar').ic | Should -Be 1
        ($script:DupRows | Where-Object member -eq 'Foo').ic | Should -Be 0
    }
}

Describe 'throw statements' {
    It 'records an unprotected throw (nothing catches it inside the function)' {
        $t = @($script:Data.throws | Where-Object { $_.fn -eq $script:FnIdx['Invoke-ObsRequest'] })
        $t.Count | Should -Be 1
        $t[0].tr | Should -Be -1
        $t[0].inCatch | Should -BeFalse
    }
    It 'marks a throw inside a catch clause as a rethrow' {
        $t = @($script:Data.throws | Where-Object { $_.fn -eq $script:FnIdx['Get-Rethrown'] })
        $t.Count | Should -Be 1
        $t[0].inCatch | Should -BeTrue
    }
}

Describe 'which try catches a call' {
    It 'gives a call in a try body the id of that try' {
        $try = (TryOf 'Case-ObsLost')[0]
        $call = (CallsOf 'Case-ObsLost' 'Invoke-ObsRequest')[0]
        $call.tr | Should -Be $try.id
    }
    It 'gives an unprotected call no try' {
        (CallsOf 'Get-Plain' 'Invoke-ObsRequest')[0].tr | Should -Be -1
    }
    It 'does not count a try/finally with no catch as protection' {
        (CallsOf 'Case-FinallyOnly' 'Invoke-ObsRequest')[0].tr | Should -Be -1
    }
    It 'does not let a try around registering a handler protect the handler body' {
        $c = (CallsOf 'Case-HandlerInTry' 'Invoke-ObsRequest')[0]
        $c.h | Should -BeGreaterOrEqual 0
        $c.tr | Should -Be -1
    }
    It 'does not let a try body cover a call inside an event-handler scriptblock' {
        # the Add_Click handler is top-level code, so the call has no enclosing function
        $c = @($script:Data.calls | Where-Object { $_.name -eq 'Case-HandlerReq' })[0]
        $c.h | Should -BeGreaterOrEqual 0
        $c.tr | Should -Be -1
    }
    It 'flags calls inside a catch clause as error handling' {
        $log = @(CallsOf 'Send-XrOsc' 'Log')[0]
        $log.ic | Should -Be 1
        (CallsOf 'Case-ObsLogged' 'Invoke-ObsRequest')[0].ic | Should -Be 0
    }
    It 'attributes a call in the catch of a nested try to the outer try, not the one it handles' {
        $c = @(CallsOf 'Run-CatchWrite' 'Set-Content')[0]
        $c.ic | Should -Be 1
        $c.tr | Should -Be -1
    }
}

Describe 'catch clauses' {
    It 'treats an untyped catch as catching everything' {
        (TryOf 'Case-Pure')[0].catchAll | Should -BeTrue
    }
    It 'does not treat a typed catch as catching everything' {
        (TryOf 'Case-Typed')[0].catchAll | Should -BeFalse
    }
    It 'recognises an empty catch' {
        $c = (TryOf 'Case-Pure')[0].catches[0]
        $c.empty | Should -BeTrue
        $c.nstmts | Should -Be 0
    }
    It 'recognises a catch that only returns a default value' {
        (TryOf 'Case-DefaultCatch')[0].catches[0].trivial | Should -BeTrue    # return $false
        (TryOf 'Get-ObsLiveScene')[0].catches[0].trivial | Should -BeTrue     # $null
        (TryOf 'Get-ObsInputs')[0].catches[0].trivial | Should -BeTrue        # @()
    }
    It 'does not call a catch that logs trivial' {
        $c = (TryOf 'Set-ObsLive')[0].catches[0]
        $c.trivial | Should -BeFalse
        $c.empty | Should -BeFalse
        $c.cmds | Should -Contain 'Log'
    }
    It 'records a rethrow in the catch' {
        (TryOf 'Get-Rethrown')[0].catches[0].throws | Should -BeTrue
    }
    It 'sees a comment-only catch as empty and documented' {
        $c = (TryOf 'Case-Commented')[0].catches[0]
        $c.empty | Should -BeTrue
        $c.hasComment | Should -BeTrue
    }
}

Describe 'what a try body does directly' {
    It 'lists member calls the try performs' {
        (TryOf 'Case-NetSend')[0].members | Should -Contain '$u.Send'
    }
    It 'counts property assignments' {
        (TryOf 'Case-UiProp')[0].propSets | Should -Be 1
        (TryOf 'Case-Pure')[0].propSets | Should -Be 0
    }
    It 'marks a try that is the whole body of its function' {
        $t = (TryOf 'Send-XrOsc')[0]
        $t.fnTop | Should -BeTrue
        $t.fnStmts | Should -Be 1
    }
    It 'does not mark a try that is only part of a longer body' {
        $t = (TryOf 'Stop-ThingForExit')[0]
        $t.fnTop | Should -BeTrue
        $t.fnStmts | Should -Be 2
    }
}
