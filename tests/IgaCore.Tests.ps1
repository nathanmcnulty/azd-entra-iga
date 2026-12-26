$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path $PSScriptRoot -Parent
$corePath = Join-Path $repoRoot 'src\modules\IgaCore\IgaCore.psm1'
$httpPath = Join-Path $repoRoot 'src\modules\IgaHttp\IgaHttp.psm1'
$script:failures = [System.Collections.Generic.List[string]]::new()
$script:testCount = 0

function Import-IgaTestModule { Import-Module $corePath -Force -PassThru }
function Invoke-IgaModule { param([object]$Module, [scriptblock]$ScriptBlock, [object[]]$Arguments = @()) & $Module $ScriptBlock @Arguments }
function Assert-IgaTrue {
    param([string]$Name, [bool]$Condition)
    $script:testCount++
    if (-not $Condition) { $script:failures.Add("$Name expected true but received false.") | Out-Null }
}
function Assert-IgaEqual {
    param([string]$Name, [AllowNull()][object]$Actual, [AllowNull()][object]$Expected)
    $script:testCount++
    if ($Actual -cne $Expected) { $script:failures.Add("$Name expected '$Expected' but received '$Actual'.") | Out-Null }
}
function Assert-IgaThrows {
    param([string]$Name, [scriptblock]$ScriptBlock, [string]$Like = '*')
    $script:testCount++
    try { & $ScriptBlock; $script:failures.Add("$Name expected an exception.") | Out-Null }
    catch { if ($_.Exception.Message -notlike $Like) { $script:failures.Add("$Name threw '$($_.Exception.Message)' instead of matching '$Like'.") | Out-Null } }
}

$module = Import-IgaTestModule
foreach ($functionName in @('Enter-IgaReconciliationLock', 'Exit-IgaReconciliationLock', 'Ensure-IgaGroupMembers', 'Get-IgaGraphCollection', 'Save-IgaRunReport', 'Complete-IgaReportHealth', 'Write-IgaHealthTelemetry', 'Save-IgaLockObservation')) {
    $functionExists = Invoke-IgaModule $module { param($Name) $null -ne (Get-Command -Name $Name -CommandType Function -ErrorAction SilentlyContinue) } @($functionName)
    Assert-IgaTrue "$functionName module scope" $functionExists
    Assert-IgaTrue "$functionName remains private" ($null -eq (Get-Command $functionName -ErrorAction SilentlyContinue))
}

$pagination = Invoke-IgaModule $module {
    $script:pageUris = [System.Collections.Generic.List[string]]::new()
    Set-Item Function:Invoke-IgaGraphRequest {
        param($Method, $Uri)
        $script:pageUris.Add($Uri) | Out-Null
        if ($Uri -eq '/page/1') { return [pscustomobject]@{ value = @([pscustomobject]@{ id = 'one' }); '@odata.nextLink' = '/page/2' } }
        [pscustomobject]@{ value = @([pscustomobject]@{ id = 'two' }) }
    }
    [pscustomobject]@{ items = @(Get-IgaGraphCollection -Uri '/page/1'); uris = @($script:pageUris) }
}
Assert-IgaEqual 'Graph pagination item count' $pagination.items.Count 2
Assert-IgaEqual 'Graph pagination second item' $pagination.items[1].id 'two'
Assert-IgaEqual 'Graph pagination request count' $pagination.uris.Count 2

$module = Import-IgaTestModule
$retry = Invoke-IgaModule $module {
    $script:attempts = 0
    $script:sleeps = [System.Collections.Generic.List[int]]::new()
    Set-Item Function:Connect-IgaGraph { }
    Set-Item Function:Start-Sleep { param([int]$Seconds) $script:sleeps.Add($Seconds) | Out-Null }
    Set-Item Function:Add-IgaWarning { param($Code, $Message, $Target) }
    Set-Item Function:Invoke-MgGraphRequest {
        $script:attempts++
        if ($script:attempts -eq 1) {
            $exception = [System.Exception]::new('429 throttled')
            $exception | Add-Member ResponseStatusCode 429
            $exception | Add-Member ResponseHeaders @{ 'Retry-After' = @('7') }
            throw $exception
        }
        [pscustomobject]@{ ok = $true }
    }
    $result = Invoke-IgaGraphRequest -Method GET -Uri '/retry'
    [pscustomobject]@{ attempts = $script:attempts; sleeps = @($script:sleeps); result = $result }
}
Assert-IgaEqual 'Graph throttling retry count' $retry.attempts 2
Assert-IgaEqual 'Graph Retry-After honored' $retry.sleeps[0] 7
Assert-IgaTrue 'Graph retry returns result' $retry.result.ok

$module = Import-IgaTestModule
$lease = Invoke-IgaModule $module {
    $script:IgaContext = @{ foundation = [pscustomobject]@{ stateContainerName = 'state'; reportsContainerName = 'reports' } }
    Set-Item Function:Get-IgaStorageSettings {
        @{ mode='blob'; state='state'; reports='reports'; blob='https://account.blob.core.windows.net/'
           leaseUri='https://account.blob.core.windows.net/state/locks/reconciliation.lock' }
    }
    $script:webCalls = [System.Collections.Generic.List[object]]::new()
    Set-Item Function:Get-IgaStorageAccessToken { 'token' }
    Set-Item Function:Invoke-WebRequest {
        param($Method, $Uri, $Headers, $Body, $ContentType)
        $script:webCalls.Add([pscustomobject]@{ uri = $Uri; action = $Headers['x-ms-lease-action']; leaseId = $Headers['x-ms-lease-id']; duration = $Headers['x-ms-lease-duration'] }) | Out-Null
        [pscustomobject]@{}
    }
    $lock = Enter-IgaReconciliationLock
    Exit-IgaReconciliationLock -Lock $lock
    [pscustomobject]@{ lock = $lock; calls = @($script:webCalls) }
}
Assert-IgaEqual 'Blob lease acquire mode' $lease.lock.mode 'blob'
Assert-IgaEqual 'Blob lease acquire action' $lease.calls[1].action 'acquire'
Assert-IgaEqual 'Blob lease duration is bounded' $lease.calls[1].duration '60'
Assert-IgaEqual 'Blob lease release action' $lease.calls[2].action 'release'
Assert-IgaEqual 'Blob lease release identifier' $lease.calls[2].leaseId $lease.lock.leaseId

$module = Import-IgaTestModule
$conflict = Invoke-IgaModule $module {
    $script:IgaContext = @{ foundation = [pscustomobject]@{ stateContainerName = 'state'; reportsContainerName = 'reports' } }
    Set-Item Function:Get-IgaStorageSettings {
        @{ mode='blob'; state='state'; reports='reports'; blob='https://account.blob.core.windows.net/'
           leaseUri='https://account.blob.core.windows.net/state/locks/reconciliation.lock' }
    }
    Set-Item Function:Get-IgaStorageAccessToken { 'token' }
    Set-Item Function:Invoke-WebRequest {
        param($Method, $Uri, $Headers)
        if ($Headers['x-ms-lease-action'] -eq 'acquire') {
            $response = [pscustomobject]@{ StatusCode = 409 }
            $exception = [System.Exception]::new('lease conflict')
            $exception | Add-Member Response $response
            throw $exception
        }
        [pscustomobject]@{}
    }
    Enter-IgaReconciliationLock
}
Assert-IgaTrue 'Blob lease conflict returns no lock' ($null -eq $conflict)

$module = Import-IgaTestModule
$ownedDescription = Invoke-IgaModule $module { New-IgaManagedDescription -BaseDescription 'Managed group' -SolutionId 'dynamic-department' -Value 'Finance' }
$metadata = Invoke-IgaModule $module { param($Description) Get-IgaManagedMetadata -Description $Description } @($ownedDescription)
Assert-IgaEqual 'Managed metadata migration marker' $metadata.ManagedVersion '1'
Assert-IgaEqual 'Managed metadata parsed value' $metadata.Value 'Finance'
$wrongOwner = [pscustomobject]@{ description = "ManagedBy=azd-entra-iga`nManagedVersion=1`nSolutionId=dynamic-department-extra" }
$ownership = Invoke-IgaModule $module { param($Group) Test-IgaManagedGroupOwnership -Group $Group -SolutionId 'dynamic-department' } @($wrongOwner)
Assert-IgaTrue 'Exact managed ownership conflict' (-not $ownership)

$module = Import-IgaTestModule
$membership = Invoke-IgaModule $module {
    $script:IgaContext = @{ planOnly = $false; report = New-IgaReport -PlanOnly $false -Foundation ([pscustomobject]@{ namePrefix='x'; catalogDisplayName='c' }) -Solutions @() -ExecutionMode reconcile }
    $script:requests = [System.Collections.Generic.List[object]]::new()
    Set-Item Function:Get-IgaGraphCollection { @([pscustomobject]@{ id = 'existing' }, [pscustomobject]@{ id = 'unmanaged' }) }
    Set-Item Function:Invoke-IgaGraphRequest { param($Method, $Uri, $Body) $script:requests.Add([pscustomobject]@{ method=$Method; uri=$Uri; body=$Body }) | Out-Null }
    Ensure-IgaGroupMembers -Group ([pscustomobject]@{ id='group'; displayName='Group' }) -MemberObjectIds @('existing', 'new')
    [pscustomobject]@{
        requests = $script:requests.ToArray()
        operations = [object[]]$script:IgaContext.report.operations
    }
}
Assert-IgaEqual 'Bootstrap membership is additive' $membership.requests.Count 1
Assert-IgaTrue 'Bootstrap membership never removes' (-not ($membership.requests.uri -match 'delete'))
Assert-IgaEqual 'Bootstrap membership adds missing member' $membership.operations[0].details 'new'

$module = Import-IgaTestModule
$assignmentSync = Invoke-IgaModule $module {
    $script:IgaContext = @{ planOnly = $false; report = New-IgaReport -PlanOnly $false -Foundation ([pscustomobject]@{ namePrefix='x'; catalogDisplayName='c' }) -Solutions @() -ExecutionMode reconcile }
    $script:requests = [System.Collections.Generic.List[object]]::new()
    Set-Item Function:Get-IgaGroupMemberIds { @('keep', 'add') }
    Set-Item Function:Get-IgaGraphCollection {
        @(
            [pscustomobject]@{ id='a1'; targetId='keep'; state='Delivered'; assignmentPolicyId='owned' },
            [pscustomobject]@{ id='a2'; targetId='remove'; state='PartiallyDelivered'; assignmentPolicyId='owned' },
            [pscustomobject]@{ id='a3'; targetId='foreign'; state='Delivered'; assignmentPolicyId='other' },
            [pscustomobject]@{ id='a4'; targetId='failed'; state='DeliveryFailed'; assignmentPolicyId='owned' }
        )
    }
    Set-Item Function:Invoke-IgaGraphRequest { param($Method, $Uri, $Body) $script:requests.Add([pscustomobject]@{ body=$Body }) | Out-Null }
    Sync-IgaAccessPackageAssignments -AccessPackage ([pscustomobject]@{ id='package'; displayName='Package' }) -Policy ([pscustomobject]@{ id='owned' }) -Group ([pscustomobject]@{ id='group' })
    $script:requests.ToArray()
}
Assert-IgaEqual 'Access package owned changes only' $assignmentSync.Count 2
Assert-IgaEqual 'Access package add request' ($assignmentSync.body | Where-Object requestType -eq 'adminAdd').assignment.targetId 'add'
Assert-IgaEqual 'Access package removal filters ownership and state' ($assignmentSync.body | Where-Object requestType -eq 'adminRemove').assignment.targetId 'remove'

Assert-IgaTrue 'Object ID classification' (Invoke-IgaModule $module { Test-IgaDirectoryObjectId -Value '11111111-1111-1111-1111-111111111111' })
Assert-IgaTrue 'UPN classification' (-not (Invoke-IgaModule $module { Test-IgaDirectoryObjectId -Value 'admin@contoso.com' }))

$usableUser = Invoke-IgaModule $module { Get-IgaBootstrapUserUsability -User ([pscustomobject]@{ id = '1'; userType = 'Member'; accountEnabled = $true }) }
$guestUser = Invoke-IgaModule $module { Get-IgaBootstrapUserUsability -User ([pscustomobject]@{ id = '2'; userType = 'Guest'; accountEnabled = $true }) }
$disabledUser = Invoke-IgaModule $module { Get-IgaBootstrapUserUsability -User ([pscustomobject]@{ id = '3'; userType = 'Member'; accountEnabled = $false }) }
Assert-IgaTrue -Name 'Enabled member usability' -Condition $usableUser.usable
Assert-IgaEqual -Name 'Guest rejection code' -Actual $guestUser.code -Expected 'guest'
Assert-IgaEqual -Name 'Disabled rejection code' -Actual $disabledUser.code -Expected 'disabled'

$templates = (Get-Content -Raw (Join-Path (Join-Path $PSScriptRoot '..\src\config') 'policy-templates.json') | ConvertFrom-Json -Depth 100).templates
$shortPolicy = Invoke-IgaModule $module { param($Template) New-IgaAccessPackagePolicyBody -AccessPackage ([pscustomobject]@{ id = 'package-1' }) -Template $Template -Config ([pscustomobject]@{ requestorObjectIds = @('11111111-1111-1111-1111-111111111111'); approverObjectIds = @('22222222-2222-2222-2222-222222222222'); durationInDays = 2 }) } @(($templates | Where-Object id -eq 'short-lived-admin-approval'))
Assert-IgaTrue -Name 'Policy ownership marker' -Condition ($shortPolicy.description.StartsWith('[azd-entra-iga:policy:short-lived-admin-approval]'))
Assert-IgaEqual -Name 'Policy expiration duration' -Actual $shortPolicy.expiration.duration -Expected 'P2D'

$missingApproverRejected = $false
try {
    Invoke-IgaModule $module { param($Template) New-IgaAccessPackagePolicyBody -AccessPackage ([pscustomobject]@{ id = 'package-1' }) -Template $Template -Config ([pscustomobject]@{ requestorObjectIds = @('11111111-1111-1111-1111-111111111111'); approverObjectIds = @() }) } @(($templates | Where-Object id -eq 'short-lived-admin-approval')) | Out-Null
}
catch { $missingApproverRejected = $_.Exception.Message -match 'explicit approverObjectIds' }
Assert-IgaTrue -Name 'Policy explicit approver validation' -Condition $missingApproverRejected

$pimSettings = Invoke-IgaModule $module { Get-IgaPimGroupSettings -Config ([pscustomobject]@{ principalObjectIds = @('11111111-1111-1111-1111-111111111111'); accessId = 'member'; eligibilityDurationDays = 14; activationDurationHours = 2; requireMfa = $true; requireJustification = $true; requireApproval = $true; approverObjectIds = @('22222222-2222-2222-2222-222222222222'); authenticationContextId = 'c1' }) }
Assert-IgaEqual -Name 'PIM eligibility duration' -Actual $pimSettings.eligibilityDurationDays -Expected 14
Assert-IgaTrue -Name 'PIM MFA requirement' -Condition $pimSettings.requireMfa
Assert-IgaEqual 'PIM forbidden capability status' (Invoke-IgaModule $module { Get-IgaPimCapabilityStatus -Exception ([System.Exception]::new('403 Forbidden')) }) 'unauthorized'

$stableA = Invoke-IgaModule $module { ConvertTo-IgaStableMailNickname -ReadableValue 'IGA Finance' -StableKey 'dynamic-department|Finance' -MaxLength 64 }
$stableB = Invoke-IgaModule $module { ConvertTo-IgaStableMailNickname -ReadableValue 'IGA Finance' -StableKey 'dynamic-department|Finance' -MaxLength 64 }
$stableOther = Invoke-IgaModule $module { ConvertTo-IgaStableMailNickname -ReadableValue 'IGA Finance' -StableKey 'dynamic-department|finance-2' -MaxLength 64 }
Assert-IgaEqual -Name 'Stable nickname repeatability' -Actual $stableA -Expected $stableB
Assert-IgaTrue -Name 'Stable nickname collision suffix' -Condition ($stableA -ne $stableOther)
Assert-IgaTrue -Name 'Stable nickname length' -Condition ($stableA.Length -le 64)
$module = Import-IgaTestModule
$emptyDiscovery = Invoke-IgaModule $module {
    Resolve-IgaAttributeCandidates -Solution ([pscustomobject]@{ id='empty'; attributeName='department'; minMemberCount=1; maxDistinctValues=10 }) -Objects @()
}
Assert-IgaEqual 'Empty discovery candidates' @($emptyDiscovery.candidates).Count 0
Assert-IgaEqual 'Empty discovery suppressions' @($emptyDiscovery.suppressedValues).Count 0

$module = Import-IgaTestModule
$partial = Invoke-IgaModule $module {
    Set-Item Function:Get-IgaFoundationConfig { [pscustomobject]@{ namePrefix='x'; catalogDisplayName='c'; stateContainerName='s'; reportsContainerName='r' } }
    Set-Item Function:Get-IgaSelectedSolutions { @([pscustomobject]@{ id='bad'; kind='attribute-group' }, [pscustomobject]@{ id='good'; kind='secure-app-package' }) }
    Set-Item Function:Get-IgaSolutionState { }
    Set-Item Function:Enter-IgaReconciliationLock { [pscustomobject]@{ mode='test' } }
    Set-Item Function:Exit-IgaReconciliationLock { param($Lock) }
    Set-Item Function:Ensure-IgaCatalog { [pscustomobject]@{ id='catalog' } }
    Set-Item Function:Invoke-IgaAttributeGroupSolution { throw 'solution secret failure' }
    Set-Item Function:Invoke-IgaSecureAppSolution { Add-IgaOperation -Action 'completed-good' -Target 'good' }
    Set-Item Function:Save-IgaRunReport { param($Report) }
    Invoke-IgaReconciliation
}
Assert-IgaEqual 'Per-solution partial failure status' $partial.status 'partial-failure'
Assert-IgaEqual 'Per-solution error captured' $partial.errors[0].target 'bad'
Assert-IgaTrue 'Per-solution processing continues' (@($partial.operations.action) -contains 'completed-good')

$module = Import-IgaTestModule
$persisted = Invoke-IgaModule $module {
    $script:IgaContext = @{ foundation = [pscustomobject]@{ reportsContainerName='reports'; retirementGraceDays=14 } }
    $script:writes = [System.Collections.Generic.List[object]]::new()
    Set-Item Function:Write-IgaPersistedJson { param($ContainerName, $BlobName, $Value, [switch]$CreateOnly) $script:writes.Add([pscustomobject]@{ blob=$BlobName; value=$Value; createOnly=$CreateOnly.IsPresent }) | Out-Null }
    $report = [pscustomobject]@{ reportId='11111111-1111-1111-1111-111111111111'; lifecycle = [pscustomobject]@{ pendingApproval = @([pscustomobject]@{ solutionId='s'; value='v' }) } }
    Save-IgaRunReport -Report $report
    @($script:writes)
}
Assert-IgaEqual 'Durable report writes latest, history, approvals' $persisted.Count 3
Assert-IgaTrue 'Historical report uses create-only persistence' ($persisted[0].blob -like 'runs/*-11111111-1111-1111-1111-111111111111.json' -and $persisted[0].createOnly)
Assert-IgaTrue 'Latest report remains mutable' ($persisted[1].blob -eq 'latest.json' -and -not $persisted[1].createOnly)
Assert-IgaEqual 'Pending approval serialization is an array' @($persisted[2].value.entries).Count 1
Assert-IgaEqual 'Pending approval preserves solution' $persisted[2].value.entries[0].solutionId 's'

$module = Import-IgaTestModule
$durableFailure = {
    Invoke-IgaModule $module {
        $script:IgaContext = @{ foundation = [pscustomobject]@{ reportsContainerName='reports'; retirementGraceDays=14 } }
        $script:writeCount = 0
        Set-Item Function:Write-IgaPersistedJson { param($ContainerName,$BlobName,$Value,[switch]$CreateOnly) $script:writeCount++; if ($script:writeCount -eq 2) { throw 'durable write failed' } }
        Save-IgaRunReport -Report ([pscustomobject]@{ reportId='22222222-2222-2222-2222-222222222222'; lifecycle = [pscustomobject]@{ pendingApproval = @() } })
    }
}
Assert-IgaThrows 'Durable report failure is surfaced' $durableFailure '*durable write failed*'

Import-Module $httpPath -Force
Assert-IgaTrue 'Empty HTTP string payload parses as null' ($null -eq (ConvertFrom-IgaRequestBody -Body '  '))
Assert-IgaTrue 'Empty HTTP byte payload parses as null' ($null -eq (ConvertFrom-IgaRequestBody -Body ([byte[]]@())))
$stream = [System.IO.MemoryStream]::new([byte[]]@())
try { Assert-IgaTrue 'Empty HTTP stream payload parses as null' ($null -eq (ConvertFrom-IgaRequestBody -Body $stream)) } finally { $stream.Dispose() }
$sanitized = New-IgaSanitizedErrorResponse -ErrorId 'abc123'
Assert-IgaEqual 'Sanitized error identifier' $sanitized.errorId 'abc123'
Assert-IgaTrue 'Sanitized error excludes exception detail' (($sanitized | ConvertTo-Json) -notmatch 'secret|stack|exception')

$module = Import-IgaTestModule
$encoded = Invoke-IgaModule $module { ConvertTo-IgaDynamicRuleLiteral -Value 'Ops`" ) -or (user.department -eq "All' }
Assert-IgaEqual 'Dynamic rule injection escaping' $encoded 'Ops```" ) -or (user.department -eq `"All'
$composed = 'Cafe' + [char]0x0301
$normalized = Invoke-IgaModule $module { param($Value) ConvertTo-IgaDynamicRuleLiteral -Value $Value } @($composed)
Assert-IgaEqual 'Dynamic rule Unicode normalization' $normalized ("Caf{0}" -f [char]0x00e9)

. (Join-Path $repoRoot 'scripts\Get-IgaRequiredGraphPermissions.ps1')
$configRoot = Join-Path $repoRoot 'src\config'
$devicePermissions = @(Get-IgaRequiredGraphPermissions -ConfigRoot $configRoot -ProfileIds 'device-attribute-core' -SolutionIds '' -ProfileSelectionWasProvided $true)
Assert-IgaTrue 'Permission metadata includes selected device permission' ($devicePermissions -contains 'Device.Read.All')
$basePermissions = @(Get-IgaRequiredGraphPermissions -ConfigRoot $configRoot -ProfileIds '' -SolutionIds 'secure-app-azure-cli' -ProfileSelectionWasProvided $true)
Assert-IgaTrue 'Permission metadata excludes unselected device permission' ($basePermissions -notcontains 'Device.Read.All')
$pimPermissions = @(Get-IgaRequiredGraphPermissions -ConfigRoot $configRoot -ProfileIds '' -SolutionIds 'secure-app-azure-cli' -PimGroupConfigJson '[{"solutionId":"secure-app-azure-cli"}]' -ProfileSelectionWasProvided $true)
Assert-IgaTrue 'Permission metadata includes PIM permission when configured' ($pimPermissions -contains 'PrivilegedAccess.ReadWrite.AzureADGroup')

$savedProfileIds = $env:IGA_PROFILE_IDS
$savedSolutionIds = $env:IGA_SOLUTION_IDS
$savedPrefix = $env:IGA_NAME_PREFIX
$savedBootstrapReferences = $env:IGA_SECURE_APP_BOOTSTRAP_IDENTITY_REFERENCES
$savedPimConfig = $env:IGA_PIM_GROUP_CONFIG_JSON
try {
    $env:IGA_PROFILE_IDS = ''
    $env:IGA_SOLUTION_IDS = 'secure-app-azure-cli'
    $env:IGA_NAME_PREFIX = 'iga-test'
    $env:IGA_SECURE_APP_BOOTSTRAP_IDENTITY_REFERENCES = 'admin@contoso.com,11111111-1111-1111-1111-111111111111'
    $env:IGA_PIM_GROUP_CONFIG_JSON = '[{"solutionId":"secure-app-azure-cli","principalObjectIds":["11111111-1111-1111-1111-111111111111"]}]'
    $foundation = Invoke-IgaModule $module { Get-IgaFoundationConfig }
    Assert-IgaEqual -Name 'Explicit empty profile count' -Actual @($foundation.profileIds).Count -Expected 0
    Assert-IgaEqual -Name 'Direct solution count' -Actual @($foundation.directSolutions).Count -Expected 1
    Assert-IgaEqual -Name 'Bootstrap identity reference count' -Actual @($foundation.secureAppBootstrapIdentityReferences).Count -Expected 2
    Assert-IgaEqual -Name 'PIM group config count' -Actual @($foundation.pimGroupConfigs).Count -Expected 1
}
finally {
    $env:IGA_PROFILE_IDS = $savedProfileIds
    $env:IGA_SOLUTION_IDS = $savedSolutionIds
    $env:IGA_NAME_PREFIX = $savedPrefix
    $env:IGA_SECURE_APP_BOOTSTRAP_IDENTITY_REFERENCES = $savedBootstrapReferences
    $env:IGA_PIM_GROUP_CONFIG_JSON = $savedPimConfig
}

$healthReport = [ordered]@{
    startedAt = [datetimeoffset]::UtcNow.AddSeconds(-1).ToString('o')
    completedAt = $null
    durationMs = 0
    status = 'partial-failure'
    executionMode = 'reconcile'
    planOnly = $false
    operations = @(
        [pscustomobject]@{ action = 'add-bootstrap-group-member'; target = 'group-a'; details = 'redacted-by-summary' }
        [pscustomobject]@{ action = 'add-access-package-assignment'; target = 'package-a'; details = 'redacted-by-summary' }
    )
    warnings = @(
        [pscustomobject]@{ code = 'bridge-source-unavailable'; target = 'bridge-a'; message = 'capability unavailable' }
        [pscustomobject]@{ code = 'bootstrap-identity-unresolved'; target = 'group-a'; message = 'bootstrap unavailable' }
    )
    errors = @([pscustomobject]@{ code = 'solution-reconciliation-failed'; target = 'secure-app-a'; message = 'failed' })
    migrations = @([pscustomobject]@{ contract = 'solution-state'; target = 'dynamic-a'; persisted = $true })
    impact = [ordered]@{ mutationCount = 2; blocked = $true }
    lifecycle = [ordered]@{
        pendingApproval = @([pscustomobject]@{ solutionId = 'dynamic-a' })
        approvedActions = @([pscustomobject]@{ solutionId = 'dynamic-a'; action = 'tombstone' })
    }
    health = $null
}
$module = Import-IgaTestModule
Invoke-IgaModule $module { param($Report) Complete-IgaReportHealth -Report $Report } @($healthReport)
Assert-IgaEqual 'Health schema version' $healthReport.health.schemaVersion 2
Assert-IgaEqual 'Health pending retirement count' $healthReport.health.pendingRetirementCount 1
Assert-IgaEqual 'Health membership count' $healthReport.health.membershipChangeCount 2
Assert-IgaEqual 'Health authorization warning count' $healthReport.health.authorizationWarningCount 1
Assert-IgaEqual 'Health unresolved bootstrap count' $healthReport.health.unresolvedBootstrapCount 1
Assert-IgaEqual 'Health projected mutation count' $healthReport.health.projectedMutationCount 2
Assert-IgaTrue 'Health impact blocked' $healthReport.health.impactBlocked
Assert-IgaEqual 'Health migration count' $healthReport.health.migrationCount 1
Assert-IgaEqual 'Health approved retirement count' $healthReport.health.approvedRetirementCount 1
Assert-IgaTrue 'Health omits raw operation details' (-not (($healthReport.health | ConvertTo-Json -Depth 20) -match 'redacted-by-summary'))

$workflowJson = Get-Content -Raw -Path (Join-Path $repoRoot 'src\config\workflow-scenarios.json')
$postdeploy = Get-Content -Raw -Path (Join-Path $repoRoot 'scripts\postdeploy.ps1')
$authBicep = Get-Content -Raw -Path (Join-Path $repoRoot 'infra\app\api.bicep')
$monitoringBicep = Get-Content -Raw -Path (Join-Path $repoRoot 'infra\app\monitoring.bicep')
Assert-IgaTrue 'Workflow uses managed identity' ($workflowJson -match 'ManagedServiceIdentity')
Assert-IgaTrue 'Workflow has no function key' ($workflowJson -notmatch 'x-functions-key|functionKey')
Assert-IgaTrue 'Postdeploy uses scoped bearer token' ($postdeploy -match 'Get-IgaScopedAccessToken' -and $postdeploy -match 'ExpectedSubscriptionId')
Assert-IgaTrue 'Postdeploy has no key retrieval' ($postdeploy -notmatch 'functionapp keys list|x-functions-key')
Assert-IgaTrue 'Postdeploy guards excluded local callers' ($postdeploy -match 'IGA_ALLOW_LOCAL_POSTDEPLOY_CALLER')
Assert-IgaTrue 'Easy Auth requires authentication' ($authBicep -match 'requireAuthentication: true')
Assert-IgaTrue 'Monitoring covers health trace' ($monitoringBicep -match 'IgaReconciliationHealth')
Assert-IgaTrue 'Monitoring uses largest per-target membership change' ($monitoringBicep -match 'Health\.largestMembershipChange')

$module = Import-IgaTestModule
$bridgePolicies = Invoke-IgaModule $module {
    $script:IgaContext = @{
        foundation = [pscustomobject]@{ bridgeIntuneFailurePolicy = 'warn'; bridgeDefenderFailurePolicy = 'fail' }
        report = [ordered]@{
            capabilities = [System.Collections.Generic.List[object]]::new()
            warnings = [System.Collections.Generic.List[object]]::new()
            operations = [System.Collections.Generic.List[object]]::new()
            impact = [ordered]@{ mutationCount = 0; byAction = [ordered]@{}; byTarget = [ordered]@{}; blocked = $false; blockedReason = $null }
        }
        planOnly = $false
    }
    $solution = [pscustomobject]@{ id = 'bridge-test'; bridgeSource = 'intune' }
    Invoke-IgaBridgeFailurePolicy -Solution $solution -Phase 'discovery' -Exception ([System.Exception]::new('Forbidden'))
    [pscustomobject]@{ capability = $script:IgaContext.report.capabilities[0]; warning = $script:IgaContext.report.warnings[0] }
}
Assert-IgaEqual 'Bridge warn policy capability status' $bridgePolicies.capability.status 'degraded'
Assert-IgaEqual 'Bridge warn policy warning code' $bridgePolicies.warning.code 'bridge-source-unavailable'

$module = Import-IgaTestModule
$stateMigration = Invoke-IgaModule $module {
    $script:IgaContext = @{ planOnly = $true; foundation = [pscustomobject]@{ stateContainerName = 'state' }; report = [ordered]@{ migrations = [System.Collections.Generic.List[object]]::new() } }
    Set-Item Function:Read-IgaPersistedJson { [pscustomobject]@{ solutionId = 'legacy'; version = 1; entries = @() } }
    $state = Get-IgaSolutionState -SolutionId 'legacy'
    [pscustomobject]@{ state = $state; migration = $script:IgaContext.report.migrations[0] }
}
Assert-IgaEqual 'State migration target version' $stateMigration.state.version 2
Assert-IgaEqual 'State migration adds retirement history' @($stateMigration.state.retirementHistory).Count 0
Assert-IgaTrue 'Plan-only state migration is not persisted' (-not $stateMigration.migration.persisted)

$module = Import-IgaTestModule
Assert-IgaThrows 'Future state version rejected' {
    Invoke-IgaModule $module {
        $script:IgaContext = @{ planOnly = $true; foundation = [pscustomobject]@{ stateContainerName = 'state' }; report = [ordered]@{ migrations = [System.Collections.Generic.List[object]]::new() } }
        Set-Item Function:Read-IgaPersistedJson { [pscustomobject]@{ solutionId = 'future'; version = 99 } }
        Get-IgaSolutionState -SolutionId 'future'
    }
} '*unsupported version 99*'

$module = Import-IgaTestModule
$approvalToken = Invoke-IgaModule $module { Get-IgaRetirementApprovalToken -ReportId 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' -SolutionId 'dynamic-department' -Value 'Sales' -ObjectId '11111111-1111-1111-1111-111111111111' }
$approvalTokenAgain = Invoke-IgaModule $module { Get-IgaRetirementApprovalToken -ReportId 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' -SolutionId 'dynamic-department' -Value 'Sales' -ObjectId '11111111-1111-1111-1111-111111111111' }
Assert-IgaEqual 'Retirement approval token is deterministic' $approvalToken $approvalTokenAgain
Assert-IgaEqual 'Retirement approval token length' $approvalToken.Length 24
$differentObjectToken = Invoke-IgaModule $module { Get-IgaRetirementApprovalToken -ReportId 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' -SolutionId 'dynamic-department' -Value 'Sales' -ObjectId '22222222-2222-2222-2222-222222222222' }
Assert-IgaTrue 'Retirement approval token binds immutable object ID' ($approvalToken -ne $differentObjectToken)

$module = Import-IgaTestModule
$impact = Invoke-IgaModule $module {
    $script:IgaContext = @{
        planOnly = $true
        foundation = [pscustomobject]@{ maxMutationsPerRun = 1; maxMutationsPerTarget = 1 }
        report = [ordered]@{
            operations = [System.Collections.Generic.List[object]]::new()
            impact = [ordered]@{ mutationCount = 0; byAction = [ordered]@{}; byTarget = [ordered]@{}; blocked = $false; blockedReason = $null }
        }
    }
    Add-IgaOperation -Action 'create-group' -Target 'group-a'
    Add-IgaOperation -Action 'update-group' -Target 'group-a'
    $script:IgaContext.report.impact
}
Assert-IgaEqual 'Impact gate counts mutations' $impact.mutationCount 2
Assert-IgaTrue 'Plan-only impact gate reports blocked projection' $impact.blocked

$module = Import-IgaTestModule
$mutationCoverage = Invoke-IgaModule $module {
    $script:IgaContext = @{
        planOnly = $true
        foundation = [pscustomobject]@{ maxMutationsPerRun = 0; maxMutationsPerTarget = 0 }
        report = [ordered]@{
            operations = [System.Collections.Generic.List[object]]::new()
            impact = [ordered]@{ mutationCount = 0; byAction = [ordered]@{}; byTarget = [ordered]@{}; blocked = $false; blockedReason = $null }
        }
    }
    $actions = @(
        'add-group-owner', 'add-bootstrap-group-member', 'create-group', 'update-group',
        'delete-retired-group', 'tombstone-retired-group', 'create-catalog', 'create-catalog-resource',
        'create-access-package', 'update-access-package', 'create-role-scope', 'create-access-package-policy',
        'update-access-package-policy', 'create-automation-policy', 'add-access-package-assignment',
        'remove-access-package-assignment', 'set-device-extension-attribute', 'create-service-principal',
        'require-app-assignment', 'configure-pim-group-policy', 'update-pim-group-policy-rule',
        'create-pim-group-eligibility', 'create-app-role-assignment'
    )
    foreach ($action in $actions) { Add-IgaOperation -Action $action -Target "target-$action" }
    [pscustomobject]@{ expected = $actions.Count; actual = $script:IgaContext.report.impact.mutationCount }
}
Assert-IgaEqual 'Impact gate covers every Graph mutation action' $mutationCoverage.actual $mutationCoverage.expected

$module = Import-IgaTestModule
Assert-IgaThrows 'Non-plan impact gate blocks before Graph mutation' {
    Invoke-IgaModule $module {
        $script:IgaContext = @{
            planOnly = $false
            foundation = [pscustomobject]@{ maxMutationsPerRun = 0; maxMutationsPerTarget = 0 }
            report = [ordered]@{ impact = [ordered]@{ mutationCount = 0; byAction = [ordered]@{}; byTarget = [ordered]@{}; blocked = $false; blockedReason = $null } }
        }
        Invoke-IgaGraphRequest -Method POST -Uri '/v1.0/groups' -Body @{}
    }
} '*was not preceded by an approved impact-gate operation*'

$module = Import-IgaTestModule
Assert-IgaThrows 'Unknown bridge source is rejected' {
    Invoke-IgaModule $module {
        $script:IgaContext = @{ foundation = [pscustomobject]@{ bridgeIntuneFailurePolicy = 'warn'; bridgeDefenderFailurePolicy = 'warn' } }
        Get-IgaBridgeFailurePolicy -Solution ([pscustomobject]@{ id = 'bridge-unknown'; graphCollectionPath = 'security/alerts' })
    }
} '*must declare bridgeSource as intune or defender*'

$savedProfileIds = $env:IGA_PROFILE_IDS
$savedSolutionIds = $env:IGA_SOLUTION_IDS
$savedPrefix = $env:IGA_NAME_PREFIX
try {
    $env:IGA_PROFILE_IDS = ''
    $env:IGA_SOLUTION_IDS = 'secure-app-azure-cli'
    $env:IGA_NAME_PREFIX = 'iga-test'
    $module = Import-IgaTestModule
    $foundation = Invoke-IgaModule $module { Get-IgaFoundationConfig }
    Assert-IgaEqual 'Explicit empty profile count' @($foundation.profileIds).Count 0
    Assert-IgaEqual 'Direct solution count' @($foundation.directSolutions).Count 1
}
finally {
    $env:IGA_PROFILE_IDS = $savedProfileIds
    $env:IGA_SOLUTION_IDS = $savedSolutionIds
    $env:IGA_NAME_PREFIX = $savedPrefix
}

if ($script:failures.Count -gt 0) {
    $script:failures | ForEach-Object { Write-Error $_ -ErrorAction Continue }
    exit 1
}

$retirementSuite = Join-Path $PSScriptRoot 'IgaRetirement.Tests.ps1'
if (-not (Test-Path -LiteralPath $retirementSuite -PathType Leaf)) { throw 'Required retirement suite is missing.' }
# Keep synthetic module replacements out of the core test process.
$retirementOutput = & (Get-Process -Id $PID).Path -NoLogo -NoProfile -NonInteractive -File $retirementSuite
$retirementExit = $LASTEXITCODE
if ($retirementExit -ne 0) { throw "Retirement suite failed with exit code $retirementExit." }
if (-not ($retirementOutput -cmatch '^IGA retirement offline tests passed \([1-9][0-9]* assertions\)\.$')) {
    throw 'Retirement suite did not confirm a completed run.'
}
$retirementOutput

$suite = Join-Path $PSScriptRoot 'IgaWorkerIdentity.Tests.ps1'
if (-not (Test-Path -LiteralPath $suite -PathType Leaf)) { throw 'Required worker identity suite is missing.' }
$result = & (Get-Process -Id $PID).Path -NoLogo -NoProfile -NonInteractive -File $suite
if ($LASTEXITCODE -ne 0 -or -not ($result -cmatch '^IGA worker identity offline tests passed \([1-9][0-9]* assertions\)\.$')) {
    throw 'Required worker identity suite failed or did not complete.'
}
$result


$suite = Join-Path $PSScriptRoot 'IgaStorageBinding.Tests.ps1'
if (-not (Test-Path -LiteralPath $suite -PathType Leaf)) { throw 'Required storage binding suite is missing.' }
$result = & (Get-Process -Id $PID).Path -NoLogo -NoProfile -NonInteractive -File $suite
if ($LASTEXITCODE -ne 0 -or -not ($result -cmatch '^IGA storage binding offline tests passed \([1-9][0-9]* assertions\)\.$')) {
    throw 'Required storage binding suite failed or did not complete.'
}
$result

Write-Host "IgaCore offline tests passed ($script:testCount assertions)."
