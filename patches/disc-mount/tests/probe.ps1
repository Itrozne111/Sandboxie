# Runs INSIDE a box. Reports what the box sees of its disc drives, as JSON.
#   probe.ps1 -Out <file prefix> [-WaitFor <file>] [-HoldOpen <path>]
# -WaitFor: wait (up to 120 s) until that file exists before probing (to mount/swap while this runs)
# -HoldOpen: open that file first and keep the handle; after -WaitFor read through the old handle again
param([Parameter(Mandatory)][string]$Out, [string]$WaitFor, [string]$HoldOpen)
$ErrorActionPreference = 'Continue'
$res = [ordered]@{ pid = $PID; bits = [IntPtr]::Size * 8 }

Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class DP {
  [DllImport("kernel32.dll", CharSet=CharSet.Unicode)] public static extern uint GetDriveTypeW(string root);
  [DllImport("kernel32.dll")] public static extern uint GetLogicalDrives();
  [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] public static extern IntPtr CreateFileW(string n, uint a, uint s, IntPtr sa, uint d, uint f, IntPtr t);
  [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);
  [DllImport("kernel32.dll", CharSet=CharSet.Unicode)] public static extern bool GetVolumeInformationW(string root, System.Text.StringBuilder name, int n, IntPtr a, IntPtr b, IntPtr c, IntPtr d, int e);
}
'@

function Read-Text($path) { try { return [IO.File]::ReadAllText($path).Trim() } catch { return "ERR $($_.Exception.InnerException.Message)$($_.Exception.Message)" } }

$held = $null
if ($HoldOpen) { try { $held = [IO.File]::OpenRead($HoldOpen); $res.held_open = 'ok' } catch { $res.held_open = "ERR $($_.Exception.Message)" } }
if ($WaitFor) {
  Set-Content -LiteralPath "$Out.ready" -Value $PID
  $deadline = (Get-Date).AddSeconds(120)
  while (-not (Test-Path -LiteralPath $WaitFor) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 200 }
  Start-Sleep -Milliseconds 1500   # let the 1 s swap re-check run
}
if ($held) {
  try { $buf = New-Object byte[] 5; $held.Position = 0; $n = $held.Read($buf, 0, 5); $res.held_read = [Text.Encoding]::ASCII.GetString($buf, 0, $n) } catch { $res.held_read = "ERR $($_.Exception.Message)" }
  $held.Dispose()
}

$mask = [DP]::GetLogicalDrives()
$res.logical_drives = -join (0..25 | Where-Object { $mask -band (1 -shl $_) } | ForEach-Object { [char](65 + $_) })
foreach ($l in 'Q', 'R', 'S', 'C') {
  $d = [ordered]@{ type = [DP]::GetDriveTypeW("${l}:\") }
  $sb = New-Object Text.StringBuilder 64
  $d.label = if ([DP]::GetVolumeInformationW("${l}:\", $sb, 64, [IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero, 0)) { $sb.ToString() } else { '' }
  $d.hello = Read-Text "${l}:\hello.txt"
  $h = [DP]::CreateFileW("\\.\${l}:", [uint32]2147483648, 3, [IntPtr]::Zero, 3, 0, [IntPtr]::Zero)
  if ($h -eq [IntPtr]-1) { $d.raw = 'ERR ' + [Runtime.InteropServices.Marshal]::GetLastWin32Error() } else { $d.raw = 'OPEN'; [void][DP]::CloseHandle($h) }
  $res["drive_$l"] = $d
}
$res | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath "$Out.json" -Encoding utf8
