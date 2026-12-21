#Requires -Version 7.6
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'IgaOperatorTargetGuard.ps1')

$subscriptionGuard = @{
    ExpectedSubscriptionId = $env:AZURE_SUBSCRIPTION_ID
    ExpectedTenantId = $env:AZURE_TENANT_ID
}
Assert-IgaSubscriptionTarget @subscriptionGuard | Out-Null

if ([string]::IsNullOrWhiteSpace($env:AZURE_RESOURCE_GROUP_NAME)) {
    Write-Warning 'Skipping post-provision setup because azd outputs are not available in the current environment.'
    return
}

if (-not [string]::IsNullOrWhiteSpace($env:AZURE_FUNCTION_STORAGE_ACCOUNT_NAME)) {
    $attempt = 0
    $maxAttempts = 20
    do {
        $attempt++
        az storage container list --account-name $env:AZURE_FUNCTION_STORAGE_ACCOUNT_NAME --auth-mode login --subscription $env:AZURE_SUBSCRIPTION_ID --output none 2>$null
        if ($LASTEXITCODE -eq 0) {
            Write-Host 'Verified deployer access to the Function deployment storage account.'
            break
        }

        Start-Sleep -Seconds 15
    } while ($attempt -lt $maxAttempts)

    if ($LASTEXITCODE -ne 0) {
        throw "Timed out waiting for deployer access to storage account '$($env:AZURE_FUNCTION_STORAGE_ACCOUNT_NAME)'."
    }
}

if ($env:IGA_STAGED_PILOT_MODE -eq 'true') {
    Write-Host 'Automatic Graph permission grants are disabled in staged-pilot mode.'
    return
}

if ($env:IGA_AUTO_GRANT_GRAPH_PERMISSIONS -eq 'true') {
    & "$PSScriptRoot\grant-graph-permissions.ps1" `
        -ManagedIdentityPrincipalId $env:AZURE_FUNCTION_MANAGED_IDENTITY_PRINCIPAL_ID `
        -ManagedIdentityResourceId $env:AZURE_FUNCTION_MANAGED_IDENTITY_RESOURCE_ID `
        -ExpectedSubscriptionId $env:AZURE_SUBSCRIPTION_ID `
        -ExpectedTenantId $env:AZURE_TENANT_ID `
        -ResourceGroupName $env:AZURE_RESOURCE_GROUP_NAME `
        -FunctionName $env:AZURE_FUNCTION_NAME `
        -ProfileIds ([string]$env:IGA_PROFILE_IDS) `
        -SolutionIds ([string]$env:IGA_SOLUTION_IDS) `
        -PimGroupConfigJson ([string]$env:IGA_PIM_GROUP_CONFIG_JSON) `
        -ProfileSelectionWasProvided (Test-Path Env:IGA_PROFILE_IDS)
}
