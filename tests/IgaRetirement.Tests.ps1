# All storage and directory traffic terminates at these in-memory fixtures.
$ErrorActionPreference = 'Stop'
$core = Import-Module (Join-Path $PSScriptRoot '../src/modules/IgaCore/IgaCore.psm1') -Force -PassThru
& $core {
    $script:checks = 0
    function Check([bool]$Condition, [string]$Name) {
        if (-not $Condition) { throw "Retirement assertion failed: $Name" }
        $script:checks++
        Write-Verbose "PASS $Name"
    }
    function Connect-IgaGraph {}
    function Get-MgRequestContext { [pscustomobject]@{ MaxRetry=0 } }
    function Get-IgaFoundationConfig { $script:foundation }
    function Get-IgaPersistenceMode { 'filesystem' }
    function Start-Sleep { $script:sleeps++ }
    function Invoke-IgaStorageRequest {
        param($Method, $ContainerName, $BlobName, $Body, [switch]$CreateOnly)
        if ($Method -eq 'GET') { return $script:blobs[$BlobName] }
        if ($Method -ne 'PUT') { throw 'Unexpected storage method.' }
        if ($ContainerName -eq 'state') {
            $script:saves++
            if ($script:saves -eq $script:failSave) { throw 'Simulated persistence failure.' }
        }
        $script:blobs[$BlobName] = $Body
    }
    function Invoke-MgGraphRequest {
        param($Method, $Uri, $Body, $OutputType)
        if ($Method -eq 'GET') {
            $script:lookups++
            if (-not $Uri.StartsWith('/beta/groups?')) { throw 'Unexpected lookup.' }
            return [pscustomobject]@{ value = $script:groups }
        }
        $script:calls.Add([pscustomobject]@{ method=$Method; uri=$Uri; body=$Body })
        if ($script:reactivation) { return }
        $checkpoint = ($script:blobs[$statePath] | ConvertFrom-Json).retirementInFlight
        Check ($checkpoint.objectId -eq $objectId -and $checkpoint.approvalToken -ceq $script:token) 'checkpoint before dispatch'
        if ($script:failure) { throw $script:failure }
    }

    $solution = [pscustomobject]@{ id='dynamic-department'; objectType='user' }
    $objectId = '11111111-1111-1111-1111-111111111111'
    $otherId = '22222222-2222-2222-2222-222222222222'
    $statePath = 'solutions/dynamic-department.json'
    function Start-Run([bool]$PlanOnly = $false) {
        $script:IgaContext = @{
            planOnly=$PlanOnly; foundation=$script:foundation; executionMode='discovery'
            report=New-IgaReport -PlanOnly $PlanOnly -Foundation $script:foundation -Solutions @($solution) -ExecutionMode discovery
        }
    }
    function Update-State {
        Update-IgaAttributeSolutionState -Solution $solution -Candidates @()
    }
    function Initialize-Fixture([string]$Action = 'delete') {
        $script:IgaReconciliationLock = @{ mode='test' }
        $script:calls = [Collections.Generic.List[object]]::new()
        $script:reactivation = $false
        $script:failure = ''
        $script:sleeps = $script:saves = $script:lookups = $script:failSave = 0
        $script:foundation = [pscustomobject]@{
            stateContainerName='state'; reportsContainerName='reports'; namePrefix='test'; catalogDisplayName='catalog'
            retirementGraceDays=14; retirementApprovals=@(); doNotManageTag='[custom-exclusion]'; maxMutationsPerRun=10
        }
        $script:groups = @([pscustomobject]@{
            id=$objectId; displayName='Example'; mailNickname='example'
            description=New-IgaManagedDescription -BaseDescription 'Example' -SolutionId $solution.id -Value Sales -ObjectType user
        })
        $script:state = [pscustomobject]@{
            solutionId=$solution.id; version=2; entries=@(); retirementHistory=@()
            lastSuccessfulRunAt=$null; lastExecutionMode=$null
            staleEntries=@([pscustomobject]@{
                value='Sales'; memberCount=2; displayName='Example'; mailNickname='example'; objectId=$objectId
                staleSince='2020-01-01'; firstSeenAt='2019-01-01'; lastSeenAt='2019-12-31'
            })
        }
        $script:blobs = @{ $statePath=($script:state | ConvertTo-Json -Depth 10) }
        Start-Run $true
        Update-State
        $report = $script:IgaContext.report
        $candidate = $report.lifecycle.pendingApproval[0]
        Check ($script:calls.Count -eq 0 -and $script:saves -eq 0 -and $script:lookups -eq 0) 'unapproved plan has no writes or nickname lookup'
        Check ($candidate.objectId -eq $objectId -and $candidate.approvalToken.Length -eq 24) 'plan issued an ID-bound token'
        $report.status = 'succeeded'
        $report.completedAt = Get-IgaUtcTimestamp
        Save-IgaRunReport -Report $report
        $script:issuedPath = $report.persistedRunPath
        $script:token = $candidate.approvalToken
        $request = @{ approvalToken=$script:token; action=$Action } | ConvertTo-Json -Compress
        $script:foundation.retirementApprovals = @(ConvertFrom-IgaRetirementApprovals "[$request]")
        Start-Run
    }
    function Expect-Rejection([string]$Name) {
        $failed = $false
        try { Update-State } catch { $failed = $true }
        Check $failed "$Name must fail"
        Check ($script:calls.Count -eq 0 -and $script:IgaContext.report.lifecycle.approvedActions.Count -eq 0) "$Name no approval or dispatch"
        $saved = $script:blobs[$statePath] | ConvertFrom-Json
        Check ($saved.retirementHistory.Count -eq $script:state.retirementHistory.Count -and $saved.staleEntries.Count -gt 0) "$Name no false completion"
    }

    Initialize-Fixture
    $request = '{"approvalToken":"' + $script:token + '","action":"delete"}'
    Check (@(ConvertFrom-IgaRetirementApprovals '[]').Count -eq 0) 'empty opt-in default'
    foreach ($bad in @(
        $request, "[$request,$request]", "[$request,$($request.Replace('delete','tombstone'))]",
        "[[$request]]", "[$($request.Replace('"delete"','["delete"]'))]",
        "[$($request.Replace('"delete"','"tombstone","action":"delete"'))]",
        "[$($request.Replace('delete','other'))]", '[{}]', '[null]'
    )) {
        $rejected = $false
        try { ConvertFrom-IgaRetirementApprovals $bad | Out-Null } catch { $rejected = $true }
        Check $rejected 'duplicate, ambiguous or invalid setting'
    }

    foreach ($action in 'delete','tombstone') {
        Initialize-Fixture $action
        Start-Run $true
        Update-State
        $plan = $script:IgaContext.report
        Check ($plan.impact.mutationCount -eq 1 -and $plan.lifecycle.approvedActions.Count -eq 1) "$action plan projects one"
        Check ($script:calls.Count -eq 0 -and $script:saves -eq 0) "$action plan does not persist completion"
        Check ($plan.lifecycle.pendingApproval[0].approvalToken -cne $script:token) 'a new report rotates the token'
        Start-Run
        Update-State
        $saved = $script:blobs[$statePath] | ConvertFrom-Json
        Check ($script:calls.Count -eq 1 -and $script:lookups -eq 2) "$action exactly once"
        Check ($saved.staleEntries.Count -eq 0 -and $saved.retirementHistory.Count -eq 1 -and
            $saved.retirementHistory[0].objectId -eq $objectId -and $null -eq $saved.PSObject.Properties['retirementInFlight']) "$action acknowledged"
        Check ($script:IgaContext.report.lifecycle.pendingApproval.Count -eq 0 -and $script:IgaContext.pendingMutationApprovals -eq 0) "$action gate consumed"
        $call = $script:calls[0]
        if ($action -eq 'delete') {
            Check ($call.method -eq 'DELETE' -and $call.uri -ceq "/v1.0/groups/$objectId") 'exact delete'
        } else {
            Check ($call.method -eq 'PATCH' -and $call.uri -ceq "/beta/groups/$objectId" -and $call.body.membershipRuleProcessingState -eq 'Paused') 'exact tombstone'
        }

        foreach ($failure in '429', '503', 'unknown timeout') {
            Initialize-Fixture $action
            $script:failure = $failure
            $failed = $false
            try { Update-State } catch { $failed = $true }
            Check ($failed -and $script:calls.Count -eq 1 -and $script:sleeps -eq 0) "$action $failure one attempt"
            Check ($script:IgaContext.report.lifecycle.approvedActions.Count -eq 0) "$action $failure no completed action"
            $script:calls.Clear()
            Start-Run
            Expect-Rejection "$action $failure restart"
        }
        Initialize-Fixture $action
        $script:failSave = 2
        $failed = $false
        try { Update-State } catch { $failed = $true }
        Check ($failed -and $script:calls.Count -eq 1) "$action failed final save"
        $script:calls.Clear()
        Start-Run
        Expect-Rejection "$action failed final save restart"
    }

    # The live SDK policy read runs after the retirement checkpoint. Exercise
    # the real storage binding and lease checks across that exact boundary.
    & {
        function Get-IgaPersistenceMode { 'blob' }
        function Get-IgaStorageSettings {
            @{ mode='blob'; state='state'; reports='reports'; blob=$script:blob
               leaseUri="$($script:blob)state/locks/reconciliation.lock" }
        }
        function Get-MgRequestContext {
            $script:policyReads++
            if ($script:policyReads -eq 1) {
                $script:checkpointJson = $script:blobs[$statePath]
                switch ($case) {
                    'destination' { $script:blob = 'https://changed.invalid/' }
                    'renewal' {
                        $script:IgaStorageHealth.bindingLost = $true
                        $script:IgaStorageHealth.lost = $true
                    }
                }
            }
            [pscustomobject]@{ MaxRetry=0 }
        }

        foreach ($case in 'stable','destination','renewal') {
            Initialize-Fixture tombstone
            $script:blob = 'https://fixture.invalid/'
            $script:policyReads = 0
            $script:checkpointJson = $null
            $script:IgaStorageBinding = $null
            $script:IgaStorageInvalid = $false
            $script:IgaStorageHealth = [hashtable]::Synchronized(@{
                bindingLost=$false; lost=$false; lastRenewedAt=[Environment]::TickCount64
            })
            $script:IgaReconciliationLock = @{
                mode='blob'; uri=(Get-IgaStorageSettings).leaseUri
                renewal=@{ state=$script:IgaStorageHealth; handle=@{ IsCompleted=$false } }
            }
            $blocked = $false
            try { Update-State } catch {
                if (-not ($_.Exception.Data['IgaLeaseLost'] -and $_.Exception.Data['IgaStorageInvalid'])) { throw }
                $blocked = $true
            }
            $intent = ($script:checkpointJson | ConvertFrom-Json).retirementInFlight
            Check ($intent.action -ceq 'tombstone' -and $intent.objectId -ceq $objectId -and
                $intent.approvalToken -ceq $script:token) "$case exact checkpoint before policy read"
            $unchanged = $script:blobs[$statePath] -ceq $script:checkpointJson
            Write-Host "Retirement policy read $case blocked=$blocked dispatches=$($script:calls.Count) unchangedIntent=$unchanged"
            if ($case -eq 'stable') {
                Check (!$blocked -and $script:calls.Count -eq 1 -and $script:calls[0].method -ceq 'PATCH' -and
                    $script:calls[0].body.membershipRuleProcessingState -ceq 'Paused' -and
                    ($script:blobs[$statePath] | ConvertFrom-Json).retirementHistory.Count -eq 1) 'stable bound tombstone'
                continue
            }
            Check ($blocked -and $script:IgaStorageHealth.lost -and $script:IgaStorageHealth.bindingLost) "$case permanently lost"
            Check ($unchanged -and $script:saves -eq 1 -and !$script:IgaContext.pendingMutationApprovals -and
                !$script:IgaContext.report.lifecycle.approvedActions.Count) "$case pending intent preserved without approval"
            Check (!$script:calls.Count -and !$script:sleeps -and $script:policyReads -eq 1) "$case zero dispatches after policy drift"
        }
        $script:IgaStorageBinding = $script:IgaStorageHealth = $null
        $script:IgaStorageInvalid = $false
    }

    foreach ($case in 'absent','duplicate-group','other-id','array-id','other-nickname','unowned','other-value','other-solution',
        'other-type','duplicate-marker','default-tag','custom-tag','flag','missing-report','missing-bound','duplicate-issued',
        'altered-report','failed-report','duplicate-report-id','not-pending','wrong-state','changed-value','blocked-report','wrong-token','prior-completion','duplicate-state','impact','lease','checkpoint') {
        Initialize-Fixture
        $group = $script:groups[0]
        $issued = $script:blobs[$script:issuedPath] | ConvertFrom-Json -Depth 100
        switch ($case) {
            'absent' { $script:groups = @() }
            'duplicate-group' { $script:groups += $group }
            'other-id' { $group.id = $otherId }
            'array-id' { $group.id = @($objectId) }
            'other-nickname' { $group.mailNickname = 'other' }
            'unowned' { $group.description = 'Example' }
            'other-value' { $group.description = $group.description.Replace('Sales','Finance') }
            'other-solution' { $group.description = $group.description.Replace('dynamic-department','other') }
            'other-type' { $group.description = $group.description.Replace('ObjectType=user','ObjectType=device') }
            'duplicate-marker' { $group.description = "ManagedBy=other`n" + $group.description }
            'default-tag' { $group.description += "`n[iga:do-not-manage]" }
            'custom-tag' { $group.description += "`n[CUSTOM-EXCLUSION]" }
            'flag' { $group | Add-Member igaManagementExcluded $true }
            'missing-report' { $script:blobs.Remove('latest.json') }
            'duplicate-issued' { $issued.lifecycle.pendingApproval += $issued.lifecycle.pendingApproval[0] }
            'altered-report' { $issued.lifecycle.pendingApproval[0].objectId = $otherId }
            'duplicate-report-id' {
                $duplicate = $issued.lifecycle.pendingApproval[0].PSObject.Copy()
                $duplicate.approvalToken = 'b' * 24
                $issued.lifecycle.pendingApproval += $duplicate
            }
            'not-pending' { $issued.lifecycle.pendingApproval[0].pendingApproval = $false }
            'wrong-state' { $script:state.solutionId = 'other' }
            'changed-value' { $script:state.staleEntries[0].value = 'Finance' }
            'blocked-report' { $issued.impact.blocked = $true }
            'failed-report' { $issued.status = 'failed' }
            'wrong-token' { $script:foundation.retirementApprovals[0].approvalToken = 'a' * 24 }
            'prior-completion' { $script:state.retirementHistory = @(@{ approvalToken=$script:token }) }
            'duplicate-state' { $script:state.staleEntries += $script:state.staleEntries[0] }
            'impact' { $script:foundation.maxMutationsPerRun=1; $script:IgaContext.report.impact.mutationCount=1 }
            'lease' { $script:IgaReconciliationLock=$null }
            'checkpoint' { $script:failSave=1 }
        }
        $script:blobs[$statePath] = $script:state | ConvertTo-Json -Depth 10
        $script:blobs[$script:issuedPath] = $issued | ConvertTo-Json -Depth 100
        if ($case -eq 'missing-bound') { $script:blobs.Remove($script:issuedPath) }
        Expect-Rejection $case
        if ($case -in 'lease','checkpoint') {
            Check ($script:IgaContext.pendingMutationApprovals -eq 0) "$case no leftover mutation allowance"
        }
    }

    foreach ($case in 'missing-id','invalid-id','array-id','zero-id','changed-id','in-grace','no-approval','stored-exclusion','denied','outside-allow-list') {
        Initialize-Fixture
        $entry = $script:state.staleEntries[0]
        switch ($case) {
            'stored-exclusion' { $entry | Add-Member igaManagementExcluded $true }
            'denied' { $solution | Add-Member denyList @('SALES') }
            'outside-allow-list' { $solution | Add-Member allowList @('Finance') }
            'missing-id' { $entry.PSObject.Properties.Remove('objectId') }
            'invalid-id' { $entry.objectId = 'plan-other' }
            'array-id' { $entry.objectId = @($objectId) }
            'zero-id' { $entry.objectId = [guid]::Empty.ToString() }
            'changed-id' { $entry.objectId = $otherId }
            'in-grace' { $entry.staleSince = Get-IgaUtcTimestamp }
            'no-approval' { $script:foundation.retirementApprovals = @() }
        }
        $script:blobs[$statePath] = $script:state | ConvertTo-Json -Depth 10
        Update-State
        $saved = $script:blobs[$statePath] | ConvertFrom-Json
        Check ($script:calls.Count -eq 0 -and $script:lookups -eq 0 -and $saved.staleEntries.Count -eq 1 -and
            $saved.retirementHistory.Count -eq 0) "$case never dispatches or completes"
        $solution.PSObject.Properties.Remove('allowList')
        $solution.PSObject.Properties.Remove('denyList')
        if ($case -notin 'no-approval','changed-id') {
            Check (-not $saved.staleEntries[0].approvalToken) "$case no token"
        }
    }
    Initialize-Fixture
    Update-IgaAttributeSolutionState -Solution $solution -Candidates @($script:state.staleEntries[0])
    Check ($script:lookups -eq 0 -and $script:calls.Count -eq 0) 'reappearing value is not stale'

    Initialize-Fixture
    $script:groups[0].description += "`n[iga:do-not-manage]"
    $excludedGroup = Ensure-IgaGroup -DisplayName Example -MailNickname example -Description Demo -SolutionId $solution.id
    Check ($excludedGroup.igaManagementExcluded -and $script:calls.Count -eq 0) 'custom exclusion does not replace the built-in tag'

    Initialize-Fixture
    $oldToken = $script:token
    $script:foundation.retirementApprovals = @()
    Start-Run $true
    Update-State
    $later = $script:IgaContext.report
    $later.status = 'succeeded'
    $later.completedAt = Get-IgaUtcTimestamp
    Save-IgaRunReport -Report $later
    $script:foundation.retirementApprovals = @([pscustomobject]@{approvalToken=$oldToken;action='delete'})
    Start-Run
    Expect-Rejection 'superseded report token'

    # A lost response can leave a real paused group visible in the next discovery.
    Initialize-Fixture tombstone
    $group = $script:groups[0]
    $group.mailNickname = 'test-department-sales'
    $group | Add-Member groupTypes @('DynamicMembership')
    $group | Add-Member membershipRule '(user.department -eq "Sales")'
    $group | Add-Member membershipRuleProcessingState 'On'
    $script:state.staleEntries[0].mailNickname = $group.mailNickname
    $script:blobs[$statePath] = $script:state | ConvertTo-Json -Depth 10
    $script:failure = 'synthetic lost response'
    try { Update-State } catch { if ($_.Exception.Message -notlike '*Retirement was not confirmed*') { throw } }
    Check ($script:calls.Count -eq 1 -and $script:calls[0].body.membershipRuleProcessingState -eq 'Paused') 'initial tombstone'
    $group.membershipRuleProcessingState = 'Paused'
    $group.description = $script:calls[0].body.description
    $held = $script:blobs[$statePath]
    $script:calls.Clear()
    $script:saves = $script:lookups = 0
    $script:failure = ''
    $script:reactivation = $true
    Start-Run
    function Resolve-IgaAttributeCandidates {
        [pscustomobject]@{ suppressedValues=@(); candidates=@([pscustomobject]@{ value='Sales'; memberCount=2 }) }
    }
    function Ensure-IgaGroupOwners {}
    $solution | Add-Member nameSegment 'department'
    $solution | Add-Member descriptionPrefix 'Department'
    $solution | Add-Member ruleProperty 'department'
    $solution | Add-Member enableAccessPackageSync $false
    function Discover { Invoke-IgaAttributeGroupSolution -Foundation $script:foundation -Catalog $null -Solution $solution }
    function Expect-Hold([scriptblock]$Action) {
        $blocked = $false
        try { & $Action } catch { $blocked = $_.Exception.Message -like '*prior retirement outcome is unresolved*' }
        Check ($blocked -and !$script:calls.Count -and !$script:lookups -and !$script:saves -and
            $script:blobs[$statePath] -ceq $held) 'hold before discovery or maintenance, unchanged checkpoint'
    }
    Expect-Hold { Discover }
    $solution | Add-Member targetObjectKeyPath 'id'
    Expect-Hold { Sync-IgaBridgeDeviceAssignments -Solution $solution }

    # Shared catalog and bootstrap operations must also wait for the selected state.
    $solution | Add-Member kind 'attribute-group'
    $solution.enableAccessPackageSync = $true
    $script:foundation | Add-Member emergencyGroupEnabled $true
    $script:foundation | Add-Member emergencyGroupNameSegment 'emergency'
    $script:shared = $script:reads = $script:released = 0
    function Enter-IgaReconciliationLock { @{ mode='test' } }
    function Exit-IgaReconciliationLock { $script:released++ }
    function Get-IgaSelectedSolutions { $solution }
    function Write-IgaHealthTelemetry {}
    function Save-IgaRunReport { $script:shared++ }
    function Ensure-IgaCatalog { $script:shared++ }
    & {
        function Ensure-IgaGroup { $script:shared++ }
        function Invoke-IgaStorageRequest {
            param($Method,$ContainerName,$BlobName)
            if ($Method -ne 'GET' -or $BlobName -cne $statePath -or !$script:IgaReconciliationLock) {
                throw 'Unexpected write, unselected read or pre-lease read'
            }
            $script:reads++
            $script:blobs[$BlobName]
        }
        Expect-Hold { Invoke-IgaReconciliation -ExecutionMode discovery }
        $script:foundation.emergencyGroupEnabled = $false
        Expect-Hold { Invoke-IgaReconciliation }
    }
    Check ($script:reads -eq 2 -and $script:released -eq 2 -and !$script:shared) 'leased selected preflight before shared work'
    $solution.enableAccessPackageSync = $false
    $script:blobs[$statePath] = $script:state | ConvertTo-Json -Depth 10
    $script:IgaReconciliationLock = @{ mode='test' }
    Start-Run
    Discover
    Check ($script:calls.Count -eq 1 -and $script:calls[0].method -eq 'PATCH' -and
        $script:calls[0].uri -ceq "/beta/groups/$objectId" -and $script:calls[0].body.membershipRuleProcessingState -eq 'On' -and
        $script:saves -eq 1) 'ordinary discovery still reconciles without a hold'

    Write-Host "IGA retirement offline tests passed ($script:checks assertions)."
}
