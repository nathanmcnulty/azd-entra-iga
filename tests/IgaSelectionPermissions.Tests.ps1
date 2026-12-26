#Requires -Version 7.6
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'scripts/Get-IgaRequiredGraphPermissions.ps1')
$config = Join-Path $root 'src/config'
$checks = 0
function Assert-Roles([string]$Name, [string[]]$Actual, [string[]]$Expected) {
    $script:checks++
    if ((@($Actual | Sort-Object -Unique) -join '|') -cne (@($Expected | Sort-Object -Unique) -join '|')) { throw "Role mismatch: $Name" }
}
$groups = @('Group.ReadWrite.All','GroupMember.Read.All','User.Read.All')
$starter = $groups + @('Application.ReadWrite.All','AppRoleAssignment.ReadWrite.All','EntitlementManagement.ReadWrite.All')
Assert-Roles 'group only' @(Get-IgaRequiredGraphPermissions -ConfigRoot $config -ProfileIds '' -SolutionIds 'dynamic-department' -PimGroupConfigJson '' -ProfileSelectionWasProvided $true) $groups
Assert-Roles 'device group' @(Get-IgaRequiredGraphPermissions -ConfigRoot $config -ProfileIds '' -SolutionIds 'dynamic-device-enrollment-profile' -PimGroupConfigJson '' -ProfileSelectionWasProvided $true) ($groups + 'Device.Read.All')
Assert-Roles 'default starter' @(Get-IgaRequiredGraphPermissions -ConfigRoot $config -ProfileIds '' -SolutionIds '' -PimGroupConfigJson '' -ProfileSelectionWasProvided $false) $starter
Assert-Roles 'secure app' @(Get-IgaRequiredGraphPermissions -ConfigRoot $config -ProfileIds '' -SolutionIds 'secure-app-azure-cli' -PimGroupConfigJson '' -ProfileSelectionWasProvided $true) $starter
Assert-Roles 'empty' @(Get-IgaRequiredGraphPermissions -ConfigRoot $config -ProfileIds '' -SolutionIds '' -PimGroupConfigJson '' -ProfileSelectionWasProvided $true) @()
Assert-Roles 'empty with unrelated PIM' @(Get-IgaRequiredGraphPermissions -ConfigRoot $config -ProfileIds '' -SolutionIds '' -PimGroupConfigJson '[{"solutionId":"secure-app-azure-cli"}]' -ProfileSelectionWasProvided $true) @()
Assert-Roles 'unselected PIM' @(Get-IgaRequiredGraphPermissions -ConfigRoot $config -ProfileIds '' -SolutionIds 'dynamic-department' -PimGroupConfigJson '[{"solutionId":"secure-app-azure-cli"}]' -ProfileSelectionWasProvided $true) $groups
Assert-Roles 'selected PIM' @(Get-IgaRequiredGraphPermissions -ConfigRoot $config -ProfileIds '' -SolutionIds 'secure-app-azure-cli' -PimGroupConfigJson '[{"solutionId":"secure-app-azure-cli"}]' -ProfileSelectionWasProvided $true) ($starter + 'PrivilegedAccess.ReadWrite.AzureADGroup')
foreach ($bad in @('{','{}','[1]','[null]','[true]','null')) {
    $refused = $false
    try { Get-IgaRequiredGraphPermissions -ConfigRoot $config -ProfileIds '' -SolutionIds 'dynamic-department' -PimGroupConfigJson $bad -ProfileSelectionWasProvided $true | Out-Null } catch { $refused = $true }
    $checks++; if (-not $refused) { throw 'Malformed PIM selection was accepted.' }
}
$foundation = Get-Content (Join-Path $config 'foundation.json') -Raw | ConvertFrom-Json
$sync = Get-Content (Join-Path $config 'solutions/dynamic-department.json') -Raw | ConvertFrom-Json
$sync.enableAccessPackageSync = $true
Assert-Roles 'access sync without secure apps' @(Get-IgaSelectedGraphPermissions -Foundation $foundation -Solutions @($sync)) ($groups + 'EntitlementManagement.ReadWrite.All')
foreach ($invalid in @('true',1)) {
    $sync.enableAccessPackageSync = $invalid; $refused = $false
    try { Get-IgaSelectedGraphPermissions -Foundation $foundation -Solutions @($sync) | Out-Null } catch { $refused = $true }
    $checks++; if (-not $refused) { throw 'Malformed sync flag was accepted.' }
}
$sync.enableAccessPackageSync = $true; $sync.objectType = 'device'; $refused = $false
try { Get-IgaSelectedGraphPermissions -Foundation $foundation -Solutions @($sync) | Out-Null } catch { $refused = $true }
$checks++; if (-not $refused) { throw 'Device access-package sync was accepted.' }

$module = Import-Module (Join-Path $root 'src/modules/IgaCore/IgaCore.psm1') -Force -PassThru
& $module {
    $foundation = [pscustomobject]@{
        profileIds = @('starter-core')
        directSolutions = @('dynamic-device-enrollment-profile')
    }
    $configured = @(Get-IgaSelectedSolutions -Foundation $foundation)
    $empty = @(Get-IgaSelectedSolutions -Foundation $foundation -RequestedSolutionIds @())
    if ($configured.Count -lt 2 -or ($configured.id -join ',') -cne ($empty.id -join ',')) {
        throw 'An empty request must use the configured profile and direct selection.'
    }
    $subset = @(Get-IgaSelectedSolutions -Foundation $foundation -RequestedSolutionIds @('DYNAMIC-DEVICE-ENROLLMENT-PROFILE', 'dynamic-device-enrollment-profile'))
    if ($subset.Count -ne 1 -or $subset[0].id -cne 'dynamic-device-enrollment-profile') {
        throw 'An enabled subset must be selected case-insensitively and deduplicated.'
    }

    Set-Item Function:Get-IgaFoundationConfig { [pscustomobject]@{ profileIds = @(); directSolutions = @('dynamic-department') } }
    Set-Item Function:Enter-IgaReconciliationLock { throw 'Selection validation must run before lease acquisition.' }
    $refused = $false
    try {
        Invoke-IgaReconciliation -PlanOnly $true -RequestedSolutionIds @('dynamic-department', 'dynamic-device-enrollment-profile') | Out-Null
    }
    catch [System.ArgumentException] {
        if ($_.Exception.ParamName -cne 'RequestedSolutionIds') { throw }
        $refused = $true
    }
    if (-not $refused) { throw 'A plan may request only configured solutions.' }
}
$checks += 3
Remove-Module $module

# Exercise the real reconciliation coordinator and group driver. Only external
# discovery, persistence and lease boundaries are replaced. Any catalog access
# in a group-only run fails before it can be mistaken for successful behavior.
foreach ($case in @('group-plan','group-apply','bridge-discovery','sync','secure','invalid-sync')) {
    $module = Import-Module (Join-Path $root 'src/modules/IgaCore/IgaCore.psm1') -Force -PassThru
    $observed = & $module {
        param($Case)
        $script:selectionCase = $Case
        $script:catalogCalls = 0; $script:reportCalls = 0; $script:exitCalls = 0; $script:groupCalls = 0
        Set-Item Function:Get-IgaSolutionState { }
        Set-Item Function:Enter-IgaReconciliationLock { [pscustomobject]@{ fixture = $true } }
        Set-Item Function:Assert-IgaReconciliationLock { }
        Set-Item Function:Exit-IgaReconciliationLock { param($Lock) $script:exitCalls++ }
        Set-Item Function:Save-IgaRunReport { param($Report) $script:reportCalls++ }
        Set-Item Function:Write-IgaHealthTelemetry { param($Report) }
        Set-Item Function:Invoke-IgaGraphRequest { throw 'Graph transport is forbidden in this fixture.' }
        Set-Item Function:Resolve-IgaAttributeCandidates { param($Solution) @{ candidates = if($script:selectionCase -in @('group-plan','group-apply')){@([pscustomobject]@{value='Engineering';memberCount=2})}else{@()}; suppressedValues = @() } }
        Set-Item Function:Get-IgaGroupByMailNickname { param($MailNickname) $null }
        Set-Item Function:Ensure-IgaGroup { $script:groupCalls++; [pscustomobject]@{ id='fixture-group' } }
        Set-Item Function:Update-IgaAttributeSolutionState { param($Solution,$Candidates) }
        Set-Item Function:Ensure-IgaCatalog {
            param($DisplayName)
            $script:catalogCalls++
            if ($script:selectionCase -notin @('sync','secure')) { throw 'Unselected catalog was accessed.' }
            [pscustomobject]@{ id = 'fixture-catalog' }
        }
        Set-Item Function:Invoke-IgaSecureAppSolution {
            param($Foundation,$Catalog,$Solution)
            if ($null -eq $Catalog -or $Catalog.id -ne 'fixture-catalog') { throw 'Secure app lost its catalog.' }
        }
        $originalSelection = ${function:Get-IgaSelectedSolutions}
        $script:fixtureSelection = & $originalSelection -Foundation ([pscustomobject]@{ profileIds=@();directSolutions=@($(if($Case -eq 'secure'){'secure-app-azure-cli'}elseif($Case -eq 'bridge-discovery'){'bridge-device-compliance-state'}else{'dynamic-department'})) })
        if ($Case -eq 'sync') { $script:fixtureSelection.enableAccessPackageSync = $true }
        if ($Case -eq 'invalid-sync') { $script:fixtureSelection.enableAccessPackageSync = 'true' }
        Set-Item Function:Get-IgaSelectedSolutions { param($Foundation,$RequestedSolutionIds) $script:fixtureSelection }
        $mode = if ($Case -eq 'bridge-discovery') { 'discovery' } else { 'reconcile' }
        if ($Case -eq 'invalid-sync') {
            $refused = $false
            try { Invoke-IgaReconciliation -PlanOnly $true -ExecutionMode $mode | Out-Null } catch { $refused = $true }
            return [pscustomobject]@{refused=$refused;catalogCalls=$script:catalogCalls;reportCalls=$script:reportCalls;exitCalls=$script:exitCalls;groupCalls=$script:groupCalls}
        }
        $report = Invoke-IgaReconciliation -PlanOnly ($Case -ne 'group-apply') -ExecutionMode $mode
        [pscustomobject]@{ status=$report.status;catalogCalls=$script:catalogCalls;reportCalls=$script:reportCalls;exitCalls=$script:exitCalls;groupCalls=$script:groupCalls }
    } $case
    $checks++
    if ($case -eq 'invalid-sync') {
        if (-not $observed.refused -or $observed.catalogCalls -ne 0 -or $observed.reportCalls -ne 0 -or $observed.exitCalls -ne 0 -or $observed.groupCalls -ne 0) { throw 'Invalid config reached runtime side effects.' }
        Remove-Module $module
        continue
    }
    $expectedCatalog = if ($case -in @('sync','secure')) { 1 } else { 0 }
    if ($observed.status -ne 'succeeded' -or $observed.catalogCalls -ne $expectedCatalog -or $observed.reportCalls -ne 1 -or $observed.exitCalls -ne 1) { throw "Coordinator selection contract failed: $case" }
    if ($case -in @('group-plan','group-apply') -and $observed.groupCalls -ne 1) { throw 'Group-only case did not exercise its group operation.' }
    Remove-Module $module
}
Write-Output "IGA selected-permission and catalog checks passed ($checks assertions; no cloud operations)."
