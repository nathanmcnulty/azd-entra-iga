#Requires -Version 7.6
[CmdletBinding()]
param(
    [string]$ExpectedSubscriptionId = $env:AZURE_SUBSCRIPTION_ID,
    [string]$ExpectedTenantId = $env:AZURE_TENANT_ID,
    [string]$ResourceGroupName = $env:AZURE_RESOURCE_GROUP_NAME,
    [string]$FunctionName = $env:AZURE_FUNCTION_NAME,
    [string]$ManagedIdentityResourceId = $env:AZURE_FUNCTION_MANAGED_IDENTITY_RESOURCE_ID,
    [string]$ManagedIdentityPrincipalId = $env:AZURE_FUNCTION_MANAGED_IDENTITY_PRINCIPAL_ID
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
& (Join-Path $PSScriptRoot 'Test-IgaFlexPackage.ps1')
. (Join-Path $PSScriptRoot 'IgaOperatorTargetGuard.ps1')
Assert-IgaFunctionTarget `
    -ExpectedSubscriptionId $ExpectedSubscriptionId `
    -ExpectedTenantId $ExpectedTenantId `
    -ResourceGroupName $ResourceGroupName `
    -FunctionName $FunctionName `
    -ManagedIdentityResourceId $ManagedIdentityResourceId `
    -ManagedIdentityPrincipalId $ManagedIdentityPrincipalId | Out-Null
Write-Host 'Verified the exact Function and managed identity target before service deployment.'
