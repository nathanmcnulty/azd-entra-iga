param($myTimer)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($env:IGA_STAGED_PILOT_MODE -eq 'true') {
    Write-Host 'Scheduled discovery is disabled in staged-pilot mode.'
    return
}

try {
    $moduleRoot = Join-Path (Split-Path $PSScriptRoot -Parent) 'modules'
    $modulePath = Join-Path (Join-Path $moduleRoot 'IgaCore') 'IgaCore.psm1'
    Import-Module $modulePath -Force

    if ($myTimer.IsPastDue) {
        Write-Warning 'The scheduled discovery ran later than planned.'
    }

    $null = Invoke-IgaReconciliation -PlanOnly:$false -ExecutionMode discovery
}
catch {
    throw [System.InvalidOperationException]::new('iga_discoverytimer_failed')
}
