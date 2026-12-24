# Regenerates patches/disc-mount/0001-box-disc-mount.patch from the source changes in this checkout:
# every change under Sandboxie/ against HEAD, new files included. Uses a temporary git index, so the
# checkout's own index is not touched.
#   pwsh -File patches/disc-mount/make-patch.ps1
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$patch = Join-Path $PSScriptRoot '0001-box-disc-mount.patch'
$index = Join-Path ([IO.Path]::GetTempPath()) "disc-patch-index-$PID"
$env:GIT_INDEX_FILE = $index
try {
    git -C $repo read-tree HEAD
    git -C $repo add -A -- Sandboxie
    git -C $repo diff --cached --binary --output="$patch" HEAD -- Sandboxie
    if ($LASTEXITCODE) { throw "git diff failed ($LASTEXITCODE)" }
}
finally {
    Remove-Item Env:\GIT_INDEX_FILE
    Remove-Item -LiteralPath $index -ErrorAction SilentlyContinue
}
$files = @(Select-String -Path $patch -Pattern '^diff --git ').Count
Write-Host "wrote $patch ($files files)"
