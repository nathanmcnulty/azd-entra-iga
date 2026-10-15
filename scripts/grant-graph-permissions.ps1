[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$ManagedIdentityPrincipalId
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path $PSScriptRoot -Parent
$configRoot = Join-Path (Join-Path $repoRoot 'src') 'config'
. (Join-Path $PSScriptRoot 'Get-IgaRequiredGraphPermissions.ps1')
$requiredPermissions = Get-IgaRequiredGraphPermissions -ConfigRoot $configRoot
$modulesRoot = Join-Path (Join-Path $repoRoot 'src') 'modules'
$graphIntegrity = Get-Content -LiteralPath (Join-Path $modulesRoot 'Microsoft.Graph.Authentication.integrity.json') -Raw | ConvertFrom-Json
$graphVersion = [version]$graphIntegrity.version
$graphModulePath = Join-Path (Join-Path (Join-Path $modulesRoot 'Microsoft.Graph.Authentication') $graphVersion.ToString()) 'Microsoft.Graph.Authentication.psd1'
Import-Module $graphModulePath -RequiredVersion $graphVersion -Force

$graphAccessToken = az account get-access-token --resource-type ms-graph --query accessToken --output tsv
if ([string]::IsNullOrWhiteSpace($graphAccessToken)) {
    throw 'Unable to acquire a Microsoft Graph access token from Azure CLI.'
}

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

    Invoke-MgGraphRequest -Method POST -Uri "/v1.0/servicePrincipals/$ManagedIdentityPrincipalId/appRoleAssignments" -Body $body | Out-Null
    Write-Host "Granted Graph permission: $permissionName"
}
