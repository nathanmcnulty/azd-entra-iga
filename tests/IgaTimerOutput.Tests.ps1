Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = Split-Path $PSScriptRoot -Parent
$sentinel = 'sensitive-user@example.invalid'
Import-Module (Join-Path $root 'src/modules/IgaOperatorSummary/IgaOperatorSummary.psm1') -Force
$originalTelemetry = $env:IGA_OPERATOR_SUMMARY_TELEMETRY_ENABLED
foreach ($timer in @('reconcileTimer', 'discoveryTimer')) {
    $scriptPath = Join-Path $root "src/$timer/run.ps1"
    foreach ($enabled in @($false, $true)) {
        $env:IGA_OPERATOR_SUMMARY_TELEMETRY_ENABLED = if ($enabled) { 'true' } else { 'false' }
        $output = & {
            function Import-Module { param($Name, [switch]$Force) }
            function Invoke-IgaReconciliation {
                param([bool]$PlanOnly, [string]$ExecutionMode)
                [pscustomobject]@{
                    status = 'succeeded'
                    executionMode = $ExecutionMode
                    planOnly = $false
                    completedAt = '2026-10-13T22:00:00Z'
                    durationMs = 1
                    solutions = @()
                    operations = @()
                    warnings = @()
                    errors = @()
                    lifecycle = [ordered]@{ pendingApproval = @() }
                    impact = [ordered]@{ blocked = $false; mutationCount = 0 }
                    identityResolution = @([pscustomobject]@{ userPrincipalName = $sentinel })
                }
            }
            & $scriptPath ([pscustomobject]@{ IsPastDue = $false }) *>&1
        } | Out-String
        if ($output.Contains($sentinel)) { throw "$timer emitted identity-bearing report content." }
        if ($enabled -and $output -notmatch 'IgaOperatorSummary') { throw "$timer did not emit enabled operator telemetry." }
        if (-not $enabled -and $output -match 'IgaOperatorSummary') { throw "$timer emitted disabled operator telemetry." }
    }
}
$env:IGA_OPERATOR_SUMMARY_TELEMETRY_ENABLED = $originalTelemetry
Write-Output 'IGA timer output sentinel checks passed.'
