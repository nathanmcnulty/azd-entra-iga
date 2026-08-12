[CmdletBinding()]
param(
    [string]$ModuleRoot = (Join-Path (Join-Path (Split-Path $PSScriptRoot -Parent) 'src\modules') 'Microsoft.Graph.Authentication'),
    [string]$ManifestPath = (Join-Path (Join-Path (Split-Path $PSScriptRoot -Parent) 'src\modules') 'Microsoft.Graph.Authentication.integrity.json')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$manifest = Get-Content -Raw -LiteralPath $ManifestPath | ConvertFrom-Json -Depth 10
$expectedPaths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
foreach ($entry in @($manifest.files)) {
    [void]$expectedPaths.Add([string]$entry.path)
    $path = Join-Path $ModuleRoot ([string]$entry.path).Replace('/', '\')
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Vendored module file is missing: $($entry.path)"
    }

    $file = Get-Item -LiteralPath $path
    if ($file.Length -ne [long]$entry.size) {
        throw "Vendored module file size mismatch: $($entry.path)"
    }

    $actualHash = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualHash -cne [string]$entry.sha256) {
        throw "Vendored module SHA-256 mismatch: $($entry.path)"
    }
}

$actualPaths = @(Get-ChildItem -LiteralPath $ModuleRoot -File -Recurse | ForEach-Object { $_.FullName.Substring($ModuleRoot.Length + 1).Replace('\', '/') })
foreach ($path in $actualPaths) {
    if (-not $expectedPaths.Contains($path)) {
        throw "Vendored module contains an unmanifested file: $path"
    }
}

if ($actualPaths.Count -ne $expectedPaths.Count) {
    throw "Vendored module file count mismatch: expected $($expectedPaths.Count), found $($actualPaths.Count)."
}

Write-Host "Verified $($actualPaths.Count) Microsoft.Graph.Authentication $($manifest.version) files."
