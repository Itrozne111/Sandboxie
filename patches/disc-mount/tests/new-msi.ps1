# Used by Run-DiscTests.ps1: builds the smallest package msiexec opens (a Property table and summary
# information, no features; a boxed msiexec answers 0 or 87 for it, 1619 when it cannot open it).
# Run it as its own process: the WindowsInstaller COM objects keep the database open until they are
# collected, and an open database makes msiexec answer 1619 and copies of it incomplete.
#   pwsh -NoProfile -File new-msi.ps1 -Path <file.msi>
param([Parameter(Mandatory)][string]$Path)
$ErrorActionPreference = 'Stop'
function Invoke-Com($obj, [string]$name, [string]$kind, [object[]]$a) { $obj.GetType().InvokeMember($name, $kind, $null, $obj, $a) }
if (Test-Path $Path) { Remove-Item -LiteralPath $Path -Force }
$inst = New-Object -ComObject WindowsInstaller.Installer
$db = Invoke-Com $inst 'OpenDatabase' 'InvokeMethod' @($Path, 3)          # msiOpenDatabaseModeCreate
$sql = @('CREATE TABLE `Property` (`Property` CHAR(72) NOT NULL, `Value` LONGCHAR NOT NULL PRIMARY KEY `Property`)')
$props = [ordered]@{ ProductCode = "{$([guid]::NewGuid().ToString().ToUpper())}"; ProductName = 'disctest'; ProductVersion = '1.0.0'; Manufacturer = 'disctest'; ProductLanguage = '1033' }
foreach ($k in $props.Keys) { $sql += "INSERT INTO ``Property`` (``Property``, ``Value``) VALUES ('$k', '$($props[$k])')" }
foreach ($q in $sql) {
    $v = Invoke-Com $db 'OpenView' 'InvokeMethod' @($q)
    Invoke-Com $v 'Execute' 'InvokeMethod' $null | Out-Null
    Invoke-Com $v 'Close' 'InvokeMethod' $null | Out-Null
    [void][Runtime.InteropServices.Marshal]::ReleaseComObject($v)
}
$si = Invoke-Com $db 'SummaryInformation' 'GetProperty' @(20)
foreach ($p in @(@(2, 'disctest'), @(7, 'Intel;1033'), @(9, "{$([guid]::NewGuid().ToString().ToUpper())}"), @(14, 200), @(15, 2))) {
    Invoke-Com $si 'Property' 'SetProperty' $p | Out-Null
}
Invoke-Com $si 'Persist' 'InvokeMethod' $null | Out-Null
Invoke-Com $db 'Commit' 'InvokeMethod' $null | Out-Null
foreach ($o in $si, $db, $inst) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($o) }
