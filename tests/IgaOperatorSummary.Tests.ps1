#Requires -Version 7.6
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

class HttpResponseContext {
    [System.Net.HttpStatusCode]$StatusCode
    [hashtable]$Headers
    [string]$Body
}

$root = Split-Path $PSScriptRoot -Parent
$core = Import-Module (Join-Path $root 'src/modules/IgaCore/IgaCore.psm1') -Force -PassThru
Import-Module (Join-Path $root 'src/modules/IgaOperatorSummary/IgaOperatorSummary.psm1') -Force
Import-Module (Join-Path $root 'src/modules/IgaHttp/IgaHttp.psm1') -Force
$script:checks = 0
function Assert-Iga { param([bool]$Condition, [string]$Name) $script:checks++; if (-not $Condition) { throw "Operator summary assertion failed: $Name" } }

$report = & $core {
    New-IgaReport -PlanOnly $false -Foundation ([pscustomobject]@{ namePrefix='test'; catalogDisplayName='Test' }) -Solutions @() -ExecutionMode reconcile
}
$report.status = 'partial-failure'
$report.completedAt = '2026-10-13T22:00:00Z'
$report.durationMs = 25
$report.lifecycle.pendingApproval.Add([pscustomobject]@{ approvalToken='PRIVATE_APPROVAL' })
$report.impact.blocked = $true
$report.operations.Add([pscustomobject]@{ action='add-access-package-assignment'; target='PRIVATE_TARGET'; details='PRIVATE_MEMBER'; outcome='provider-acknowledged' })
$report.operations.Add([pscustomobject]@{ action='remove-access-package-assignment'; target='PRIVATE_TARGET'; details='PRIVATE_MEMBER'; outcome='attempted' })
$report.warnings.Add([pscustomobject]@{ code='large-membership-change'; message='PRIVATE_WARNING' })
$report.errors.Add([pscustomobject]@{ code='solution-reconciliation-failed'; message='PRIVATE_ERROR' })
$summary = New-IgaOperatorSummary -Report $report
$summaryJson = $summary | ConvertTo-Json -Depth 20 -Compress
Assert-Iga ($summary.status -eq 'partial-failure' -and $summary.executionMode -eq 'reconcile') 'actual Core dictionary fields'
Assert-Iga ($summary.pendingApprovalCount -eq 1 -and $summary.impactBlocked) 'actual lifecycle and impact dictionaries'
Assert-Iga ($summary.providerAcknowledgedChanges.Count -eq 1 -and $summary.attemptedChanges.Count -eq 1) 'mixed outcome accounting'
Assert-Iga ($summary.outcome -eq 'attempted') 'mixed outcome is conservative'
Assert-Iga ($summary.completedAt -eq '2026-10-13T22:00:00.000Z' -and $summary.durationMs -eq 25) 'canonical time and duration'
Assert-Iga ($summaryJson -notmatch 'PRIVATE_|approvalToken|target|details|message') 'private fields excluded'
Assert-Iga ($report.lifecycle.pendingApproval[0].approvalToken -eq 'PRIVATE_APPROVAL') 'projection preserves authoritative approval evidence'

$genericLifecycle = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
$genericLifecycle.Add('PendingApproval', [object[]]@([pscustomobject]@{ approvalToken='PRIVATE_GENERIC_APPROVAL' }))
$genericImpact = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
$genericImpact.Add('Blocked', $true)
$genericImpact.Add('MutationCount', 3)
$genericOperation = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
$genericOperation.Add('Action', 'add-access-package-assignment')
$genericOperation.Add('Outcome', 'attempted')
$genericOperation.Add('Target', 'PRIVATE_GENERIC_TARGET')
$genericReport = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
$genericReport.Add('Status', 'partial-failure')
$genericReport.Add('ExecutionMode', 'reconcile')
$genericReport.Add('PlanOnly', $false)
$genericReport.Add('CompletedAt', '2026-10-13T22:00:00Z')
$genericReport.Add('DurationMs', 9)
$genericReport.Add('Solutions', [object[]]@())
$genericReport.Add('Operations', [object[]]@($genericOperation))
$genericReport.Add('Warnings', [object[]]@())
$genericReport.Add('Errors', [object[]]@())
$genericReport.Add('Lifecycle', $genericLifecycle)
$genericReport.Add('Impact', $genericImpact)
$genericSummary = New-IgaOperatorSummary -Report $genericReport
$genericSummaryJson = $genericSummary | ConvertTo-Json -Depth 20 -Compress
Assert-Iga ($genericSummary.status -eq 'partial-failure' -and $genericSummary.executionMode -eq 'reconcile' -and $genericSummary.outcome -eq 'attempted') 'generic report top-level fields and outcome preserved'
Assert-Iga ($genericSummary.pendingApprovalCount -eq 1 -and $genericSummary.impactBlocked -and $genericSummary.projectedMutationCount -eq 3) 'generic report nested lifecycle and impact preserved'
Assert-Iga ($genericSummary.attemptedChanges[0].count -eq 1 -and $genericSummaryJson -notmatch 'PRIVATE_GENERIC|approvalToken|target') 'generic report projection remains bounded and private'

$failedReport = & $core {
    $r = New-IgaReport -PlanOnly $false -Foundation ([pscustomobject]@{ namePrefix='test'; catalogDisplayName='Test'; maxMutationsPerRun=0; maxMutationsPerTarget=0 }) -Solutions @() -ExecutionMode reconcile
    $script:IgaContext = [ordered]@{ planOnly=$false; report=$r; foundation=[pscustomobject]@{ maxMutationsPerRun=0; maxMutationsPerTarget=0 }; pendingMutationApprovals=0 }
    function Get-IgaGraphCollection { param($Uri) @() }
    function Invoke-IgaGraphRequest { param($Method,$Uri,$Body) throw 'PRIVATE_PROVIDER_FAILURE' }
    try { Ensure-IgaGroupMembers -Group ([pscustomobject]@{ id='group'; displayName='PRIVATE_GROUP' }) -MemberObjectIds @('PRIVATE_MEMBER') } catch {}
    $r
}
$failedSummary = New-IgaOperatorSummary -Report $failedReport
Assert-Iga ($failedReport.operations[0].outcome -eq 'attempted') 'failed actual write remains attempted'
Assert-Iga ($failedSummary.attemptedChanges.Count -eq 1 -and $failedSummary.providerAcknowledgedChanges.Count -eq 0) 'failed write not acknowledged'

$successReport = & $core {
    $r = New-IgaReport -PlanOnly $false -Foundation ([pscustomobject]@{ namePrefix='test'; catalogDisplayName='Test'; maxMutationsPerRun=0; maxMutationsPerTarget=0 }) -Solutions @() -ExecutionMode reconcile
    $script:IgaContext = [ordered]@{ planOnly=$false; report=$r; foundation=[pscustomobject]@{ maxMutationsPerRun=0; maxMutationsPerTarget=0 }; pendingMutationApprovals=0 }
    function Get-IgaGraphCollection { param($Uri) @() }
    function Invoke-IgaGraphRequest { param($Method,$Uri,$Body) [pscustomobject]@{ accepted=$true } }
    Ensure-IgaGroupMembers -Group ([pscustomobject]@{ id='group'; displayName='PRIVATE_GROUP' }) -MemberObjectIds @('PRIVATE_MEMBER')
    $r
}
$successSummary = New-IgaOperatorSummary -Report $successReport
Assert-Iga ($successReport.operations[0].outcome -eq 'provider-acknowledged') 'returned provider call acknowledged'
Assert-Iga ($successSummary.outcome -eq 'provider-acknowledged') 'summary states provider acknowledgment only'
& $core { param($r) $r.status='succeeded'; Complete-IgaReportHealth -Report $r } $successReport
& $core { param($r) $r.status='partial-failure'; Complete-IgaReportHealth -Report $r } $failedReport
Assert-Iga ($successReport.health.providerAcknowledgedMembershipChangeCount -eq 1 -and $successReport.health.attemptedMembershipChangeCount -eq 0) 'health records provider acknowledgment'
Assert-Iga ($failedReport.health.attemptedMembershipChangeCount -eq 1 -and $failedReport.health.providerAcknowledgedMembershipChangeCount -eq 0) 'health records attempted failure'

$wire = $report | ConvertTo-Json -Depth 30 | ConvertFrom-Json
$wire.status = 'PRIVATE_STATUS'; $wire.executionMode = 'PRIVATE_MODE'; $wire.completedAt = 'PRIVATE_CLOCK'; $wire.durationMs = -999
$wire.impact.blocked = 'PRIVATE_BOOLEAN'; $wire.impact.mutationCount = '999999999999999999999'
$malformed = New-IgaOperatorSummary -Report $wire
$malformedJson = $malformed | ConvertTo-Json -Depth 20 -Compress
Assert-Iga ($malformed.status -eq 'unknown' -and $malformed.executionMode -eq 'unknown') 'finite status and mode'
Assert-Iga ($null -eq $malformed.completedAt -and $malformed.durationMs -eq 0) 'invalid time and negative count fail closed'
Assert-Iga (-not $malformed.impactBlocked -and $malformed.projectedMutationCount -eq 0) 'invalid boolean and oversized integer fail closed'
Assert-Iga ($malformedJson -notmatch 'PRIVATE_STATUS|PRIVATE_MODE|PRIVATE_CLOCK|PRIVATE_BOOLEAN') 'metadata canaries excluded'

$legacy = [ordered]@{ status='succeeded'; executionMode='maintenance'; planOnly=$false; completedAt='2026-10-13T22:00:00Z'; durationMs=1; solutions=@(); operations=@([ordered]@{action='add-bootstrap-group-member';target='PRIVATE';details='PRIVATE'}); warnings=@(); errors=@(); lifecycle=[ordered]@{pendingApproval=@()}; impact=[ordered]@{blocked=$false;mutationCount=1} }
$legacySummary = New-IgaOperatorSummary -Report $legacy
Assert-Iga ($legacySummary.outcome -eq 'unknown' -and $legacySummary.unknownChanges.Count -eq 1) 'legacy apply operation is unknown'
$legacy.planOnly = $true
Assert-Iga ((New-IgaOperatorSummary -Report $legacy).plannedChanges.Count -eq 1) 'legacy plan operation remains planned'

foreach ($attemptedIndex in @(0, 5000, 10000)) {
    $manyOperations = [System.Collections.Generic.List[object]]::new()
    for ($i = 0; $i -lt 10001; $i++) {
        $outcome = if ($i -eq $attemptedIndex) { 'attempted' } else { 'provider-acknowledged' }
        $manyOperations.Add([pscustomobject]@{ action='add-bootstrap-group-member'; outcome=$outcome; target="PRIVATE_$i" })
    }
    $many = [ordered]@{ status='partial-failure'; executionMode='reconcile'; planOnly=$false; completedAt='2026-10-13T22:00:00Z'; durationMs=1; solutions=@(); operations=$manyOperations; warnings=@(); errors=@(); lifecycle=[ordered]@{pendingApproval=@()}; impact=[ordered]@{blocked=$false;mutationCount=10001} }
    $manySummary = New-IgaOperatorSummary -Report $many
    Assert-Iga ($manySummary.outcome -eq 'attempted') "attempted operation at index $attemptedIndex controls outcome"
    Assert-Iga ($manySummary.attemptedChanges[0].count -eq 1 -and $manySummary.providerAcknowledgedChanges[0].count -eq 10000) "all operations aggregated at index $attemptedIndex"
}
$manyOperations[10000].outcome = 'PRIVATE_OUTCOME'
$unknownTail = New-IgaOperatorSummary -Report $many
Assert-Iga ($unknownTail.outcome -eq 'unknown' -and $unknownTail.unknownChanges[0].count -eq 1) 'unknown tail forces unknown outcome'

$global:operatorReadContainer = $null; $global:operatorReadBlobs = [System.Collections.Generic.List[string]]::new(); $global:operatorWriteCalls = 0
$persisted = & $core {
    Set-Item Function:Get-IgaFoundationConfig { [pscustomobject]@{ reportsContainerName='restricted-reports' } }
    Set-Item Function:Read-IgaPersistedJson { param($ContainerName,$BlobName) $global:operatorReadContainer=$ContainerName; $global:operatorReadBlobs.Add($BlobName); [pscustomobject]@{ reportSchemaVersion=1; reportId='11111111-1111-1111-1111-111111111111'; persistedRunPath='runs/20261013T220000000Z-11111111-1111-1111-1111-111111111111.json'; persistenceMode='filesystem'; status='succeeded'; executionMode='reconcile'; completedAt='2026-10-13T22:00:00Z'; solutions=@(); operations=@(); warnings=@(); errors=@(); lifecycle=[ordered]@{pendingApproval=@()}; impact=[ordered]@{blocked=$false;mutationCount=0} } }
    Set-Item Function:Write-IgaPersistedJson { $global:operatorWriteCalls++ }
    Get-IgaLatestRunReport
}
Assert-Iga ($persisted.status -eq 'succeeded' -and $global:operatorReadContainer -eq 'restricted-reports') 'restricted reports container read'
Assert-Iga (($global:operatorReadBlobs -join '|') -eq 'latest.json|runs/20261013T220000000Z-11111111-1111-1111-1111-111111111111.json') 'latest pointer bound to exact run report'
Assert-Iga ($global:operatorWriteCalls -eq 0) 'latest report read performs no write'
$global:operatorInvalidReads = 0
$invalidBindingRejected = $false
try {
    & $core {
        Set-Item Function:Get-IgaFoundationConfig { [pscustomobject]@{ reportsContainerName='restricted-reports' } }
        Set-Item Function:Read-IgaPersistedJson { param($ContainerName,$BlobName) $global:operatorInvalidReads++; [pscustomobject]@{ reportSchemaVersion=1; reportId='11111111-1111-1111-1111-111111111111'; persistedRunPath='../PRIVATE.json'; persistenceMode='filesystem'; status='succeeded'; executionMode='reconcile'; completedAt='2026-10-13T22:00:00Z'; solutions=@(); operations=@(); warnings=@(); errors=@(); lifecycle=[ordered]@{}; impact=[ordered]@{} } }
        Get-IgaLatestRunReport
    } | Out-Null
}
catch { $invalidBindingRejected = $true }
Assert-Iga ($invalidBindingRejected -and $global:operatorInvalidReads -eq 1) 'invalid bound path rejected before second read'
$global:operatorInvalidReads = 0
$mismatchedIdRejected = $false
try {
    & $core {
        Set-Item Function:Get-IgaFoundationConfig { [pscustomobject]@{ reportsContainerName='restricted-reports' } }
        Set-Item Function:Read-IgaPersistedJson { param($ContainerName,$BlobName) $global:operatorInvalidReads++; [pscustomobject]@{ reportSchemaVersion=1; reportId='11111111-1111-1111-1111-111111111111'; persistedRunPath='runs/20261013T220000000Z-22222222-2222-2222-2222-222222222222.json'; persistenceMode='filesystem'; status='succeeded'; executionMode='reconcile'; completedAt='2026-10-13T22:00:00Z'; solutions=@(); operations=@(); warnings=@(); errors=@(); lifecycle=[ordered]@{}; impact=[ordered]@{} } }
        Get-IgaLatestRunReport
    } | Out-Null
}
catch { $mismatchedIdRejected = $true }
Assert-Iga ($mismatchedIdRejected -and $global:operatorInvalidReads -eq 1) 'reader rejects valid-shaped path bound to another report ID'

$global:operatorGenericReads = 0
$genericPersisted = & $core {
    Set-Item Function:Get-IgaFoundationConfig { [pscustomobject]@{ reportsContainerName='restricted-reports' } }
    Set-Item Function:Get-IgaPersistenceMode { 'filesystem' }
    Set-Item Function:Read-IgaPersistedJson {
        param($ContainerName,$BlobName)
        $global:operatorGenericReads++
        $result = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
        $result.Add('ReportSchemaVersion', 1)
        $result.Add('ReportId', '11111111-1111-1111-1111-111111111111')
        $result.Add('PersistedRunPath', 'runs/20261013T220000000Z-11111111-1111-1111-1111-111111111111.json')
        $result.Add('PersistenceMode', 'filesystem')
        $result.Add('Status', 'succeeded')
        $result.Add('ExecutionMode', 'reconcile')
        $result.Add('CompletedAt', '2026-10-13T22:00:00Z')
        $result.Add('Solutions', [object[]]@())
        $result.Add('Operations', [object[]]@())
        $result.Add('Warnings', [object[]]@())
        $result.Add('Errors', [object[]]@())
        $result.Add('Lifecycle', [System.Collections.Generic.Dictionary[string,object]]::new())
        $result.Add('Impact', [System.Collections.Generic.Dictionary[string,object]]::new())
        $result
    }
    Get-IgaLatestRunReport
}
Assert-Iga ($global:operatorGenericReads -eq 2) 'generic persisted report follows bound two-read path'
Assert-Iga ($genericPersisted['Status'] -eq 'succeeded') 'generic persisted report is returned after provenance validation'

$global:operatorPersistenceRoot = Join-Path ([System.IO.Path]::GetTempPath()) "iga-operator-$([guid]::NewGuid().ToString('N'))"
try {
    $persistenceCore = Import-Module (Join-Path $root 'src/modules/IgaCore/IgaCore.psm1') -Force -PassThru
    $persistenceResult = & $persistenceCore {
        Set-Item Function:Get-Date { [datetime]'2026-10-13T22:00:00.123Z' }
        Set-Item Function:Get-IgaLocalPersistencePath {
            param($ContainerName,$BlobName)
            $path = Join-Path $global:operatorPersistenceRoot $ContainerName
            foreach ($segment in $BlobName.Split('/', [System.StringSplitOptions]::RemoveEmptyEntries)) { $path = Join-Path $path $segment }
            $path
        }
        Set-Item Function:Assert-IgaReconciliationLock { param([switch]$RequireLock) }
        $script:IgaContext = [ordered]@{ foundation=[pscustomobject]@{ stateContainerName='state'; reportsContainerName='reports'; retirementGraceDays=14 } }
        $one = [ordered]@{ reportId='11111111-1111-1111-1111-111111111111'; lifecycle=[ordered]@{pendingApproval=@()}; marker='one' }
        $two = [ordered]@{ reportId='22222222-2222-2222-2222-222222222222'; lifecycle=[ordered]@{pendingApproval=@()}; marker='two' }
        Save-IgaRunReport -Report $one
        Save-IgaRunReport -Report $two
        $onePath = Get-IgaLocalPersistencePath -ContainerName reports -BlobName $one.persistedRunPath
        $twoPath = Get-IgaLocalPersistencePath -ContainerName reports -BlobName $two.persistedRunPath
        $latestPath = Get-IgaLocalPersistencePath -ContainerName reports -BlobName latest.json
        $oneBefore = [System.IO.File]::ReadAllBytes($onePath)
        $latestBefore = [System.IO.File]::ReadAllBytes($latestPath)
        $collision = $false
        try { Save-IgaRunReport -Report $one } catch { $collision = $true }
        [pscustomobject]@{
            onePath=$one.persistedRunPath
            twoPath=$two.persistedRunPath
            pathsDiffer=$one.persistedRunPath -cne $two.persistedRunPath
            collision=$collision
            onePreserved=([System.Convert]::ToHexString($oneBefore) -ceq [System.Convert]::ToHexString([System.IO.File]::ReadAllBytes($onePath)))
            latestNotAdvanced=([System.Convert]::ToHexString($latestBefore) -ceq [System.Convert]::ToHexString([System.IO.File]::ReadAllBytes($latestPath)))
        }
    }
    Assert-Iga ($persistenceResult.pathsDiffer -and $persistenceResult.onePath -match '11111111-1111-1111-1111-111111111111' -and $persistenceResult.twoPath -match '22222222-2222-2222-2222-222222222222') 'fixed clock reports use distinct ID-bound paths'
    Assert-Iga ($persistenceResult.collision -and $persistenceResult.onePreserved -and $persistenceResult.latestNotAdvanced) 'historical collision fails closed without overwrite or latest advancement'
}
finally {
    $resolvedPersistenceRoot = [System.IO.Path]::GetFullPath($global:operatorPersistenceRoot)
    $resolvedTempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
    if ($resolvedPersistenceRoot.StartsWith($resolvedTempRoot, [System.StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $resolvedPersistenceRoot)) { Remove-Item -LiteralPath $resolvedPersistenceRoot -Recurse -Force }
    Remove-Variable -Name operatorPersistenceRoot -Scope Global -ErrorAction SilentlyContinue
}

$originalBlobUri = $env:AzureWebJobsStorage__blobServiceUri
try {
    $env:AzureWebJobsStorage__blobServiceUri = 'https://storage.invalid/'
    $global:operatorBlobHeaders = $null
    $blobCore = Import-Module (Join-Path $root 'src/modules/IgaCore/IgaCore.psm1') -Force -PassThru
    & $blobCore {
        Set-Item Function:Get-IgaStorageAccessToken { 'PRIVATE_FAKE_TOKEN' }
        Set-Item Function:Invoke-WebRequest { param($Method,$Uri,$Headers,$Body,$ContentType,$TimeoutSec) $global:operatorBlobHeaders=$Headers; [pscustomobject]@{ StatusCode=201 } }
        $script:IgaContext = [ordered]@{ foundation=[pscustomobject]@{ stateContainerName='state' } }
        Invoke-IgaStorageRequest -Method PUT -ContainerName reports -BlobName 'runs/test.json' -Body '{}' -CreateOnly | Out-Null
    }
    Assert-Iga ($global:operatorBlobHeaders['If-None-Match'] -ceq '*') 'blob create-only write uses If-None-Match wildcard'
}
finally {
    $env:AzureWebJobsStorage__blobServiceUri = $originalBlobUri
    Remove-Variable -Name operatorBlobHeaders -Scope Global -ErrorAction SilentlyContinue
}

$originalRead = $env:IGA_OPERATOR_NOTIFICATION_READ_ENABLED
$originalPilot = $env:IGA_STAGED_PILOT_MODE
try {
    $env:IGA_STAGED_PILOT_MODE = 'false'
    $env:IGA_OPERATOR_NOTIFICATION_READ_ENABLED = 'true'
    $invalidValues = @('"false"', '0', 'null', '[]', '{}')
    foreach ($fieldName in @('planOnly', 'operatorSummary', 'notificationContract')) {
        foreach ($invalidValue in $invalidValues) {
            $global:operatorResponse = $null; $global:operatorReconcileCalls = 0; $global:operatorReadCalls = 0
            $body = if ($fieldName -eq 'notificationContract') { "{`"notificationContract`":$invalidValue}" } else { "{`"$fieldName`":$invalidValue,`"notificationContract`":false}" }
            & {
                function Import-Module { param($Name,[switch]$Force) }
                function ConvertFrom-IgaRequestBody { param($Body) IgaHttp\ConvertFrom-IgaRequestBody -Body $Body }
                function Invoke-IgaReconciliation { $global:operatorReconcileCalls++; $report }
                function Get-IgaLatestRunReport { $global:operatorReadCalls++; $report }
                function Push-OutputBinding { param($Name,$Value) $global:operatorResponse=$Value }
                & (Join-Path $root 'src/reconcileHttp/run.ps1') -Request ([pscustomobject]@{ Body=$body }) -TriggerMetadata @{}
            }
            Assert-Iga ([int]$global:operatorResponse.StatusCode -eq 400) "$fieldName rejects JSON $invalidValue"
            Assert-Iga ($global:operatorResponse.Body -ceq '{"error":"invalid_boolean_request_field"}') "$fieldName fixed error for JSON $invalidValue"
            Assert-Iga ($global:operatorReconcileCalls -eq 0 -and $global:operatorReadCalls -eq 0) "$fieldName JSON $invalidValue has zero effects"
        }
    }
    foreach ($body in @('{"notificationContract":true,"planOnly":"false"}', '{"operatorSummary":true,"notificationContract":false,"planOnly":[]}', '{"planOnly":true,"operatorSummary":{}}')) {
        $global:operatorResponse = $null; $global:operatorReconcileCalls = 0; $global:operatorReadCalls = 0
        & {
            function Import-Module { param($Name,[switch]$Force) }
            function ConvertFrom-IgaRequestBody { param($Body) IgaHttp\ConvertFrom-IgaRequestBody -Body $Body }
            function Invoke-IgaReconciliation { $global:operatorReconcileCalls++; $report }
            function Get-IgaLatestRunReport { $global:operatorReadCalls++; $report }
            function Push-OutputBinding { param($Name,$Value) $global:operatorResponse=$Value }
            & (Join-Path $root 'src/reconcileHttp/run.ps1') -Request ([pscustomobject]@{ Body=$body }) -TriggerMetadata @{}
        }
        Assert-Iga ([int]$global:operatorResponse.StatusCode -eq 400 -and $global:operatorReconcileCalls -eq 0 -and $global:operatorReadCalls -eq 0) 'mixed malformed booleans fail before effects'
    }
    $global:operatorResponse = $null; $global:operatorReconcileCalls = 0; $global:operatorPlan = $null
    & {
        function Import-Module { param($Name,[switch]$Force) }
        function ConvertFrom-IgaRequestBody { param($Body) IgaHttp\ConvertFrom-IgaRequestBody -Body $Body }
        function Invoke-IgaReconciliation { param([bool]$PlanOnly,[string[]]$RequestedSolutionIds,[string]$ExecutionMode) $global:operatorReconcileCalls++; $global:operatorPlan=$PlanOnly; $report }
        function Push-OutputBinding { param($Name,$Value) $global:operatorResponse=$Value }
        & (Join-Path $root 'src/reconcileHttp/run.ps1') -Request ([pscustomobject]@{ Body='{"planOnly":true,"operatorSummary":false,"notificationContract":false}' }) -TriggerMetadata @{}
    }
    Assert-Iga ($global:operatorReconcileCalls -eq 1 -and $global:operatorPlan -and [int]$global:operatorResponse.StatusCode -eq 207) 'valid JSON booleans preserve request behavior'
    foreach ($enabled in @($false, $true)) {
        $env:IGA_OPERATOR_NOTIFICATION_READ_ENABLED = if ($enabled) { 'true' } else { 'false' }
        $global:operatorResponse = $null; $global:operatorReconcileCalls = 0; $global:operatorReadCalls = 0
        & {
            function Import-Module { param($Name,[switch]$Force) }
            function ConvertFrom-IgaRequestBody { param($Body) $Body }
            function Invoke-IgaReconciliation { $global:operatorReconcileCalls++; $report }
            function Get-IgaLatestRunReport { $global:operatorReadCalls++; $report }
            function New-IgaNotificationEnvelope { param($Report,$Source) Microsoft.PowerShell.Core\Import-Module (Join-Path $root 'src/modules/IgaOperatorSummary/IgaOperatorSummary.psm1') -Force; IgaOperatorSummary\New-IgaNotificationEnvelope -Report $Report -Source $Source }
            function Push-OutputBinding { param($Name,$Value) $global:operatorResponse=$Value }
            & (Join-Path $root 'src/reconcileHttp/run.ps1') -Request ([pscustomobject]@{ Body=[pscustomobject]@{ notificationContract=$true } }) -TriggerMetadata @{}
        }
        Assert-Iga ($global:operatorReconcileCalls -eq 0) "notification enabled=$enabled never reconciles"
        Assert-Iga ($global:operatorReadCalls -eq $(if ($enabled) { 1 } else { 0 })) "notification enabled=$enabled read behavior"
        Assert-Iga ([int]$global:operatorResponse.StatusCode -eq $(if ($enabled) { 200 } else { 404 })) "notification enabled=$enabled status"
        if ($enabled) { Assert-Iga (($global:operatorResponse.Body | ConvertFrom-Json).eventName -eq 'IgaOperatorNotification') 'notification envelope returned' }
    }

    foreach ($bounded in @($false, $true)) {
        $global:operatorResponse = $null; $global:operatorReconcileCalls = 0
        & {
            function Import-Module { param($Name,[switch]$Force) if ($Name -like '*IgaOperatorSummary*') { Microsoft.PowerShell.Core\Import-Module -Name $Name -Force:$Force } }
            function ConvertFrom-IgaRequestBody { param($Body) $Body }
            function Invoke-IgaReconciliation { param([bool]$PlanOnly,[string[]]$RequestedSolutionIds,[string]$ExecutionMode) $global:operatorReconcileCalls++; $report }
            function Push-OutputBinding { param($Name,$Value) $global:operatorResponse=$Value }
            & (Join-Path $root 'src/reconcileHttp/run.ps1') -Request ([pscustomobject]@{ Body=[pscustomobject]@{ planOnly=$true; operatorSummary=$bounded } }) -TriggerMetadata @{}
        }
        Assert-Iga ($global:operatorReconcileCalls -eq 1) "normal request bounded=$bounded reconciles once"
        if ($bounded) {
            Assert-Iga (($global:operatorResponse.Body | ConvertFrom-Json).eventName -eq 'IgaOperatorSummary') 'bounded post-run response'
            Assert-Iga ($global:operatorResponse.Body -notmatch 'PRIVATE_') 'bounded HTTP response excludes private fields'
        }
        else {
            Assert-Iga ($global:operatorResponse.Body -match 'PRIVATE_APPROVAL') 'default HTTP compatibility retains full report'
        }
    }
}
finally {
    $env:IGA_OPERATOR_NOTIFICATION_READ_ENABLED = $originalRead
    $env:IGA_STAGED_PILOT_MODE = $originalPilot
    foreach ($name in @('operatorReadContainer','operatorReadBlobs','operatorWriteCalls','operatorInvalidReads','operatorGenericReads','operatorResponse','operatorReconcileCalls','operatorReadCalls','operatorPlan')) { Remove-Variable -Name $name -Scope Global -ErrorAction SilentlyContinue }
}

function Invoke-IgaRequestShapeCase {
    param(
        [AllowNull()][object]$Body,
        [AllowNull()][object]$RawBody,
        [switch]$IncludeRawBody
    )
    $global:shapeResponse = $null
    $global:shapeReconcileCalls = 0
    $global:shapeReadCalls = 0
    $global:shapePlanOnly = $null
    $global:shapeSolutionIds = @()
    $global:shapeExecutionMode = $null
    $requestObject = [pscustomobject]@{ Body=$Body }
    if ($IncludeRawBody) { $requestObject | Add-Member -NotePropertyName RawBody -NotePropertyValue $RawBody }
    & {
        function Import-Module { param($Name,[switch]$Force) }
        function ConvertFrom-IgaRequestBody { param($Body) IgaHttp\ConvertFrom-IgaRequestBody -Body $Body }
        function Invoke-IgaReconciliation {
            param([bool]$PlanOnly,[string[]]$RequestedSolutionIds,[string]$ExecutionMode)
            $global:shapeReconcileCalls++
            $global:shapePlanOnly = $PlanOnly
            $global:shapeSolutionIds = @($RequestedSolutionIds)
            $global:shapeExecutionMode = $ExecutionMode
            $report
        }
        function Get-IgaLatestRunReport { $global:shapeReadCalls++; $report }
        function New-IgaNotificationEnvelope { param($Report,$Source) [pscustomobject]@{ eventName='IgaOperatorNotification'; source=$Source } }
        function Push-OutputBinding { param($Name,$Value) $global:shapeResponse=$Value }
        & (Join-Path $root 'src/reconcileHttp/run.ps1') -Request $requestObject -TriggerMetadata @{}
    }
    [pscustomobject]@{
        status = [int]$global:shapeResponse.StatusCode
        body = [string]$global:shapeResponse.Body
        reconcileCalls = $global:shapeReconcileCalls
        readCalls = $global:shapeReadCalls
        planOnly = $global:shapePlanOnly
        solutionIds = @($global:shapeSolutionIds)
        executionMode = $global:shapeExecutionMode
    }
}

$originalShapeRead = $env:IGA_OPERATOR_NOTIFICATION_READ_ENABLED
$originalShapePilot = $env:IGA_STAGED_PILOT_MODE
$shapeStreams = [System.Collections.Generic.List[System.IDisposable]]::new()
try {
    $env:IGA_OPERATOR_NOTIFICATION_READ_ENABLED = 'true'
    $env:IGA_STAGED_PILOT_MODE = 'false'
    $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
    $validStream = [System.IO.MemoryStream]::new($strictUtf8.GetBytes('{"notificationContract":true}'))
    $shapeStreams.Add($validStream)
    $validObjectBodies = [System.Collections.Generic.List[object]]::new()
    $validObjectBodies.Add('{"notificationContract":true}')
    $validObjectBodies.Add($strictUtf8.GetBytes('{"notificationContract":true}'))
    $validObjectBodies.Add([byte[]]([byte[]](0xef,0xbb,0xbf) + $strictUtf8.GetBytes('{"notificationContract":true}')))
    $validObjectBodies.Add($validStream)
    $validObjectBodies.Add(@{ notificationContract=$true })
    $validObjectBodies.Add([ordered]@{ notificationContract=$true })
    $validObjectBodies.Add([pscustomobject]@{ notificationContract=$true })
    foreach ($body in $validObjectBodies) {
        $result = Invoke-IgaRequestShapeCase -Body $body
        Assert-Iga ($result.status -eq 200 -and $result.readCalls -eq 1 -and $result.reconcileCalls -eq 0) "valid object body type $($body.GetType().Name) selects read only"
    }

    $multiArrayStream = [System.IO.MemoryStream]::new($strictUtf8.GetBytes('[{"notificationContract":true},{"planOnly":true}]'))
    $emptyStream = [System.IO.MemoryStream]::new([byte[]]::new(0))
    $shapeStreams.Add($multiArrayStream)
    $shapeStreams.Add($emptyStream)
    $invalidBodies = @(
        '[{"notificationContract":true}]',
        '[{"notificationContract":true},{"planOnly":true}]',
        $strictUtf8.GetBytes('[{"notificationContract":true},{"planOnly":true}]'),
        $multiArrayStream,
        '[]',
        'true',
        'false',
        '42',
        '-1.25',
        '"text"',
        'null',
        '{',
        '{bad}',
        [byte[]](0x7b,0x22,0x78,0x22,0x3a,0x22,0xc3,0x28,0x22,0x7d),
        '{"notificationContract":true,"notificationContract":false}',
        '{"notificationContract":true,"NotificationContract":false}',
        '{"planOnly":true,"PLANONLY":false}',
        '{"operatorSummary":true,"OperatorSummary":false}',
        [object[]]@([pscustomobject]@{ notificationContract=$true }),
        $true,
        42
    )
    foreach ($body in $invalidBodies) {
        $result = Invoke-IgaRequestShapeCase -Body $body
        Assert-Iga ($result.status -eq 400) "invalid body type $($body.GetType().Name) receives 400"
        Assert-Iga ($result.body -ceq '{"error":"invalid_request_body"}') "invalid body type $($body.GetType().Name) receives fixed body"
        Assert-Iga ($result.readCalls -eq 0 -and $result.reconcileCalls -eq 0) "invalid body type $($body.GetType().Name) has zero effects"
    }

    foreach ($body in @($null, '', '  ', [byte[]]::new(0), $emptyStream)) {
        $result = Invoke-IgaRequestShapeCase -Body $body
        Assert-Iga ($result.status -eq 207 -and $result.reconcileCalls -eq 1 -and $result.readCalls -eq 0) 'absent or empty body retains default reconciliation compatibility'
    }
    $rawValid = Invoke-IgaRequestShapeCase -Body $null -RawBody '{"notificationContract":true}' -IncludeRawBody
    Assert-Iga ($rawValid.status -eq 200 -and $rawValid.readCalls -eq 1 -and $rawValid.reconcileCalls -eq 0) 'valid RawBody fallback selects read only'
    $rawInvalid = Invoke-IgaRequestShapeCase -Body $null -RawBody '[{"notificationContract":true}]' -IncludeRawBody
    Assert-Iga ($rawInvalid.status -eq 400 -and $rawInvalid.body -ceq '{"error":"invalid_request_body"}' -and $rawInvalid.readCalls -eq 0 -and $rawInvalid.reconcileCalls -eq 0) 'invalid RawBody fallback has zero effects'

    $requestShapes = [System.Collections.Generic.List[object]]::new()
    $requestShapes.Add(@{ planOnly=$true; operatorSummary=$true; notificationContract=$false; solutionIds=@('one','two'); executionMode='maintenance' })
    $requestShapes.Add([ordered]@{ planOnly=$true; operatorSummary=$true; notificationContract=$false; solutionIds=@('one','two'); executionMode='maintenance' })
    $requestShapes.Add([pscustomobject]@{ planOnly=$true; operatorSummary=$true; notificationContract=$false; solutionIds=@('one','two'); executionMode='maintenance' })
    $genericRequest = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    $genericRequest.Add('planOnly', $true)
    $genericRequest.Add('operatorSummary', $true)
    $genericRequest.Add('notificationContract', $false)
    $genericRequest.Add('solutionIds', [string[]]@('one','two'))
    $genericRequest.Add('executionMode', 'maintenance')
    $requestShapes.Add($genericRequest)
    foreach ($body in $requestShapes) {
        $result = Invoke-IgaRequestShapeCase -Body $body
        Assert-Iga ($result.status -eq 207 -and $result.reconcileCalls -eq 1 -and $result.readCalls -eq 0) "request fields route for $($body.GetType().Name)"
        Assert-Iga ($result.planOnly -and ($result.solutionIds -join '|') -ceq 'one|two' -and $result.executionMode -ceq 'maintenance') "request values preserved for $($body.GetType().Name)"
        Assert-Iga (($result.body | ConvertFrom-Json).eventName -ceq 'IgaOperatorSummary') "operator projection selected for $($body.GetType().Name)"
    }

    $genericNotification = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    $genericNotification.Add('NotificationContract', $true)
    $genericNotificationResult = Invoke-IgaRequestShapeCase -Body $genericNotification
    Assert-Iga ($genericNotificationResult.status -eq 200 -and $genericNotificationResult.readCalls -eq 1 -and $genericNotificationResult.reconcileCalls -eq 0) 'generic dictionary case-insensitive notification flag selects read only'

    $genericWrongType = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    $genericWrongType.Add('planOnly', 'true')
    $genericWrongTypeResult = Invoke-IgaRequestShapeCase -Body $genericWrongType
    Assert-Iga ($genericWrongTypeResult.status -eq 400 -and $genericWrongTypeResult.body -ceq '{"error":"invalid_boolean_request_field"}' -and $genericWrongTypeResult.readCalls -eq 0 -and $genericWrongTypeResult.reconcileCalls -eq 0) 'generic dictionary wrong Boolean type has zero effects'

    $genericDuplicate = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    $genericDuplicate.Add('notificationContract', $true)
    $genericDuplicate.Add('NotificationContract', $false)
    $genericDuplicateResult = Invoke-IgaRequestShapeCase -Body $genericDuplicate
    Assert-Iga ($genericDuplicateResult.status -eq 400 -and $genericDuplicateResult.body -ceq '{"error":"invalid_request_body"}' -and $genericDuplicateResult.readCalls -eq 0 -and $genericDuplicateResult.reconcileCalls -eq 0) 'generic dictionary duplicate critical flag fails closed'

    $malformedExecutionModes = [System.Collections.Generic.List[object]]::new()
    $malformedExecutionModes.Add('{"executionMode":["discovery","maintenance"]}')
    $malformedExecutionModes.Add([pscustomobject]@{ executionMode=@('discovery','maintenance') })
    $malformedExecutionModes.Add([pscustomobject]@{ executionMode=$null })
    $malformedExecutionModes.Add([pscustomobject]@{ executionMode=42 })
    $malformedExecutionModes.Add([pscustomobject]@{ executionMode=$true })
    $malformedExecutionModes.Add([pscustomobject]@{ executionMode=[pscustomobject]@{ value='discovery' } })
    $malformedExecutionModes.Add([pscustomobject]@{ executionMode='' })
    $malformedExecutionModes.Add([pscustomobject]@{ executionMode='PRIVATE_MODE' })
    $malformedExecutionModes.Add([pscustomobject]@{ notificationContract=$true; executionMode=@('discovery','maintenance') })
    $genericModeArray = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    $genericModeArray.Add('executionMode', [string[]]@('discovery','maintenance'))
    $malformedExecutionModes.Add($genericModeArray)
    foreach ($body in $malformedExecutionModes) {
        $result = Invoke-IgaRequestShapeCase -Body $body
        Assert-Iga ($result.status -eq 400) "malformed execution mode type $($body.GetType().Name) receives 400"
        Assert-Iga ($result.body -ceq '{"error":"invalid_execution_mode"}') "malformed execution mode type $($body.GetType().Name) receives fixed body"
        Assert-Iga ($result.readCalls -eq 0 -and $result.reconcileCalls -eq 0) "malformed execution mode type $($body.GetType().Name) has zero effects"
    }
}
finally {
    foreach ($stream in $shapeStreams) { $stream.Dispose() }
    $env:IGA_OPERATOR_NOTIFICATION_READ_ENABLED = $originalShapeRead
    $env:IGA_STAGED_PILOT_MODE = $originalShapePilot
    foreach ($name in @('shapeResponse','shapeReconcileCalls','shapeReadCalls','shapePlanOnly','shapeSolutionIds','shapeExecutionMode')) { Remove-Variable -Name $name -Scope Global -ErrorAction SilentlyContinue }
}

Write-Output "IGA operator summary checks passed ($script:checks assertions)."
