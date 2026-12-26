#Requires -Version 7.6
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# The service is installed from source archives as well as Git checkouts.
# Keep the reviewed inventory outside src so it cannot enter the Function ZIP.
$source = Join-Path (Split-Path $PSScriptRoot -Parent) 'src'
$expected = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$directories = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($path in Get-Content -LiteralPath (Join-Path $PSScriptRoot 'flex-package-files.txt')) {
    if ($path -notmatch '^\.?[A-Za-z0-9_][A-Za-z0-9_.-]*(/\.?[A-Za-z0-9_][A-Za-z0-9_.-]*)*$' -or
        $path -ieq 'local.settings.json' -or -not $expected.Add($path)) {
        throw 'Invalid or duplicate Flex package inventory entry.'
    }
    $parent = $path
    while ($parent.Contains('/')) {
        $parent = $parent.Substring(0, $parent.LastIndexOf('/'))
        [void]$directories.Add($parent)
    }
}
if (!$expected.Count) { throw 'Empty Flex package inventory.' }

function Test-PackageDirectory([string] $Directory, [string] $Prefix) {
    foreach ($item in Get-ChildItem -LiteralPath $Directory -Force) {
        $name = $Prefix + $item.Name
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw 'Links are not allowed in the Flex package source.'
        }
        if ($item.PSIsContainer) {
            if (!$directories.Contains($name)) { throw 'Unexpected directory in the Flex package source.' }
            Test-PackageDirectory $item.FullName "$name/"
            continue
        }
        if (!$IsWindows -and $item.UnixStat.ItemType -ne 'File') {
            throw 'Only regular files are allowed in the Flex package source.'
        }
        # azd excludes this exact root file. Never open it or change its mode.
        if ([string]::Equals($name, 'local.settings.json', [StringComparison]::Ordinal)) { continue }
        if (!$expected.Remove($name)) {
            throw 'Unexpected Flex package input. Remove local overlays such as src/appsettings.json from the staging copy.'
        }
    }
}

$root = Get-Item -LiteralPath $source -Force
if (!$root.PSIsContainer -or ($root.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'Expected a regular Flex package source directory.'
}
Test-PackageDirectory $source ''
if ($expected.Count) { throw 'Required Flex package input is missing. Prepare a complete source copy.' }

if (!$IsWindows) {
    Push-Location -LiteralPath $source
    try {
        & sh (Join-Path $PSScriptRoot 'assert-flex-package-modes.sh')
        if ($LASTEXITCODE -ne 0) { throw 'Flex package mode validation failed.' }
    }
    finally { Pop-Location }
}
