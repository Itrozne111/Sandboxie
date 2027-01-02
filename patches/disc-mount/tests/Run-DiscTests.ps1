# End-to-end tests for box-private disc mounts, against an installed patched build.
#
#   pwsh -File Run-DiscTests.ps1 -Box <box> -SandboxieDir <install folder> -LibraryRoot <library folder> [-Only <name>,...]
#
# The box needs DiscImageRoot=<LibraryRoot>\Installations and <LibraryRoot>\Downloads, DiscGameRoot=<LibraryRoot>\Installations
# and the two ReadFilePath rules from patches/disc-mount/README.md. Test files go to <LibraryRoot>\Downloads\_disctest and
# <LibraryRoot>\Installations\(0)_disctest*, and are removed at the end. Exit code = number of failed tests.

param(
    [Parameter(Mandatory)][string]$Box,
    [Parameter(Mandatory)][string]$SandboxieDir,
    [Parameter(Mandatory)][string]$LibraryRoot,
    [string]$OtherBox = 'DefaultBox',
    [string[]]$Only
)
$ErrorActionPreference = 'Stop'
$Start = Join-Path $SandboxieDir 'Start.exe'
$Work = Join-Path $LibraryRoot 'Downloads\_disctest'
$Extract = Join-Path $Work 'Extract'
$Out = Join-Path $Work 'out'
# the box cannot read the repository (privacy mode), so the probe runs from a copy in the library
$Probe = Join-Path $Work 'probe.ps1'
$Game1 = Join-Path $LibraryRoot 'Installations\(0)_disctest'
$Game2 = Join-Path $LibraryRoot 'Installations\(0)_disctest2'
$Evil = Join-Path $LibraryRoot 'Downloads\_disctest_evil'
$PS64 = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$PS32 = "$env:SystemRoot\SysWOW64\WindowsPowerShell\v1.0\powershell.exe"

# ---------------------------------------------------------------- helpers

Add-Type -TypeDefinition @'
using System; using System.IO; using System.Runtime.InteropServices; using System.Runtime.InteropServices.ComTypes;
public static class IsoWriter {
  public static void Save(object stream, string path) {
    IStream s = (IStream)stream; STATSTG st; s.Stat(out st, 1);
    byte[] buf = new byte[65536]; IntPtr pRead = Marshal.AllocHGlobal(4);
    using (FileStream f = File.Create(path)) {
      while (true) { s.Read(buf, buf.Length, pRead); int n = Marshal.ReadInt32(pRead); if (n <= 0) break; f.Write(buf, 0, n); }
    }
    Marshal.FreeHGlobal(pRead);
  }
}
'@

function New-EmptyMsi([string]$Path) {
    # in its own process, so the package is closed and complete when msiexec or the ISO builder reads it
    & (Get-Process -Id $PID).Path -NoProfile -File (Join-Path $PSScriptRoot 'new-msi.ps1') -Path $Path
    if (-not (Test-Path $Path)) { throw "could not build $Path" }
}

function New-TestIso([string]$Path, [string]$Label) {
    $src = Join-Path ([IO.Path]::GetTempPath()) "disctest-$Label"
    New-Item -ItemType Directory -Force $src | Out-Null
    Set-Content -LiteralPath (Join-Path $src 'hello.txt') -Value $Label -Encoding ascii -NoNewline
    # a program on the disc: starting it makes the kernel open the image by its Q: path
    Copy-Item (Join-Path $env:SystemRoot 'System32\hostname.exe') $src
    Copy-Item $DiscMsi (Join-Path $src (Split-Path $DiscMsi -Leaf))
    $fsi = New-Object -ComObject IMAPI2FS.MsftFileSystemImage
    $fsi.FileSystemsToCreate = 3   # ISO 9660 + Joliet
    $fsi.VolumeName = $Label
    $fsi.Root.AddTree($src, $false)
    [IsoWriter]::Save($fsi.CreateResultImage().ImageStream, $Path)
    Remove-Item -LiteralPath $src -Recurse -Force
}

function New-GameStub([string]$Folder) {
    # a "game" exe in a game folder: discgame.exe <probe.ps1> [args] starts the probe and waits.
    # native on purpose: SbieDll mounts a game's discs at the exe entry point, which the loader
    # skips for an IL-only (.NET) exe
    $exe = Join-Path $Folder 'discgame.exe'
    $build = Join-Path ([IO.Path]::GetTempPath()) 'discgame-build'
    New-Item -ItemType Directory -Force $build | Out-Null
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    $vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    $vcvars = Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat'
    cmd /c "call `"$vcvars`" >nul 2>nul && cl /nologo /W4 /DUNICODE /D_UNICODE `"$PSScriptRoot\discgame.c`" /Fo`"$build\\`" /Fe`"$exe`"" | Out-Null
    if (-not (Test-Path $exe)) { throw "could not build $exe" }
    return $exe
}

function New-BoxTool([string]$Name) {
    # small .NET helpers run inside the box (tests\<name>.cs -> <work>\<name>.exe)
    $exe = Join-Path $Work "$Name.exe"
    $csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    & $csc /nologo /target:exe "/out:$exe" (Join-Path $PSScriptRoot "$Name.cs") | Out-Null
    if (-not (Test-Path $exe)) { throw "could not build $exe" }
    return $exe
}

function Invoke-Start([string[]]$StartArgs, [switch]$NoWait) {
    # /silent right after /box: so Start.exe never shows a blocking error dialog
    # (later /silent arguments belong to a program the box runs, such as an inner Start.exe)
    $a = @($StartArgs[0]) + @(if ($StartArgs[1] -ne '/silent') { '/silent' }) + @($StartArgs | Select-Object -Skip 1)
    $p = Start-Process -FilePath $Start -ArgumentList $a -PassThru -WindowStyle Hidden
    if (-not $NoWait) { $p.WaitForExit(); return $p.ExitCode }
    return $p
}

function Get-Result([string]$Name, [int]$TimeoutSec = 60) {
    $f = Join-Path $Out "$Name.json"
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while (-not (Test-Path $f) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 250 }
    if (-not (Test-Path $f)) { return $null }
    Start-Sleep -Milliseconds 300
    return Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
}

function Wait-Ready([string]$Name, [int]$TimeoutSec = 60) {
    $f = Join-Path $Out "$Name.ready"
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while (-not (Test-Path $f) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 250 }
    return (Test-Path $f)
}

function Start-Probe([string]$Name, [string]$PowerShell = $PS64, [string[]]$DiscArgs = @(), [string]$WaitFor, [string]$HoldOpen, [switch]$NoWait) {
    $a = @("/box:$Box") + $DiscArgs + @('/wait', $PowerShell, '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$Probe`"", '-Out', "`"$(Join-Path $Out $Name)`"")
    if ($WaitFor) { $a += @('-WaitFor', "`"$WaitFor`"") }
    if ($HoldOpen) { $a += @('-HoldOpen', "`"$HoldOpen`"") }
    return Invoke-Start $a -NoWait:$NoWait
}

function Unmount-All { Invoke-Start @("/box:$Box", '/disc-unmount:*') | Out-Null }

function Get-HostLetters { $m = [Environment]::GetLogicalDrives() -join ''; return $m }

$results = [ordered]@{}
function Test-Case([string]$Name, [scriptblock]$Body) {
    if ($Only -and $Name -notin $Only) { return }
    $fails = New-Object System.Collections.Generic.List[string]
    $check = { param($ok, $what) if (-not $ok) { $fails.Add($what) } }
    try { & $Body $check } catch { $fails.Add("exception: $($_.Exception.Message)") }
    try { Unmount-All } catch {}
    $results[$Name] = if ($fails.Count) { 'FAIL: ' + ($fails -join '; ') } else { 'PASS' }
    Write-Host ("{0,-28} {1}" -f $Name, $results[$Name])
}

# ---------------------------------------------------------------- setup

foreach ($d in $Extract, $Out, (Join-Path $Game1 '_disc'), (Join-Path $Game2 '_disc')) { New-Item -ItemType Directory -Force $d | Out-Null }
Copy-Item (Join-Path $PSScriptRoot 'probe.ps1') $Probe -Force
# two different packages (installing one product twice from two places fails with 1619 on its own),
# with fresh names: the boxed installer remembers a package by its path (the test discs all look alike)
$stamp = Get-Date -Format 'HHmmss'
$EmptyMsi = Join-Path $Extract "lib-$stamp.msi"
$DiscMsi = Join-Path ([IO.Path]::GetTempPath()) "disc-$stamp.msi"     # same name on the disc
New-EmptyMsi $EmptyMsi
New-EmptyMsi $DiscMsi
$Disc1 = Join-Path $Extract 'DISC1.iso'; $Disc2 = Join-Path $Extract 'DISC2.iso'
New-TestIso $Disc1 'DISC1'; New-TestIso $Disc2 'DISC2'
Copy-Item $Disc1 (Join-Path $Game1 '_disc\Disc1.iso') -Force
Copy-Item $Disc2 (Join-Path $Game2 '_disc\Disc1.iso') -Force
$Stub1 = New-GameStub $Game1; $Stub2 = New-GameStub $Game2
$MountCall = New-BoxTool 'mountcall'; $ReadFile = New-BoxTool 'readfile'
Get-ChildItem $Out -File | Remove-Item -Force
Unmount-All

# ---------------------------------------------------------------- tests

Test-Case 'LetterInBox' {
    param($check)
    $flag = Join-Path $Out 'letter.go'
    Start-Probe 'letter' -DiscArgs @("/disc:*=`"$Disc1`"") -WaitFor $flag -NoWait | Out-Null
    & $check (Wait-Ready 'letter') 'probe started'
    & $check (-not ((Get-HostLetters) -match 'Q:')) 'host does not see Q:'
    New-Item -ItemType File $flag | Out-Null
    $r = Get-Result 'letter'
    & $check ($r.drive_Q.type -eq 5) "Q: is a CD-ROM (type $($r.drive_Q.type))"
    & $check ($r.drive_Q.label -eq 'DISC1') "label DISC1 ($($r.drive_Q.label))"
    & $check ($r.drive_Q.hello -eq 'DISC1') "Q:\hello.txt = DISC1 ($($r.drive_Q.hello))"
    & $check ($r.drive_Q.raw -eq 'OPEN') "raw \\.\Q: opens ($($r.drive_Q.raw))"
    & $check ($r.drive_C.raw -ne 'OPEN') "raw \\.\C: still denied ($($r.drive_C.raw))"
    & $check ($r.logical_drives -match 'Q') 'GetLogicalDrives has Q'
}

Test-Case 'RunFromDisc' {
    param($check)
    $o = Join-Path $Out 'run.txt'
    Invoke-Start @("/box:$Box", "/disc:*=`"$Disc1`"", '/wait', 'cmd.exe', '/c', 'Q:\hostname.exe', '>', "`"$o`"", '2>&1') | Out-Null
    $text = if (Test-Path $o) { (Get-Content -LiteralPath $o -Raw).Trim() } else { '(no output)' }
    & $check ($text -eq $env:COMPUTERNAME) "Q:\hostname.exe ran in the box ($text)"
}

Test-Case 'MsiFromDisc' {
    param($check)
    # Windows Installer runs in the box as a service; the first run starts it, so the second one,
    # from a disc mounted afterwards, goes through a service process older than the drive letter
    $lib = Invoke-Start @("/box:$Box", '/wait', 'msiexec.exe', '/i', "`"$EmptyMsi`"", '/qn')
    & $check ($lib -notin 1619, 1620) "msiexec opens a package in the library (exit $lib)"
    # 1619/1620: the package could not be opened or is not one (the minimal package itself ends with 0 or 87)
    $disc = Invoke-Start @("/box:$Box", "/disc:*=`"$Disc1`"", '/wait', 'msiexec.exe', '/i', "Q:\$(Split-Path $DiscMsi -Leaf)", '/qn')
    & $check ($disc -notin 1619, 1620) "msiexec opens Q:\$(Split-Path $DiscMsi -Leaf) (exit $disc)"
}

Test-Case 'OtherBoxSeesNothing' {
    param($check)
    $flag = Join-Path $Out 'other.go'
    Start-Probe 'own' -DiscArgs @("/disc:*=`"$Disc1`"") -WaitFor $flag -NoWait | Out-Null
    & $check (Wait-Ready 'own') 'own probe started'
    $p = Start-Process -FilePath $Start -ArgumentList @("/box:$OtherBox", '/silent', '/wait', $PS64, '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$Probe`"", '-Out', "`"$(Join-Path $Out 'other')`"") -PassThru -WindowStyle Hidden
    $p.WaitForExit(60000) | Out-Null
    New-Item -ItemType File $flag | Out-Null
    $r = Get-Result 'other' 10
    if (-not $r) { $r = Get-Result 'other' 1 }
    # the other box writes into its own copy-on-write folder unless it may write here; both mean "no Q:"
    & $check ((-not $r) -or ($r.drive_Q.type -ne 5 -and $r.drive_Q.hello -notmatch 'DISC1')) 'other box has no disc'
    Get-Result 'own' | Out-Null
}

Test-Case 'LateMountRunningProcess' {
    param($check)
    $flag = Join-Path $Out 'late.go'
    Start-Probe 'late' -WaitFor $flag -NoWait | Out-Null
    & $check (Wait-Ready 'late') 'probe started before the mount'
    & $check ((Invoke-Start @("/box:$Box", "/disc:*=`"$Disc1`"", '/wait', 'cmd.exe', '/c', 'exit')) -eq 0) 'mount after start'
    New-Item -ItemType File $flag | Out-Null
    $r = Get-Result 'late'
    & $check ($r.drive_Q.hello -eq 'DISC1') "running process reads Q: ($($r.drive_Q.hello))"
}

Test-Case 'SwapWithOpenHandle' {
    param($check)
    $flag = Join-Path $Out 'swap.go'
    Start-Probe 'swap' -DiscArgs @("/disc:Q:=`"$Disc1`"") -WaitFor $flag -HoldOpen 'Q:\hello.txt' -NoWait | Out-Null
    & $check (Wait-Ready 'swap') 'probe started'
    & $check ((Invoke-Start @("/box:$Box", "/disc-swap:Q:=`"$Disc2`"")) -eq 0) 'swap accepted'
    New-Item -ItemType File $flag | Out-Null
    $r = Get-Result 'swap'
    & $check ($r.held_open -eq 'ok') "file on disc 1 was open ($($r.held_open))"
    & $check ($r.held_read -ne 'DISC1') "old handle no longer reads disc 1 ($($r.held_read))"
    & $check ($r.drive_Q.hello -eq 'DISC2') "Q: now reads disc 2 ($($r.drive_Q.hello))"
    & $check ($r.drive_Q.label -eq 'DISC2') "label DISC2 ($($r.drive_Q.label))"
}

Test-Case 'TriggerA' {
    param($check)
    $p = Start-Process -FilePath $Start -ArgumentList @("/box:$Box", '/silent', '/wait', "`"$Stub1`"", "`"$Probe`"", '-Out', "`"$(Join-Path $Out 'trigger')`"") -PassThru -WindowStyle Hidden
    $p.WaitForExit(90000) | Out-Null
    $r = Get-Result 'trigger'
    & $check ($r.drive_Q.hello -eq 'DISC1') "game sees its _disc on Q: ($($r.drive_Q.hello))"
    Start-Sleep -Seconds 3
    Start-Probe 'after' | Out-Null
    $r2 = Get-Result 'after'
    & $check ($r2.drive_Q.type -ne 5) "unmounted after the game exited (type $($r2.drive_Q.type))"
}

Test-Case 'TriggerAChildKeepsDisc' {
    param($check)
    # a launcher in the game folder starts the game and exits at once; the game (here the probe,
    # started from outside the game folder) keeps the launcher's discs
    $flag = Join-Path $Out 'child.go'
    Invoke-Start @("/box:$Box", '/wait', "`"$Stub1`"", '-nowait', "`"$Probe`"", '-Out', "`"$(Join-Path $Out 'child')`"", '-WaitFor', "`"$flag`"") | Out-Null
    & $check (Wait-Ready 'child') 'the game started by the launcher runs'
    Start-Sleep -Seconds 3      # the launcher has exited
    New-Item -ItemType File $flag | Out-Null
    $r = Get-Result 'child'
    & $check ($r.drive_Q.hello -eq 'DISC1') "the game still reads Q: after the launcher exited ($($r.drive_Q.hello))"
}

Test-Case 'TwoGames' {
    param($check)
    $flag1 = Join-Path $Out 'g1.go'; $flag2 = Join-Path $Out 'g2.go'
    Start-Process -FilePath $Start -ArgumentList @("/box:$Box", '/silent', '/wait', "`"$Stub1`"", "`"$Probe`"", '-Out', "`"$(Join-Path $Out 'g1')`"", '-WaitFor', "`"$flag1`"") -WindowStyle Hidden | Out-Null
    & $check (Wait-Ready 'g1') 'game 1 started'
    Start-Process -FilePath $Start -ArgumentList @("/box:$Box", '/silent', '/wait', "`"$Stub2`"", "`"$Probe`"", '-Out', "`"$(Join-Path $Out 'g2')`"", '-WaitFor', "`"$flag2`"") -WindowStyle Hidden | Out-Null
    & $check (Wait-Ready 'g2') 'game 2 started'
    New-Item -ItemType File $flag1 | Out-Null
    $r1 = Get-Result 'g1'
    & $check ($r1.drive_Q.hello -eq 'DISC1' -and $r1.drive_R.hello -eq 'DISC2') "both discs visible (Q=$($r1.drive_Q.hello) R=$($r1.drive_R.hello))"
    Start-Sleep -Seconds 3
    New-Item -ItemType File $flag2 | Out-Null
    $r2 = Get-Result 'g2'
    & $check ($r2.drive_R.hello -eq 'DISC2') "game 2 keeps R: after game 1 exits ($($r2.drive_R.hello))"
    & $check ($r2.drive_Q.type -ne 5) "game 1's Q: is gone (type $($r2.drive_Q.type))"
}

Test-Case 'RefuseOutsideRoot' {
    param($check)
    $outside = Join-Path ([IO.Path]::GetTempPath()) 'disctest-outside.iso'
    Copy-Item $Disc1 $outside -Force
    & $check ((Invoke-Start @("/box:$Box", '/silent', "/disc:*=`"$outside`"", '/wait', 'cmd.exe', '/c', 'exit')) -ne 0) 'image outside DiscImageRoot refused'
    $jdir = Join-Path $Extract 'junction'
    cmd /c mklink /J "`"$jdir`"" "`"$([IO.Path]::GetTempPath())`"" | Out-Null
    & $check ((Invoke-Start @("/box:$Box", '/silent', "/disc:*=`"$jdir\disctest-outside.iso`"", '/wait', 'cmd.exe', '/c', 'exit')) -ne 0) 'image reached through a junction refused'
    cmd /c rmdir "`"$jdir`"" | Out-Null
    Remove-Item $outside -Force
}

Test-Case 'ReadOnlyFolderStays' {
    param($check)
    # ReadFilePath=...\Extract\* makes the folder's contents read-only; the folder itself must not be
    # renamable either (rule specificity used to let OpenFilePath=<library>\* win for the folder)
    $moved = Join-Path (Split-Path $Extract) 'Extract.moved'
    $own = Join-Path $Out 'ownfolder'
    New-Item -ItemType Directory -Force $own | Out-Null
    $o = Join-Path $Out 'rofolder.txt'
    $bat = Join-Path $Work 'rofolder.cmd'
    Set-Content -LiteralPath $bat -Encoding ascii -Value @(
        '@echo off',
        "ren `"$Extract`" Extract.moved > `"$o`" 2>&1",
        "dir `"$Extract`" > nul 2>&1",
        "echo listed=%errorlevel% >> `"$o`"",
        "ren `"$own`" ownfolder.moved >> `"$o`" 2>&1")
    Invoke-Start @("/box:$Box", '/wait', 'cmd.exe', '/c', "`"$bat`"") | Out-Null
    $renamed = Test-Path $moved
    if ($renamed) { Rename-Item -LiteralPath $moved 'Extract' }     # put it back for the other tests
    & $check (-not $renamed) 'the box cannot rename the Extract folder'
    & $check ((Get-Content -LiteralPath $o -Raw) -match 'listed=0') 'the box can still list it'
    & $check (Test-Path "$own.moved") 'the box still renames an ordinary folder of its own'
    Remove-Item -LiteralPath $own, "$own.moved" -Recurse -Force -ErrorAction SilentlyContinue
}

Test-Case 'ProfileFoldersListed' {
    param($check)
    # privacy mode hides the listing of C:\Users; the box's own profile folders must still show in it
    # (old setups check each part of a Start Menu path by listing its parent), other profiles not
    $o = Join-Path $Out 'users.txt'
    $bat = Join-Path $Work 'users.cmd'
    Set-Content -LiteralPath $bat -Encoding ascii -Value @('@echo off', "dir /b C:\Users > `"$o`" 2>&1")
    Invoke-Start @("/box:$Box", '/wait', 'cmd.exe', '/c', "`"$bat`"") | Out-Null
    $boxed = @(Get-Content -LiteralPath $o -ErrorAction SilentlyContinue)
    & $check ($boxed -contains $env:USERNAME) "the box lists its own profile folder ($($boxed -join ', '))"
    & $check ($boxed -contains 'Public') 'the box lists Public'
    $others = @(Get-ChildItem C:\Users -Directory -Force | Where-Object { $_.Name -notin $env:USERNAME, 'Public', 'Default', 'Default User', 'All Users' } | ForEach-Object Name)
    $leaked = @($others | Where-Object { $boxed -contains $_ })
    & $check ($leaked.Count -eq 0) "other profiles stay hidden ($($leaked -join ', '))"
}

Test-Case 'RefusePlantedImage' {
    param($check)
    # the box stages an image of its own, renames the folder to Extract and asks for a mount (the way
    # SbieDll's automatic mount does); and an image it wrote straight into a game folder
    $cmd = "mkdir `"$Evil\Stage`" & copy /y `"$Disc1`" `"$Evil\Stage\evil.iso`" & ren `"$Evil\Stage`" Extract & copy /y `"$Disc1`" `"$Game1\evil.iso`""
    Invoke-Start @("/box:$Box", '/wait', 'cmd.exe', '/c', $cmd) | Out-Null
    foreach ($img in "$Evil\Extract\evil.iso", "$Evil\Stage\evil.iso", "$Game1\evil.iso") {
        if (-not (Test-Path $img)) { continue }
        $o = Join-Path $Out 'planted.txt'; Remove-Item $o -ErrorAction SilentlyContinue
        Invoke-Start @("/box:$Box", '/wait', "`"$MountCall`"", "`"$o`"", "`"$img`"") | Out-Null
        $res = if (Test-Path $o) { Get-Content -LiteralPath $o -Raw } else { '(no reply)' }
        & $check ($res -notmatch '^status 00000000') "box-written $img refused ($res)"
    }
}

Test-Case 'RefuseUncPath' {
    param($check)
    # SbieSvc opens images as SYSTEM: a share or pipe path is refused before anything is opened
    $o = Join-Path $Out 'unc.txt'
    Invoke-Start @("/box:$Box", '/wait', "`"$MountCall`"", "`"$o`"", '\\127.0.0.1\nosuchshare\x.iso') | Out-Null
    $res = if (Test-Path $o) { Get-Content -LiteralPath $o -Raw } else { '(no reply)' }
    & $check ($res -match '^status C000003B') "UNC path refused as bad syntax, not opened ($res)"
}

Test-Case 'OtherBoxCannotReadDevice' {
    param($check)
    # the other box knows the device name; it must still not read this box's disc (the driver
    # does not filter CD-ROM devices otherwise)
    $p = Invoke-Start @("/box:$Box", "/disc:*=`"$Disc1`"", '/wait', 'cmd.exe', '/c', 'ping -n 20 127.0.0.1 > nul') -NoWait
    Start-Sleep -Seconds 6
    $n = (Get-DiskImage -ImagePath $Disc1).DevicePath -replace '^\\\\\.\\CDROM', ''
    $own = Invoke-Start @("/box:$Box", '/wait', "`"$ReadFile`"", '-', "\\?\GLOBALROOT\Device\CdRom$n\hello.txt")
    & $check ($own -eq 0) "own box reads \Device\CdRom$n by NT path (exit $own)"
    $other = Invoke-Start @("/box:$OtherBox", '/wait', "`"$ReadFile`"", '-', "\\?\GLOBALROOT\Device\CdRom$n\hello.txt")
    & $check ($other -ne 0) "$OtherBox cannot read \Device\CdRom$n (exit $other)"
    $p.WaitForExit(60000) | Out-Null
}

Test-Case 'DenyWriteWhileMounted' {
    param($check)
    $flag = Join-Path $Out 'deny.go'
    Start-Probe 'deny' -DiscArgs @("/disc:*=`"$Disc1`"") -WaitFor $flag -NoWait | Out-Null
    & $check (Wait-Ready 'deny') 'probe started'
    $blocked = $false
    try { $f = [IO.File]::Open($Disc1, 'Open', 'ReadWrite', 'ReadWrite'); $f.Dispose() } catch { $blocked = $true }
    & $check $blocked 'host cannot open the mounted image for writing'
    New-Item -ItemType File $flag | Out-Null
    Get-Result 'deny' | Out-Null
}

Test-Case 'Wow64Probe' {
    param($check)
    if (-not (Test-Path $PS32)) { & $check $false 'no 32-bit PowerShell'; return }
    Start-Probe 'wow' -PowerShell $PS32 -DiscArgs @("/disc:*=`"$Disc1`"") | Out-Null
    $r = Get-Result 'wow'
    & $check ($r.bits -eq 32) "probe ran as 32-bit ($($r.bits))"
    & $check ($r.drive_Q.hello -eq 'DISC1') "32-bit process reads Q: ($($r.drive_Q.hello))"
    & $check ($r.drive_Q.raw -eq 'OPEN') "32-bit raw open ($($r.drive_Q.raw))"
}

Test-Case 'StartOptions' {
    param($check)
    & $check ((Invoke-Start @("/box:$Box", "/disc:*=`"$Disc1`"", "/disc:*=`"$Disc2`"", '/wait', 'cmd.exe', '/c', 'exit')) -eq 0) 'two discs mounted'
    Start-Probe 'opt1' | Out-Null
    $r = Get-Result 'opt1'
    & $check ($r.drive_Q.hello -eq 'DISC1' -and $r.drive_R.hello -eq 'DISC2') "Q=DISC1 R=DISC2 ($($r.drive_Q.hello) $($r.drive_R.hello))"
    & $check ((Invoke-Start @("/box:$Box", '/disc-unmount:R:')) -eq 0) 'unmount R:'
    Start-Probe 'opt2' | Out-Null
    $r = Get-Result 'opt2'
    & $check ($r.drive_Q.hello -eq 'DISC1' -and $r.drive_R.type -ne 5) 'R gone, Q stays'
    $inner = Invoke-Start @("/box:$Box", '/wait', $Start, '/silent', "/disc:*=`"$Disc2`"", 'cmd.exe', '/c', 'exit')
    & $check ($inner -ne 0) "a boxed Start.exe /disc: is refused (exit $inner)"
}

Test-Case 'ReleaseOnBoxEmpty' {
    param($check)
    & $check ((Invoke-Start @("/box:$Box", "/disc:*=`"$Disc1`"", '/wait', 'cmd.exe', '/c', 'exit')) -eq 0) 'mounted'
    & $check ((Get-DiskImage -ImagePath $Disc1).Attached) 'image attached'
    Invoke-Start @("/box:$Box", '/terminate') | Out-Null
    $deadline = (Get-Date).AddSeconds(15)
    while ((Get-DiskImage -ImagePath $Disc1).Attached -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 500 }
    & $check (-not (Get-DiskImage -ImagePath $Disc1).Attached) 'detached after the box emptied'
}

# ---------------------------------------------------------------- cleanup

Unmount-All
Start-Sleep -Seconds 1
Remove-Item -LiteralPath $DiscMsi -Force -ErrorAction SilentlyContinue
foreach ($d in $Work, $Game1, $Game2, $Evil) { if (Test-Path $d) { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue } }
$failed = @($results.Values | Where-Object { $_ -ne 'PASS' }).Count
Write-Host "`n$($results.Count - $failed) passed, $failed failed"
exit $failed
