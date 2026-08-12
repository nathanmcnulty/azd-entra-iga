[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($env:AZURE_RESOURCE_GROUP_NAME) -or [string]::IsNullOrWhiteSpace($env:AZURE_FUNCTION_NAME)) {
    Write-Warning 'Skipping post-deploy reconcile because azd outputs are not available in the current environment.'
    return
}

if ($env:IGA_RUN_POSTDEPLOY_RECONCILE -eq 'false') {
    Write-Host 'Post-deploy reconcile is disabled.'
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

$uri = "https://$($env:AZURE_FUNCTION_NAME).azurewebsites.net/api/reconcile"
$body = @{ planOnly = $false; reason = 'postdeploy' } | ConvertTo-Json -Depth 5
Invoke-RestMethod -Method Post -Uri $uri -Headers @{ 'x-functions-key' = $functionKey } -ContentType 'application/json' -Body $body | Out-Null
Write-Host 'Triggered post-deploy reconcile.'
