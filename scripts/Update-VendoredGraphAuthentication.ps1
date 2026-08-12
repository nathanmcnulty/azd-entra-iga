[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$Version
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path $PSScriptRoot -Parent
$moduleRoot = Join-Path $repoRoot 'src\modules\Microsoft.Graph.Authentication'
$stagingRoot = Join-Path ([System.IO.Path]::GetTempPath()) "azd-entra-iga-graph-$([guid]::NewGuid().ToString('N'))"
try {
    Save-Module -Name Microsoft.Graph.Authentication -RequiredVersion $Version -Path $stagingRoot -Repository PSGallery
    $downloadedRoot = Join-Path $stagingRoot 'Microsoft.Graph.Authentication'
    $downloadedVersion = Join-Path $downloadedRoot $Version
    if (-not (Test-Path -LiteralPath $downloadedVersion -PathType Container)) {
        throw "PowerShell Gallery did not produce the expected module directory: $downloadedVersion"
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
