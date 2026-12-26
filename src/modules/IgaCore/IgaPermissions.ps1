Set-StrictMode -Version Latest

function Get-IgaPermissionProperty {
    param([AllowNull()][object]$InputObject, [string]$Name)
    if ($null -eq $InputObject) { return $null }
    if ($InputObject -is [System.Collections.IDictionary]) { return $InputObject[$Name] }
    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -ne $property) { return $property.Value }
    return $null
}

function Get-IgaSelectionPermissionFeatures {
    param([AllowEmptyCollection()][object[]]$Solutions = @())
    $secureApps = $false
    $catalog = $false
    foreach ($solution in $Solutions) {
        if ((Get-IgaPermissionProperty $solution 'kind') -eq 'secure-app-package') {
            $secureApps = $true
            $catalog = $true
        }
        $sync = Get-IgaPermissionProperty $solution 'enableAccessPackageSync'
        if ($null -ne $sync -and $sync -isnot [bool]) { throw 'enableAccessPackageSync must be a JSON Boolean.' }
        if ($sync -is [bool] -and $sync) {
            if ((Get-IgaPermissionProperty $solution 'objectType') -eq 'device') { throw 'Device-based groups cannot enable access package sync.' }
            $catalog = $true
        }
    }
    [pscustomobject]@{ secureApps = $secureApps; catalog = $catalog }
}

function Get-IgaSelectedGraphPermissions {
    param(
        [Parameter(Mandatory)][object]$Foundation,
        [AllowEmptyCollection()][object[]]$Solutions = @(),
        [AllowEmptyCollection()][object[]]$PimGroupConfigs = @()
    )
    if ($Solutions.Count -eq 0) { return @() }
    $features = Get-IgaSelectionPermissionFeatures -Solutions $Solutions
    $roles = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $properties = @('requiredGraphApplicationPermissions')
    if ($features.secureApps) { $properties += 'secureAppRequiredGraphApplicationPermissions' }
    if ($features.catalog) { $properties += 'catalogRequiredGraphApplicationPermissions' }
    foreach ($property in $properties) {
        foreach ($role in @(Get-IgaPermissionProperty $Foundation $property)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$role)) { [void]$roles.Add([string]$role) }
        }
    }
    foreach ($solution in $Solutions) {
        foreach ($role in @(Get-IgaPermissionProperty $solution 'requiredGraphApplicationPermissions')) {
            if (-not [string]::IsNullOrWhiteSpace([string]$role)) { [void]$roles.Add([string]$role) }
        }
    }
    $secureIds = @($Solutions | Where-Object { (Get-IgaPermissionProperty $_ 'kind') -eq 'secure-app-package' } | ForEach-Object { Get-IgaPermissionProperty $_ 'id' })
    foreach ($config in $PimGroupConfigs) {
        if ((Get-IgaPermissionProperty $config 'solutionId') -in $secureIds) {
            [void]$roles.Add('PrivilegedAccess.ReadWrite.AzureADGroup')
            break
        }
    }
    @($roles | Sort-Object)
}
