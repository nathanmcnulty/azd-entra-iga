[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($env:IGA_STAGED_PILOT_MODE -eq 'true') {
    Write-Host 'Post-deploy reconcile is disabled in staged-pilot mode.'
    return
}

if ([string]::IsNullOrWhiteSpace($env:AZURE_RESOURCE_GROUP_NAME) -or [string]::IsNullOrWhiteSpace($env:AZURE_FUNCTION_NAME)) {
    Write-Warning 'Skipping post-deploy reconcile because azd outputs are not available in the current environment.'
    return
}

if ($env:IGA_RUN_POSTDEPLOY_RECONCILE -eq 'false') {
    Write-Host 'Post-deploy reconcile is disabled.'
    return
}

if ($env:IGA_ALLOW_LOCAL_POSTDEPLOY_CALLER -eq 'false') {
    throw 'Post-deploy reconcile is enabled, but the local Azure CLI caller is excluded from the Function authorization policy. Set IGA_RUN_POSTDEPLOY_RECONCILE=false or IGA_ALLOW_LOCAL_POSTDEPLOY_CALLER=true.'
}

$audience = if ([string]::IsNullOrWhiteSpace($env:IGA_FUNCTION_AUTH_AUDIENCE)) {
    'https://management.azure.com/'
}
else {
    $env:IGA_FUNCTION_AUTH_AUDIENCE
}

$accessToken = az account get-access-token `
    --resource $audience `
    --query accessToken `
    --output tsv

if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($accessToken)) {
    throw "Unable to acquire an Azure CLI bearer token for audience '$audience'. Run 'az login' with an explicitly allowed principal."
}

$uri = "https://$($env:AZURE_FUNCTION_NAME).azurewebsites.net/api/reconcile"
$body = @{ planOnly = $false; reason = 'postdeploy' } | ConvertTo-Json -Depth 5
Invoke-RestMethod -Method Post -Uri $uri -Authentication Bearer -Token (ConvertTo-SecureString $accessToken -AsPlainText -Force) -ContentType 'application/json' -Body $body | Out-Null
Write-Host 'Triggered post-deploy reconcile.'
