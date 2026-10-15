#Requires -Version 7.6
[CmdletBinding()]
param(
    [ValidateSet('Pinned', 'Missing')][string]$ChildCase,
    [string]$FixtureRoot
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$expectedVersion = [version](Get-Content -LiteralPath (Join-Path $root 'src/modules/Microsoft.Graph.Authentication.integrity.json') -Raw | ConvertFrom-Json).version
if ($ChildCase) {
    $global:tokenBoundaryReached = $false
    function az {
        $global:tokenBoundaryReached = $true
        $module = Get-Module Microsoft.Graph.Authentication
        $expected = Join-Path (Join-Path $root 'src/modules/Microsoft.Graph.Authentication') $expectedVersion.ToString()
        if ($module.Version -ne $expectedVersion -or $module.ModuleBase -ne $expected) {
            throw 'Unexpected SDK module loaded.'
        }
        throw 'OFFLINE_TOKEN_BOUNDARY'
    }
    # Any import by module name would select this deliberately hostile ambient module.
    $env:PSModulePath = (Join-Path $FixtureRoot 'ambient') + [IO.Path]::PathSeparator + (Join-Path $PSHOME 'Modules')
    $scriptRoot = if ($ChildCase -eq 'Pinned') { $root } else { $FixtureRoot }
    try {
        & (Join-Path $scriptRoot 'scripts/grant-graph-permissions.ps1') -ManagedIdentityPrincipalId '11111111-1111-4111-8111-111111111111'
        throw 'The grant script unexpectedly completed.'
    }
    catch {
        if ($ChildCase -eq 'Pinned') {
            if (-not $global:tokenBoundaryReached -or $_.Exception.Message -ne 'OFFLINE_TOKEN_BOUNDARY') { throw }
        } elseif ($global:tokenBoundaryReached -or $_.FullyQualifiedErrorId -ne 'Modules_ModuleWithVersionNotFound,Microsoft.PowerShell.Commands.ImportModuleCommand') {
            throw
        }
    }
    Write-Output "PASS: $ChildCase SDK bootstrap (no token acquisition or Graph request)."
    exit 0
}

$fixture = Join-Path ([IO.Path]::GetTempPath()) ('iga-grant-sdk-test-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path "$fixture/scripts", "$fixture/src/modules", "$fixture/ambient/Microsoft.Graph.Authentication" -Force | Out-Null
try {
    Copy-Item -LiteralPath (Join-Path $root 'src/config') -Destination "$fixture/src/config" -Recurse
    foreach ($name in @('grant-graph-permissions.ps1', 'Get-IgaRequiredGraphPermissions.ps1')) {
        Copy-Item -LiteralPath (Join-Path $root "scripts/$name") -Destination "$fixture/scripts/$name"
    }
    Copy-Item -LiteralPath (Join-Path $root 'src/modules/Microsoft.Graph.Authentication.integrity.json') -Destination "$fixture/src/modules/"
    "throw 'AMBIENT_SDK_IMPORTED'" | Set-Content -LiteralPath "$fixture/ambient/Microsoft.Graph.Authentication/Microsoft.Graph.Authentication.psm1"
    "@{ ModuleVersion = '$expectedVersion'; RootModule = 'Microsoft.Graph.Authentication.psm1' }" | Set-Content -LiteralPath "$fixture/ambient/Microsoft.Graph.Authentication/Microsoft.Graph.Authentication.psd1"
    foreach ($case in @('Pinned', 'Missing')) {
        & (Get-Process -Id $PID).Path -NoProfile -File $PSCommandPath -ChildCase $case -FixtureRoot $fixture
        if ($LASTEXITCODE -ne 0) { throw "SDK bootstrap fixture failed: $case" }
    }
}
finally {
    $resolved = [IO.Path]::GetFullPath($fixture)
    $allowedPrefix = Join-Path ([IO.Path]::GetTempPath()) 'iga-grant-sdk-test-'
    if (-not $resolved.StartsWith($allowedPrefix, [StringComparison]::OrdinalIgnoreCase)) { throw 'Unexpected fixture cleanup path.' }
    Remove-Item -LiteralPath $resolved -Recurse -Force
}
