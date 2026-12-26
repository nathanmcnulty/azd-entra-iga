#Requires -Version 7.6
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path $PSScriptRoot -Parent

& (Join-Path $PSScriptRoot 'Test-IgaFlexPackage.ps1')

$parseErrors = [System.Collections.Generic.List[object]]::new()
foreach ($file in @(Get-ChildItem -LiteralPath $repoRoot -Include *.ps1,*.psm1,*.psd1 -File -Recurse | Where-Object { $_.FullName -notmatch '\\src\\modules\\Microsoft\.Graph\.Authentication\\' })) {
    $tokens = $null
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
    foreach ($error in @($errors)) { $parseErrors.Add("$($file.FullName): $($error.Message)") | Out-Null }
}
if ($parseErrors.Count -gt 0) { throw ($parseErrors -join "`n") }

$jsonFiles = @(Get-ChildItem -LiteralPath $repoRoot -Filter '*.json' -File -Recurse | Where-Object { $_.FullName -notmatch '\\src\\modules\\Microsoft\.Graph\.Authentication\\' })
foreach ($file in $jsonFiles) { Get-Content -Raw -LiteralPath $file.FullName | ConvertFrom-Json -Depth 100 -AsHashtable | Out-Null }

$configRoot = Join-Path $repoRoot 'src\config'
$foundation = Get-Content -Raw -LiteralPath (Join-Path $configRoot 'foundation.json') | ConvertFrom-Json -Depth 100
$profiles = (Get-Content -Raw -LiteralPath (Join-Path $configRoot 'profiles.json') | ConvertFrom-Json -Depth 100).profiles
$solutions = @(Get-ChildItem -LiteralPath (Join-Path $configRoot 'solutions') -Filter '*.json' | ForEach-Object { Get-Content -Raw -LiteralPath $_.FullName | ConvertFrom-Json -Depth 100 })
$solutionIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($solution in $solutions) {
    if ([string]::IsNullOrWhiteSpace([string]$solution.id) -or -not $solutionIds.Add([string]$solution.id)) { throw "Solution IDs must be non-empty and unique: $($solution.id)" }
    if ([string]$solution.kind -notin @('attribute-group', 'bridge-attribute-group', 'secure-app-package')) { throw "Unsupported solution kind in config: $($solution.id)" }
}
foreach ($profile in $profiles) {
    foreach ($solutionId in @($profile.solutions)) {
        if (-not $solutionIds.Contains([string]$solutionId)) { throw "Profile '$($profile.id)' references unknown solution '$solutionId'." }
    }
}
foreach ($profileId in @($foundation.defaultProfiles)) {
    if (-not ($profiles | Where-Object { $_.id -eq $profileId })) { throw "foundation.json references unknown default profile '$profileId'." }
}

$coreModule = Import-Module (Join-Path $repoRoot 'src\modules\IgaCore\IgaCore.psm1') -Force -PassThru
foreach ($helper in @('Enter-IgaReconciliationLock', 'Exit-IgaReconciliationLock', 'Ensure-IgaGroupMembers', 'Get-IgaGraphCollection', 'Get-IgaManagedMetadata', 'Get-IgaRetryAfterSeconds', 'Save-IgaRunReport', 'Import-IgaGraphModule', 'Get-IgaSelectedGraphPermissions', 'Get-IgaSelectionPermissionFeatures')) {
    $exists = & $coreModule { param($Name) $null -ne (Get-Command -Name $Name -CommandType Function -ErrorAction SilentlyContinue) } $helper
    if (-not $exists) { throw "Required private helper '$helper' is not defined at module scope." }
    if (Get-Command -Name $helper -ErrorAction SilentlyContinue) { throw "Private helper '$helper' leaked from module scope." }
}

. (Join-Path $PSScriptRoot 'Get-IgaRequiredGraphPermissions.ps1')
$permissionConfigRoot = Join-Path $repoRoot 'src\config'
foreach ($profile in $profiles) {
    $grantPermissions = @(Get-IgaRequiredGraphPermissions -ConfigRoot $permissionConfigRoot -ProfileIds $profile.id -SolutionIds '' -ProfileSelectionWasProvided $true)
    $runtimeFoundation = & $coreModule { Get-IgaFoundationConfig }
    $runtimeFoundation.profileIds = @($profile.id)
    $runtimeFoundation.directSolutions = @()
    $selected = @(& $coreModule { param($Foundation) Get-IgaSelectedSolutions -Foundation $Foundation } $runtimeFoundation)
    $runtimePermissions = @(& $coreModule { param($Foundation,$Solutions) Get-IgaSelectedGraphPermissions -Foundation $Foundation -Solutions $Solutions -PimGroupConfigs $Foundation.pimGroupConfigs } $runtimeFoundation $selected)
    if (($grantPermissions -join '|') -cne ($runtimePermissions -join '|')) { throw "Graph permission selection differs from runtime solution selection for profile '$($profile.id)'." }
}

$trackedGenerated = @(git -C $repoRoot ls-files -- 'infra/main.json' 'package-lock.json' 'node_modules/**' '.azure/**' 'src/local.settings.json')
if ($trackedGenerated.Count -gt 0) { throw "Generated or local output is tracked: $($trackedGenerated -join ', ')" }

$functionIgnore = Get-Content -LiteralPath (Join-Path $repoRoot '.funcignore')
foreach ($nonRuntimeFile in @('Microsoft.Graph.Authentication.PROVENANCE.md', 'Microsoft.Graph.Authentication.integrity.json')) {
    if (-not ($functionIgnore -match "(^|/)$([regex]::Escape($nonRuntimeFile))$")) {
        throw "Function packaging does not exclude non-runtime file '$nonRuntimeFile'."
    }
}
$runtimeModuleDirectories = @(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'src\modules') -Directory | Select-Object -ExpandProperty Name | Sort-Object)
$expectedModuleDirectories = @('IgaCore', 'IgaHttp', 'IgaOperatorSummary', 'Microsoft.Graph.Authentication')
if (($runtimeModuleDirectories -join '|') -cne ($expectedModuleDirectories -join '|')) {
    throw "Function packaging module directories differ from the required set: $($runtimeModuleDirectories -join ', ')."
}

& (Join-Path $PSScriptRoot 'Test-GraphAuthenticationIntegrity.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Vendored integrity validation left a failed native command status.' }
& (Get-Process -Id $PID).Path -NoProfile -File (Join-Path $repoRoot 'tests/IgaGrantModule.Tests.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Permission bootstrap SDK validation failed.' }
& (Get-Process -Id $PID).Path -NoProfile -File (Join-Path $repoRoot 'tests/IgaOperatorTargetGuard.Tests.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Operator target guard validation failed.' }
& (Get-Process -Id $PID).Path -NoProfile -File (Join-Path $repoRoot 'tests/IgaOperatorGraphSession.Tests.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Operator Graph session validation failed.' }
& (Get-Process -Id $PID).Path -NoProfile -File (Join-Path $repoRoot 'tests/IgaFailurePrivacy.Tests.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Failure privacy validation failed.' }
& (Get-Process -Id $PID).Path -NoProfile -File (Join-Path $repoRoot 'tests/IgaRuntime.Tests.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Runtime-only validation failed.' }
& (Get-Process -Id $PID).Path -NoProfile -File (Join-Path $repoRoot 'tests/IgaOperatorSummary.Tests.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Operator summary validation failed.' }
& (Get-Process -Id $PID).Path -NoProfile -File (Join-Path $repoRoot 'tests/IgaPermissionInventory.Tests.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Permission inventory validation failed.' }
& (Get-Process -Id $PID).Path -NoProfile -File (Join-Path $repoRoot 'tests/IgaSelectionPermissions.Tests.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Selected permission and catalog validation failed.' }
& (Get-Process -Id $PID).Path -NoProfile -File (Join-Path $repoRoot 'tests/IgaFlexPackageModes.Tests.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Flex package mode validation failed.' }
& (Get-Process -Id $PID).Path -NoProfile -File (Join-Path $repoRoot 'tests/IgaFlexPackageInventory.Tests.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Flex package inventory validation failed.' }
Write-Host "Repository validation passed ($($jsonFiles.Count) JSON files, $($solutions.Count) solutions, $($profiles.Count) profiles)."
