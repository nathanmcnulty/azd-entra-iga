#Requires -Version 7.6
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$ManagedIdentityPrincipalId,
    [Parameter(Mandatory)][string]$ExpectedSubscriptionId,
    [Parameter(Mandatory)][string]$ExpectedTenantId,
    [Parameter(Mandatory)][string]$ResourceGroupName,
    [Parameter(Mandatory)][string]$FunctionName,
    [Parameter(Mandatory)][string]$ManagedIdentityResourceId
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path $PSScriptRoot -Parent
. (Join-Path $PSScriptRoot 'IgaOperatorTargetGuard.ps1')
$guardParameters = @{
    ExpectedSubscriptionId = $ExpectedSubscriptionId
    ExpectedTenantId = $ExpectedTenantId
    ResourceGroupName = $ResourceGroupName
    FunctionName = $FunctionName
    ManagedIdentityResourceId = $ManagedIdentityResourceId
    ManagedIdentityPrincipalId = $ManagedIdentityPrincipalId
}
Assert-IgaFunctionTarget @guardParameters | Out-Null
$configRoot = Join-Path (Join-Path $repoRoot 'src') 'config'
. (Join-Path $PSScriptRoot 'Get-IgaRequiredGraphPermissions.ps1')
$requiredPermissions = Get-IgaRequiredGraphPermissions -ConfigRoot $configRoot
if (@($requiredPermissions).Count -eq 0) {
    Write-Host 'No enabled solutions; no Graph permissions to grant.'
    return
}
$modulesRoot = Join-Path (Join-Path $repoRoot 'src') 'modules'
$graphIntegrity = Get-Content -LiteralPath (Join-Path $modulesRoot 'Microsoft.Graph.Authentication.integrity.json') -Raw | ConvertFrom-Json
$graphVersion = [version]$graphIntegrity.version
$graphModulePath = Join-Path (Join-Path (Join-Path $modulesRoot 'Microsoft.Graph.Authentication') $graphVersion.ToString()) 'Microsoft.Graph.Authentication.psd1'
Import-Module $graphModulePath -RequiredVersion $graphVersion -Force

$graphAccessToken = Get-IgaScopedAccessToken -Resource 'https://graph.microsoft.com' -ExpectedSubscriptionId $ExpectedSubscriptionId -ExpectedTenantId $ExpectedTenantId

$secureGraphAccessToken = ConvertTo-SecureString $graphAccessToken -AsPlainText -Force
Connect-MgGraph -AccessToken $secureGraphAccessToken -NoWelcome | Out-Null

$graphServicePrincipal = (Invoke-MgGraphRequest -Method GET -Uri "/v1.0/servicePrincipals?`$filter=appId eq '00000003-0000-0000-c000-000000000000'&`$select=id,appRoles").value | Select-Object -First 1
if ($null -eq $graphServicePrincipal) {
    throw 'Unable to resolve the Microsoft Graph service principal in the current tenant.'
}

$existingAssignments = @(
    (Invoke-MgGraphRequest -Method GET -Uri "/v1.0/servicePrincipals/$ManagedIdentityPrincipalId/appRoleAssignments?`$select=resourceId,appRoleId").value
)

foreach ($permissionName in $requiredPermissions) {
    $appRole = $graphServicePrincipal.appRoles | Where-Object {
        $_.value -eq $permissionName -and
        $_.allowedMemberTypes -contains 'Application'
    } | Select-Object -First 1

    if ($null -eq $appRole) {
        throw "Unable to find the Microsoft Graph application role '$permissionName'."
    }

    $alreadyAssigned = $existingAssignments | Where-Object {
        $_.resourceId -eq $graphServicePrincipal.id -and $_.appRoleId -eq $appRole.id
    }

    if ($alreadyAssigned) {
        Write-Host "Graph permission already granted: $permissionName"
        continue
    }

    $body = @{
        principalId = $ManagedIdentityPrincipalId
        resourceId = $graphServicePrincipal.id
        appRoleId = $appRole.id
    }

    Assert-IgaFunctionTarget @guardParameters | Out-Null
    Invoke-MgGraphRequest -Method POST -Uri "/v1.0/servicePrincipals/$ManagedIdentityPrincipalId/appRoleAssignments" -Body $body | Out-Null
    Write-Host "Granted Graph permission: $permissionName"
}
