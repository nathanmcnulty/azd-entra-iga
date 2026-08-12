Set-StrictMode -Version Latest

function Get-IgaStringList {
    param([AllowNull()][AllowEmptyString()][string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return @()
    }

    @($Value.Split(',', [System.StringSplitOptions]::RemoveEmptyEntries) | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

function Get-IgaRequiredGraphPermissions {
    param(
        [Parameter(Mandatory)][string]$ConfigRoot,
        [AllowNull()][AllowEmptyString()][string]$ProfileIds = $env:IGA_PROFILE_IDS,
        [AllowNull()][AllowEmptyString()][string]$SolutionIds = $env:IGA_SOLUTION_IDS,
        [AllowNull()][AllowEmptyString()][string]$PimGroupConfigJson = $env:IGA_PIM_GROUP_CONFIG_JSON,
        [bool]$ProfileSelectionWasProvided = ($null -ne (Get-Item Env:IGA_PROFILE_IDS -ErrorAction SilentlyContinue))
    )

    $foundation = Get-Content -Raw -Path (Join-Path $ConfigRoot 'foundation.json') | ConvertFrom-Json -Depth 100
    $profiles = (Get-Content -Raw -Path (Join-Path $ConfigRoot 'profiles.json') | ConvertFrom-Json -Depth 100).profiles
    $solutions = @(Get-ChildItem -Path (Join-Path $ConfigRoot 'solutions') -Filter '*.json' | Sort-Object Name | ForEach-Object { Get-Content -Raw -Path $_.FullName | ConvertFrom-Json -Depth 100 })
    $solutionMap = @{}
    foreach ($solution in $solutions) { $solutionMap[$solution.id] = $solution }

    $enabledIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($solutionId in @(Get-IgaStringList -Value $SolutionIds)) { [void]$enabledIds.Add($solutionId) }
    $selectedProfileIds = @(Get-IgaStringList -Value $ProfileIds)
    if ($selectedProfileIds.Count -eq 0 -and $enabledIds.Count -eq 0 -and -not $ProfileSelectionWasProvided) {
        $selectedProfileIds = @($foundation.defaultProfiles)
    }

    foreach ($profileId in $selectedProfileIds) {
        $profile = $profiles | Where-Object { $_.id -eq $profileId } | Select-Object -First 1
        if ($null -eq $profile) { throw "Unknown profileId '$profileId' while resolving Graph permissions." }
        foreach ($solutionId in @($profile.solutions)) { [void]$enabledIds.Add($solutionId) }
    }

    $permissions = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $foundationPermissionsProperty = $foundation.PSObject.Properties['requiredGraphApplicationPermissions']
    $foundationPermissions = if ($null -eq $foundationPermissionsProperty) { @() } else { @($foundationPermissionsProperty.Value) }
    foreach ($permission in $foundationPermissions) {
        if (-not [string]::IsNullOrWhiteSpace([string]$permission)) { [void]$permissions.Add([string]$permission) }
    }
    foreach ($solutionId in $enabledIds) {
        if (-not $solutionMap.ContainsKey($solutionId)) { throw "Unknown solutionId '$solutionId' while resolving Graph permissions." }
        $solutionPermissionsProperty = $solutionMap[$solutionId].PSObject.Properties['requiredGraphApplicationPermissions']
        $solutionPermissions = if ($null -eq $solutionPermissionsProperty) { @() } else { @($solutionPermissionsProperty.Value) }
        foreach ($permission in $solutionPermissions) {
            if (-not [string]::IsNullOrWhiteSpace([string]$permission)) { [void]$permissions.Add([string]$permission) }
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($PimGroupConfigJson) -and $PimGroupConfigJson.Trim() -ne '[]') {
        [void]$permissions.Add('PrivilegedAccess.ReadWrite.AzureADGroup')
    }

    @($permissions | Sort-Object)
}
