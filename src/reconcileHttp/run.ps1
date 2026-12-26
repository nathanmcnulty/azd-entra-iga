using namespace System.Net

param($Request, $TriggerMetadata)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-IgaRequestField {
    param([Parameter(Mandatory)][object]$Payload, [Parameter(Mandatory)][string]$Name)

    $found = $false
    $value = $null
    $ambiguous = $false
    if ($Payload -is [System.Collections.IDictionary]) {
        foreach ($entry in $Payload.GetEnumerator()) {
            if (-not [string]::Equals([string]$entry.Key, $Name, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            if ($found) { $ambiguous = $true; break }
            $found = $true
            $value = $entry.Value
        }
    }
    else {
        foreach ($property in $Payload.PSObject.Properties) {
            if (-not [string]::Equals($property.Name, $Name, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            if ($found) { $ambiguous = $true; break }
            $found = $true
            $value = $property.Value
        }
    }

    [pscustomobject]@{ present=$found; ambiguous=$ambiguous; value=$value }
}

try {
    $moduleRoot = Join-Path (Split-Path $PSScriptRoot -Parent) 'modules'
    $modulePath = Join-Path (Join-Path $moduleRoot 'IgaCore') 'IgaCore.psm1'
    $httpModulePath = Join-Path (Join-Path $moduleRoot 'IgaHttp') 'IgaHttp.psm1'
    Import-Module $modulePath -Force
    Import-Module $httpModulePath -Force

    try {
        $payload = $null
        # The worker's parsed body can lose duplicate field names.
        if ($Request.PSObject.Properties.Name -contains 'RawBody') {
            $payload = ConvertFrom-IgaRequestBody -Body $Request.RawBody
        }
        if ($null -eq $payload) { $payload = ConvertFrom-IgaRequestBody -Body $Request.Body }
    }
    catch {
        if ($_.Exception -isnot [System.FormatException] -or $_.Exception.Message -cne 'invalid_request_body') { throw }
        Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Headers = @{ 'Content-Type' = 'application/json' }
            Body = '{"error":"invalid_request_body"}'
        })
        return
    }

    $planOnly = $false
    $solutionIds = @()
    $executionMode = 'reconcile'
    $operatorSummary = $false
    $notificationContract = $false
    $runtimeValidationOnly = $false

    if ($null -ne $payload) {
        $requestFields = @{}
        foreach ($fieldName in @('planOnly', 'operatorSummary', 'notificationContract', 'solutionIds', 'executionMode', 'runtimeValidationOnly')) {
            $requestFields[$fieldName] = Get-IgaRequestField -Payload $payload -Name $fieldName
            if ($requestFields[$fieldName].ambiguous) {
                Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::BadRequest
                    Headers = @{ 'Content-Type' = 'application/json' }
                    Body = '{"error":"invalid_request_body"}'
                })
                return
            }
        }

        $booleanValues = @{}
        foreach ($fieldName in @('planOnly', 'operatorSummary', 'notificationContract', 'runtimeValidationOnly')) {
            if (-not $requestFields[$fieldName].present) { continue }
            $fieldValue = $requestFields[$fieldName].value
            if ($fieldValue -isnot [bool]) {
                Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::BadRequest
                    Headers = @{ 'Content-Type' = 'application/json' }
                    Body = '{"error":"invalid_boolean_request_field"}'
                })
                return
            }
            $booleanValues[$fieldName] = [bool]$fieldValue
        }
        if ($booleanValues.ContainsKey('planOnly')) { $planOnly = $booleanValues.planOnly }
        if ($booleanValues.ContainsKey('operatorSummary')) { $operatorSummary = $booleanValues.operatorSummary }
        if ($booleanValues.ContainsKey('notificationContract')) { $notificationContract = $booleanValues.notificationContract }
        if ($booleanValues.ContainsKey('runtimeValidationOnly')) { $runtimeValidationOnly = $booleanValues.runtimeValidationOnly }

        if ($requestFields.solutionIds.present) {
            $selector = $requestFields.solutionIds.value
            $invalidSelector = $selector -isnot [array] -and $selector -isnot [string]
            foreach ($id in @($selector)) {
                if ($id -isnot [string] -or [string]::IsNullOrWhiteSpace($id)) {
                    $invalidSelector = $true
                    break
                }
            }
            if ($invalidSelector) {
                Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::BadRequest
                    Headers = @{ 'Content-Type' = 'application/json' }
                    Body = '{"error":"invalid_solution_ids"}'
                })
                return
            }
            $solutionIds = @($selector)
        }

        if ($requestFields.executionMode.present) {
            $executionModeValue = $requestFields.executionMode.value
            if ($executionModeValue -isnot [string] -or $executionModeValue -notin @('reconcile', 'discovery', 'maintenance')) {
                Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::BadRequest
                    Headers = @{ 'Content-Type' = 'application/json' }
                    Body = '{"error":"invalid_execution_mode"}'
                })
                return
            }
            $executionMode = $executionModeValue
        }
    }

    if ($runtimeValidationOnly) {
        if ($env:IGA_STAGED_PILOT_MODE -ne 'true') {
            Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::Conflict
                Headers = @{ 'Content-Type' = 'application/json' }
                Body = '{"error":"runtime_validation_requires_staged_pilot"}'
            })
            return
        }
        if (@($requestFields.Keys | Where-Object { $_ -ne 'runtimeValidationOnly' -and $requestFields[$_].present }).Count -gt 0) {
            Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Headers = @{ 'Content-Type' = 'application/json' }
                Body = '{"error":"runtime_validation_requires_exclusive_request"}'
            })
            return
        }
        $body = Get-IgaRuntimeStatus | ConvertTo-Json -Depth 5
        Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::OK
            Headers = @{ 'Content-Type' = 'application/json' }
            Body = $body
        })
        return
    }

    if ($notificationContract) {
        if ($env:IGA_OPERATOR_NOTIFICATION_READ_ENABLED -ne 'true') {
            Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::NotFound
                Headers = @{ 'Content-Type' = 'application/json' }
                Body = '{"error":"operator_notification_read_disabled"}'
            })
            return
        }

        $operatorModulePath = Join-Path (Join-Path $moduleRoot 'IgaOperatorSummary') 'IgaOperatorSummary.psm1'
        Import-Module $operatorModulePath -Force
        $report = Get-IgaLatestRunReport
        if ($null -eq $report) {
            Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::NotFound
                Headers = @{ 'Content-Type' = 'application/json' }
                Body = '{"error":"operator_report_not_found"}'
            })
            return
        }
        $body = New-IgaNotificationEnvelope -Report $report -Source latest-report | ConvertTo-Json -Depth 20
        Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::OK
            Headers = @{ 'Content-Type' = 'application/json' }
            Body = $body
        })
        return
    }

    if ($env:IGA_STAGED_PILOT_MODE -eq 'true' -and -not $planOnly) {
        Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::Conflict
            Headers = @{ 'Content-Type' = 'application/json' }
            Body = '{"error":"Staged-pilot mode permits plan-only reconciliation."}'
        })
        return
    }

    try {
        $report = Invoke-IgaReconciliation -PlanOnly:$planOnly -RequestedSolutionIds $solutionIds -ExecutionMode $executionMode
    }
    catch [System.ArgumentException] {
        if ($_.Exception.ParamName -cne 'RequestedSolutionIds') { throw }
        Push-OutputBinding -Name Response -Value ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Headers = @{ 'Content-Type' = 'application/json' }
            Body = '{"error":"solution_ids_not_enabled"}'
        })
        return
    }
    if ($operatorSummary) {
        $operatorModulePath = Join-Path (Join-Path $moduleRoot 'IgaOperatorSummary') 'IgaOperatorSummary.psm1'
        Import-Module $operatorModulePath -Force
        $publicReport = New-IgaOperatorSummary -Report $report
    }
    else {
        $publicReport = $report
    }
    $body = $publicReport | ConvertTo-Json -Depth 20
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
