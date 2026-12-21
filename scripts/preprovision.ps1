#Requires -Version 7.6
[CmdletBinding()]
param(
    [string]$ExpectedSubscriptionId = $env:AZURE_SUBSCRIPTION_ID,
    [string]$ExpectedTenantId = $env:AZURE_TENANT_ID
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'IgaOperatorTargetGuard.ps1')
Assert-IgaSubscriptionTarget -ExpectedSubscriptionId $ExpectedSubscriptionId -ExpectedTenantId $ExpectedTenantId | Out-Null
Write-Host 'Verified the current enabled Azure subscription and tenant before provisioning.'
