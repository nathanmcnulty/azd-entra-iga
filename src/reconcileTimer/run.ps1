param($myTimer)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($env:IGA_STAGED_PILOT_MODE -eq 'true') {
    Write-Host 'Scheduled reconciliation is disabled in staged-pilot mode.'
    return
}

try {
    $moduleRoot = Join-Path (Split-Path $PSScriptRoot -Parent) 'modules'
    $modulePath = Join-Path (Join-Path $moduleRoot 'IgaCore') 'IgaCore.psm1'
    Import-Module $modulePath -Force

    if ($myTimer.IsPastDue) {
        Write-Warning 'The scheduled reconciliation ran later than planned.'
    }

    $null = Invoke-IgaReconciliation -PlanOnly:$false -ExecutionMode maintenance
}
catch {
    throw [System.InvalidOperationException]::new('iga_reconciletimer_failed')
}
