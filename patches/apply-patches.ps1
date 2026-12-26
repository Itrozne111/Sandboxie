# Applies the fork's changes to an upstream checkout, from the repository root:
#   1. the string patches (patches/string-patches.ps1),
#   2. every patch file patches/<feature>/NNNN-*.patch, in name order, with git apply (checked first).
# Any failure exits 1, so CI stops instead of building an unpatched or half-patched tree.
# Used by .github/workflows/drv.yml and patches/build-local.ps1.

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    & (Join-Path $PSScriptRoot 'string-patches.ps1')
    if ($LASTEXITCODE) { Write-Host "string patches failed ($LASTEXITCODE)"; exit 1 }

    $files = Get-ChildItem -Path $PSScriptRoot -Directory |
        ForEach-Object { Get-ChildItem -Path $_.FullName -File -Filter '*.patch' } |
        Where-Object { $_.Name -match '^\d{4}-.+\.patch$' } |
        Sort-Object { $_.Directory.Name }, Name
    foreach ($f in $files) {
        $rel = [IO.Path]::GetRelativePath($root, $f.FullName)
        Write-Host "==> [patch file] $rel"
        git apply --check --whitespace=nowarn -- $f.FullName 2>$null
        if ($LASTEXITCODE) {
            # a development tree (patches/build-local.ps1 on a checkout with the source edits) already has it
            git apply --reverse --check --whitespace=nowarn -- $f.FullName 2>$null
            if (-not $LASTEXITCODE) { Write-Host "    [OK] $rel already applied"; continue }
            git apply --check --whitespace=nowarn -- $f.FullName
            Write-Host "    git apply --check failed for $rel - upstream may have changed the patched code (or the patch is older than the source edits: regenerate it)"
            exit 1
        }
        git apply --whitespace=nowarn -- $f.FullName
        if ($LASTEXITCODE) { Write-Host "    git apply failed for $rel"; exit 1 }
        Write-Host "    [OK] $rel applied"
    }
    Write-Host "Patch files applied: $($files.Count)"
}
finally { Pop-Location }
