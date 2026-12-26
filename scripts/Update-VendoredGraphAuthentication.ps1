[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Gallery')]
param(
    [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version,
    [Parameter(Mandatory, ParameterSetName = 'Archive')][string]$PackagePath,
    [Parameter(Mandatory, ParameterSetName = 'Archive')][ValidatePattern('^[0-9a-fA-F]{64}$')][string]$PackageSha256
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path $PSScriptRoot -Parent
$moduleRoot = Join-Path $repoRoot 'src\modules\Microsoft.Graph.Authentication'
$stagingRoot = Join-Path ([System.IO.Path]::GetTempPath()) "azd-entra-iga-graph-$([guid]::NewGuid().ToString('N'))"
try {
    New-Item -ItemType Directory -Path $stagingRoot | Out-Null
    $downloadedRoot = Join-Path $stagingRoot 'Microsoft.Graph.Authentication'
    $downloadedVersion = Join-Path $downloadedRoot $Version
    if ($PSCmdlet.ParameterSetName -eq 'Archive') {
        $archive = (Resolve-Path -LiteralPath $PackagePath).ProviderPath
        if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ine $PackageSha256) {
            throw 'The cached PowerShell Gallery package SHA-256 does not match.'
        }
        [System.IO.Compression.ZipFile]::ExtractToDirectory($archive, $downloadedVersion)
        foreach ($entry in '_rels', 'package', '[Content_Types].xml', 'Microsoft.Graph.Authentication.nuspec') {
            Remove-Item -LiteralPath (Join-Path $downloadedVersion $entry) -Recurse -Force
        }
    } else {
        Save-Module -Name Microsoft.Graph.Authentication -RequiredVersion $Version -Path $stagingRoot -Repository PSGallery
    }

    $manifest = Import-PowerShellDataFile -LiteralPath (Join-Path $downloadedVersion 'Microsoft.Graph.Authentication.psd1')
    if ($manifest.ModuleVersion -ne $Version -or (Split-Path -Leaf $manifest.RootModule) -ne 'Microsoft.Graph.Authentication.psm1') {
        throw "The staged module manifest does not match Microsoft.Graph.Authentication $Version."
    }

    if ($PSCmdlet.ShouldProcess($moduleRoot, "Replace vendored Microsoft.Graph.Authentication with version $Version")) {
        if (Test-Path -LiteralPath $moduleRoot) {
            Remove-Item -LiteralPath $moduleRoot -Recurse -Force
        }
        New-Item -ItemType Directory -Path $moduleRoot | Out-Null
        Copy-Item -LiteralPath $downloadedVersion -Destination (Join-Path $moduleRoot $Version) -Recurse
        & (Join-Path $PSScriptRoot 'Update-GraphAuthenticationIntegrity.ps1')
        & (Join-Path $PSScriptRoot 'Test-GraphAuthenticationIntegrity.ps1')
    }
}
finally {
    if (Test-Path -LiteralPath $stagingRoot) {
        Remove-Item -LiteralPath $stagingRoot -Recurse -Force
    }
}
