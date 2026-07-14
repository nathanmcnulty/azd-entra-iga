[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($env:AZURE_RESOURCE_GROUP_NAME) -or [string]::IsNullOrWhiteSpace($env:AZURE_FUNCTION_NAME)) {
    Write-Warning 'Skipping post-provision reconcile because azd outputs are not available in the current environment.'
    return
}

if (-not [string]::IsNullOrWhiteSpace($env:AZURE_FUNCTION_STORAGE_ACCOUNT_NAME)) {
    $attempt = 0
    $maxAttempts = 20
    do {
        $attempt++
        az storage container list --account-name $env:AZURE_FUNCTION_STORAGE_ACCOUNT_NAME --auth-mode login --output none 2>$null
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

if ($env:IGA_AUTO_GRANT_GRAPH_PERMISSIONS -eq 'true') {
    & "$PSScriptRoot\grant-graph-permissions.ps1" -ManagedIdentityPrincipalId $env:AZURE_FUNCTION_MANAGED_IDENTITY_PRINCIPAL_ID
}

if ($env:IGA_RUN_POSTPROVISION_RECONCILE -eq 'false') {
    Write-Host 'Post-provision reconcile is disabled.'
    return
}

$functionKey = az functionapp keys list `
    --name $env:AZURE_FUNCTION_NAME `
    --resource-group $env:AZURE_RESOURCE_GROUP_NAME `
    --query functionKeys.default `
    --output tsv

if ([string]::IsNullOrWhiteSpace($functionKey)) {
    throw 'Unable to retrieve a function key for the reconcile endpoint.'
}

$uri = "https://$($env:AZURE_FUNCTION_NAME).azurewebsites.net/api/reconcile?code=$functionKey"
$body = @{
    planOnly = $false
    reason = 'postprovision'
} | ConvertTo-Json -Depth 5

az rest --method post --url $uri --headers 'Content-Type=application/json' --body $body | Out-Null
Write-Host 'Triggered post-provision reconcile.'
