# PowerShell 7-only SYNTAX: ??, ternary and && are parse errors under Windows PowerShell 5.1. `?.` is NOT a parse
# error there ($a?.Name is read as a variable named `a?`), which is a known undetectable case. Parsed only.
$a = $null
$b = $a ?? 'default'
$c = $a?.Name
$d = $true ? 1 : 2
Get-Date && Get-Date
