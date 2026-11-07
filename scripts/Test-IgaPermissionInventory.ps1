#Requires -Version 7.6
[CmdletBinding()]
param([string]$InventoryPath = (Join-Path (Split-Path $PSScriptRoot -Parent) 'azd-permissions.json'))

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$schema = Join-Path $root 'schemas/permission-requirements.schema.json'
# Vendored from reviewed Reference revision 2b2e784ba11822272c0e4b8389976f95afafa9b9.
if ((Get-FileHash -LiteralPath $schema).Hash.ToLowerInvariant() -cne '2edf036af36b07a7c161a908590613334440aac2ee955ac5f164b4f81d698483') { throw 'Canonical permission schema changed without a reviewed pin update.' }
$raw = Get-Content -Raw -LiteralPath $InventoryPath
if (-not ($raw | Test-Json -SchemaFile $schema -ErrorAction Stop)) { throw 'Permission inventory schema validation failed.' }
$inventory = $raw | ConvertFrom-Json -Depth 100
if ($inventory.schemaVersion -cne '1.0' -or $inventory.solutionId -cne 'azd-entra-iga' -or $inventory.coverage -cne 'partial' -or @($inventory.gaps).Count -eq 0) {
    throw 'The source inventory must retain explicit partial-coverage gaps.'
}
$keys = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($requirement in $inventory.requirements) {
    $key = @($requirement.kind,$requirement.principal,$requirement.phase,$requirement.feature,$requirement.permission) -join '|'
    if (-not $keys.Add($key)) { throw 'Duplicate permission requirement.' }
    if ($requirement.evidenceState -cne 'code' -or @($requirement.evidence).Count -eq 0) { throw 'Source evidence is required.' }
    foreach ($evidence in $requirement.evidence) {
        if ($evidence.path -cnotmatch '^[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)+$' -or @($evidence.path -split '/' | Where-Object { $_ -in @('.','..') }).Count) { throw 'Unsafe evidence path.' }
        $path = Join-Path $root $evidence.path
        if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant() -cne $evidence.sha256) { throw "Permission evidence changed: $($evidence.path)" }
    }
}
$config = Join-Path $root 'src/config'
$foundation = Get-Content -Raw (Join-Path $config 'foundation.json') | ConvertFrom-Json
$profiles = (Get-Content -Raw (Join-Path $config 'profiles.json') | ConvertFrom-Json).profiles
$solutions = @(Get-ChildItem (Join-Path $config 'solutions') -Filter '*.json' | ForEach-Object { Get-Content -Raw $_.FullName | ConvertFrom-Json })
. (Join-Path $PSScriptRoot 'Get-IgaRequiredGraphPermissions.ps1')
$graph = @($inventory.requirements | Where-Object { $_.kind -ceq 'application' -and $_.principal -ceq 'workload' -and $_.phase -ceq 'runtime' })
if ($graph.Count -ne @($inventory.requirements | Where-Object kind -eq 'application').Count) { throw 'Unexpected Graph role principal or phase.' }
$validFeatures = @('foundation','secure-apps','access-catalog','pim-for-groups') + @($solutions.id)
foreach ($requirement in $graph) {
    if ($requirement.resource -cne 'https://graph.microsoft.com' -or $requirement.scope -cne 'tenant' -or $requirement.feature -cnotin $validFeatures) { throw 'Unknown Graph role resource, scope or feature.' }
    $expectedEvidence = @('scripts/Get-IgaRequiredGraphPermissions.ps1','scripts/grant-graph-permissions.ps1','src/config/profiles.json','src/modules/IgaCore/IgaPermissions.ps1')
    if ($requirement.feature -cin @('foundation','secure-apps','access-catalog')) { $expectedEvidence += 'src/config/foundation.json' }
    elseif ($requirement.feature -cne 'pim-for-groups') { $expectedEvidence += "src/config/solutions/$($requirement.feature).json" }
    if (@(Compare-Object $expectedEvidence @($requirement.evidence.path) -CaseSensitive).Count) { throw 'Graph requirement is not bound to its declaration and resolver sources.' }
}
$defaultSolutions = @($profiles | Where-Object id -In $foundation.defaultProfiles | ForEach-Object solutions)
$defaultSecure = @($solutions | Where-Object { $_.id -in $defaultSolutions -and $_.kind -eq 'secure-app-package' }).Count -gt 0
$defaultSync = @($solutions | Where-Object { $_.id -in $defaultSolutions -and $null -ne $_.PSObject.Properties['enableAccessPackageSync'] -and $_.enableAccessPackageSync }).Count -gt 0
foreach ($requirement in $graph) {
    $expectedDefault = $requirement.feature -ceq 'foundation' -or $requirement.feature -cin $defaultSolutions -or ($requirement.feature -ceq 'secure-apps' -and $defaultSecure) -or ($requirement.feature -ceq 'access-catalog' -and ($defaultSecure -or $defaultSync))
    if ($requirement.defaultEnabled -isnot [bool] -or $requirement.defaultEnabled -ne $expectedDefault) { throw 'Graph feature default metadata drifted.' }
}
function Assert-RoleSet([string[]]$Expected, [string[]]$Features) {
    $actual = @($graph | Where-Object feature -CIn $Features | ForEach-Object permission | Sort-Object -Unique)
    if (@(Compare-Object @($Expected | Sort-Object -Unique) $actual -CaseSensitive).Count) { throw "Permission inventory differs from actual resolver for: $($Features -join ', ')" }
}
function Get-InventoryFeatures([string[]]$Ids) {
    if ($Ids.Count -eq 0) { return @() }
    $features = @('foundation') + $Ids
    $selected = @($solutions | Where-Object id -in $Ids)
    $secure = @($selected | Where-Object kind -eq 'secure-app-package').Count -gt 0
    $sync = @($selected | Where-Object { $null -ne $_.PSObject.Properties['enableAccessPackageSync'] -and $_.enableAccessPackageSync }).Count -gt 0
    if ($secure) { $features += 'secure-apps' }
    if ($secure -or $sync) { $features += 'access-catalog' }
    $features
}
$cases = 0
$default = Get-IgaRequiredGraphPermissions -ConfigRoot $config -ProfileIds '' -SolutionIds '' -PimGroupConfigJson '' -ProfileSelectionWasProvided $false
Assert-RoleSet $default @(Get-InventoryFeatures $defaultSolutions); $cases++
foreach ($profile in $profiles) {
    $resolved = Get-IgaRequiredGraphPermissions -ConfigRoot $config -ProfileIds $profile.id -SolutionIds '' -PimGroupConfigJson '' -ProfileSelectionWasProvided $true
    Assert-RoleSet $resolved @(Get-InventoryFeatures @($profile.solutions)); $cases++
}
foreach ($solution in $solutions) {
    $resolved = Get-IgaRequiredGraphPermissions -ConfigRoot $config -ProfileIds '' -SolutionIds $solution.id -PimGroupConfigJson '' -ProfileSelectionWasProvided $true
    Assert-RoleSet $resolved @(Get-InventoryFeatures @($solution.id)); $cases++
}
$empty = Get-IgaRequiredGraphPermissions -ConfigRoot $config -ProfileIds '' -SolutionIds '' -PimGroupConfigJson '' -ProfileSelectionWasProvided $true
Assert-RoleSet $empty @(); $cases++
$pim = Get-IgaRequiredGraphPermissions -ConfigRoot $config -ProfileIds '' -SolutionIds 'secure-app-azure-cli' -PimGroupConfigJson '[{"solutionId":"secure-app-azure-cli"}]' -ProfileSelectionWasProvided $true
Assert-RoleSet $pim (@(Get-InventoryFeatures @('secure-app-azure-cli')) + 'pim-for-groups'); $cases++

# This verifies declarations in the maintained template, not Azure role semantics.
$rbac = Get-Content -Raw (Join-Path $root 'infra/app/rbac.bicep')
$roleIds = @([regex]::Matches($rbac,"var \w+RoleDefinitionId = '([0-9a-f-]{36})'") | ForEach-Object { $_.Groups[1].Value })
$roleNames = @{
    'b7e6dc6d-f1e8-4753-8033-0f276bb0955b' = 'Storage Blob Data Owner'
    '974c5e8b-45b9-4653-ba55-5f855dd0fb88' = 'Storage Queue Data Contributor'
    '3913510d-42f4-4e42-8a64-420c390055eb' = 'Monitoring Metrics Publisher'
}
if ($roleIds.Count -ne $roleNames.Count -or @($roleIds | Where-Object { $_ -cnotin $roleNames.Keys }).Count) { throw 'Review new or removed Azure role definitions.' }
$azure = @($inventory.requirements | Where-Object kind -eq 'azure-rbac')
if ($azure.Count -ne 4 -or @($azure | Where-Object { $_.permission -cnotin $roleNames.Values -or $_.resource -cne 'https://management.azure.com' -or $_.defaultEnabled -ne $true }).Count) { throw 'Azure role inventory differs from the template declarations.' }
$expectedBindings = @(
    'workload|runtime|host-storage|Storage Blob Data Owner|Function storage account',
    'workload|runtime|host-storage|Storage Queue Data Contributor|Function storage account',
    'workload|runtime|host-telemetry|Monitoring Metrics Publisher|Application Insights component',
    'deployer|deployment|package-upload|Storage Blob Data Owner|Function storage account'
)
$actualBindings = @($azure | ForEach-Object { @($_.principal,$_.phase,$_.feature,$_.permission,$_.scope) -join '|' })
if (@(Compare-Object $expectedBindings $actualBindings -CaseSensitive).Count) { throw 'Azure role principal/phase/feature binding drifted.' }
foreach ($requirement in $azure) {
    if (@($requirement.evidence).Count -ne 1 -or $requirement.evidence[0].path -cne 'infra/app/rbac.bicep') { throw 'Azure requirement is not bound to the role assignment source.' }
}
if ($inventory.requirements.Count -ne $graph.Count + $azure.Count) { throw 'Unexpected inventory kind; review the validation contract before expanding it.' }
Write-Output "IGA permission inventory passed ($cases actual resolver selections; $($inventory.requirements.Count) source declarations; evidence hashes verified; no cloud operations)."
