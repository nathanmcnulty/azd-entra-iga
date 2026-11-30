#Requires -Version 7.6
[CmdletBinding()]
param(
    [ValidateSet('Pinned', 'Missing', 'Empty')][string]$ChildCase,
    [string]$FixtureRoot
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$expectedVersion = [version](Get-Content -LiteralPath (Join-Path $root 'src/modules/Microsoft.Graph.Authentication.integrity.json') -Raw | ConvertFrom-Json).version
if ($ChildCase) {
    $env:IGA_PROFILE_IDS = 'device-attribute-core'
    $selection = @{
        ProfileIds = ''
        SolutionIds = ''
        PimGroupConfigJson = '[]'
        ProfileSelectionWasProvided = ($ChildCase -eq 'Empty')
    }
    $global:tokenBoundaryReached = $false
    function az {
        if ($args[0] -eq 'rest') {
            $global:LASTEXITCODE = 0
            $url = $args[[Array]::IndexOf($args, '--url') + 1]
            if ($url -match '/subscriptions/[0-9a-f-]+\?api-version=2022-12-01$') {
                return @{ id = '/subscriptions/11111111-1111-4111-8111-111111111111'; subscriptionId = '11111111-1111-4111-8111-111111111111'; tenantId = '22222222-2222-4222-8222-222222222222'; state = 'Enabled'; displayName = 'fixture' } | ConvertTo-Json -Compress
            }
            if ($url -like '*Microsoft.Web/sites/*') {
                return @{ id = '/subscriptions/11111111-1111-4111-8111-111111111111/resourceGroups/test-rg/providers/Microsoft.Web/sites/test-function'; name = 'test-function'; type = 'Microsoft.Web/sites'; kind = 'functionapp,linux'; identity = @{ userAssignedIdentities = @{ '/subscriptions/11111111-1111-4111-8111-111111111111/resourceGroups/test-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/test-identity' = @{} } } } | ConvertTo-Json -Depth 8 -Compress
            }
            return @{ id = '/subscriptions/11111111-1111-4111-8111-111111111111/resourceGroups/test-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/test-identity'; type = 'Microsoft.ManagedIdentity/userAssignedIdentities'; properties = @{ principalId = '33333333-3333-4333-8333-333333333333'; tenantId = '22222222-2222-4222-8222-222222222222' } } | ConvertTo-Json -Depth 5 -Compress
        }
        $module = Get-Module Microsoft.Graph.Authentication
        $expected = Join-Path (Join-Path $root 'src/modules/Microsoft.Graph.Authentication') $expectedVersion.ToString()
        if ($module.Version -ne $expectedVersion -or $module.ModuleBase -ne $expected) {
            throw 'Unexpected SDK module loaded.'
        }
        $global:tokenBoundaryReached = $true
        throw 'OFFLINE_TOKEN_BOUNDARY'
    }
    # Any import by module name would select this deliberately hostile ambient module.
    $env:PSModulePath = (Join-Path $FixtureRoot 'ambient') + [IO.Path]::PathSeparator + (Join-Path $PSHOME 'Modules')
    $scriptRoot = if ($ChildCase -eq 'Pinned') { $root } else { $FixtureRoot }
    try {
        & (Join-Path $scriptRoot 'scripts/grant-graph-permissions.ps1') @selection `
            -ManagedIdentityPrincipalId '33333333-3333-4333-8333-333333333333' `
            -ManagedIdentityResourceId '/subscriptions/11111111-1111-4111-8111-111111111111/resourceGroups/test-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/test-identity' `
            -ExpectedSubscriptionId '11111111-1111-4111-8111-111111111111' `
            -ExpectedTenantId '22222222-2222-4222-8222-222222222222' `
            -ResourceGroupName 'test-rg' -FunctionName 'test-function' `
            -ExpectedOperatorObjectId '77777777-7777-4777-8777-777777777777' -ExpectedOperatorAccount 'admin@example.test'
        if ($ChildCase -ne 'Empty') { throw 'The grant script unexpectedly completed.' }
        if ($global:tokenBoundaryReached) { throw 'Empty selection reached token acquisition.' }
    }
    catch {
        if ($ChildCase -eq 'Empty') { throw }
        elseif ($ChildCase -eq 'Pinned') {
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
    foreach ($name in @('grant-graph-permissions.ps1', 'Get-IgaRequiredGraphPermissions.ps1', 'IgaOperatorTargetGuard.ps1', 'IgaOperatorGraphSession.ps1')) {
        Copy-Item -LiteralPath (Join-Path $root "scripts/$name") -Destination "$fixture/scripts/$name"
    }
    Copy-Item -LiteralPath (Join-Path $root 'src/modules/Microsoft.Graph.Authentication.integrity.json') -Destination "$fixture/src/modules/"
    New-Item -ItemType Directory -Path "$fixture/src/modules/IgaCore" | Out-Null
    Copy-Item -LiteralPath (Join-Path $root 'src/modules/IgaCore/IgaPermissions.ps1') -Destination "$fixture/src/modules/IgaCore/"
    "throw 'AMBIENT_SDK_IMPORTED'" | Set-Content -LiteralPath "$fixture/ambient/Microsoft.Graph.Authentication/Microsoft.Graph.Authentication.psm1"
    "@{ ModuleVersion = '$expectedVersion'; RootModule = 'Microsoft.Graph.Authentication.psm1' }" | Set-Content -LiteralPath "$fixture/ambient/Microsoft.Graph.Authentication/Microsoft.Graph.Authentication.psd1"
    foreach ($case in @('Pinned', 'Missing', 'Empty')) {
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
