[CmdletBinding()]
param(
    [string]$ModuleRoot = (Join-Path (Join-Path (Split-Path $PSScriptRoot -Parent) 'src\modules') 'Microsoft.Graph.Authentication'),
    [string]$ManifestPath = (Join-Path (Join-Path (Split-Path $PSScriptRoot -Parent) 'src\modules') 'Microsoft.Graph.Authentication.integrity.json')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $ModuleRoot -PathType Container)) {
    throw "Vendored module root not found: $ModuleRoot"
}

$versionDirectories = @(Get-ChildItem -LiteralPath $ModuleRoot -Directory | Sort-Object Name)
if ($versionDirectories.Count -ne 1) {
    throw "Expected exactly one vendored Microsoft.Graph.Authentication version directory; found $($versionDirectories.Count)."
}

$files = @(
    Get-ChildItem -LiteralPath $versionDirectories[0].FullName -File -Recurse -Force |
        Sort-Object { $_.FullName.Substring($ModuleRoot.Length + 1).Replace('\', '/') } |
        ForEach-Object {
            [ordered]@{
                path = $_.FullName.Substring($ModuleRoot.Length + 1).Replace('\', '/')
                sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
                size = $_.Length
            }
        }
)

$manifest = [ordered]@{
    schemaVersion = 1
    module = 'Microsoft.Graph.Authentication'
    version = $versionDirectories[0].Name
    source = "https://www.powershellgallery.com/packages/Microsoft.Graph.Authentication/$($versionDirectories[0].Name)"
    files = $files
}

$json = $manifest | ConvertTo-Json -Depth 10
[System.IO.File]::WriteAllText($ManifestPath, ($json.Replace("`r`n", "`n") + "`n"), [System.Text.UTF8Encoding]::new($false))
Write-Host "Wrote integrity manifest for $($files.Count) vendored files to $ManifestPath"
