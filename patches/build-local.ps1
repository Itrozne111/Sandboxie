# Local build of the patched fork, the way CI builds it (drv.yml), without touching this checkout:
# copies the working tree to a build folder, applies patches/apply-patches.ps1 there, and builds
# SandboxDll.sln (Win32), Sandbox.sln (x64) and SandboxDrv.sln (x64).
#
#   pwsh -File patches/build-local.ps1 [-BuildRoot <folder, default %TEMP%\sbie-build>] [-Configuration SbieRelease] [-NoClean]
#
# Output: <BuildRoot>\src\Sandboxie\Bin\x64\<Configuration> (and Win32 for the 32-bit DLL/service parts).

param(
    [string]$BuildRoot = (Join-Path ([IO.Path]::GetTempPath()) 'sbie-build'),
    [string]$Configuration = 'SbieRelease',
    [switch]$NoClean
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$src = Join-Path $BuildRoot 'src'

$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$msbuild = & $vswhere -latest -products * -requires Microsoft.Component.MSBuild -find 'MSBuild\**\Bin\amd64\MSBuild.exe' | Select-Object -First 1
if (-not $msbuild) { throw 'MSBuild not found (vswhere)' }
Write-Host "MSBuild: $msbuild"

if (-not $NoClean -and (Test-Path $src)) { Remove-Item -LiteralPath $src -Recurse -Force }
New-Item -ItemType Directory -Force $src | Out-Null
# copy the working tree (tracked + untracked, not .git, not build output)
robocopy $repo $src /MIR /XD .git .superpowers Bin obj .vs /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy failed ($LASTEXITCODE)" }
# git apply needs a repository; give the copy its own throwaway one
Push-Location $src
try {
    git init -q; git add -A; git -c user.name=build -c user.email=build@local commit -q -m base
    pwsh -NoProfile -File (Join-Path $src 'patches\apply-patches.ps1')
    if ($LASTEXITCODE) { throw "apply-patches failed ($LASTEXITCODE)" }

    # The .rc files include afxres.h only for winres.h constants. The driver's (WDK) include path never has the
    # MFC folder, and Visual Studio without the MFC component has none at all. Build-copy only: a stub header,
    # appended to every project's IncludePath, so projects with real MFC still find the real one first.
    $shim = Join-Path $BuildRoot 'shim'
    New-Item -ItemType Directory -Force $shim | Out-Null
    $vsRoot = & $vswhere -latest -products * -property installationPath
    $mfcInstalled = @(Get-ChildItem -Path (Join-Path $vsRoot 'VC\Tools\MSVC\*\atlmfc\include\afxres.h') -ErrorAction SilentlyContinue).Count -gt 0
    Set-Content -LiteralPath (Join-Path $shim 'afxres.h') -Encoding ascii -Value "#include <winres.h>`r`n#ifndef IDC_STATIC`r`n#define IDC_STATIC (-1)`r`n#endif"
    Set-Content -LiteralPath (Join-Path $src 'Directory.Build.targets') -Encoding utf8 -Value @"
<Project>
  <PropertyGroup>
    <IncludePath>`$(IncludePath);$shim</IncludePath>
  </PropertyGroup>
</Project>
"@
    if (-not $mfcInstalled) { Write-Host "MFC not installed: Start.exe is skipped" }

    # Sandbox.sln also holds the classic MFC apps (SbieControl), which need the MFC component; a local build
    # only needs the parts the fork patches touch. CI (drv.yml) still builds the whole solutions.
    $solDir = (Join-Path $src 'Sandboxie') + '\'
    $x64Projects = @('core\low\LowLevel.vcxproj', 'msgs\SboxMsg.vcxproj', 'core\dll\SboxDll.vcxproj', 'core\svc\SboxSvc.vcxproj')
    if ($mfcInstalled) { $x64Projects += @('apps\common\Common.vcxproj', 'apps\start\Start.vcxproj') }   # Start.exe uses MFC and links Common.lib
    $builds = @(@{ sln = 'Sandboxie\SandboxDll.sln'; platform = 'Win32' })
    foreach ($p in $x64Projects) { $builds += @{ sln = "Sandboxie\$p"; platform = 'x64' } }
    $builds += @{ sln = 'Sandboxie\SandboxDrv.sln'; platform = 'x64' }
    foreach ($b in $builds) {
        $log = Join-Path $BuildRoot ("build-" + [IO.Path]::GetFileNameWithoutExtension($b.sln) + "-$($b.platform).log")
        Write-Host "==> $($b.sln) $($b.platform) (log: $log)"
        # the WDK's automatic test signing fails here (CryptAcquireContext); the driver is signed below instead
        $extra = if ($b.sln -like '*SandboxDrv.sln') { '/p:SignMode=Off' } else { '/p:_NoSignExtra=1' }
        & $msbuild /t:build $b.sln "/p:Configuration=$Configuration" "/p:Platform=$($b.platform)" "/p:SolutionDir=$solDir" $extra -maxcpucount:8 -nologo -v:minimal "-flp:logfile=$log;verbosity=normal" | Select-Object -Last 15
        if ($LASTEXITCODE) { throw "build failed: $($b.sln) $($b.platform) (see $log)" }
    }

    # SbieDrv.sys is linked with /INTEGRITYCHECK, so Windows loads it only with a signature, even with
    # DSE switched off (EfiGuard); an unsigned build fails to start with "file not found". CI's WDK
    # test-signs it with a certificate made on the runner; here a local test certificate (current user,
    # trusted nowhere) does the same
    $signtool = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin" -Recurse -Filter signtool.exe |
        Where-Object FullName -match '\\x64\\' | Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
    if (-not $signtool) { throw 'signtool.exe not found (Windows Kits)' }
    $certName = 'CN=Sandboxie local test signing'
    $cert = Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert | Where-Object Subject -eq $certName | Select-Object -First 1
    if (-not $cert) {
        $cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject $certName -CertStoreLocation Cert:\CurrentUser\My `
            -KeyAlgorithm RSA -KeyLength 2048 -HashAlgorithm SHA256 -NotAfter (Get-Date).AddYears(10)
    }
    $drv = Join-Path $src "Sandboxie\Bin\x64\$Configuration\SbieDrv.sys"
    & $signtool sign /q /fd sha256 /s My /sha1 $cert.Thumbprint $drv
    if ($LASTEXITCODE) { throw "signing $drv failed ($LASTEXITCODE)" }
    Write-Host "signed $drv ($certName)"

    Write-Host "OUTPUT: $(Join-Path $src "Sandboxie\Bin\x64\$Configuration")"
}
finally { Pop-Location }
