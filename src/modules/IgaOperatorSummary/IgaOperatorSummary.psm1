#Requires -Version 7.6
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-IgaSummaryProperty {
    param([AllowNull()][object]$InputObject, [Parameter(Mandatory)][string]$Name, $Default = $null)
    if ($null -eq $InputObject) { return $Default }
    if ($InputObject -is [System.Collections.IDictionary]) {
        $found = $false
        $value = $null
        foreach ($entry in $InputObject.GetEnumerator()) {
            if (-not [string]::Equals([string]$entry.Key, $Name, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            if ($found) { return $Default }
            $found = $true
            $value = $entry.Value
        }
        if ($found) { return $value }
        return $Default
    }
    $found = $false
    $value = $null
    foreach ($property in $InputObject.PSObject.Properties) {
        if (-not [string]::Equals($property.Name, $Name, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        if ($found) { return $Default }
        $found = $true
        $value = $property.Value
    }
    if ($found) { return $value }
    $Default
}

function ConvertTo-IgaSummaryArray {
    param([AllowNull()][object]$Value)
    if ($null -eq $Value) { return ,([object[]]::new(0)) }
    ,([object[]]@($Value | ForEach-Object { $_ }))
}

function ConvertTo-IgaBoundedCount {
    param([AllowNull()][object]$Value, [long]$Default = 0)
    $parsed = 0L
    if ($null -eq $Value -or -not [long]::TryParse([string]$Value, [ref]$parsed)) { return $Default }
    [long][math]::Min(1000000L, [math]::Max(0L, $parsed))
}

function ConvertTo-IgaSafeBoolean {
    param([AllowNull()][object]$Value, [bool]$Default = $false)
    if ($Value -is [bool]) { return [bool]$Value }
    $parsed = $false
    if ($Value -is [string] -and [bool]::TryParse($Value, [ref]$parsed)) { return $parsed }
    $Default
}

function ConvertTo-IgaSafeTimestamp {
    param([AllowNull()][object]$Value)
    $parsed = [datetimeoffset]::MinValue
    if ($null -eq $Value -or -not [datetimeoffset]::TryParse([string]$Value, [ref]$parsed)) { return $null }
    $parsed.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
}

function ConvertTo-IgaPublicCode {
    param([AllowNull()][string]$Code, [ValidateSet('warning', 'error')][string]$Kind)
    $warningCodes = @('bootstrap-identity-unresolved', 'bridge-device-missing', 'bridge-source-unavailable', 'graph-retry', 'large-membership-change', 'pim-for-groups-failed', 'pim-for-groups-skipped', 'policy-name-collision', 'reconciliation-lock-held')
    $errorCodes = @('group-ownership-conflict', 'impact-gate-blocked', 'reconciliation-failed', 'reconciliation-lease-lost', 'solution-reconciliation-failed')
    $allowlist = if ($Kind -eq 'warning') { $warningCodes } else { $errorCodes }
    if ($allowlist -ccontains $Code) { return $Code }
    "unclassified-$Kind"
}

function ConvertTo-IgaMembershipGroups {
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Counts,
        [Parameter(Mandatory)][string[]]$ActionOrder
    )
    $groups = @($ActionOrder | Where-Object { $Counts.Contains($_) -and [long]$Counts[$_] -gt 0 } | ForEach-Object {
        [ordered]@{ action = $_; count = [long]$Counts[$_] }
    })
    if ($groups.Count -eq 0) { return ,([object[]]::new(0)) }
    ,([object[]]$groups)
}

function New-IgaOperatorSummary {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Report,
        [ValidateRange(1, 64)][int]$MaxWarningCodes = 32
    )

    $warnings = ConvertTo-IgaSummaryArray (Get-IgaSummaryProperty $Report 'warnings' @())
    $errors = ConvertTo-IgaSummaryArray (Get-IgaSummaryProperty $Report 'errors' @())
    $operations = ConvertTo-IgaSummaryArray (Get-IgaSummaryProperty $Report 'operations' @())
    $solutions = ConvertTo-IgaSummaryArray (Get-IgaSummaryProperty $Report 'solutions' @())
    $lifecycle = Get-IgaSummaryProperty $Report 'lifecycle' ([ordered]@{})
    $impact = Get-IgaSummaryProperty $Report 'impact' ([ordered]@{})
    $planOnly = ConvertTo-IgaSafeBoolean (Get-IgaSummaryProperty $Report 'planOnly' $false)

    $statusValue = [string](Get-IgaSummaryProperty $Report 'status' '')
    $status = if ($statusValue -in @('running', 'succeeded', 'partial-failure', 'failed', 'skipped-concurrent-run', 'blocked-impact')) { $statusValue } else { 'unknown' }
    $modeValue = [string](Get-IgaSummaryProperty $Report 'executionMode' '')
    $executionMode = if ($modeValue -in @('reconcile', 'discovery', 'maintenance')) { $modeValue } else { 'unknown' }

    $warningCodes = @($warnings | ForEach-Object { ConvertTo-IgaPublicCode -Code ([string](Get-IgaSummaryProperty $_ 'code' '')) -Kind warning } | Select-Object -Unique -First $MaxWarningCodes)
    $errorCodes = @($errors | ForEach-Object { ConvertTo-IgaPublicCode -Code ([string](Get-IgaSummaryProperty $_ 'code' '')) -Kind error } | Select-Object -Unique -First $MaxWarningCodes)
    $membershipActions = @('add-bootstrap-group-member', 'add-access-package-assignment', 'remove-access-package-assignment')
    $membershipCounts = [ordered]@{
        planned = [ordered]@{}
        attempted = [ordered]@{}
        'provider-acknowledged' = [ordered]@{}
        unknown = [ordered]@{}
    }
    foreach ($operation in $operations) {
        $action = [string](Get-IgaSummaryProperty $operation 'action' '')
        if ($membershipActions -notcontains $action) { continue }
        $operationOutcome = [string](Get-IgaSummaryProperty $operation 'outcome' '')
        $normalizedOutcome = if ($operationOutcome -in @('planned', 'attempted', 'provider-acknowledged')) { $operationOutcome } elseif ($planOnly -and [string]::IsNullOrWhiteSpace($operationOutcome)) { 'planned' } else { 'unknown' }
        $bucket = $membershipCounts[$normalizedOutcome]
        if (-not $bucket.Contains($action)) { $bucket[$action] = 0L }
        $bucket[$action] = [long]$bucket[$action] + 1L
    }

    $plannedChanges = ConvertTo-IgaMembershipGroups -Counts $membershipCounts.planned -ActionOrder $membershipActions
    $attemptedChanges = ConvertTo-IgaMembershipGroups -Counts $membershipCounts.attempted -ActionOrder $membershipActions
    $acknowledgedChanges = ConvertTo-IgaMembershipGroups -Counts $membershipCounts['provider-acknowledged'] -ActionOrder $membershipActions
    $unknownChanges = ConvertTo-IgaMembershipGroups -Counts $membershipCounts.unknown -ActionOrder $membershipActions
    $outcome = if ($unknownChanges.Count -gt 0) { 'unknown' } elseif ($attemptedChanges.Count -gt 0) { 'attempted' } elseif ($acknowledgedChanges.Count -gt 0) { 'provider-acknowledged' } elseif ($plannedChanges.Count -gt 0) { 'planned' } else { 'no-membership-changes' }
    $pendingApproval = ConvertTo-IgaSummaryArray (Get-IgaSummaryProperty $lifecycle 'pendingApproval' @())

    [ordered]@{
        schemaVersion = 2
        eventName = 'IgaOperatorSummary'
        status = $status
        executionMode = $executionMode
        planOnly = $planOnly
        outcome = $outcome
        completedAt = ConvertTo-IgaSafeTimestamp (Get-IgaSummaryProperty $Report 'completedAt')
        durationMs = ConvertTo-IgaBoundedCount (Get-IgaSummaryProperty $Report 'durationMs' 0)
        solutionCount = [long]$solutions.Count
        operationCount = [long]$operations.Count
        warningCount = [long]$warnings.Count
        errorCount = [long]$errors.Count
        warningCodes = [object[]]$warningCodes
        errorCodes = [object[]]$errorCodes
        planWarnings = if ($planOnly) { [object[]]$warningCodes } else { [object[]]::new(0) }
        plannedChanges = $plannedChanges
        attemptedChanges = $attemptedChanges
        providerAcknowledgedChanges = $acknowledgedChanges
        unknownChanges = $unknownChanges
        pendingApprovalCount = [long]$pendingApproval.Count
        leaseConflict = $status -eq 'skipped-concurrent-run'
        impactBlocked = ConvertTo-IgaSafeBoolean (Get-IgaSummaryProperty $impact 'blocked' $false)
        projectedMutationCount = ConvertTo-IgaBoundedCount (Get-IgaSummaryProperty $impact 'mutationCount' 0)
    }
}

function New-IgaNotificationEnvelope {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Report,
        [ValidateSet('reconciliation', 'latest-report', 'timer')][string]$Source = 'reconciliation'
    )

    $summary = New-IgaOperatorSummary -Report $Report
    $eventType = if ($summary.leaseConflict) { 'lease-conflict' } elseif ($summary.pendingApprovalCount -gt 0) { 'pending-approval' } elseif ($summary.status -in @('failed', 'partial-failure', 'blocked-impact', 'unknown')) { 'failure' } else { 'status' }
    [ordered]@{
        schemaVersion = 2
        eventName = 'IgaOperatorNotification'
        eventType = $eventType
        source = $Source
        summary = $summary
    }
}

Export-ModuleMember -Function New-IgaOperatorSummary, New-IgaNotificationEnvelope
