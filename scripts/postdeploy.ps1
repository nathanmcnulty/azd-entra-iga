#Requires -Version 7.6
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'IgaOperatorTargetGuard.ps1')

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

$guardParameters = @{
    ExpectedSubscriptionId = $env:AZURE_SUBSCRIPTION_ID
    ExpectedTenantId = $env:AZURE_TENANT_ID
    ResourceGroupName = $env:AZURE_RESOURCE_GROUP_NAME
    FunctionName = $env:AZURE_FUNCTION_NAME
    ManagedIdentityResourceId = $env:AZURE_FUNCTION_MANAGED_IDENTITY_RESOURCE_ID
    ManagedIdentityPrincipalId = $env:AZURE_FUNCTION_MANAGED_IDENTITY_PRINCIPAL_ID
}
$accessToken = Get-IgaScopedAccessToken -Resource $audience -ExpectedSubscriptionId $env:AZURE_SUBSCRIPTION_ID -ExpectedTenantId $env:AZURE_TENANT_ID

$uri = "https://$($env:AZURE_FUNCTION_NAME).azurewebsites.net/api/reconcile"
$body = @{ planOnly = $false; reason = 'postdeploy' } | ConvertTo-Json -Depth 5
Assert-IgaFunctionTarget @guardParameters | Out-Null
Invoke-RestMethod -Method Post -Uri $uri -Authentication Bearer -Token (ConvertTo-SecureString $accessToken -AsPlainText -Force) -ContentType 'application/json' -Body $body | Out-Null
Write-Host 'Triggered post-deploy reconcile.'
