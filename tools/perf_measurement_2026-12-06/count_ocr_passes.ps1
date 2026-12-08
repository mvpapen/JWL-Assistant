param([int]$Seconds = 180)
# Counts OCR passes from outside the app, no admin rights needed. Every Tesseract pass of the Auto Toggle scan creates one temporary
# *.tmp file (Path.GetTempFileName) and one *.png in %TEMP%, so new files in %TEMP% = passes started.
# Counts events with Get-Event (an -Action handler cannot update a variable of this script).
$temp = [System.IO.Path]::GetTempPath()
$w = New-Object System.IO.FileSystemWatcher $temp
$w.NotifyFilter = [System.IO.NotifyFilters]::FileName
$w.IncludeSubdirectories = $false
$w.EnableRaisingEvents = $true
$null = Register-ObjectEvent -InputObject $w -EventName Created -SourceIdentifier 'ocrpass'
"Counting new files in $temp for $Seconds s ..."
$t0 = Get-Date; Start-Sleep -Seconds $Seconds
$el = ((Get-Date) - $t0).TotalSeconds
$ev = @(Get-Event -SourceIdentifier 'ocrpass')
$png = @($ev | ? { $_.SourceEventArgs.Name -like '*.png' }).Count
$tmp = @($ev | ? { $_.SourceEventArgs.Name -like 'tmp*.tmp' }).Count
"{0} PNG files and {1} tmp*.tmp files created in {2:N0} s" -f $png, $tmp, $el
"=> OCR passes started: {0} = {1:N2} per second ({2:N0} per minute)" -f $png, ($png / $el), (60 * $png / $el)
"(before change C a static year-text display gave about 1.5 per second)"
Unregister-Event -SourceIdentifier 'ocrpass'; Get-Event | Remove-Event -ErrorAction SilentlyContinue; $w.Dispose()
