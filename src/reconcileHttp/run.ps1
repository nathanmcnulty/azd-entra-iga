using namespace System.Net

param($Request, $TriggerMetadata)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function ConvertFrom-IgaRequestBody {
    param(
        [AllowNull()]
        [object]$Body
    )

    if ($null -eq $Body) {
        return $null
    }

    if ($Body -is [string]) {
        if ([string]::IsNullOrWhiteSpace($Body)) {
            return $null
        }

        return $Body | ConvertFrom-Json -Depth 20
    }

    if ($Body -is [byte[]]) {
        $text = [System.Text.Encoding]::UTF8.GetString($Body)
        if ([string]::IsNullOrWhiteSpace($text)) {
            return $null
        }

        return $text | ConvertFrom-Json -Depth 20
    }

    if ($Body -is [System.IO.Stream]) {
        if ($Body.CanSeek) {
            $Body.Position = 0
        }

        $reader = [System.IO.StreamReader]::new($Body, [System.Text.Encoding]::UTF8, $true, 1024, $true)
        try {
            $text = $reader.ReadToEnd()
        }
        finally {
            $reader.Dispose()
            if ($Body.CanSeek) {
                $Body.Position = 0
            }
        }

        if ([string]::IsNullOrWhiteSpace($text)) {
            return $null
        }

        return $text | ConvertFrom-Json -Depth 20
    }

    if ($Body.PSObject.Properties.Name -contains 'planOnly' -or $Body.PSObject.Properties.Name -contains 'solutionIds' -or $Body.PSObject.Properties.Name -contains 'executionMode') {
        return $Body
    }

    $json = $Body | ConvertTo-Json -Depth 20 -Compress
    if ([string]::IsNullOrWhiteSpace($json) -or $json -eq 'null') {
        return $null
    }

    $json | ConvertFrom-Json -Depth 20
}

try {
    $moduleRoot = Join-Path (Split-Path $PSScriptRoot -Parent) 'modules'
    $modulePath = Join-Path (Join-Path $moduleRoot 'IgaCore') 'IgaCore.psm1'
    Import-Module $modulePath -Force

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
    $errorBody = @{
        error = 'reconciliation_failed'
        errorId = $errorId
        message = 'The reconciliation request failed. Review Function logs using the errorId.'
    } | ConvertTo-Json -Depth 20

    Write-Error "Reconciliation errorId=$errorId`: $($_.Exception.ToString())" -ErrorAction Continue

    Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
        StatusCode = [HttpStatusCode]::InternalServerError
        Headers = @{
            'Content-Type' = 'application/json'
        }
        Body = $errorBody
    })
}
