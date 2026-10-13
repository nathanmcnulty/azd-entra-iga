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

    $report = Invoke-IgaReconciliation -PlanOnly:$false -ExecutionMode maintenance
    if ($env:IGA_OPERATOR_SUMMARY_TELEMETRY_ENABLED -eq 'true') {
        Import-Module (Join-Path (Join-Path $moduleRoot 'IgaOperatorSummary') 'IgaOperatorSummary.psm1') -Force
        $summaryJson = New-IgaOperatorSummary -Report $report | ConvertTo-Json -Compress -Depth 20
        Write-Information "IgaOperatorSummary $summaryJson" -InformationAction Continue
    }
}
catch {
    throw [System.InvalidOperationException]::new('iga_reconciletimer_failed')
}
