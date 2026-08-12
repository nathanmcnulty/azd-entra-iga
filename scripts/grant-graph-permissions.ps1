[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$ManagedIdentityPrincipalId
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-IgaStringList {
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string]$Value
    )

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return @()
    }

    @(
        $Value.Split(',', [System.StringSplitOptions]::RemoveEmptyEntries) |
            ForEach-Object { $_.Trim() } |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    )
}

function Get-IgaRequiredGraphPermissions {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    $configRoot = Join-Path (Join-Path $repoRoot 'src') 'config'
    $foundation = Get-Content -Raw -Path (Join-Path $configRoot 'foundation.json') | ConvertFrom-Json -Depth 100
    $profiles = (Get-Content -Raw -Path (Join-Path $configRoot 'profiles.json') | ConvertFrom-Json -Depth 100).profiles
    $solutionFiles = Get-ChildItem -Path (Join-Path $configRoot 'solutions') -Filter '*.json' | Sort-Object Name
    $solutions = @($solutionFiles | ForEach-Object { Get-Content -Raw -Path $_.FullName | ConvertFrom-Json -Depth 100 })

    $solutionMap = @{}
    foreach ($solution in $solutions) {
        $solutionMap[$solution.id] = $solution
    }

    $enabledIds = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($solutionId in @(Get-IgaStringList -Value $env:IGA_SOLUTION_IDS)) {
        [void]$enabledIds.Add($solutionId)
    }

    $profileIds = @(Get-IgaStringList -Value $env:IGA_PROFILE_IDS)
    $profileIdsWereExplicit = $null -ne (Get-Item Env:IGA_PROFILE_IDS -ErrorAction SilentlyContinue)
    if ($profileIds.Count -eq 0 -and $enabledIds.Count -eq 0 -and -not $profileIdsWereExplicit) {
        $profileIds = @($foundation.defaultProfiles)
    }

    foreach ($profileId in $profileIds) {
        $profile = $profiles | Where-Object { $_.id -eq $profileId } | Select-Object -First 1
        if ($null -eq $profile) {
            throw "Unknown profileId '$profileId' while resolving Graph permissions."
        }

        foreach ($solutionId in @($profile.solutions)) {
            [void]$enabledIds.Add($solutionId)
        }
    }

    $permissions = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($permissionName in @($foundation.requiredGraphApplicationPermissions)) {
        [void]$permissions.Add($permissionName)
    }

    foreach ($solutionId in $enabledIds) {
        if (-not $solutionMap.ContainsKey($solutionId)) {
            throw "Unknown solutionId '$solutionId' while resolving Graph permissions."
        }

        $permissionProperty = $solutionMap[$solutionId].PSObject.Properties['requiredGraphApplicationPermissions']
        if ($null -eq $permissionProperty) {
            continue
        }

        foreach ($permissionName in @($permissionProperty.Value)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$permissionName)) {
                [void]$permissions.Add([string]$permissionName)
            }
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($env:IGA_PIM_GROUP_CONFIG_JSON) -and $env:IGA_PIM_GROUP_CONFIG_JSON.Trim() -ne '[]') {
        [void]$permissions.Add('PrivilegedAccess.ReadWrite.AzureADGroup')
    }

    @($permissions | Sort-Object)
}

$requiredPermissions = Get-IgaRequiredGraphPermissions

$repoRoot = Split-Path $PSScriptRoot -Parent
$graphModulePath = Join-Path (Join-Path (Join-Path (Join-Path $repoRoot 'src') 'modules') 'Microsoft.Graph.Authentication') 'Microsoft.Graph.Authentication.psd1'
Import-Module $graphModulePath -Force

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
