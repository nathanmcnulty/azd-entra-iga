Set-StrictMode -Version Latest
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'src/modules/IgaCore/IgaPermissions.ps1')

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

    $selected = [System.Collections.Generic.List[object]]::new()
    foreach ($solutionId in $enabledIds) {
        if (-not $solutionMap.ContainsKey($solutionId)) { throw "Unknown solutionId '$solutionId' while resolving Graph permissions." }
        $selected.Add($solutionMap[$solutionId])
    }

    $pimConfigs = @()
    if (-not [string]::IsNullOrWhiteSpace($PimGroupConfigJson)) {
        $parsed = ConvertFrom-Json -InputObject $PimGroupConfigJson -Depth 100 -NoEnumerate
        if ($parsed -isnot [array] -or @($parsed | Where-Object { $null -eq $_ -or $_.GetType() -ne [System.Management.Automation.PSCustomObject] }).Count -gt 0) {
            throw 'IGA_PIM_GROUP_CONFIG_JSON must be an array of configuration objects.'
        }
        $pimConfigs = @($parsed)
    }

    @(Get-IgaSelectedGraphPermissions -Foundation $foundation -Solutions $selected.ToArray() -PimGroupConfigs $pimConfigs)
}
