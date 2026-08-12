$ErrorActionPreference = 'Stop'

$modulePath = Join-Path (Join-Path (Join-Path $PSScriptRoot '..') 'src\modules\IgaCore') 'IgaCore.psm1'
$module = Import-Module $modulePath -Force -PassThru

function Invoke-IgaPrivateFunction {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][hashtable]$Arguments
    )

    & $module { param($FunctionName, $FunctionArguments) & $FunctionName @FunctionArguments } $Name $Arguments
}

$failures = New-Object System.Collections.Generic.List[string]
function Assert-IgaEqual {
    param([string]$Name, [object]$Actual, [object]$Expected)
    if ($Actual -cne $Expected) {
        $failures.Add("$Name expected '$Expected' but received '$Actual'.") | Out-Null
    }
}

function Assert-IgaTrue {
    param([string]$Name, [bool]$Condition)
    if (-not $Condition) {
        $failures.Add("$Name expected true but received false.") | Out-Null
    }
}

foreach ($functionName in @('Enter-IgaReconciliationLock', 'Exit-IgaReconciliationLock', 'Ensure-IgaGroupMembers', 'Complete-IgaReportHealth', 'Write-IgaHealthTelemetry', 'Save-IgaLockObservation')) {
    $functionExists = & $module { param($Name) $null -ne (Get-Command -Name $Name -CommandType Function -ErrorAction SilentlyContinue) } $functionName
    Assert-IgaTrue -Name "$functionName module scope" -Condition $functionExists
}

$stableA = Invoke-IgaPrivateFunction -Name 'ConvertTo-IgaStableMailNickname' -Arguments @{ ReadableValue = 'IGA Finance'; StableKey = 'dynamic-department|Finance'; MaxLength = 64 }
$stableB = Invoke-IgaPrivateFunction -Name 'ConvertTo-IgaStableMailNickname' -Arguments @{ ReadableValue = 'IGA Finance'; StableKey = 'dynamic-department|Finance'; MaxLength = 64 }
$stableOther = Invoke-IgaPrivateFunction -Name 'ConvertTo-IgaStableMailNickname' -Arguments @{ ReadableValue = 'IGA Finance'; StableKey = 'dynamic-department|finance-2'; MaxLength = 64 }
Assert-IgaEqual -Name 'Stable nickname repeatability' -Actual $stableA -Expected $stableB
Assert-IgaTrue -Name 'Stable nickname collision suffix' -Condition ($stableA -ne $stableOther)
Assert-IgaTrue -Name 'Stable nickname length' -Condition ($stableA.Length -le 64)

$encoded = Invoke-IgaPrivateFunction -Name 'ConvertTo-IgaDynamicRuleLiteral' -Arguments @{ Value = 'Ops`" ) -or (user.department -eq "All' }
Assert-IgaEqual -Name 'Dynamic rule escaping' -Actual $encoded -Expected 'Ops```" ) -or (user.department -eq `"All'
$composed = 'Cafe' + [char]0x0301
$normalized = Invoke-IgaPrivateFunction -Name 'ConvertTo-IgaDynamicRuleLiteral' -Arguments @{ Value = $composed }
Assert-IgaEqual -Name 'Dynamic rule Unicode normalization' -Actual $normalized -Expected ("Caf{0}" -f [char]0x00e9)

$ownedGroup = [pscustomobject]@{ description = "ManagedBy=azd-entra-iga`nManagedVersion=1`nSolutionId=dynamic-department-extra" }
$ownership = Invoke-IgaPrivateFunction -Name 'Test-IgaManagedGroupOwnership' -Arguments @{ Group = $ownedGroup; SolutionId = 'dynamic-department' }
Assert-IgaTrue -Name 'Exact solution ownership matching' -Condition (-not $ownership)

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
    lifecycle = [ordered]@{ pendingApproval = @([pscustomobject]@{ solutionId = 'dynamic-a' }) }
    health = $null
}
Invoke-IgaPrivateFunction -Name 'Complete-IgaReportHealth' -Arguments @{ Report = $healthReport }
Assert-IgaEqual -Name 'Health schema version' -Actual $healthReport.health.schemaVersion -Expected 1
Assert-IgaEqual -Name 'Health pending retirement count' -Actual $healthReport.health.pendingRetirementCount -Expected 1
Assert-IgaEqual -Name 'Health membership count' -Actual $healthReport.health.membershipChangeCount -Expected 2
Assert-IgaEqual -Name 'Health authorization warning count' -Actual $healthReport.health.authorizationWarningCount -Expected 1
Assert-IgaEqual -Name 'Health unresolved bootstrap count' -Actual $healthReport.health.unresolvedBootstrapCount -Expected 1
Assert-IgaTrue -Name 'Health omits raw operation details' -Condition (-not (($healthReport.health | ConvertTo-Json -Depth 20) -match 'redacted-by-summary'))

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$workflowJson = Get-Content -Raw -Path (Join-Path $repositoryRoot 'src\config\workflow-scenarios.json')
$postdeploy = Get-Content -Raw -Path (Join-Path $repositoryRoot 'scripts\postdeploy.ps1')
$authBicep = Get-Content -Raw -Path (Join-Path $repositoryRoot 'infra\app\api.bicep')
$monitoringBicep = Get-Content -Raw -Path (Join-Path $repositoryRoot 'infra\app\monitoring.bicep')
Assert-IgaTrue -Name 'Workflow uses managed identity' -Condition ($workflowJson -match 'ManagedServiceIdentity')
Assert-IgaTrue -Name 'Workflow has no function key' -Condition ($workflowJson -notmatch 'x-functions-key|functionKey')
Assert-IgaTrue -Name 'Postdeploy uses bearer token' -Condition ($postdeploy -match 'az account get-access-token')
Assert-IgaTrue -Name 'Postdeploy has no key retrieval' -Condition ($postdeploy -notmatch 'functionapp keys list|x-functions-key')
Assert-IgaTrue -Name 'Postdeploy guards excluded local callers' -Condition ($postdeploy -match 'IGA_ALLOW_LOCAL_POSTDEPLOY_CALLER')
Assert-IgaTrue -Name 'Easy Auth requires authentication' -Condition ($authBicep -match "requireAuthentication: true")
Assert-IgaTrue -Name 'Monitoring covers health trace' -Condition ($monitoringBicep -match 'IgaReconciliationHealth')
Assert-IgaTrue -Name 'Monitoring uses largest per-target membership change' -Condition ($monitoringBicep -match 'Health\.largestMembershipChange')

$savedProfileIds = $env:IGA_PROFILE_IDS
$savedSolutionIds = $env:IGA_SOLUTION_IDS
$savedPrefix = $env:IGA_NAME_PREFIX
try {
    $env:IGA_PROFILE_IDS = ''
    $env:IGA_SOLUTION_IDS = 'secure-app-azure-cli'
    $env:IGA_NAME_PREFIX = 'iga-test'
    $foundation = Invoke-IgaPrivateFunction -Name 'Get-IgaFoundationConfig' -Arguments @{}
    Assert-IgaEqual -Name 'Explicit empty profile count' -Actual @($foundation.profileIds).Count -Expected 0
    Assert-IgaEqual -Name 'Direct solution count' -Actual @($foundation.directSolutions).Count -Expected 1
}
finally {
    $env:IGA_PROFILE_IDS = $savedProfileIds
    $env:IGA_SOLUTION_IDS = $savedSolutionIds
    $env:IGA_NAME_PREFIX = $savedPrefix
}

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Error $_ -ErrorAction Continue }
    exit 1
}

Write-Host 'IgaCore targeted tests passed.'
