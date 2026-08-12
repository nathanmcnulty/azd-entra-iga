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

foreach ($functionName in @('Enter-IgaReconciliationLock', 'Exit-IgaReconciliationLock', 'Ensure-IgaGroupMembers')) {
    $functionExists = & $module { param($Name) $null -ne (Get-Command -Name $Name -CommandType Function -ErrorAction SilentlyContinue) } $functionName
    Assert-IgaTrue -Name "$functionName module scope" -Condition $functionExists
}

Assert-IgaTrue -Name 'Object ID classification' -Condition (Invoke-IgaPrivateFunction -Name 'Test-IgaDirectoryObjectId' -Arguments @{ Value = '11111111-1111-1111-1111-111111111111' })
Assert-IgaTrue -Name 'UPN classification' -Condition (-not (Invoke-IgaPrivateFunction -Name 'Test-IgaDirectoryObjectId' -Arguments @{ Value = 'admin@contoso.com' }))

$usableUser = Invoke-IgaPrivateFunction -Name 'Get-IgaBootstrapUserUsability' -Arguments @{ User = [pscustomobject]@{ id = '1'; userType = 'Member'; accountEnabled = $true } }
$guestUser = Invoke-IgaPrivateFunction -Name 'Get-IgaBootstrapUserUsability' -Arguments @{ User = [pscustomobject]@{ id = '2'; userType = 'Guest'; accountEnabled = $true } }
$disabledUser = Invoke-IgaPrivateFunction -Name 'Get-IgaBootstrapUserUsability' -Arguments @{ User = [pscustomobject]@{ id = '3'; userType = 'Member'; accountEnabled = $false } }
Assert-IgaTrue -Name 'Enabled member usability' -Condition $usableUser.usable
Assert-IgaEqual -Name 'Guest rejection code' -Actual $guestUser.code -Expected 'guest'
Assert-IgaEqual -Name 'Disabled rejection code' -Actual $disabledUser.code -Expected 'disabled'

$templates = (Get-Content -Raw (Join-Path (Join-Path $PSScriptRoot '..\src\config') 'policy-templates.json') | ConvertFrom-Json -Depth 100).templates
$shortPolicy = Invoke-IgaPrivateFunction -Name 'New-IgaAccessPackagePolicyBody' -Arguments @{
    AccessPackage = [pscustomobject]@{ id = 'package-1' }
    Template = ($templates | Where-Object id -eq 'short-lived-admin-approval')
    Config = [pscustomobject]@{ requestorObjectIds = @('11111111-1111-1111-1111-111111111111'); approverObjectIds = @('22222222-2222-2222-2222-222222222222'); durationInDays = 2 }
}
Assert-IgaTrue -Name 'Policy ownership marker' -Condition ($shortPolicy.description.StartsWith('[azd-entra-iga:policy:short-lived-admin-approval]'))
Assert-IgaEqual -Name 'Policy expiration duration' -Actual $shortPolicy.expiration.duration -Expected 'P2D'

$missingApproverRejected = $false
try {
    Invoke-IgaPrivateFunction -Name 'New-IgaAccessPackagePolicyBody' -Arguments @{
        AccessPackage = [pscustomobject]@{ id = 'package-1' }
        Template = ($templates | Where-Object id -eq 'short-lived-admin-approval')
        Config = [pscustomobject]@{ requestorObjectIds = @('11111111-1111-1111-1111-111111111111'); approverObjectIds = @() }
    } | Out-Null
}
catch { $missingApproverRejected = $_.Exception.Message -match 'explicit approverObjectIds' }
Assert-IgaTrue -Name 'Policy explicit approver validation' -Condition $missingApproverRejected

$pimSettings = Invoke-IgaPrivateFunction -Name 'Get-IgaPimGroupSettings' -Arguments @{ Config = [pscustomobject]@{ principalObjectIds = @('11111111-1111-1111-1111-111111111111'); accessId = 'member'; eligibilityDurationDays = 14; activationDurationHours = 2; requireMfa = $true; requireJustification = $true; requireApproval = $true; approverObjectIds = @('22222222-2222-2222-2222-222222222222'); authenticationContextId = 'c1' } }
Assert-IgaEqual -Name 'PIM eligibility duration' -Actual $pimSettings.eligibilityDurationDays -Expected 14
Assert-IgaTrue -Name 'PIM MFA requirement' -Condition $pimSettings.requireMfa
Assert-IgaEqual -Name 'PIM forbidden capability status' -Actual (Invoke-IgaPrivateFunction -Name 'Get-IgaPimCapabilityStatus' -Arguments @{ Exception = [System.Exception]::new('403 Forbidden') }) -Expected 'unauthorized'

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
    $foundation = Invoke-IgaPrivateFunction -Name 'Get-IgaFoundationConfig' -Arguments @{}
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

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Error $_ -ErrorAction Continue }
    exit 1
}

Write-Host 'IgaCore targeted tests passed.'
