param($myTimer)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

try {
    $moduleRoot = Join-Path (Split-Path $PSScriptRoot -Parent) 'modules'
    $modulePath = Join-Path (Join-Path $moduleRoot 'IgaCore') 'IgaCore.psm1'
    Import-Module $modulePath -Force

    if ($myTimer.IsPastDue) {
        Write-Warning 'The scheduled reconciliation ran later than planned.'
    }

    $report = Invoke-IgaReconciliation -PlanOnly:$false -ExecutionMode maintenance
    $report | ConvertTo-Json -Depth 12 | Write-Host
}
catch {
    Write-Host $_.Exception.ToString()
    throw
}
