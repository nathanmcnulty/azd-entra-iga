#Requires -Version 7.6
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = Split-Path $PSScriptRoot -Parent
$subscriptionId = '11111111-1111-4111-8111-111111111111'
$tenantId = '22222222-2222-4222-8222-222222222222'
$principalId = '33333333-3333-4333-8333-333333333333'
$resourceGroup = 'test-rg'
$functionName = 'test-function'
$identityId = "/subscriptions/$subscriptionId/resourceGroups/$resourceGroup/providers/Microsoft.ManagedIdentity/userAssignedIdentities/test-identity"
$global:fixtureSubscriptionId = $subscriptionId
$global:fixtureTenantId = $tenantId
$global:fixturePrincipalId = $principalId
$global:fixtureIdentityId = $identityId
$global:fixtureResourceGroup = $resourceGroup
$global:fixtureFunctionName = $functionName

$trackedNames = @(
    'AZURE_SUBSCRIPTION_ID','AZURE_TENANT_ID','AZURE_RESOURCE_GROUP_NAME','AZURE_FUNCTION_NAME',
    'AZURE_FUNCTION_MANAGED_IDENTITY_RESOURCE_ID','AZURE_FUNCTION_MANAGED_IDENTITY_PRINCIPAL_ID',
    'IGA_STAGED_PILOT_MODE','IGA_RUN_POSTDEPLOY_RECONCILE','IGA_ALLOW_LOCAL_POSTDEPLOY_CALLER',
    'IGA_FUNCTION_AUTH_AUDIENCE','IGA_AUTO_GRANT_GRAPH_PERMISSIONS','AZURE_FUNCTION_STORAGE_ACCOUNT_NAME'
)
$saved = @{}
foreach ($name in $trackedNames) { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }

function Set-ValidEnvironment {
    $env:AZURE_SUBSCRIPTION_ID = $subscriptionId
    $env:AZURE_TENANT_ID = $tenantId
    $env:AZURE_RESOURCE_GROUP_NAME = $resourceGroup
    $env:AZURE_FUNCTION_NAME = $functionName
    $env:AZURE_FUNCTION_MANAGED_IDENTITY_RESOURCE_ID = $identityId
    $env:AZURE_FUNCTION_MANAGED_IDENTITY_PRINCIPAL_ID = $principalId
    $env:IGA_STAGED_PILOT_MODE = 'false'
    $env:IGA_RUN_POSTDEPLOY_RECONCILE = 'true'
    $env:IGA_ALLOW_LOCAL_POSTDEPLOY_CALLER = 'true'
    $env:IGA_FUNCTION_AUTH_AUDIENCE = 'api://iga-test'
    $env:IGA_AUTO_GRANT_GRAPH_PERMISSIONS = 'false'
    $env:AZURE_FUNCTION_STORAGE_ACCOUNT_NAME = $null
}

function Reset-Tripwires {
    $global:armCalls = 0
    $global:tokenCalls = 0
    $global:accountSetCalls = 0
    $global:httpPosts = 0
    $global:graphCalls = 0
    $global:graphPosts = 0
    $global:subscriptionReads = 0
    $global:testMode = 'valid'
    $global:expectedTokenResource = 'api://iga-test'
    $global:operatorSessionConnected = $false
}

function az {
    $arguments = @($args)
    if ($arguments.Count -ge 2 -and $arguments[0] -eq 'account' -and $arguments[1] -eq 'set') {
        $global:accountSetCalls++
        throw 'az account set is forbidden.'
    }
    if ($arguments.Count -ge 2 -and $arguments[0] -eq 'account' -and $arguments[1] -eq 'get-access-token') {
        $global:tokenCalls++
        $subscriptionSelectors = @($arguments | Where-Object { $_ -ceq '--subscription' })
        $subscriptionIndex = [Array]::IndexOf($arguments, '--subscription')
        $resourceIndex = [Array]::IndexOf($arguments, '--resource')
        if ($subscriptionSelectors.Count -ne 1 -or $subscriptionIndex -lt 0 -or
            $arguments[$subscriptionIndex + 1] -cne $global:fixtureSubscriptionId -or
            $resourceIndex -lt 0 -or $arguments[$resourceIndex + 1] -cne $global:expectedTokenResource) {
            throw 'Token request was not scoped to the exact expected subscription and resource.'
        }
        $global:LASTEXITCODE = 0
        $tokenTenant = if ($global:testMode -eq 'wrong-token') { '99999999-9999-4999-8999-999999999999' } else { $global:fixtureTenantId }
        $token = 'fixture-token'
        if ($global:expectedTokenResource -eq 'https://graph.microsoft.com') {
            $claims = @{tid=$global:fixtureTenantId;oid='77777777-7777-4777-8777-777777777777';aud='https://graph.microsoft.com';exp=[DateTimeOffset]::UtcNow.AddHours(1).ToUnixTimeSeconds();scp='AppRoleAssignment.ReadWrite.All Application.Read.All User.Read'} | ConvertTo-Json -Compress
            $payload = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($claims)).TrimEnd('=').Replace('+','-').Replace('/','_')
            $token = 'fixture.' + $payload + '.fixture'
        }
        $metadata = @{ accessToken = $token; subscription = $global:fixtureSubscriptionId; tenant = $tokenTenant }
        if ($global:testMode -match '^array-token-(accessToken|subscription|tenant)$') { $metadata[$Matches[1]] = @($metadata[$Matches[1]]) }
        return $metadata | ConvertTo-Json -Compress
    }
    if ($arguments[0] -ne 'rest') { throw "Unexpected Azure CLI call: $($arguments -join ' ')" }
    $global:armCalls++
    $url = $arguments[[Array]::IndexOf($arguments, '--url') + 1]
    $selectedSubscription = $arguments[[Array]::IndexOf($arguments, '--subscription') + 1]
    if ($selectedSubscription -ne $global:fixtureSubscriptionId) { throw 'ARM request was not scoped to the expected subscription.' }
    if ($global:testMode -eq 'query-failure') { $global:LASTEXITCODE = 1; return '' }
    $global:LASTEXITCODE = 0
    if ($url -match '^https://management\.azure\.com/subscriptions/[0-9a-f-]+\?api-version=2022-12-01$') {
        $global:subscriptionReads++
        if ($global:testMode -eq 'malformed-json') { return '{' }
        $state = if ($global:testMode -eq 'disabled' -or ($global:testMode -eq 'disable-after-write' -and $global:graphPosts -gt 0)) { 'Disabled' } else { 'Enabled' }
        $metadata = @{ id = "/subscriptions/$global:fixtureSubscriptionId"; subscriptionId = $global:fixtureSubscriptionId; tenantId = $global:fixtureTenantId; state = $state; displayName = 'fixture' }
        if ($global:testMode -eq 'wrapped-subscription') { return ConvertTo-Json -InputObject @($metadata) -Compress }
        if ($global:testMode -match '^array-subscription-(id|subscriptionId|tenantId|state)$') { $metadata[$Matches[1]] = @($metadata[$Matches[1]]) }
        if ($global:testMode -eq 'missing-state') { $metadata.Remove('state') }
        if ($global:testMode -eq 'wrong-subscription') { $metadata.subscriptionId = '44444444-4444-4444-8444-444444444444' }
        return $metadata | ConvertTo-Json -Compress
    }
    if ($url -like '*Microsoft.Web/sites/*') {
        $boundIdentity = if ($global:testMode -eq 'wrong-binding') { $global:fixtureIdentityId + '-other' } else { $global:fixtureIdentityId }
        $kind = if ($global:testMode -eq 'wrong-site-kind') { 'app,linux' } else { 'functionapp,linux' }
        $site = @{ id = "/subscriptions/$global:fixtureSubscriptionId/resourceGroups/$global:fixtureResourceGroup/providers/Microsoft.Web/sites/$global:fixtureFunctionName"; name = $global:fixtureFunctionName; type = 'Microsoft.Web/sites'; kind = $kind; identity = @{ userAssignedIdentities = @{ $boundIdentity = @{} } } }
        if ($global:testMode -match '^array-site-(id|type|name|identity)$') { $site[$Matches[1]] = @($site[$Matches[1]]) }
        return $site | ConvertTo-Json -Depth 8 -Compress
    }
    if ($url -like '*Microsoft.ManagedIdentity/userAssignedIdentities/*') {
        $actualPrincipal = if ($global:testMode -eq 'wrong-principal') { '55555555-5555-4555-8555-555555555555' } else { $global:fixturePrincipalId }
        $identity = @{ id = $global:fixtureIdentityId; type = 'Microsoft.ManagedIdentity/userAssignedIdentities'; properties = @{ principalId = $actualPrincipal; tenantId = $global:fixtureTenantId } }
        if ($global:testMode -match '^array-identity-(id|type|properties)$') { $identity[$Matches[1]] = @($identity[$Matches[1]]) }
        if ($global:testMode -match '^array-identity-(principalId|tenantId)$') { $identity.properties[$Matches[1]] = @($identity.properties[$Matches[1]]) }
        return $identity | ConvertTo-Json -Depth 5 -Compress
    }
    throw "Unexpected ARM URL: $url"
}

function Invoke-RestMethod {
    param([string]$Method, [string]$Uri)
    if ($Method -ne 'Post' -or $Uri -notlike 'https://*.azurewebsites.net/api/reconcile') { throw 'Unexpected HTTP request.' }
    $global:httpPosts++
}

try {
    Set-ValidEnvironment
    $azureYaml = (Get-Content -Raw (Join-Path $root 'azure.yaml')).Replace("`r`n", "`n")
    foreach ($hook in @('preprovision','predeploy')) {
        $expectedHook = "  ${hook}:`n    windows:`n      shell: pwsh`n      run: .\scripts\${hook}.ps1`n    posix:`n      shell: sh`n      run: ./scripts/${hook}.sh"
        if (-not $azureYaml.Contains($expectedHook, [StringComparison]::Ordinal)) {
            throw "azure.yaml does not bind both exact $hook wrappers."
        }
        $wrapper = (Get-Content -Raw (Join-Path $root "scripts/$hook.sh")).Replace("`r`n", "`n").TrimEnd()
        $expectedWrapper = "#!/usr/bin/env sh`nset -eu`npwsh -NoLogo -NoProfile -File `"`$(dirname `"`$0`")/$hook.ps1`""
        if ($wrapper -cne $expectedWrapper) { throw "$hook.sh does not invoke the exact PowerShell wrapper safely." }
    }

    foreach ($case in @(
        @{ name = 'missing expected subscription'; mode = 'valid'; subscription = ''; tenant = $tenantId },
        @{ name = 'wrong expected tenant'; mode = 'valid'; subscription = $subscriptionId; tenant = '99999999-9999-4999-8999-999999999999' },
        @{ name = 'wrong subscription metadata'; mode = 'wrong-subscription'; subscription = $subscriptionId; tenant = $tenantId },
        @{ name = 'fresh disabled state'; mode = 'disabled'; subscription = $subscriptionId; tenant = $tenantId },
        @{ name = 'missing state'; mode = 'missing-state'; subscription = $subscriptionId; tenant = $tenantId },
        @{ name = 'malformed metadata'; mode = 'malformed-json'; subscription = $subscriptionId; tenant = $tenantId },
        @{ name = 'metadata query failure'; mode = 'query-failure'; subscription = $subscriptionId; tenant = $tenantId }
    )) {
        Reset-Tripwires
        $global:testMode = $case.mode
        $env:AZURE_SUBSCRIPTION_ID = $case.subscription
        $env:AZURE_TENANT_ID = $case.tenant
        $rejected = $false
        try { & (Join-Path $root 'scripts/preprovision.ps1') | Out-Null } catch { $rejected = $true }
        if (-not $rejected -or $global:tokenCalls -ne 0 -or $global:httpPosts -ne 0 -or $global:graphCalls -ne 0) {
            throw "Preprovision did not fail closed for $($case.name)."
        }
    }

    Set-ValidEnvironment
    Reset-Tripwires
    & (Join-Path $root 'scripts/preprovision.ps1') | Out-Null
    if ($global:subscriptionReads -ne 1 -or $global:accountSetCalls -ne 0) { throw 'Valid preprovision did not use one fresh scoped subscription read.' }

    foreach ($mode in @(
        'wrong-binding','wrong-principal','wrong-site-kind',
        'wrapped-subscription','array-subscription-id','array-subscription-subscriptionId','array-subscription-tenantId','array-subscription-state',
        'array-site-id','array-site-type','array-site-name','array-site-identity',
        'array-identity-id','array-identity-type','array-identity-properties','array-identity-principalId','array-identity-tenantId'
    )) {
        Reset-Tripwires
        $global:testMode = $mode
        $rejected = $false
        try { & (Join-Path $root 'scripts/predeploy.ps1') | Out-Null } catch { $rejected = $true }
        if (-not $rejected -or $global:tokenCalls -ne 0 -or $global:httpPosts -ne 0) { throw "Predeploy accepted $mode." }
    }

    Reset-Tripwires
    $env:AZURE_FUNCTION_MANAGED_IDENTITY_RESOURCE_ID = $identityId + '/child'
    $rejected = $false
    try { & (Join-Path $root 'scripts/predeploy.ps1') | Out-Null } catch { $rejected = $true }
    if (-not $rejected -or $global:armCalls -ne 1 -or $global:tokenCalls -ne 0) { throw 'Predeploy accepted a malformed managed identity resource ID.' }
    Set-ValidEnvironment

    Reset-Tripwires
    & (Join-Path $root 'scripts/predeploy.ps1') | Out-Null
    if ($global:armCalls -ne 3 -or $global:accountSetCalls -ne 0) { throw 'Valid predeploy did not verify subscription, Function and identity.' }

    foreach ($mode in @('wrong-token','array-token-accessToken','array-token-subscription','array-token-tenant')) {
        Reset-Tripwires
        $global:testMode = $mode
        $rejected = $false
        try { & (Join-Path $root 'scripts/postdeploy.ps1') | Out-Null } catch { $rejected = $true }
        if (-not $rejected -or $global:httpPosts -ne 0 -or $global:tokenCalls -ne 1) { throw "Postdeploy accepted $mode." }
    }

    Reset-Tripwires
    & (Join-Path $root 'scripts/postdeploy.ps1') | Out-Null
    if ($global:httpPosts -ne 1 -or $global:subscriptionReads -ne 2 -or $global:accountSetCalls -ne 0) {
        throw 'Postdeploy did not recheck the fresh target after scoped token acquisition and immediately before POST.'
    }

    Reset-Tripwires
    $global:testMode = 'disable-after-write'
    $global:expectedTokenResource = 'https://graph.microsoft.com'
    . (Join-Path $root 'scripts/Get-IgaRequiredGraphPermissions.ps1')
    $selection = @{
        ProfileIds = ''
        SolutionIds = 'secure-app-azure-cli'
        PimGroupConfigJson = '[{"solutionId":"secure-app-azure-cli"}]'
        ProfileSelectionWasProvided = $true
    }
    $grantPermissions = @(Get-IgaRequiredGraphPermissions -ConfigRoot (Join-Path $root 'src/config') @selection)
    function Import-Module { param($Name, $RequiredVersion, [switch]$Force) }
    function Connect-MgGraph { param($AccessToken, [switch]$NoWelcome, $ClientTimeout, $ErrorAction) $global:operatorSessionConnected = $true }
    function Get-MgContext { if ($global:operatorSessionConnected) { [pscustomobject]@{ContextScope='Process';AuthType='UserProvidedAccessToken';Environment='Global'} } }
    function Invoke-MgGraphRequest {
        param([string]$Method, [string]$Uri, $Body, $OutputType, $ErrorAction)
        $global:graphCalls++
        if ($Uri -ceq '/v1.0/me?$select=id,userPrincipalName') {
            $account = if ($global:testMode -eq 'probe-after-write' -and $global:graphPosts -gt 0) { 'other@example.test' } else { 'admin@example.test' }
            return @{id='77777777-7777-4777-8777-777777777777';userPrincipalName=$account}
        }
        if ($Method -eq 'POST') { $global:graphPosts++; return @{} }
        if ($Uri -like '*?*appId*') {
            $index = 0
            $roles = foreach ($permission in $grantPermissions) {
                $index++
                [pscustomobject]@{ value = $permission; allowedMemberTypes = @('Application'); id = ([guid]::Parse(('00000000-0000-4000-8000-{0:D12}' -f $index))) }
            }
            return [pscustomobject]@{ value = @([pscustomobject]@{ id = '66666666-6666-4666-8666-666666666666'; appRoles = @($roles) }) }
        }
        [pscustomobject]@{ value = @() }
    }
    $rejected = $false
    try {
        & (Join-Path $root 'scripts/grant-graph-permissions.ps1') @selection `
            -ManagedIdentityPrincipalId $principalId -ManagedIdentityResourceId $identityId `
            -ExpectedSubscriptionId $subscriptionId -ExpectedTenantId $tenantId `
            -ResourceGroupName $resourceGroup -FunctionName $functionName `
            -ExpectedOperatorObjectId '77777777-7777-4777-8777-777777777777' -ExpectedOperatorAccount 'admin@example.test' | Out-Null
    }
    catch { $rejected = $true }
    if (-not $rejected -or $global:graphPosts -ne 1 -or $global:accountSetCalls -ne 0) {
        throw "Graph grant did not stop later writes when the fresh subscription state changed after the first POST (rejected=$rejected, posts=$global:graphPosts, calls=$global:graphCalls, ARM=$global:armCalls)."
    }

    Reset-Tripwires
    $global:testMode = 'probe-after-write'
    $global:expectedTokenResource = 'https://graph.microsoft.com'
    $rejected = $false
    try {
        & (Join-Path $root 'scripts/grant-graph-permissions.ps1') @selection `
            -ManagedIdentityPrincipalId $principalId -ManagedIdentityResourceId $identityId `
            -ExpectedSubscriptionId $subscriptionId -ExpectedTenantId $tenantId `
            -ResourceGroupName $resourceGroup -FunctionName $functionName `
            -ExpectedOperatorObjectId '77777777-7777-4777-8777-777777777777' -ExpectedOperatorAccount 'admin@example.test' | Out-Null
    }
    catch { $rejected = $true }
    if (-not $rejected -or $global:graphPosts -ne 1 -or $global:accountSetCalls -ne 0) {
        throw 'Graph grant did not stop later writes when the administrator probe changed after the first POST.'
    }

    Reset-Tripwires
    $global:expectedTokenResource = 'https://graph.microsoft.com'
    & (Join-Path $root 'scripts/grant-graph-permissions.ps1') @selection `
        -ManagedIdentityPrincipalId $principalId -ManagedIdentityResourceId $identityId `
        -ExpectedSubscriptionId $subscriptionId -ExpectedTenantId $tenantId `
        -ResourceGroupName $resourceGroup -FunctionName $functionName `
        -ExpectedOperatorObjectId '77777777-7777-4777-8777-777777777777' -ExpectedOperatorAccount 'admin@example.test' | Out-Null
    if ($global:graphPosts -ne $grantPermissions.Count) {
        throw 'The reviewed secure-app selection did not grant every resolved role, including its PIM role.'
    }

    Write-Output 'IGA operator target guards passed (fresh ARM, exact Function/UAMI, scoped token, and write tripwires).'
}
finally {
    foreach ($name in $trackedNames) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
}
