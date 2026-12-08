# Windows PowerShell 7-only COMMANDS and PARAMETERS. This file parses under Windows PowerShell 5.1 (the syntax is
# fine); it only fails at run time there. Parsed only, never executed.
function Use-Seven {
    Test-Json '{}'
    'a', 'b' | Join-String
    Get-Error
    ConvertFrom-Markdown -Path 'x.md'
    1..3 | ForEach-Object -Parallel { $_ }
    Get-Content 'x' -AsByteStream
    Invoke-WebRequest 'http://x' -SkipHttpErrorCheck -TimeoutSec 5
    Invoke-RestMethod 'http://x' -SkipCertificateCheck -TimeoutSec 5
    '{}' | ConvertFrom-Json -AsHashtable
    Set-Content 'a' 'b' -Encoding utf8NoBOM
}
function Use-Five {
    Get-Date
    Get-Content 'x'
    Set-Content 'a' 'b' -Encoding UTF8
    1..3 | ForEach-Object { $_ }
}
