# Builds and runs the DiscPolicy unit tests with the VS C++ compiler (x64). Exit code 0 = all passed.
#   pwsh -File patches/disc-mount/tests/build-policy-test.ps1
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$repo = (Resolve-Path (Join-Path $here '..\..\..')).Path
$out = Join-Path $env:TEMP 'disc-policy-test-build'
New-Item -ItemType Directory -Force $out | Out-Null

$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
$vcvars = Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat'
$sources = @(
    (Join-Path $here 'DiscPolicyTest.cpp'),
    (Join-Path $repo 'Sandboxie\core\svc\DiscPolicy.cpp')
) | ForEach-Object { '"' + $_ + '"' }
$exe = Join-Path $out 'DiscPolicyTest.exe'
$cmd = "call `"$vcvars`" >nul && cl /nologo /EHsc /W4 /std:c++17 /DUNICODE /D_UNICODE $($sources -join ' ') /Fo`"$out\\`" /Fe`"$exe`" /link shlwapi.lib"
cmd /c $cmd
if ($LASTEXITCODE) { Write-Host "BUILD FAILED ($LASTEXITCODE)"; exit 2 }
& $exe
exit $LASTEXITCODE
