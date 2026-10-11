using namespace System.Net

param($Request, $TriggerMetadata)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

try {
    $moduleRoot = Join-Path (Split-Path $PSScriptRoot -Parent) 'modules'
    $modulePath = Join-Path (Join-Path $moduleRoot 'IgaCore') 'IgaCore.psm1'
    $httpModulePath = Join-Path (Join-Path $moduleRoot 'IgaHttp') 'IgaHttp.psm1'
    Import-Module $modulePath -Force
    Import-Module $httpModulePath -Force

    $payload = ConvertFrom-IgaRequestBody -Body $Request.Body
    if ($null -eq $payload -and $Request.PSObject.Properties.Name -contains 'RawBody') {
        $payload = ConvertFrom-IgaRequestBody -Body $Request.RawBody
    }

    $planOnly = $false
    $solutionIds = @()
    $executionMode = 'reconcile'

    if ($null -ne $payload) {
        if ($null -ne $payload.PSObject.Properties['planOnly']) {
            $planOnly = [bool]$payload.planOnly
        }

        if ($null -ne $payload.PSObject.Properties['solutionIds'] -and $null -ne $payload.solutionIds) {
            $solutionIds = @($payload.solutionIds)
        }

        if ($null -ne $payload.PSObject.Properties['executionMode'] -and -not [string]::IsNullOrWhiteSpace([string]$payload.executionMode)) {
            $executionMode = [string]$payload.executionMode
        }
    }

    if ($env:IGA_STAGED_PILOT_MODE -eq 'true' -and -not $planOnly) {
        Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::Conflict
            Headers = @{ 'Content-Type' = 'application/json' }
            Body = '{"error":"Staged-pilot mode permits plan-only reconciliation."}'
        })
        return
    }

    $report = Invoke-IgaReconciliation -PlanOnly:$planOnly -RequestedSolutionIds $solutionIds -ExecutionMode $executionMode
    $body = $report | ConvertTo-Json -Depth 20
    $statusCode = if ($report.status -eq 'partial-failure') { [HttpStatusCode]::MultiStatus } else { [HttpStatusCode]::OK }

    Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
        StatusCode = $statusCode
        Headers = @{
            'Content-Type' = 'application/json'
        }
        Body = $body
    })
}
catch {
    $errorId = [guid]::NewGuid().ToString('N')
    # Keep the failure response available even if module import itself failed.
    $errorBody = [ordered]@{
        error = 'reconciliation_failed'
        errorId = $errorId
        message = 'The reconciliation request failed. Review Function logs using the errorId.'
    } | ConvertTo-Json -Depth 20

    Write-Error "reconciliation_failed errorId=$errorId" -ErrorAction Continue

    Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
        StatusCode = [HttpStatusCode]::InternalServerError
        Headers = @{
            'Content-Type' = 'application/json'
        }
        Body = $errorBody
    })
}
