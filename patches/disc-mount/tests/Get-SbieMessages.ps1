# Prints the Sandboxie messages (SBIExxxx) of the current session that mention "Disc", newest last.
#   pwsh -File Get-SbieMessages.ps1 -SandboxieDir <install folder> [-All]
param([Parameter(Mandatory)][string]$SandboxieDir, [switch]$All)
$dll = Join-Path $SandboxieDir 'SbieDll.dll'
Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices; using System.Text;
public static class SbieMsg {
  [DllImport(@"$dll", CharSet=CharSet.Unicode)]
  public static extern uint SbieApi_GetMessage(ref uint num, uint session, out uint id, out uint pid, [Out] char[] buf, uint len);
}
"@
$session = (Get-Process -Id $PID).SessionId
$num = [uint32]0
while ($true) {
    # a char array: the strings are NUL-separated, and a StringBuilder stops at the first NUL
    $id = [uint32]0; $mpid = [uint32]0
    $st = [SbieMsg]::SbieApi_GetMessage([ref]$num, [uint32]$session, [ref]$id, [ref]$mpid, $buf, 4096)
    if ($st -ne 0) { break }
    # the buffer holds the message's strings separated by NULs
    $text = ((New-Object string (,$buf)) -split "`0" | Where-Object { $_ }) -join ' | '
    if ($All -or $text -match 'Disc') { "SBIE{0} pid {1}: {2}" -f ($id -band 0xFFFF), $mpid, $text }
}
