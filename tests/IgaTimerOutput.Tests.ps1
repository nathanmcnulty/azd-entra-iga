Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = Split-Path $PSScriptRoot -Parent
$sentinel = 'sensitive-user@example.invalid'
foreach ($timer in @('reconcileTimer', 'discoveryTimer')) {
    $scriptPath = Join-Path $root "src/$timer/run.ps1"
    $output = & {
        function Import-Module { param($Name, [switch]$Force) }
        function Invoke-IgaReconciliation {
            param([switch]$PlanOnly, [string]$ExecutionMode)
            [pscustomobject]@{
                status = 'completed'
                executionMode = $ExecutionMode
                health = [pscustomobject]@{ status = 'completed'; operationCount = 1 }
                identityResolution = @([pscustomobject]@{ userPrincipalName = $sentinel })
            }
        }
        & $scriptPath ([pscustomobject]@{ IsPastDue = $false }) *>&1
    } | Out-String
    if ($output.Contains($sentinel)) { throw "$timer emitted identity-bearing report content." }
}
Write-Output 'IGA timer output sentinel checks passed.'