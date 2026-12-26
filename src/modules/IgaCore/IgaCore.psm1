Set-StrictMode -Version Latest

$script:IgaContext = $null
# All worker runspaces share the SDK session. Serialize imports, connection and dispatch.
$script:IgaGraphGate = [string]::Intern('IgaCore.Graph.Session')
$script:IgaGraphSession = $null
$script:IgaGraphInvalid = $false
$script:IgaStorageBinding = $null
$script:IgaStorageInvalid = $false
$script:IgaStorageHealth = $null
$script:IgaStorageToken = $null
$script:IgaStorageTokenExpiresAt = [datetime]::MinValue
$script:IgaReconciliationLock = $null
. (Join-Path $PSScriptRoot 'IgaLease.ps1')
. (Join-Path $PSScriptRoot 'IgaPermissions.ps1')

function Read-IgaJsonFile {
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    Get-Content -Raw -Path $Path | ConvertFrom-Json -Depth 100
}

function Test-IgaMutationAllowed {
    param(
        [Parameter(Mandatory)][string]$Action,
        [Parameter(Mandatory)][string]$Target
    )

    $mutationActions = @(
        'add-group-owner', 'add-bootstrap-group-member',
        'create-group', 'update-group', 'delete-retired-group', 'tombstone-retired-group',
        'create-catalog', 'create-catalog-resource',
        'create-access-package', 'update-access-package', 'create-role-scope',
        'create-access-package-policy', 'update-access-package-policy', 'create-automation-policy',
        'add-access-package-assignment', 'remove-access-package-assignment',
        'set-device-extension-attribute', 'create-service-principal', 'require-app-assignment',
        'configure-pim-group-policy', 'update-pim-group-policy-rule', 'create-pim-group-eligibility',
        'create-app-role-assignment'
    )
    if ($mutationActions -notcontains $Action) { return $true }

    $impact = $script:IgaContext.report.impact
    $impact.mutationCount++
    if (-not $impact.byAction.Contains($Action)) { $impact.byAction[$Action] = 0 }
    if (-not $impact.byTarget.Contains($Target)) { $impact.byTarget[$Target] = 0 }
    $impact.byAction[$Action]++
    $impact.byTarget[$Target]++

    $foundation = Get-IgaOptionalObjectPropertyValue -InputObject $script:IgaContext -PropertyName 'foundation'
    $maxMutations = if ($null -ne $foundation) { [int](Get-IgaOptionalObjectPropertyValue -InputObject $foundation -PropertyName 'maxMutationsPerRun') } else { 0 }
    $maxTargetMutations = if ($null -ne $foundation) { [int](Get-IgaOptionalObjectPropertyValue -InputObject $foundation -PropertyName 'maxMutationsPerTarget') } else { 0 }
    $blockedReason = if ($maxMutations -gt 0 -and $impact.mutationCount -gt $maxMutations) {
        "Projected mutations $($impact.mutationCount) exceed IGA_MAX_MUTATIONS_PER_RUN=$maxMutations."
    }
    elseif ($maxTargetMutations -gt 0 -and $impact.byTarget[$Target] -gt $maxTargetMutations) {
        "Projected mutations for '$Target' exceed IGA_MAX_MUTATIONS_PER_TARGET=$maxTargetMutations."
    }
    else { $null }

    if ($null -eq $blockedReason) {
        if (-not (Test-IgaPlanOnly)) {
            $script:IgaContext.pendingMutationApprovals = [int](Get-IgaOptionalObjectPropertyValue -InputObject $script:IgaContext -PropertyName 'pendingMutationApprovals') + 1
        }
        return $true
    }
    $impact.blocked = $true
    $impact.blockedReason = $blockedReason
    if (Test-IgaPlanOnly) { return $false }
    $exception = [System.InvalidOperationException]::new("Impact approval gate blocked mutation. $blockedReason Run plan-only, review the durable report, and raise the threshold explicitly if approved.")
    $exception.Data['IgaImpactBlocked'] = $true
    throw $exception
}

function Assert-IgaGraphMutationWasGated {
    param(
        [Parameter(Mandatory)][string]$Method,
        [Parameter(Mandatory)][string]$Uri
    )

    if (@('POST', 'PATCH', 'PUT', 'DELETE') -notcontains $Method.ToUpperInvariant()) { return }
    $pendingApprovals = [int](Get-IgaOptionalObjectPropertyValue -InputObject $script:IgaContext -PropertyName 'pendingMutationApprovals')
    if ($pendingApprovals -lt 1) {
        throw "Graph mutation '$Method $Uri' was not preceded by an approved impact-gate operation."
    }
    $script:IgaContext.pendingMutationApprovals = $pendingApprovals - 1
}

function Get-IgaConfigRoot {
    $srcRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    Join-Path $srcRoot 'config'
}

function Get-IgaStringList {
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string]$Value
    )

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return @()
    }

    @(
        $Value.Split(',', [System.StringSplitOptions]::RemoveEmptyEntries) |
            ForEach-Object { $_.Trim() } |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    )
}

function Test-IgaDirectoryObjectId {
    param(
        [AllowNull()]
        [string]$Value
    )

    $parsed = [guid]::Empty
    -not [string]::IsNullOrWhiteSpace($Value) -and [guid]::TryParse($Value, [ref]$parsed)
}

function Get-IgaBootstrapUserUsability {
    param(
        [AllowNull()]
        [object]$User
    )

    if ($null -eq $User -or [string]::IsNullOrWhiteSpace([string]$User.id)) {
        return [pscustomobject]@{ usable = $false; code = 'unusable'; message = 'The resolved directory object is not a usable user.' }
    }

    if ([string]$User.userType -eq 'Guest') {
        return [pscustomobject]@{ usable = $false; code = 'guest'; message = 'Guest users cannot be used as secure-app bootstrap identities.' }
    }

    if ($User.accountEnabled -ne $true) {
        return [pscustomobject]@{ usable = $false; code = 'disabled'; message = 'Disabled users cannot be used as secure-app bootstrap identities.' }
    }

    [pscustomobject]@{ usable = $true; code = 'resolved'; message = 'The identity resolved to an enabled member user.' }
}

function ConvertFrom-IgaEnvironmentJson {
    param(
        [AllowNull()][string]$Value,
        [Parameter(Mandatory)][string]$SettingName
    )

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return @()
    }

    try {
        @($Value | ConvertFrom-Json -Depth 100)
    }
    catch {
        throw "App setting '$SettingName' must contain valid JSON. $($_.Exception.Message)"
    }
}

function ConvertTo-IgaStringArray {
    param(
        [AllowNull()]
        [object]$Value
    )

    if ($null -eq $Value) {
        return @()
    }

    if ($Value -is [string]) {
        if ([string]::IsNullOrWhiteSpace($Value)) {
            return @()
        }

        return @($Value)
    }

    if ($Value -is [System.Collections.IEnumerable]) {
        return @(
            $Value |
                ForEach-Object { [string]$_ } |
                Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
        )
    }

    @([string]$Value)
}

function Get-IgaUtcTimestamp {
    (Get-Date).ToUniversalTime().ToString('o')
}

function Get-IgaEnvironmentNamePrefix {
    if (-not [string]::IsNullOrWhiteSpace($env:IGA_NAME_PREFIX)) {
        return $env:IGA_NAME_PREFIX
    }

    if (-not [string]::IsNullOrWhiteSpace($env:AZURE_ENV_NAME)) {
        return "iga-$($env:AZURE_ENV_NAME)"
    }

    'iga-local'
}

function ConvertTo-IgaSlug {
    param(
        [Parameter(Mandatory)]
        [string]$Value,

        [int]$MaxLength = 64
    )

    $slug = $Value.ToLowerInvariant() -replace '[^a-z0-9]+', '-'
    $slug = $slug.Trim('-')

    if ([string]::IsNullOrWhiteSpace($slug)) {
        $slug = 'value'
    }

    if ($slug.Length -gt $MaxLength) {
        return $slug.Substring(0, $MaxLength).Trim('-')
    }

    $slug
}

function Get-IgaShortHash {
    param(
        [Parameter(Mandatory)]
        [string]$Value,

        [int]$Length = 8
    )

    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Value.Normalize([System.Text.NormalizationForm]::FormKC))
    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha256.ComputeHash($bytes)
    }
    finally {
        $sha256.Dispose()
    }

    ([System.BitConverter]::ToString($hash).Replace('-', '').ToLowerInvariant()).Substring(0, $Length)
}

function ConvertTo-IgaStableMailNickname {
    param(
        [Parameter(Mandatory)]
        [string]$ReadableValue,

        [Parameter(Mandatory)]
        [string]$StableKey,

        [int]$MaxLength = 64
    )

    $suffix = Get-IgaShortHash -Value $StableKey
    $readableLength = $MaxLength - $suffix.Length - 1
    "$(ConvertTo-IgaSlug -Value $ReadableValue -MaxLength $readableLength)-$suffix"
}

function ConvertTo-IgaDynamicRuleLiteral {
    param(
        [Parameter(Mandatory)]
        [string]$Value
    )

    $normalized = $Value.Normalize([System.Text.NormalizationForm]::FormKC)
    $normalized.Replace('`', '``').Replace('"', '`"')
}

function ConvertTo-IgaODataLiteral {
    param(
        [Parameter(Mandatory)]
        [string]$Value
    )

    $Value.Replace("'", "''")
}

function ConvertTo-IgaBlobRelativePath {
    param(
        [Parameter(Mandatory)]
        [string]$BlobName
    )

    @(
        $BlobName.Split('/', [System.StringSplitOptions]::RemoveEmptyEntries) |
            ForEach-Object { [uri]::EscapeDataString($_) }
    ) -join '/'
}

function Normalize-IgaAttributeValue {
    param(
        [AllowNull()]
        [object]$Value
    )

    if ($null -eq $Value) {
        return $null
    }

    $normalized = [string]$Value
    if ([string]::IsNullOrWhiteSpace($normalized)) {
        return $null
    }

    $normalized = $normalized.Normalize([System.Text.NormalizationForm]::FormC)
    $normalized = ($normalized.Trim() -replace '\s+', ' ')
    if ([string]::IsNullOrWhiteSpace($normalized)) {
        return $null
    }

    $normalized
}

function Get-IgaPropertyValueByPath {
    param(
        [Parameter(Mandatory)]
        [object]$InputObject,

        [Parameter(Mandatory)]
        [string]$Path
    )

    $current = $InputObject
    foreach ($segment in $Path.Split('.')) {
        if ($null -eq $current) {
            return $null
        }

        $property = $current.PSObject.Properties[$segment]
        if ($null -eq $property) {
            return $null
        }

        $current = $property.Value
    }

    $current
}

function Get-IgaObjectPropertyEntry {
    param(
        [Parameter(Mandatory)]
        [object]$InputObject,

        [Parameter(Mandatory)]
        [string]$PropertyName
    )

    $found = $false
    $value = $null
    $ambiguous = $false
    if ($InputObject -is [System.Collections.IDictionary]) {
        foreach ($entry in $InputObject.GetEnumerator()) {
            if (-not [string]::Equals([string]$entry.Key, $PropertyName, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            if ($found) { $ambiguous = $true; break }
            $found = $true
            $value = $entry.Value
        }
    }
    else {
        foreach ($property in $InputObject.PSObject.Properties) {
            if (-not [string]::Equals($property.Name, $PropertyName, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            if ($found) { $ambiguous = $true; break }
            $found = $true
            $value = $property.Value
        }
    }

    [pscustomobject]@{ present=$found; ambiguous=$ambiguous; value=$value }
}

function Get-IgaOptionalObjectPropertyValue {
    param(
        [Parameter(Mandatory)][object]$InputObject,
        [Parameter(Mandatory)][string]$PropertyName
    )

    $entry = Get-IgaObjectPropertyEntry -InputObject $InputObject -PropertyName $PropertyName
    if ($entry.ambiguous) { throw "Object contains ambiguous property '$PropertyName'." }
    if (-not $entry.present) { return $null }
    $entry.value
}

function Get-IgaStorageSettings {
    # Local fixtures have no deployment settings. A partial deployment must never
    # select a local directory, including when its Blob setting disappears.
    if (-not $env:IGA_PERSISTENCE_MODE -and -not $env:WEBSITE_INSTANCE_ID -and
        -not $env:WEBSITE_SITE_NAME -and -not $env:IDENTITY_ENDPOINT -and -not $env:IDENTITY_HEADER -and
        -not $env:AzureWebJobsStorage__blobServiceUri -and -not $env:AzureWebJobsStorage__clientId -and
        -not $env:AzureWebJobsStorage__credential -and -not $env:IGA_BLOB_SERVICE_URI -and
        -not $env:IGA_MANAGED_IDENTITY_CLIENT_ID -and -not $env:IGA_MANAGED_IDENTITY_PRINCIPAL_ID -and
        -not $env:IGA_MANAGED_IDENTITY_TENANT_ID) {
        return @{ mode='filesystem'; root=[IO.Path]::GetTempPath() }
    }

    $identity = Get-IgaWorkerIdentity
    $endpoint = $env:IDENTITY_ENDPOINT
    $blob = $env:AzureWebJobsStorage__blobServiceUri
    $state = $env:IGA_STATE_CONTAINER_NAME
    $reports = $env:IGA_REPORTS_CONTAINER_NAME
    if ($env:IGA_PERSISTENCE_MODE -cne 'blob' -or $env:AzureWebJobsStorage__credential -ine 'managedidentity' -or
        $env:AzureWebJobsStorage__clientId -ine $identity.client -or
        [string]::IsNullOrWhiteSpace($env:IDENTITY_HEADER) -or
        -not [uri]::IsWellFormedUriString($endpoint, [UriKind]::Absolute) -or
        $endpoint -notmatch '^https?://(localhost|127\.0\.0\.1|169\.254\.\d+\.\d+|\[::1\])(:\d+)?/[^?#]+\z' -or
        $blob -cne $env:IGA_BLOB_SERVICE_URI -or $blob -cnotmatch '^https://[a-z0-9.-]+/\z' -or
        $state -cnotmatch '^[a-z0-9-]+\z' -or $reports -cnotmatch '^[a-z0-9-]+\z' -or $state -ceq $reports) {
        throw 'Incomplete worker storage settings.'
    }
    @{
        mode='blob'; client=$identity.client; principal=$identity.principal; tenant=$identity.tenant
        endpoint=$endpoint; blob=$blob; state=$state; reports=$reports
        leaseUri="${blob}$state/locks/reconciliation.lock"
    }
}

function Stop-IgaStorageBinding {
    $script:IgaStorageInvalid = $true
    $script:IgaStorageToken = $null
    $script:IgaStorageTokenExpiresAt = [datetime]::MinValue
    if ($null -ne $script:IgaStorageHealth) {
        $script:IgaStorageHealth.bindingLost = $true
        $script:IgaStorageHealth.lost = $true
    }
    $failure = [InvalidOperationException]::new('Storage binding is missing or changed. Further requests are blocked.')
    $failure.Data['IgaLeaseLost'] = $true
    $failure.Data['IgaStorageInvalid'] = $true
    throw $failure
}

function Get-IgaStorageBinding {
    param($Lock = $script:IgaReconciliationLock)
    try {
        if ($script:IgaStorageInvalid -or ($null -ne $script:IgaStorageHealth -and $script:IgaStorageHealth.bindingLost)) {
            throw 'Storage invalidated.'
        }
        $current = Get-IgaStorageSettings
        if ($null -eq $script:IgaStorageBinding) {
            # A token without a binding has no reusable provenance.
            $script:IgaStorageToken = $null
            $script:IgaStorageTokenExpiresAt = [datetime]::MinValue
            $script:IgaStorageBinding = $current
        }
        $bound = $script:IgaStorageBinding
        foreach ($key in $bound.Keys) {
            if ($current[$key] -cne $bound[$key]) { throw 'Storage settings changed.' }
        }
        if ($bound.mode -eq 'blob' -and $null -ne $script:IgaContext) {
            $foundation = $script:IgaContext.foundation
            if ($foundation.stateContainerName -isnot [string] -or $foundation.reportsContainerName -isnot [string] -or
                $foundation.stateContainerName -cne $bound.state -or $foundation.reportsContainerName -cne $bound.reports) {
                throw 'Storage containers changed.'
            }
        }
        if ($null -ne $Lock -and ($Lock.mode -cne $bound.mode -or
            ($bound.mode -eq 'blob' -and $Lock.uri -cne $bound.leaseUri))) {
            throw 'Lease destination changed.'
        }
        return $bound
    }
    catch { Stop-IgaStorageBinding }
}

function Get-IgaPersistenceMode {
    (Get-IgaStorageBinding).mode
}

function Get-IgaAttributeSolutionObjectType {
    param(
        [Parameter(Mandatory)]
        [object]$Solution
    )

    $configuredObjectType = Get-IgaOptionalObjectPropertyValue -InputObject $Solution -PropertyName 'objectType'
    $objectType = if (-not [string]::IsNullOrWhiteSpace([string]$configuredObjectType)) {
        [string]$configuredObjectType
    }
    else {
        'user'
    }

    switch ($objectType.ToLowerInvariant()) {
        'user' { 'user' }
        'device' { 'device' }
        default { throw "Unsupported attribute-group objectType '$objectType' for solution '$($Solution.id)'." }
    }
}

function Get-IgaAttributeSolutionGraphSelectProperties {
    param(
        [Parameter(Mandatory)]
        [object]$Solution
    )

    $properties = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($propertyName in @(ConvertTo-IgaStringArray -Value (Get-IgaOptionalObjectPropertyValue -InputObject $Solution -PropertyName 'graphSelectProperties'))) {
        [void]$properties.Add($propertyName)
    }

    $graphSelectProperty = Get-IgaOptionalObjectPropertyValue -InputObject $Solution -PropertyName 'graphSelectProperty'
    if ($properties.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace([string]$graphSelectProperty)) {
        [void]$properties.Add([string]$graphSelectProperty)
    }

    $attributeName = Get-IgaOptionalObjectPropertyValue -InputObject $Solution -PropertyName 'attributeName'
    if ($properties.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace([string]$attributeName)) {
        [void]$properties.Add([string]$attributeName)
    }

    if ($properties.Count -eq 0) {
        throw "Solution '$($Solution.id)' must declare graphSelectProperties, graphSelectProperty, or attributeName."
    }

    @($properties)
}

function Get-IgaAttributeSolutionValuePath {
    param(
        [Parameter(Mandatory)]
        [object]$Solution
    )

    $valuePath = Get-IgaOptionalObjectPropertyValue -InputObject $Solution -PropertyName 'valuePath'
    if (-not [string]::IsNullOrWhiteSpace([string]$valuePath)) {
        return [string]$valuePath
    }

    $attributeName = Get-IgaOptionalObjectPropertyValue -InputObject $Solution -PropertyName 'attributeName'
    if (-not [string]::IsNullOrWhiteSpace([string]$attributeName)) {
        return [string]$attributeName
    }

    throw "Solution '$($Solution.id)' must declare valuePath or attributeName."
}

function Get-IgaAttributeSolutionRuleProperty {
    param(
        [Parameter(Mandatory)]
        [object]$Solution
    )

    $ruleProperty = Get-IgaOptionalObjectPropertyValue -InputObject $Solution -PropertyName 'ruleProperty'
    if (-not [string]::IsNullOrWhiteSpace([string]$ruleProperty)) {
        return [string]$ruleProperty
    }

    $attributeName = Get-IgaOptionalObjectPropertyValue -InputObject $Solution -PropertyName 'attributeName'
    if (-not [string]::IsNullOrWhiteSpace([string]$attributeName)) {
        return [string]$attributeName
    }

    throw "Solution '$($Solution.id)' must declare ruleProperty or attributeName."
}

function Get-IgaAttributeSolutionDiscoveryUri {
    param(
        [Parameter(Mandatory)]
        [object]$Solution
    )

    $objectType = Get-IgaAttributeSolutionObjectType -Solution $Solution
    $configuredGraphApiVersion = Get-IgaOptionalObjectPropertyValue -InputObject $Solution -PropertyName 'graphApiVersion'
    $graphApiVersion = if (-not [string]::IsNullOrWhiteSpace([string]$configuredGraphApiVersion)) {
        [string]$configuredGraphApiVersion
    }
    else {
        'v1.0'
    }

    $configuredGraphCollection = Get-IgaOptionalObjectPropertyValue -InputObject $Solution -PropertyName 'graphCollectionPath'
    $graphCollection = if (-not [string]::IsNullOrWhiteSpace([string]$configuredGraphCollection)) {
        [string]$configuredGraphCollection
    }
    elseif ($objectType -eq 'device') {
        'devices'
    }
    else {
        'users'
    }

    $selectProperties = Get-IgaAttributeSolutionGraphSelectProperties -Solution $Solution
    "/{0}/{1}?`$select={2}&`$top=999" -f $graphApiVersion, $graphCollection, ($selectProperties -join ',')
}

function Resolve-IgaAttributeCandidates {
    param(
        [Parameter(Mandatory)]
        [object]$Solution,

        [AllowEmptyCollection()]
        [object[]]$Objects = @()
    )

    $values = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $normalizedValues = @{}
    $suppressed = New-Object System.Collections.Generic.List[object]

    $allowList = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($entry in @(ConvertTo-IgaStringArray -Value (Get-IgaOptionalObjectPropertyValue -InputObject $Solution -PropertyName 'allowList'))) {
        $normalized = Normalize-IgaAttributeValue -Value $entry
        if (-not [string]::IsNullOrWhiteSpace($normalized)) {
            [void]$allowList.Add($normalized)
        }
    }

    $denyList = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($entry in @(ConvertTo-IgaStringArray -Value (Get-IgaOptionalObjectPropertyValue -InputObject $Solution -PropertyName 'denyList'))) {
        $normalized = Normalize-IgaAttributeValue -Value $entry
        if (-not [string]::IsNullOrWhiteSpace($normalized)) {
            [void]$denyList.Add($normalized)
        }
    }

    $configuredMinMemberCount = Get-IgaOptionalObjectPropertyValue -InputObject $Solution -PropertyName 'minMemberCount'
    $minMemberCount = if ($null -ne $configuredMinMemberCount) {
        [int]$configuredMinMemberCount
    }
    else {
        1
    }

    $configuredMaxDistinctValues = Get-IgaOptionalObjectPropertyValue -InputObject $Solution -PropertyName 'maxDistinctValues'
    $maxDistinctValues = if ($null -ne $configuredMaxDistinctValues) {
        [int]$configuredMaxDistinctValues
    }
    else {
        100
    }

    $valuePath = Get-IgaAttributeSolutionValuePath -Solution $Solution
    if (-not $PSBoundParameters.ContainsKey('Objects')) {
        $discoveryUri = Get-IgaAttributeSolutionDiscoveryUri -Solution $Solution
        $Objects = @(Get-IgaGraphCollection -Uri $discoveryUri)
    }

    foreach ($directoryObject in $Objects) {
        $rawValue = Get-IgaPropertyValueByPath -InputObject $directoryObject -Path $valuePath
        foreach ($candidate in @($rawValue)) {
            $normalized = Normalize-IgaAttributeValue -Value $candidate
            if ([string]::IsNullOrWhiteSpace($normalized)) {
                continue
            }

            if ($allowList.Count -gt 0 -and -not $allowList.Contains($normalized)) {
                $suppressed.Add([pscustomobject]@{
                    value = $normalized
                    reason = 'allow-list'
                    memberCount = 0
                }) | Out-Null
                continue
            }

            if ($denyList.Contains($normalized)) {
                $suppressed.Add([pscustomobject]@{
                    value = $normalized
                    reason = 'deny-list'
                    memberCount = 0
                }) | Out-Null
                continue
            }

            if ($values.ContainsKey($normalized)) {
                $values[$normalized]++
            }
            else {
                $values[$normalized] = 1
                $normalizedValues[$normalized] = $normalized
            }
        }
    }

    $candidateList = New-Object System.Collections.Generic.List[object]
    foreach ($key in ($values.Keys | Sort-Object)) {
        if ($values[$key] -lt $minMemberCount) {
            $suppressed.Add([pscustomobject]@{
                value = $normalizedValues[$key]
                reason = 'min-member-count'
                memberCount = $values[$key]
            }) | Out-Null
            continue
        }

        $candidateList.Add([pscustomobject]@{
            value = $normalizedValues[$key]
            memberCount = $values[$key]
        }) | Out-Null
    }

    $candidateResults = $candidateList.ToArray()
    if ($maxDistinctValues -gt 0 -and $candidateResults.Count -gt $maxDistinctValues) {
        throw "Solution '$($Solution.id)' discovered $($candidateResults.Count) distinct values, which exceeds maxDistinctValues=$maxDistinctValues. Narrow the attribute or raise the threshold."
    }

    $suppressedResults = $suppressed.ToArray()
    [pscustomobject]@{
        candidates = $candidateResults
        suppressedValues = $suppressedResults
    }
}

function New-IgaReport {
    param(
        [bool]$PlanOnly,
        [object]$Foundation,
        [object[]]$Solutions,
        [string]$ExecutionMode
    )

    [ordered]@{
        reportSchemaVersion = 1
        reportId = [guid]::NewGuid().ToString('D')
        persistedRunPath = $null
        timestamp = Get-IgaUtcTimestamp
        planOnly = $PlanOnly
        executionMode = $ExecutionMode
        namePrefix = $Foundation.namePrefix
        catalogDisplayName = $Foundation.catalogDisplayName
        persistenceMode = Get-IgaPersistenceMode
        status = 'running'
        startedAt = Get-IgaUtcTimestamp
        completedAt = $null
        durationMs = 0
        solutions = @($Solutions | ForEach-Object { $_.id })
        operations = New-Object System.Collections.Generic.List[object]
        warnings = New-Object System.Collections.Generic.List[object]
        errors = New-Object System.Collections.Generic.List[object]
        capabilities = New-Object System.Collections.Generic.List[object]
        suppressedValues = New-Object System.Collections.Generic.List[object]
        identityResolution = New-Object System.Collections.Generic.List[object]
        migrations = New-Object System.Collections.Generic.List[object]
        impact = [ordered]@{
            mutationCount = 0
            byAction = [ordered]@{}
            byTarget = [ordered]@{}
            blocked = $false
            blockedReason = $null
        }
        lifecycle = [ordered]@{
            staleEntries = New-Object System.Collections.Generic.List[object]
            pendingApproval = New-Object System.Collections.Generic.List[object]
            approvedActions = New-Object System.Collections.Generic.List[object]
        }
        health = $null
    }
}

function Add-IgaCapabilityResult {
    param(
        [Parameter(Mandatory)][string]$Capability,
        [Parameter(Mandatory)][string]$Status,
        [Parameter(Mandatory)][string]$Target,
        [string]$Message = ''
    )

    $script:IgaContext.report.capabilities.Add([pscustomobject]@{
        capability = $Capability
        status = $Status
        target = $Target
        message = $Message
    }) | Out-Null
}

function Add-IgaIdentityResolution {
    param(
        [Parameter(Mandatory)][string]$Reference,
        [Parameter(Mandatory)][string]$ReferenceType,
        [Parameter(Mandatory)][string]$Status,
        [string]$ObjectId = '',
        [string]$UserPrincipalName = '',
        [string]$Message = ''
    )

    $script:IgaContext.report.identityResolution.Add([pscustomobject]@{
        reference = $Reference
        referenceType = $ReferenceType
        status = $Status
        objectId = $ObjectId
        userPrincipalName = $UserPrincipalName
        message = $Message
    }) | Out-Null
}

function Complete-IgaReportHealth {
    param(
        [Parameter(Mandatory)]
        [object]$Report
    )

    $completedAt = Get-IgaUtcTimestamp
    $startedAtValue = [datetimeoffset]::Parse([string]$Report.startedAt)
    $completedAtValue = [datetimeoffset]::Parse($completedAt)
    $membershipActions = @('add-bootstrap-group-member', 'add-access-package-assignment', 'remove-access-package-assignment')
    $operations = @($Report.operations | ForEach-Object { $_ })
    $warnings = @($Report.warnings | ForEach-Object { $_ })
    $errors = @($Report.errors | ForEach-Object { $_ })
    $pendingRetirements = @($Report.lifecycle.pendingApproval | ForEach-Object { $_ })
    $warningCodeCounts = [ordered]@{}
    foreach ($warning in $warnings) {
        $code = [string]$warning.code
        if (-not $warningCodeCounts.Contains($code)) {
            $warningCodeCounts[$code] = 0
        }
        $warningCodeCounts[$code]++
    }

    $authorizationWarningCodes = @('bridge-source-unavailable', 'graph-retry')
    $authorizationWarningCount = @($warnings | Where-Object { $authorizationWarningCodes -contains [string]$_.code }).Count
    $unresolvedBootstrapCount = @($warnings | Where-Object { [string]$_.code -eq 'bootstrap-identity-unresolved' } | ForEach-Object { $_ }).Count
    $migrationCount = @($Report.migrations | ForEach-Object { $_ }).Count
    $approvedRetirementCount = @($Report.lifecycle.approvedActions | ForEach-Object { $_ }).Count
    $membershipChanges = @($operations | Where-Object { $membershipActions -contains [string]$_.action })
    $plannedMembershipChanges = @($membershipChanges | Where-Object { [string](Get-IgaOptionalObjectPropertyValue -InputObject $_ -PropertyName 'outcome') -eq 'planned' })
    $attemptedMembershipChanges = @($membershipChanges | Where-Object { [string](Get-IgaOptionalObjectPropertyValue -InputObject $_ -PropertyName 'outcome') -eq 'attempted' })
    $acknowledgedMembershipChanges = @($membershipChanges | Where-Object { [string](Get-IgaOptionalObjectPropertyValue -InputObject $_ -PropertyName 'outcome') -eq 'provider-acknowledged' })
    $unknownMembershipChanges = @($membershipChanges | Where-Object { [string](Get-IgaOptionalObjectPropertyValue -InputObject $_ -PropertyName 'outcome') -notin @('planned', 'attempted', 'provider-acknowledged') })
    $largestMembershipChange = 0
    if ($membershipChanges.Count -gt 0) {
        $largestMembershipChange = [int](($membershipChanges | Group-Object -Property target | Sort-Object -Property Count -Descending | Select-Object -First 1).Count)
    }

    $Report.completedAt = $completedAt
    $Report.durationMs = [math]::Max(0, [long]($completedAtValue - $startedAtValue).TotalMilliseconds)
    $Report.health = [ordered]@{
        schemaVersion = 2
        eventName = 'IgaReconciliationHealth'
        status = [string]$Report.status
        executionMode = [string]$Report.executionMode
        planOnly = [bool]$Report.planOnly
        durationMs = [long]$Report.durationMs
        operationCount = $operations.Count
        warningCount = $warnings.Count
        errorCount = $errors.Count
        warningCodeCounts = $warningCodeCounts
        authorizationWarningCount = $authorizationWarningCount
        unresolvedBootstrapCount = $unresolvedBootstrapCount
        pendingRetirementCount = $pendingRetirements.Count
        projectedMutationCount = [int]$Report.impact.mutationCount
        impactBlocked = [bool]$Report.impact.blocked
        migrationCount = $migrationCount
        approvedRetirementCount = $approvedRetirementCount
        membershipChangeCount = $membershipChanges.Count
        plannedMembershipChangeCount = $plannedMembershipChanges.Count
        attemptedMembershipChangeCount = $attemptedMembershipChanges.Count
        providerAcknowledgedMembershipChangeCount = $acknowledgedMembershipChanges.Count
        unknownMembershipChangeCount = $unknownMembershipChanges.Count
        largestMembershipChange = $largestMembershipChange
        lockSkipped = $Report.status -eq 'skipped-concurrent-run'
    }
}

function Write-IgaHealthTelemetry {
    param(
        [Parameter(Mandatory)]
        [object]$Report
    )

    if ($null -eq $Report.health) {
        Complete-IgaReportHealth -Report $Report
    }

    $healthJson = $Report.health | ConvertTo-Json -Compress -Depth 20
    Write-Information "IgaReconciliationHealth $healthJson" -InformationAction Continue
}

function Add-IgaOperation {
    param(
        [Parameter(Mandatory)]
        [string]$Action,

        [Parameter(Mandatory)]
        [string]$Target,

        [string]$Details = ''
    )

    [void](Test-IgaMutationAllowed -Action $Action -Target $Target)

    $script:IgaContext.report.operations.Add([pscustomobject]@{
        action = $Action
        target = $Target
        details = $Details
    }) | Out-Null
}

function Start-IgaMembershipOperation {
    param(
        [Parameter(Mandatory)][ValidateSet('add-bootstrap-group-member', 'add-access-package-assignment', 'remove-access-package-assignment')][string]$Action,
        [Parameter(Mandatory)][string]$Target,
        [string]$Details = ''
    )

    [void](Test-IgaMutationAllowed -Action $Action -Target $Target)
    $operation = [pscustomobject]@{
        action = $Action
        target = $Target
        details = $Details
        outcome = if (Test-IgaPlanOnly) { 'planned' } else { 'attempted' }
    }
    $script:IgaContext.report.operations.Add($operation) | Out-Null
    $operation
}

function Complete-IgaMembershipOperation {
    param([Parameter(Mandatory)][object]$Operation)
    if ([string]$Operation.outcome -eq 'attempted') {
        $Operation.outcome = 'provider-acknowledged'
    }
}

function Add-IgaWarning {
    param(
        [Parameter(Mandatory)]
        [string]$Code,

        [Parameter(Mandatory)]
        [string]$Message,

        [string]$Target = ''
    )

    $script:IgaContext.report.warnings.Add([pscustomobject]@{
        code = $Code
        target = $Target
        message = $Message
    }) | Out-Null
}

function Add-IgaError {
    param(
        [Parameter(Mandatory)]
        [string]$Code,

        [Parameter(Mandatory)]
        [string]$Message,

        [string]$Target = ''
    )

    $script:IgaContext.report.errors.Add([pscustomobject]@{
        code = $Code
        target = $Target
        message = $Message
    }) | Out-Null
}

function Add-IgaSuppressedValue {
    param(
        [Parameter(Mandatory)]
        [string]$SolutionId,

        [Parameter(Mandatory)]
        [string]$Value,

        [Parameter(Mandatory)]
        [string]$Reason,

        [int]$MemberCount = 0
    )

    $script:IgaContext.report.suppressedValues.Add([pscustomobject]@{
        solutionId = $SolutionId
        value = $Value
        reason = $Reason
        memberCount = $MemberCount
    }) | Out-Null
}

function Add-IgaLifecycleEntry {
    param(
        [Parameter(Mandatory)]
        [string]$SolutionId,

        [Parameter(Mandatory)]
        [string]$Value,

        [Parameter(Mandatory)]
        [string]$DisplayName,

        [Parameter(Mandatory)]
        [string]$StaleSince,

        [bool]$PendingApproval = $false,

        [string]$ApprovalToken = '',

        [string]$RetirementStatus = 'stale',

        [string]$ObjectId = ''
    )

    $entry = [pscustomobject]@{
        solutionId = $SolutionId
        value = $Value
        displayName = $DisplayName
        staleSince = $StaleSince
        pendingApproval = $PendingApproval
        approvalToken = $ApprovalToken
        retirementStatus = $RetirementStatus
        objectId = $ObjectId
    }

    $script:IgaContext.report.lifecycle.staleEntries.Add($entry) | Out-Null
    if ($PendingApproval) {
        $script:IgaContext.report.lifecycle.pendingApproval.Add($entry) | Out-Null
    }
}

function Test-IgaPlanOnly {
    [bool]$script:IgaContext.planOnly
}

function Get-IgaRetryAfterSeconds {
        param(
            [AllowNull()]
            [object]$Headers
        )

        if ($null -eq $Headers) {
            return $null
        }

        $retryAfter = $Headers['Retry-After']
        if ($null -eq $retryAfter) {
            return $null
        }

        $retryAfterValue = [string](@($retryAfter)[0])
        $seconds = 0
        if ([int]::TryParse($retryAfterValue, [ref]$seconds)) {
            return [math]::Max(0, $seconds)
        }

        $retryAt = [datetime]::MinValue
        if ([datetime]::TryParse($retryAfterValue, [ref]$retryAt)) {
            return [math]::Max(0, [int][math]::Ceiling(($retryAt.ToUniversalTime() - (Get-Date).ToUniversalTime()).TotalSeconds))
        }

        $null
}

function Import-IgaGraphModule {
    [Threading.Monitor]::Enter($script:IgaGraphGate)
    try {
        [AppDomain]::CurrentDomain.SetData($script:IgaGraphGate, [guid]::NewGuid().ToString('N'))
        if ($null -ne $script:IgaGraphSession) {
            $script:IgaGraphSession = $null
            $script:IgaGraphInvalid = $true
        }
        $manifest = Join-Path (Split-Path $PSScriptRoot -Parent) 'Microsoft.Graph.Authentication/2.38.0/Microsoft.Graph.Authentication.psd1'
        Import-Module -Name $manifest -Force -PassThru -ErrorAction Stop
    }
    finally { [Threading.Monitor]::Exit($script:IgaGraphGate) }
}

function Get-IgaRuntimeStatus {
    if ($PSVersionTable.PSVersion -lt [version]'7.6' -or [Environment]::Version.Major -lt 10) {
        throw 'Runtime validation requires PowerShell 7.6 or newer on .NET 10 or newer.'
    }
    $modules = @(Import-IgaGraphModule)
    if ($modules.Count -ne 1 -or $modules[0].Name -ne 'Microsoft.Graph.Authentication') {
        throw 'Runtime validation could not establish the vendored Graph module.'
    }
    $module = $modules[0]
    foreach ($name in 'Connect-MgGraph', 'Invoke-MgGraphRequest', 'Set-MgRequestContext', 'Get-MgRequestContext', 'Get-MgContext') {
        $command = Get-Command -Name $name -ErrorAction Stop
        if ($command.Version -ne $module.Version -or $command.Module.ModuleBase -cne $module.ModuleBase) {
            throw 'Graph authentication command binding does not match the vendored module.'
        }
    }
    [ordered]@{
        schemaVersion = '1.0'
        mode = 'runtimeValidationOnly'
        status = 'succeeded'
        powershell = $PSVersionTable.PSVersion.ToString()
        dotnet = [Environment]::Version.ToString()
        graphAuthenticationVersion = $module.Version.ToString()
        commandBindingsVerified = $true
    }
}

function Get-IgaWorkerIdentity {
    $values = @{}
    foreach ($field in 'CLIENT','PRINCIPAL','TENANT') {
        $value = [Environment]::GetEnvironmentVariable("IGA_MANAGED_IDENTITY_${field}_ID")
        $id = [guid]::Empty
        if ($value -notmatch '^[a-fA-F0-9-]{36}\z' -or
            -not [guid]::TryParseExact($value, 'D', [ref]$id) -or $id -eq [guid]::Empty) {
            throw 'The attached worker identity configuration is incomplete or invalid.'
        }
        $values[$field] = $id.ToString('D')
    }
    [pscustomobject]$values
}

function Assert-IgaGraphSdk {
    param($Module)
    $loaded = @(Get-Module Microsoft.Graph.Authentication)
    if ($loaded.Count -ne 1 -or -not [object]::ReferenceEquals($loaded[0], $Module) -or
        $Module.Version -ne [version]'2.38.0') { throw 'Worker SDK changed.' }
    foreach ($name in 'Connect-MgGraph','Set-MgRequestContext','Get-MgRequestContext','Get-MgContext','Invoke-MgGraphRequest') {
        $command = Get-Command $name -ErrorAction Stop
        if (-not [object]::ReferenceEquals($command.Module, $Module)) { throw 'Worker command binding changed.' }
    }
}

function Assert-IgaGraphSession {
    $session = $script:IgaGraphSession
    $current = Get-IgaWorkerIdentity
    if ($session.epoch -cne [AppDomain]::CurrentDomain.GetData($script:IgaGraphGate) -or
        $session.client -cne $current.client -or $session.tenant -cne $current.tenant -or
        $session.principal -cne $current.principal) { throw 'Worker configuration changed.' }
    Assert-IgaGraphSdk $session.module
    $context = Get-MgContext -ErrorAction Stop
    if ($null -eq $context -or $context -is [array] -or
        -not [object]::ReferenceEquals($session.context, $context)) {
        throw 'Worker context was cleared or replaced.'
    }
    # The SDK reports a selector and client, not the ARM service principal ID.
    $expected = @{
        ManagedIdentityId = $session.client
        ClientId = $session.client
        TenantId = $session.tenant
        AuthType = 'ManagedIdentity'
        TokenCredentialType = 'ManagedIdentity'
        ContextScope = 'Process'
        Environment = 'Global'
    }
    foreach ($field in $expected.Keys) {
        $entry = Get-IgaObjectPropertyEntry $context $field
        $value = $entry.value
        if ($entry.ambiguous -or ($value -isnot [string] -and $value -isnot [enum] -and $value -isnot [guid]) -or
            -not [string]::Equals([string]$value, $expected[$field], [StringComparison]::OrdinalIgnoreCase)) {
            throw 'Unexpected worker context.'
        }
    }
}

function Stop-IgaGraphSession {
    $script:IgaGraphSession = $null
    $script:IgaGraphInvalid = $true
    $failure = [InvalidOperationException]::new('Worker Graph identity or session could not be verified. Reconciliation stopped.')
    $failure.Data['IgaGraphInvalid'] = $true
    throw $failure
}

function Assert-IgaGraphWritePolicy {
    try {
        $policy = Get-MgRequestContext -ErrorAction Stop
        if ($null -eq $policy -or $policy -is [array]) { throw 'Expected one request policy.' }
        $retry = Get-IgaObjectPropertyEntry $policy 'MaxRetry'
        if ($retry.ambiguous -or $retry.value -isnot [int] -or $retry.value -ne 0) {
            throw 'SDK retries must be disabled.'
        }
    }
    catch { Stop-IgaGraphSession }
}

function Connect-IgaGraph {
    [Threading.Monitor]::Enter($script:IgaGraphGate)
    try {
        if ($script:IgaGraphInvalid) { throw 'Worker session invalidated.' }
        if ($null -eq $script:IgaGraphSession) {
            # The context reference detects replacement only. Independent ARM values
            # and fixed SDK fields remain authoritative even on in-place mutation.
            $identity = Get-IgaWorkerIdentity
            $module = Import-IgaGraphModule
            Assert-IgaGraphSdk $module
            $epoch = [AppDomain]::CurrentDomain.GetData($script:IgaGraphGate)
            Set-MgRequestContext -MaxRetry 0 -ClientTimeout 20 -ErrorAction Stop | Out-Null
            Connect-MgGraph -Identity -ClientId $identity.client -ContextScope Process -Environment Global -NoWelcome -ErrorAction Stop | Out-Null
            $script:IgaGraphSession = @{
                client=$identity.client; principal=$identity.principal; tenant=$identity.tenant
                module=$module; epoch=$epoch
                context=Get-MgContext -ErrorAction Stop
            }
        }
        Assert-IgaGraphSession
    }
    catch {
        Stop-IgaGraphSession
    }
    finally { [Threading.Monitor]::Exit($script:IgaGraphGate) }
}

function Invoke-IgaGraphRequest {
    param(
        [Parameter(Mandatory)]
        [string]$Method,

        [Parameter(Mandatory)]
        [string]$Uri,

        [AllowNull()]
        [object]$Body,

        [switch]$NoRetry
    )

    Assert-IgaGraphMutationWasGated -Method $Method -Uri $Uri
    $maxAttempts = if ($NoRetry -or $Method -ne 'GET') { 1 } else { 5 }

    for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
        try {
            [Threading.Monitor]::Enter($script:IgaGraphGate)
            try {
                Assert-IgaReconciliationLock -RequireLock:($Method -ne 'GET')
                Connect-IgaGraph
                Assert-IgaReconciliationLock -RequireLock:($Method -ne 'GET')
                if ($Method -ne 'GET') {
                    Assert-IgaGraphWritePolicy
                    # The live policy read can overlap renewal loss or storage drift.
                    # Revalidate both before entering the dispatch/acknowledgement block.
                    Assert-IgaReconciliationLock -RequireLock
                }
                try {
                    if ($PSBoundParameters.ContainsKey('Body')) {
                        $result = Invoke-MgGraphRequest -Method $Method -Uri $Uri -Body $Body -OutputType PSObject -ErrorAction Stop
                    }
                    else { $result = Invoke-MgGraphRequest -Method $Method -Uri $Uri -OutputType PSObject -ErrorAction Stop }
                }
                finally {
                    # Reject drift even on a failed dispatch, before retry or acknowledgement.
                    Connect-IgaGraph
                    if ($Method -ne 'GET') { Assert-IgaGraphWritePolicy }
                    Assert-IgaReconciliationLock
                }
                return $result
            }
            finally { [Threading.Monitor]::Exit($script:IgaGraphGate) }
        }
        catch {
            if ($_.Exception.Data['IgaGraphInvalid'] -or $_.Exception.Data['IgaLeaseLost']) { throw }
            $statusCode = $null
            $retryAfterSeconds = $null
            $responseStatusCodeProperty = $_.Exception.PSObject.Properties['ResponseStatusCode']
            if ($null -ne $responseStatusCodeProperty) {
                $statusCode = [int]$responseStatusCodeProperty.Value
            }
            elseif ($_.Exception.Message -match '429') {
                $statusCode = 429
            }
            elseif ($_.Exception.Message -match '503') {
                $statusCode = 503
            }

            $responseHeadersProperty = $_.Exception.PSObject.Properties['ResponseHeaders']
            if ($null -ne $responseHeadersProperty) {
                $retryAfterSeconds = Get-IgaRetryAfterSeconds -Headers $responseHeadersProperty.Value
            }

            if (($statusCode -ne 429 -and $statusCode -ne 503) -or $attempt -eq $maxAttempts) {
                throw
            }

            $retryDelaySeconds = if ($null -ne $retryAfterSeconds -and $retryAfterSeconds -gt 0) {
                $retryAfterSeconds
            }
            else {
                [math]::Min(30, [math]::Pow(2, $attempt))
            }

            Add-IgaWarning -Code 'graph-retry' -Target $Uri -Message "Retrying Graph request after transient failure (status $statusCode, attempt $attempt of $maxAttempts)."
            if ($retryDelaySeconds -gt 300) { throw 'Graph retry delay exceeds the bounded reconciliation retry window.' }
            while ($retryDelaySeconds -gt 0) {
                Assert-IgaReconciliationLock
                $slice = [math]::Min(10, $retryDelaySeconds)
                Start-Sleep -Seconds $slice
                $retryDelaySeconds -= $slice
            }
        }
    }
}

function Get-IgaGraphCollection {
    param(
        [Parameter(Mandatory)]
        [string]$Uri
    )

    $items = New-Object System.Collections.Generic.List[object]
    $next = $Uri

    while (-not [string]::IsNullOrWhiteSpace($next)) {
        $response = Invoke-IgaGraphRequest -Method GET -Uri $next
        $valueProperty = $response.PSObject.Properties['value']
        if ($null -ne $valueProperty -and $null -ne $valueProperty.Value) {
            foreach ($item in @($valueProperty.Value)) {
                $items.Add($item) | Out-Null
            }

        }

        $nextLinkProperty = $response.PSObject.Properties['@odata.nextLink']
        if ($null -ne $nextLinkProperty -and -not [string]::IsNullOrWhiteSpace([string]$nextLinkProperty.Value)) {
            $next = [string]$nextLinkProperty.Value
        }
        else {
            $next = $null
        }
    }

    $items.ToArray()
}

function Resolve-IgaBootstrapUserReferences {
    param(
        [string[]]$References = @()
    )

    $resolvedObjectIds = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    $uniqueReferences = @($References | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)

    foreach ($reference in $uniqueReferences) {
        $referenceType = if (Test-IgaDirectoryObjectId -Value $reference) { 'objectId' } else { 'userPrincipalName' }
        try {
            if ($referenceType -eq 'objectId') {
                $encodedId = [uri]::EscapeDataString($reference)
                $matches = @((Invoke-IgaGraphRequest -Method GET -Uri "https://graph.microsoft.com/v1.0/users/$encodedId?`$select=id,userPrincipalName,userType,accountEnabled"))
            }
            else {
                if ($reference -notmatch '^[^@\s]+@[^@\s]+$') {
                    Add-IgaIdentityResolution -Reference $reference -ReferenceType $referenceType -Status 'malformed' -Message 'The identity reference is neither an Entra object ID nor a valid UPN.'
                    continue
                }

                $escapedUpn = $reference.Replace("'", "''")
                $filter = [uri]::EscapeDataString("userPrincipalName eq '$escapedUpn'")
                $matches = @(Get-IgaGraphCollection -Uri "https://graph.microsoft.com/v1.0/users?`$filter=$filter&`$select=id,userPrincipalName,userType,accountEnabled&`$top=2")
            }

            if ($matches.Count -eq 0) {
                Add-IgaIdentityResolution -Reference $reference -ReferenceType $referenceType -Status 'unresolved' -Message 'No Entra user matched the identity reference.'
                continue
            }

            if ($matches.Count -gt 1) {
                Add-IgaIdentityResolution -Reference $reference -ReferenceType $referenceType -Status 'ambiguous' -Message 'More than one Entra user matched the identity reference.'
                continue
            }

            $user = $matches[0]
            $usability = Get-IgaBootstrapUserUsability -User $user
            Add-IgaIdentityResolution -Reference $reference -ReferenceType $referenceType -Status $usability.code -ObjectId ([string]$user.id) -UserPrincipalName ([string]$user.userPrincipalName) -Message $usability.message
            if ($usability.usable) {
                $resolvedObjectIds.Add([string]$user.id) | Out-Null
            }
        }
        catch {
            if ($_.Exception.Data['IgaGraphInvalid'] -or $_.Exception.Data['IgaLeaseLost']) { throw }
            Add-IgaIdentityResolution -Reference $reference -ReferenceType $referenceType -Status 'unresolved' -Message $_.Exception.Message
        }
    }

    @($resolvedObjectIds)
}

function Get-IgaFoundationConfig {
    $configRoot = Get-IgaConfigRoot
    $foundationFile = Join-Path $configRoot 'foundation.json'
    $foundation = Read-IgaJsonFile -Path $foundationFile
    $foundationSchemaVersion = if ($null -ne $foundation.PSObject.Properties['schemaVersion']) { [int]$foundation.schemaVersion } else { 1 }
    if ($foundationSchemaVersion -ne 1) {
        throw "Unsupported foundation configuration schemaVersion '$foundationSchemaVersion'. This runtime supports version 1."
    }

    $namePrefix = Get-IgaEnvironmentNamePrefix
    $catalogDisplayName = if (-not [string]::IsNullOrWhiteSpace($env:IGA_CATALOG_DISPLAY_NAME)) {
        $env:IGA_CATALOG_DISPLAY_NAME
    }
    else {
        "$namePrefix-catalog"
    }

    $directSolutions = @(Get-IgaStringList -Value $env:IGA_SOLUTION_IDS)
    $profileIds = @(Get-IgaStringList -Value $env:IGA_PROFILE_IDS)
    $profileSelectionWasProvided = Test-Path Env:IGA_PROFILE_IDS
    if ($profileIds.Count -eq 0 -and $directSolutions.Count -eq 0 -and -not $profileSelectionWasProvided) {
        $profileIds = @($foundation.defaultProfiles)
    }

    [pscustomobject]@{
        namePrefix = $namePrefix
        configurationSchemaVersion = $foundationSchemaVersion
        catalogDisplayName = $catalogDisplayName
        directSolutions = $directSolutions
        profileIds = $profileIds
        requiredGraphApplicationPermissions = @($foundation.requiredGraphApplicationPermissions)
        secureAppRequiredGraphApplicationPermissions = @(Get-IgaPermissionProperty $foundation 'secureAppRequiredGraphApplicationPermissions')
        catalogRequiredGraphApplicationPermissions = @(Get-IgaPermissionProperty $foundation 'catalogRequiredGraphApplicationPermissions')
        secureAppPoliciesEnabledByDefault = [bool]$foundation.secureAppPoliciesEnabledByDefault
        stateContainerName = if (-not [string]::IsNullOrWhiteSpace($env:IGA_STATE_CONTAINER_NAME)) { $env:IGA_STATE_CONTAINER_NAME } else { 'iga-state' }
        reportsContainerName = if (-not [string]::IsNullOrWhiteSpace($env:IGA_REPORTS_CONTAINER_NAME)) { $env:IGA_REPORTS_CONTAINER_NAME } else { 'iga-reports' }
        discoverySchedule = if (-not [string]::IsNullOrWhiteSpace($env:IGA_DISCOVERY_SCHEDULE)) { $env:IGA_DISCOVERY_SCHEDULE } else { '0 10 2 * * *' }
        maintenanceSchedule = if (-not [string]::IsNullOrWhiteSpace($env:IGA_MAINTENANCE_SCHEDULE)) { $env:IGA_MAINTENANCE_SCHEDULE } else { $env:IGA_RECONCILE_SCHEDULE }
        retirementGraceDays = if (-not [string]::IsNullOrWhiteSpace($env:IGA_RETIREMENT_GRACE_DAYS)) { [int]$env:IGA_RETIREMENT_GRACE_DAYS } else { 14 }
        maxMutationsPerRun = if (-not [string]::IsNullOrWhiteSpace($env:IGA_MAX_MUTATIONS_PER_RUN)) { [int]$env:IGA_MAX_MUTATIONS_PER_RUN } else { 100 }
        maxMutationsPerTarget = if (-not [string]::IsNullOrWhiteSpace($env:IGA_MAX_MUTATIONS_PER_TARGET)) { [int]$env:IGA_MAX_MUTATIONS_PER_TARGET } else { 25 }
        bridgeIntuneFailurePolicy = if (-not [string]::IsNullOrWhiteSpace($env:IGA_INTUNE_BRIDGE_FAILURE_POLICY)) { $env:IGA_INTUNE_BRIDGE_FAILURE_POLICY.ToLowerInvariant() } else { 'warn' }
        bridgeDefenderFailurePolicy = if (-not [string]::IsNullOrWhiteSpace($env:IGA_DEFENDER_BRIDGE_FAILURE_POLICY)) { $env:IGA_DEFENDER_BRIDGE_FAILURE_POLICY.ToLowerInvariant() } else { 'warn' }
        retirementApprovals = @(ConvertFrom-IgaRetirementApprovals -Value $env:IGA_RETIREMENT_APPROVALS_JSON)
        groupOwnerObjectIds = @(Get-IgaStringList -Value $env:IGA_GROUP_OWNER_OBJECT_IDS)
        secureAppBootstrapMemberObjectIds = @(Get-IgaStringList -Value $env:IGA_SECURE_APP_BOOTSTRAP_MEMBER_OBJECT_IDS)
        secureAppBootstrapIdentityReferences = @(Get-IgaStringList -Value $env:IGA_SECURE_APP_BOOTSTRAP_IDENTITY_REFERENCES)
        resolvedSecureAppBootstrapMemberObjectIds = @()
        emergencyGroupEnabled = [string]$env:IGA_EMERGENCY_GROUP_ENABLED -match '^(?i:true|1|yes)$'
        emergencyGroupNameSegment = if (-not [string]::IsNullOrWhiteSpace($env:IGA_EMERGENCY_GROUP_NAME_SEGMENT)) { $env:IGA_EMERGENCY_GROUP_NAME_SEGMENT } else { 'emergency-bootstrap' }
        emergencyBootstrapIdentityReferences = @(Get-IgaStringList -Value $env:IGA_EMERGENCY_BOOTSTRAP_IDENTITY_REFERENCES)
        emergencyGroup = $null
        accessPackagePolicyConfigs = @(ConvertFrom-IgaEnvironmentJson -Value $env:IGA_ACCESS_PACKAGE_POLICY_CONFIG_JSON -SettingName 'IGA_ACCESS_PACKAGE_POLICY_CONFIG_JSON')
        pimGroupConfigs = @(ConvertFrom-IgaEnvironmentJson -Value $env:IGA_PIM_GROUP_CONFIG_JSON -SettingName 'IGA_PIM_GROUP_CONFIG_JSON')
        doNotManageTag = if (-not [string]::IsNullOrWhiteSpace($env:IGA_DO_NOT_MANAGE_TAG)) { $env:IGA_DO_NOT_MANAGE_TAG } else { '[iga:do-not-manage]' }
    }

}

function Get-IgaStableHash {
    param([Parameter(Mandatory)][string]$Value)

    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Value)
    $hash = [System.Security.Cryptography.SHA256]::HashData($bytes)
    ([System.BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant()
}

function ConvertFrom-IgaRetirementApprovals {
    param([AllowNull()][string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) { return }
    try {
        # Reject duplicate keys before PowerShell can discard an earlier action.
        $options = [System.Text.Json.JsonDocumentOptions]@{ AllowDuplicateProperties = $false }
        [System.Text.Json.JsonDocument]::Parse($Value, $options).Dispose()
        $items = ConvertFrom-Json -InputObject $Value -NoEnumerate -ErrorAction Stop
        if ($items -isnot [array]) { throw 'Expected an array.' }
        $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($item in $items) {
            if ($item -isnot [System.Management.Automation.PSCustomObject] -or
                @($item.PSObject.Properties).Count -ne 2 -or
                $item.approvalToken -isnot [string] -or $item.approvalToken -cnotmatch '\A[0-9a-f]{24}\z' -or
                $item.action -isnot [string] -or $item.action -cnotmatch '\A(?:delete|tombstone)\z' -or
                -not $seen.Add($item.approvalToken)) {
                throw 'Invalid retirement approval.'
            }
        }
        $items
    }
    catch {
        throw 'IGA_RETIREMENT_APPROVALS_JSON must be an array of unique report tokens with one delete or tombstone action each.'
    }
}

function Get-IgaRetirementApprovalToken {
    param(
        [Parameter(Mandatory)][string]$SolutionId,
        [Parameter(Mandatory)][string]$Value,
        [Parameter(Mandatory)][string]$ObjectId,
        [Parameter(Mandatory)][string]$ReportId
    )

    (Get-IgaStableHash -Value "$ReportId|$SolutionId|$Value|$ObjectId").Substring(0, 24)
}

function Get-IgaRetirementApprovals {
    # The existing reader follows latest.json to its ID-bound, create-only run.
    # Never accept a token calculated from this run or solution state alone.
    $approved = @{}
    $requests = $script:IgaContext.foundation.retirementApprovals
    if ($requests.Count -eq 0) { return $approved }
    if ($script:IgaContext.Contains('retirementApprovalsById')) { return $script:IgaContext.retirementApprovalsById }
    $report = Get-IgaLatestRunReport
    if ($null -eq $report -or $report.reportId -isnot [string] -or
        $report.status -isnot [string] -or $report.status -cne 'succeeded' -or
        $report.impact.blocked -isnot [bool] -or $report.impact.blocked -or
        $report.lifecycle.pendingApproval -isnot [array]) {
        throw 'Retirement requires a successful, bound report with pending candidates.'
    }
    foreach ($request in $requests) {
        if ($request.approvalToken -isnot [string] -or $request.action -isnot [string] -or
            $request.action -cnotmatch '\A(?:delete|tombstone)\z') {
            throw 'Invalid retirement approval.'
        }
        $matches = @($report.lifecycle.pendingApproval | Where-Object {
            $_.approvalToken -ceq $request.approvalToken
        })
        if ($matches.Count -ne 1) { throw 'Retirement approval must match exactly one reported candidate.' }
        $entry = $matches[0]
        if ($entry -isnot [System.Management.Automation.PSCustomObject] -or
            $entry.pendingApproval -isnot [bool] -or -not $entry.pendingApproval -or
            $entry.retirementStatus -cne 'pending-approval' -or
            @($report.lifecycle.pendingApproval | Where-Object { $_.objectId -eq $entry.objectId }).Count -ne 1 -or
            $entry.approvalToken -isnot [string] -or $entry.objectId -isnot [string] -or
            $entry.value -isnot [string] -or $entry.solutionId -isnot [string] -or
            $entry.approvalToken -cne (Get-IgaRetirementApprovalToken -SolutionId $entry.solutionId -Value $entry.value -ObjectId $entry.objectId -ReportId $report.reportId) -or
            $approved.ContainsKey($entry.objectId)) {
            throw 'Retirement approval has an invalid or duplicate report binding.'
        }
        $approved[$entry.objectId] = [pscustomobject]@{
            candidate = $entry
            action = $request.action
        }
    }
    $script:IgaContext.retirementApprovalsById = $approved
    $approved
}

function Test-IgaManagementExclusion {
    param([object]$Group)

    if (Get-IgaOptionalObjectPropertyValue -InputObject $Group -PropertyName 'igaManagementExcluded') { return $true }
    foreach ($tag in @('[iga:do-not-manage]', $script:IgaContext.foundation.doNotManageTag)) {
        if (-not [string]::IsNullOrWhiteSpace($tag) -and $Group.description -is [string] -and
            $Group.description.Contains($tag, [StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    return $false
}

function Test-IgaRetirementValueAllowed {
    param([object]$Solution, [string]$Value)

    # A policy change can suppress a still-present value during discovery.
    $allow = @(ConvertTo-IgaStringArray (Get-IgaOptionalObjectPropertyValue $Solution 'allowList') |
        ForEach-Object { Normalize-IgaAttributeValue $_ })
    $deny = @(ConvertTo-IgaStringArray (Get-IgaOptionalObjectPropertyValue $Solution 'denyList') |
        ForEach-Object { Normalize-IgaAttributeValue $_ })
    $normalized = Normalize-IgaAttributeValue $Value
    $normalized -and $normalized -notin $deny -and ($allow.Count -eq 0 -or $normalized -in $allow)
}

function Test-IgaRetirementTarget {
    param([object]$Group, [object]$Solution, [object]$Entry)

    if ($null -eq $Group -or $Group.id -isnot [string] -or
        -not [string]::Equals($Group.id, $Entry.objectId, [StringComparison]::OrdinalIgnoreCase) -or
        $Group.mailNickname -isnot [string] -or
        -not [string]::Equals($Group.mailNickname, $Entry.mailNickname, [StringComparison]::OrdinalIgnoreCase) -or
        $Group.description -isnot [string] -or
        (Test-IgaManagementExclusion -Group $Group)) {
        return $false
    }
    # The general metadata reader uses last-key-wins. Destructive actions
    # require a single unambiguous copy of every marker emitted at creation.
    $expected = @{
        ManagedBy = 'azd-entra-iga'
        ManagedVersion = '1'
        SolutionId = $Solution.id
        ObjectType = Get-IgaAttributeSolutionObjectType -Solution $Solution
        Value = $Entry.value
    }
    $lines = $Group.description -split "`r?`n"
    foreach ($key in $expected.Keys) {
        $markers = @($lines | Where-Object { $_.StartsWith("$key=", [StringComparison]::OrdinalIgnoreCase) })
        if ($markers.Count -ne 1 -or -not $markers[0].Equals("$key=$($expected[$key])", [StringComparison]::Ordinal)) {
            return $false
        }
    }
    return $true
}

function Get-IgaSelectedSolutions {
    param(
        [Parameter(Mandatory)]
        [object]$Foundation,

        [string[]]$RequestedSolutionIds = @()
    )

    $configRoot = Get-IgaConfigRoot
    $profiles = (Read-IgaJsonFile -Path (Join-Path $configRoot 'profiles.json')).profiles
    $solutionFiles = Get-ChildItem -Path (Join-Path $configRoot 'solutions') -Filter '*.json' | Sort-Object Name
    $allSolutions = @($solutionFiles | ForEach-Object { Read-IgaJsonFile -Path $_.FullName })

    foreach ($solution in $allSolutions) {
        $schemaVersion = if ($null -ne $solution.PSObject.Properties['schemaVersion']) { [int]$solution.schemaVersion } else { 1 }
        if ($schemaVersion -ne 1) {
            throw "Solution '$($solution.id)' uses unsupported schemaVersion '$schemaVersion'. This runtime supports version 1."
        }
    }

    $solutionMap = @{}
    foreach ($solution in $allSolutions) {
        $solutionMap[$solution.id] = $solution
    }

    $enabledIds = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($id in $Foundation.directSolutions) {
        [void]$enabledIds.Add($id)
    }

    foreach ($profileId in $Foundation.profileIds) {
        $profile = $profiles | Where-Object { $_.id -eq $profileId } | Select-Object -First 1
        if ($null -eq $profile) {
            throw "Unknown profileId '$profileId'."
        }

        foreach ($solutionId in @($profile.solutions)) {
            [void]$enabledIds.Add($solutionId)
        }
    }

    $requestedIds = @($RequestedSolutionIds)
    if ($requestedIds.Count -gt 0) {
        foreach ($id in $requestedIds) {
            if (-not $enabledIds.Contains($id)) {
                throw [System.ArgumentException]::new('Requested solution IDs must be enabled in the deployment.', 'RequestedSolutionIds')
            }
        }
        $enabledIds.Clear()
        $enabledIds.UnionWith($RequestedSolutionIds)
    }

    if ($enabledIds.Count -eq 0) {
        throw 'No solutions were enabled. Set IGA_PROFILE_IDS or IGA_SOLUTION_IDS.'
    }

    $selectedSolutions = New-Object System.Collections.Generic.List[object]
    foreach ($solutionId in $enabledIds) {
        if (-not $solutionMap.ContainsKey($solutionId)) {
            throw "Unknown solutionId '$solutionId'."
        }

        $selectedSolutions.Add($solutionMap[$solutionId]) | Out-Null
    }

    @($selectedSolutions | Sort-Object id)
}

function Get-IgaLocalPersistencePath {
    param(
        [Parameter(Mandatory)]
        [string]$ContainerName,

        [Parameter(Mandatory)]
        [string]$BlobName
    )

    $root = Join-Path (Get-IgaStorageBinding).root 'azd-entra-iga'
    $path = Join-Path $root $ContainerName
    foreach ($segment in $BlobName.Split('/', [System.StringSplitOptions]::RemoveEmptyEntries)) {
        $path = Join-Path $path $segment
    }

    $path
}

function Get-IgaStorageAccessToken {
    $binding = Get-IgaStorageBinding
    if ($binding.mode -ne 'blob') { Stop-IgaStorageBinding }
    if ($script:IgaStorageToken -and $script:IgaStorageTokenExpiresAt -gt [datetime]::UtcNow.AddMinutes(5)) {
        return $script:IgaStorageToken
    }

    $resource = [uri]::EscapeDataString('https://storage.azure.com/')
    $tokenUri = "$($binding.endpoint)?api-version=2019-08-01&resource=$resource&client_id=$($binding.client)"
    $headers = @{ 'X-IDENTITY-HEADER' = $env:IDENTITY_HEADER }
    try {
        $response = Invoke-RestMethod -Method GET -Uri $tokenUri -Headers $headers -TimeoutSec 10 -MaximumRedirection 0 -ErrorAction Stop
        $expires = [DateTimeOffset]::FromUnixTimeSeconds([long]$response.expires_on).UtcDateTime
        if ($response.access_token -isnot [string] -or [string]::IsNullOrWhiteSpace($response.access_token) -or
            $expires -le [datetime]::UtcNow) { throw 'Invalid storage response.' }
    }
    catch {
        $null = Get-IgaStorageBinding
        throw 'Managed identity storage token acquisition failed.'
    }
    $null = Get-IgaStorageBinding
    $selector = Get-IgaObjectPropertyEntry $response 'client_id'
    if ($selector.present -and ($selector.ambiguous -or $selector.value -isnot [string] -or $selector.value -ine $binding.client)) {
        Stop-IgaStorageBinding
    }
    $script:IgaStorageToken = $response.access_token
    $script:IgaStorageTokenExpiresAt = $expires
    $script:IgaStorageToken
}

function Get-IgaExceptionStatusCode {
    param([Parameter(Mandatory)][System.Management.Automation.ErrorRecord]$ErrorRecord)

    $responseProperty = $ErrorRecord.Exception.PSObject.Properties['Response']
    if ($null -eq $responseProperty -or $null -eq $responseProperty.Value) {
        return $null
    }

    $statusCodeProperty = $responseProperty.Value.PSObject.Properties['StatusCode']
    if ($null -eq $statusCodeProperty) {
        return $null
    }

    [int]$statusCodeProperty.Value
}

function Invoke-IgaStorageRequest {
    param(
        [Parameter(Mandatory)]
        [string]$Method,

        [Parameter(Mandatory)]
        [string]$ContainerName,

        [Parameter(Mandatory)]
        [string]$BlobName,

        [AllowNull()]
        [string]$Body,

        [switch]$CreateOnly
    )

    $binding = Get-IgaStorageBinding
    if ($binding.mode -eq 'filesystem') {
        $path = Get-IgaLocalPersistencePath -ContainerName $ContainerName -BlobName $BlobName
        switch ($Method) {
            'GET' {
                if (-not (Test-Path -Path $path)) {
                    return $null
                }
                return Get-Content -Raw -Path $path
            }
            'PUT' {
                $directory = Split-Path -Parent $path
                if (-not (Test-Path -Path $directory)) {
                    [void](New-Item -ItemType Directory -Path $directory -Force)
                }
                if ($CreateOnly) {
                    $bytes = [System.Text.UTF8Encoding]::new($false).GetBytes($Body)
                    $stream = [System.IO.File]::Open($path, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
                    try { $stream.Write($bytes, 0, $bytes.Length) }
                    finally { $stream.Dispose() }
                }
                else {
                    Set-Content -Path $path -Value $Body -Encoding UTF8
                }
                return $null
            }
            default { throw "Unsupported filesystem persistence method '$Method'." }
        }
    }

    $expectedContainer = if ($BlobName.StartsWith('solutions/')) { $binding.state } else { $binding.reports }
    if ($ContainerName -cne $expectedContainer) { Stop-IgaStorageBinding }
    $blobUri = "{0}{1}/{2}" -f $binding.blob, $ContainerName, (ConvertTo-IgaBlobRelativePath -BlobName $BlobName)
    $headers = @{
        Authorization = "Bearer $(Get-IgaStorageAccessToken)"
        'x-ms-version' = '2023-11-03'
        'x-ms-date' = (Get-Date).ToUniversalTime().ToString('R')
    }
    if ($Method -eq 'PUT') {
        $headers['x-ms-blob-type'] = 'BlockBlob'
        if ($CreateOnly) { $headers['If-None-Match'] = '*' }
    }

    try {
        if ($Method -eq 'PUT' -and ($ContainerName -eq $script:IgaContext.foundation.stateContainerName -or $BlobName -in @('latest.json', 'pending-approval.json'))) {
            Assert-IgaReconciliationLock -RequireLock
        }
        $null = Get-IgaStorageBinding
        if ($PSBoundParameters.ContainsKey('Body')) {
            return Invoke-WebRequest -Method $Method -Uri $blobUri -Headers $headers -Body $Body -ContentType 'application/json; charset=utf-8' -MaximumRedirection 0 -ErrorAction Stop -TimeoutSec 20
        }
        return Invoke-WebRequest -Method $Method -Uri $blobUri -Headers $headers -MaximumRedirection 0 -ErrorAction Stop -TimeoutSec 20
    }
    catch {
        $statusCode = Get-IgaExceptionStatusCode -ErrorRecord $_
        if ($Method -eq 'GET' -and $statusCode -eq 404) {
            return $null
        }
        if ($_.Exception.Data['IgaLeaseLost']) { throw }
        throw 'Blob storage request failed.'
    }
}

function Enter-IgaReconciliationLock {
    $binding = Get-IgaStorageBinding
    $mode = $binding.mode
    if ($mode -eq 'filesystem') {
        $path = Get-IgaLocalPersistencePath -ContainerName $script:IgaContext.foundation.stateContainerName -BlobName 'locks/reconciliation.lock'
        $directory = Split-Path -Parent $path
        if (-not (Test-Path -Path $directory)) {
            [void](New-Item -ItemType Directory -Path $directory -Force)
        }
        try {
            $stream = [System.IO.File]::Open($path, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
            return [pscustomobject]@{ mode = $mode; stream = $stream; path = $path }
        }
        catch [System.IO.IOException] { return $null }
    }

    $blobUri = $binding.leaseUri
    $headers = @{
        Authorization = "Bearer $(Get-IgaStorageAccessToken)"
        'x-ms-version' = '2023-11-03'
        'x-ms-date' = (Get-Date).ToUniversalTime().ToString('R')
        'x-ms-blob-type' = 'BlockBlob'
        'If-None-Match' = '*'
    }
    try {
        try {
            $null = Get-IgaStorageBinding
            Invoke-WebRequest -Method PUT -Uri $blobUri -Headers $headers -Body '{}' -ContentType 'application/json' -MaximumRedirection 0 -ErrorAction Stop -TimeoutSec 10 | Out-Null
        }
        catch {
            $createStatusCode = Get-IgaExceptionStatusCode -ErrorRecord $_
            if ($createStatusCode -ne 409 -and $createStatusCode -ne 412) { throw }
        }

        $proposedLeaseId = [guid]::NewGuid().ToString()
        $leaseHeaders = @{
            Authorization = "Bearer $(Get-IgaStorageAccessToken)"
            'x-ms-version' = '2023-11-03'
            'x-ms-date' = (Get-Date).ToUniversalTime().ToString('R')
            'x-ms-lease-action' = 'acquire'
            'x-ms-lease-duration' = '60'
            'x-ms-proposed-lease-id' = $proposedLeaseId
        }
        $null = Get-IgaStorageBinding
        $acquiredAt = [Environment]::TickCount64
        Invoke-WebRequest -Method PUT -Uri "${blobUri}?comp=lease" -Headers $leaseHeaders -Body ([byte[]]@()) -MaximumRedirection 0 -ErrorAction Stop -TimeoutSec 10 | Out-Null
        $renewal = Start-IgaLeaseRenewal -Uri $blobUri -LeaseId $proposedLeaseId -AcquiredAt $acquiredAt
        $script:IgaStorageHealth = $renewal.state
        return @{ mode = $mode; uri = $blobUri; leaseId = $proposedLeaseId; renewal = $renewal }
    }
    catch {
        $statusCode = Get-IgaExceptionStatusCode -ErrorRecord $_
        if ($statusCode -eq 409) { return $null }
        if ($_.Exception.Data['IgaLeaseLost']) { throw }
        throw 'Blob lease acquisition failed.'
    }
}

function Exit-IgaReconciliationLock {
    param([AllowNull()][object]$Lock)
    if ($null -eq $Lock) { return }
    if ($Lock.mode -eq 'filesystem') {
        $Lock.stream.Dispose()
        return
    }
    Stop-IgaLeaseRenewal -Renewal $Lock.renewal
    try {
        $lockUri = (Get-IgaStorageBinding -Lock $Lock).leaseUri
        $headers = @{
            Authorization = "Bearer $(Get-IgaStorageAccessToken)"
            'x-ms-version' = '2023-11-03'
            'x-ms-date' = (Get-Date).ToUniversalTime().ToString('R')
            'x-ms-lease-action' = 'release'
            'x-ms-lease-id' = $Lock.leaseId
        }
        $null = Get-IgaStorageBinding -Lock $Lock
        Invoke-WebRequest -Method PUT -Uri "${lockUri}?comp=lease" -Headers $headers -Body ([byte[]]@()) -MaximumRedirection 0 -ErrorAction Stop -TimeoutSec 10 | Out-Null
    }
    catch {
        # Never release through a changed binding. The finite lease expires.
        if ($_.Exception.Data['IgaStorageInvalid']) { return }
        if ((Get-IgaExceptionStatusCode -ErrorRecord $_) -notin @(409, 412)) { throw 'Blob lease release failed.' }
        # An expired/lost lease must never release the replacement owner's lease.
    }
}

function Read-IgaPersistedJson {
    param(
        [Parameter(Mandatory)]
        [string]$ContainerName,

        [Parameter(Mandatory)]
        [string]$BlobName
    )

    $result = Invoke-IgaStorageRequest -Method GET -ContainerName $ContainerName -BlobName $BlobName
    if ($null -eq $result) {
        return $null
    }

    $content = if ($result -is [string]) { $result } else { $result.Content }
    if ([string]::IsNullOrWhiteSpace($content)) {
        return $null
    }

    $content | ConvertFrom-Json -Depth 100
}

function Write-IgaPersistedJson {
    param(
        [Parameter(Mandatory)]
        [string]$ContainerName,

        [Parameter(Mandatory)]
        [string]$BlobName,

        [Parameter(Mandatory)]
        [object]$Value,

        [switch]$CreateOnly
    )

    if ($ContainerName -eq $script:IgaContext.foundation.stateContainerName -or $BlobName -in @('latest.json', 'pending-approval.json')) {
        Assert-IgaReconciliationLock -RequireLock
    }
    $json = $Value | ConvertTo-Json -Depth 100
    Invoke-IgaStorageRequest -Method PUT -ContainerName $ContainerName -BlobName $BlobName -Body $json -CreateOnly:$CreateOnly | Out-Null
}

function Get-IgaSolutionState {
    param(
        [Parameter(Mandatory)]
        [string]$SolutionId,
        [switch]$PreflightOnly
    )

    $state = Read-IgaPersistedJson -ContainerName $script:IgaContext.foundation.stateContainerName -BlobName "solutions/$SolutionId.json"
    # Even a malformed or null marker requires explicit resolution. Check before
    # migration, discovery, bridge writes or any replacement of this state.
    if ($null -ne $state -and (Get-IgaObjectPropertyEntry $state 'retirementInFlight').present) {
        $errorRecord = [InvalidOperationException]::new('A prior retirement outcome is unresolved. Review the exact target and solution state before continuing.')
        $errorRecord.Data['IgaRetirementHeld'] = $true
        throw $errorRecord
    }
    if ($PreflightOnly) { return }
    if ($null -ne $state) {
        $versionProperty = $state.PSObject.Properties['version']
        $version = if ($null -ne $versionProperty) { [int]$versionProperty.Value } else { 1 }
        if ($version -gt 2) {
            throw "Solution state '$SolutionId' uses unsupported version $version. This runtime supports version 2."
        }

        if ($version -lt 2) {
            foreach ($property in @{
                entries = @()
                staleEntries = @()
                bridgeAssignments = @()
                retirementHistory = @()
                lastSuccessfulRunAt = $null
                lastExecutionMode = $null
            }.GetEnumerator()) {
                if ($null -eq $state.PSObject.Properties[$property.Key]) {
                    $state | Add-Member -NotePropertyName $property.Key -NotePropertyValue $property.Value
                }
            }
            if ($null -eq $state.PSObject.Properties['version']) {
                $state | Add-Member -NotePropertyName version -NotePropertyValue 2
            }
            else {
                $state.version = 2
            }
            $script:IgaContext.report.migrations.Add([pscustomobject]@{
                contract = 'solution-state'
                target = $SolutionId
                fromVersion = $version
                toVersion = 2
                persisted = $false
            }) | Out-Null
        }

        return $state
    }

    [pscustomobject]@{
        solutionId = $SolutionId
        version = 2
        entries = @()
        staleEntries = @()
        bridgeAssignments = @()
        retirementHistory = @()
        lastSuccessfulRunAt = $null
        lastExecutionMode = $null
    }
}

function Save-IgaSolutionState {
    param(
        [Parameter(Mandatory)]
        [string]$SolutionId,

        [Parameter(Mandatory)]
        [object]$State
    )

    $State.lastSuccessfulRunAt = Get-IgaUtcTimestamp
    $State.lastExecutionMode = $script:IgaContext.executionMode
    Write-IgaPersistedJson -ContainerName $script:IgaContext.foundation.stateContainerName -BlobName "solutions/$SolutionId.json" -Value $State
    foreach ($migration in @($script:IgaContext.report.migrations | Where-Object { $_.contract -eq 'solution-state' -and $_.target -eq $SolutionId })) {
        $migration.persisted = $true
    }
}

function Save-IgaRunReport {
    param(
        [Parameter(Mandatory)]
        [object]$Report
    )

    $timestampKey = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssfffZ')
    $reportId = [string](Get-IgaOptionalObjectPropertyValue -InputObject $Report -PropertyName 'reportId')
    $parsedReportId = [guid]::Empty
    if (-not [guid]::TryParseExact($reportId, 'D', [ref]$parsedReportId)) {
        throw 'Run report ID must be a canonical GUID before persistence.'
    }
    $persistedRunPath = "runs/$timestampKey-$($parsedReportId.ToString('D')).json"
    if ($Report -is [System.Collections.IDictionary]) { $Report['persistedRunPath'] = $persistedRunPath }
    elseif ($null -ne $Report.PSObject.Properties['persistedRunPath']) { $Report.persistedRunPath = $persistedRunPath }
    else { $Report | Add-Member -NotePropertyName persistedRunPath -NotePropertyValue $persistedRunPath }
    # Create the ID-bound historical run first. latest.json moves only after that write succeeds.
    Write-IgaPersistedJson -ContainerName $script:IgaContext.foundation.reportsContainerName -BlobName $persistedRunPath -Value $Report -CreateOnly
    Write-IgaPersistedJson -ContainerName $script:IgaContext.foundation.reportsContainerName -BlobName 'latest.json' -Value $Report
    Write-IgaPersistedJson -ContainerName $script:IgaContext.foundation.reportsContainerName -BlobName 'pending-approval.json' -Value @{
        generatedAt = Get-IgaUtcTimestamp
        retirementGraceDays = $script:IgaContext.foundation.retirementGraceDays
        entries = [object[]]$Report.lifecycle.pendingApproval
    }
}

function Save-IgaLockObservation {
    param(
        [Parameter(Mandatory)]
        [object]$Report
    )

    $timestampKey = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssfffZ')
    Write-IgaPersistedJson -ContainerName $script:IgaContext.foundation.reportsContainerName -BlobName "lock-observations/$timestampKey.json" -Value $Report
}

function Get-IgaPlaceholderId {
    param(
        [Parameter(Mandatory)]
        [string]$Prefix,

        [Parameter(Mandatory)]
        [string]$Value
    )

    "$Prefix-$(ConvertTo-IgaSlug -Value $Value -MaxLength 48)"
}

function Get-IgaGroupByMailNickname {
    param(
        [Parameter(Mandatory)]
        [string]$MailNickname,

        [switch]$RequireUnique
    )

    $escapedMailNickname = ConvertTo-IgaODataLiteral -Value $MailNickname
    $groups = Get-IgaGraphCollection -Uri "/beta/groups?`$filter=mailNickname eq '$escapedMailNickname'&`$select=id,displayName,mailNickname,description,groupTypes,membershipRule,membershipRuleProcessingState"
    if ($RequireUnique -and @($groups).Count -ne 1) {
        throw 'Retirement requires exactly one group match.'
    }
    $groups | Select-Object -First 1
}

function Get-IgaManagedMetadata {
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string]$Description
    )

    $metadata = @{}
    foreach ($line in ([string]$Description -split "`r?`n")) {
        $separatorIndex = $line.IndexOf('=')
        if ($separatorIndex -le 0) {
            continue
        }

        $metadata[$line.Substring(0, $separatorIndex)] = $line.Substring($separatorIndex + 1)
    }

    $metadata
}

function New-IgaManagedDescription {
    param(
        [Parameter(Mandatory)]
        [string]$BaseDescription,

        [Parameter(Mandatory)]
        [string]$SolutionId,

        [string]$Value = '',

        [string]$ObjectType = 'group'
    )

    $metadataLines = @(
        'ManagedBy=azd-entra-iga'
        'ManagedVersion=1'
        "SolutionId=$SolutionId"
        "ObjectType=$ObjectType"
    )

    if (-not [string]::IsNullOrWhiteSpace($Value)) {
        $metadataLines += "Value=$Value"
    }

    @($BaseDescription) + $metadataLines -join "`n"
}

function Test-IgaManagedGroupOwnership {
    param(
        [Parameter(Mandatory)]
        [object]$Group,

        [Parameter(Mandatory)]
        [string]$SolutionId
    )

    if ([string]::IsNullOrWhiteSpace([string]$Group.description)) {
        return $false
    }

    $metadata = Get-IgaManagedMetadata -Description $Group.description

    $metadata['ManagedBy'] -eq 'azd-entra-iga' -and $metadata['SolutionId'] -eq $SolutionId
}

function Ensure-IgaGroupOwners {
    param(
        [Parameter(Mandatory)]
        [object]$Group
    )

    $excludedProperty = $Group.PSObject.Properties['igaManagementExcluded']
    if ($Group.id -like 'plan-*' -or ($null -ne $excludedProperty -and [bool]$excludedProperty.Value)) {
        return
    }

    $ownerIds = @($script:IgaContext.foundation.groupOwnerObjectIds)
    if ($ownerIds.Count -eq 0) {
        return
    }

    $existingOwnerIds = @(
        Get-IgaGraphCollection -Uri "/v1.0/groups/$($Group.id)/owners?`$select=id&`$top=999" |
            ForEach-Object { $_.id } |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    )
    $existingOwnerSet = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($ownerId in $existingOwnerIds) {
        [void]$existingOwnerSet.Add($ownerId)
    }

    foreach ($ownerId in $ownerIds) {
        if ($existingOwnerSet.Contains($ownerId)) {
            continue
        }

        Add-IgaOperation -Action 'add-group-owner' -Target $Group.displayName -Details $ownerId
        if (-not (Test-IgaPlanOnly)) {
            Invoke-IgaGraphRequest -Method POST -Uri "/v1.0/groups/$($Group.id)/owners/`$ref" -Body @{
                '@odata.id' = "https://graph.microsoft.com/v1.0/directoryObjects/$ownerId"
            } | Out-Null
        }
    }

}

function Ensure-IgaGroupMembers {
    param(
        [Parameter(Mandatory)][object]$Group,
        [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$MemberObjectIds
    )

    $excludedProperty = $Group.PSObject.Properties['igaManagementExcluded']
    if ($Group.id -like 'plan-*' -or ($null -ne $excludedProperty -and [bool]$excludedProperty.Value) -or $MemberObjectIds.Count -eq 0) {
        return
    }

    $existingMemberIds = @(
        Get-IgaGraphCollection -Uri "/v1.0/groups/$($Group.id)/members?`$select=id&`$top=999" |
            ForEach-Object { $_.id } |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    )
    $existingMemberSet = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($memberId in $existingMemberIds) {
        [void]$existingMemberSet.Add($memberId)
    }

    foreach ($memberId in $MemberObjectIds) {
        if ($existingMemberSet.Contains($memberId)) {
            continue
        }

        $operation = Start-IgaMembershipOperation -Action 'add-bootstrap-group-member' -Target $Group.displayName -Details $memberId
        if (-not (Test-IgaPlanOnly)) {
            try {
                Invoke-IgaGraphRequest -Method POST -Uri "/v1.0/groups/$($Group.id)/members/`$ref" -Body @{
                    '@odata.id' = "https://graph.microsoft.com/v1.0/directoryObjects/$memberId"
                } | Out-Null
                Complete-IgaMembershipOperation -Operation $operation
            }
            catch {
                Add-IgaWarning -Code 'bootstrap-identity-unresolved' -Target $Group.displayName -Message 'A configured bootstrap identity could not be added. Review the durable report and Graph permissions.'
                throw
            }
        }
    }
}

function Ensure-IgaGroup {
    param(
        [Parameter(Mandatory)]
        [string]$DisplayName,

        [Parameter(Mandatory)]
        [string]$MailNickname,

        [Parameter(Mandatory)]
        [string]$Description,

        [bool]$DynamicMembership = $false,

        [string]$MembershipRule = '',

        [string]$SolutionId = '',

        [string]$ManagedValue = '',

        [string]$ManagedObjectType = 'group'
    )

    $existingGroup = Get-IgaGroupByMailNickname -MailNickname $MailNickname
    if ($null -ne $existingGroup -and (Test-IgaManagementExclusion -Group $existingGroup)) {
        Add-IgaOperation -Action 'skip-group-management' -Target $DisplayName -Details 'Existing group is excluded from management.'
        $existingGroup | Add-Member -NotePropertyName igaManagementExcluded -NotePropertyValue $true -Force
        return $existingGroup
    }

    if ($null -ne $existingGroup -and -not [string]::IsNullOrWhiteSpace($SolutionId) -and -not (Test-IgaManagedGroupOwnership -Group $existingGroup -SolutionId $SolutionId)) {
        Add-IgaError -Code 'group-ownership-conflict' -Target $existingGroup.displayName -Message "Group mailNickname '$MailNickname' is not owned by solution '$SolutionId'. Automatic adoption was refused."
        $existingGroup | Add-Member -NotePropertyName igaManagementExcluded -NotePropertyValue $true -Force
        return $existingGroup
    }

    $managedDescription = if (-not [string]::IsNullOrWhiteSpace($SolutionId)) {
        New-IgaManagedDescription -BaseDescription $Description -SolutionId $SolutionId -Value $ManagedValue -ObjectType $ManagedObjectType
    }
    else {
        $Description
    }

    $desiredBody = @{
        displayName = $DisplayName
        description = $managedDescription
        mailEnabled = $false
        mailNickname = $MailNickname
        securityEnabled = $true
    }

    if ($DynamicMembership) {
        $desiredBody.groupTypes = @('DynamicMembership')
        $desiredBody.membershipRule = $MembershipRule
        $desiredBody.membershipRuleProcessingState = 'On'
    }

    if ($null -eq $existingGroup) {
        Add-IgaOperation -Action 'create-group' -Target $DisplayName -Details $Description
        if (Test-IgaPlanOnly) {
            $planGroup = [pscustomobject]@{
                id = Get-IgaPlaceholderId -Prefix 'plan-group' -Value $MailNickname
                displayName = $DisplayName
                mailNickname = $MailNickname
                description = $managedDescription
            }
            Ensure-IgaGroupOwners -Group $planGroup
            return $planGroup
        }

        $createdGroup = Invoke-IgaGraphRequest -Method POST -Uri '/beta/groups' -Body $desiredBody
        Ensure-IgaGroupOwners -Group $createdGroup
        return $createdGroup
    }

    $needsUpdate = $existingGroup.displayName -ne $DisplayName -or
        $existingGroup.description -ne $managedDescription

    if ($DynamicMembership) {
        $groupTypes = @($existingGroup.groupTypes)
        $needsUpdate = $needsUpdate -or
            ($groupTypes -notcontains 'DynamicMembership') -or
            $existingGroup.membershipRule -ne $MembershipRule -or
            $existingGroup.membershipRuleProcessingState -ne 'On'
    }

    if ($needsUpdate) {
        Add-IgaOperation -Action 'update-group' -Target $DisplayName -Details $Description
        if (-not (Test-IgaPlanOnly)) {
            Invoke-IgaGraphRequest -Method PATCH -Uri "/beta/groups/$($existingGroup.id)" -Body $desiredBody | Out-Null
        }
    }
    else {
        Add-IgaOperation -Action 'noop-group' -Target $DisplayName
    }

    Ensure-IgaGroupOwners -Group $existingGroup
    $existingGroup
}

function Ensure-IgaCatalog {
    param(
        [Parameter(Mandatory)]
        [string]$DisplayName
    )

    $escapedDisplayName = ConvertTo-IgaODataLiteral -Value $DisplayName
    $catalog = Get-IgaGraphCollection -Uri "/beta/identityGovernance/entitlementManagement/accessPackageCatalogs?`$filter=displayName eq '$escapedDisplayName'&`$select=id,displayName" | Select-Object -First 1

    if ($null -ne $catalog) {
        Add-IgaOperation -Action 'noop-catalog' -Target $DisplayName
        return $catalog
    }

    Add-IgaOperation -Action 'create-catalog' -Target $DisplayName
    if (Test-IgaPlanOnly) {
        return [pscustomobject]@{
            id = Get-IgaPlaceholderId -Prefix 'plan-catalog' -Value $DisplayName
            displayName = $DisplayName
        }
    }

    Invoke-IgaGraphRequest -Method POST -Uri '/beta/identityGovernance/entitlementManagement/accessPackageCatalogs' -Body @{
        displayName = $DisplayName
        description = "Dedicated catalog for $DisplayName."
        isExternallyVisible = $false
    }
}

function Get-IgaCatalogGroupResource {
    param(
        [Parameter(Mandatory)]
        [string]$CatalogId,

        [Parameter(Mandatory)]
        [string]$GroupId
    )

    $escapedGroupId = ConvertTo-IgaODataLiteral -Value $GroupId
    Get-IgaGraphCollection -Uri "/beta/identityGovernance/entitlementManagement/accessPackageCatalogs/$CatalogId/accessPackageResources?`$filter=originId eq '$escapedGroupId'&`$select=id,originId" |
        Select-Object -First 1
}

function Ensure-IgaCatalogGroupResource {
    param(
        [Parameter(Mandatory)]
        [object]$Catalog,

        [Parameter(Mandatory)]
        [object]$Group
    )

    if ($Catalog.id -like 'plan-*' -or $Group.id -like 'plan-*') {
        Add-IgaOperation -Action 'create-catalog-resource' -Target $Group.displayName -Details $Catalog.displayName
        return [pscustomobject]@{
            id = Get-IgaPlaceholderId -Prefix 'plan-resource' -Value $Group.displayName
            originId = $Group.id
        }
    }

    $resource = Get-IgaCatalogGroupResource -CatalogId $Catalog.id -GroupId $Group.id
    if ($null -ne $resource) {
        Add-IgaOperation -Action 'noop-catalog-resource' -Target $Group.displayName
        return $resource
    }

    Add-IgaOperation -Action 'create-catalog-resource' -Target $Group.displayName -Details $Catalog.displayName
    if (-not (Test-IgaPlanOnly)) {
        Invoke-IgaGraphRequest -Method POST -Uri '/beta/identityGovernance/entitlementManagement/accessPackageResourceRequests' -Body @{
            catalogId = $Catalog.id
            requestType = 'AdminAdd'
            justification = ''
            executeImmediately = $true
            accessPackageResource = @{
                displayName = $Group.displayName
                description = $Group.description
                originId = $Group.id
                originSystem = 'AadGroup'
            }
        } | Out-Null

        for ($attempt = 0; $attempt -lt 15; $attempt++) {
            Start-Sleep -Seconds 2
            $resource = Get-IgaCatalogGroupResource -CatalogId $Catalog.id -GroupId $Group.id
            if ($null -ne $resource) {
                return $resource
            }
        }

        throw "Catalog resource for '$($Group.displayName)' was not ready after the add request completed."
    }

    [pscustomobject]@{
        id = Get-IgaPlaceholderId -Prefix 'plan-resource' -Value $Group.displayName
        originId = $Group.id
    }
}

function Ensure-IgaAccessPackage {
    param(
        [Parameter(Mandatory)]
        [object]$Catalog,

        [Parameter(Mandatory)]
        [string]$UniqueName,

        [Parameter(Mandatory)]
        [string]$DisplayName,

        [Parameter(Mandatory)]
        [string]$Description,

        [bool]$IsHidden = $true
    )

    $escapedUniqueName = ConvertTo-IgaODataLiteral -Value $UniqueName
    $accessPackage = Get-IgaGraphCollection -Uri "/beta/identityGovernance/entitlementManagement/accessPackages?`$filter=uniqueName eq '$escapedUniqueName'&`$select=id,displayName,description,uniqueName,isHidden" |
        Select-Object -First 1

    if ($null -eq $accessPackage) {
        Add-IgaOperation -Action 'create-access-package' -Target $DisplayName
        if (Test-IgaPlanOnly) {
            return [pscustomobject]@{
                id = Get-IgaPlaceholderId -Prefix 'plan-access-package' -Value $UniqueName
                displayName = $DisplayName
                uniqueName = $UniqueName
            }
        }

        return Invoke-IgaGraphRequest -Method POST -Uri '/beta/identityGovernance/entitlementManagement/accessPackages' -Body @{
            catalogId = $Catalog.id
            displayName = $DisplayName
            description = $Description
            isHidden = $IsHidden
            uniqueName = $UniqueName
        }
    }

    $needsUpdate = $accessPackage.displayName -ne $DisplayName -or $accessPackage.description -ne $Description
    if ($needsUpdate) {
        Add-IgaOperation -Action 'update-access-package' -Target $DisplayName
        if (-not (Test-IgaPlanOnly)) {
            Invoke-IgaGraphRequest -Method PATCH -Uri "/beta/identityGovernance/entitlementManagement/accessPackages/$($accessPackage.id)" -Body @{
                displayName = $DisplayName
                description = $Description
            } | Out-Null
        }
    }
    else {
        Add-IgaOperation -Action 'noop-access-package' -Target $DisplayName
    }

    $accessPackage
}

function Ensure-IgaAccessPackageRoleScope {
    param(
        [Parameter(Mandatory)]
        [object]$AccessPackage,

        [Parameter(Mandatory)]
        [object]$CatalogResource,

        [Parameter(Mandatory)]
        [object]$Group
    )

    if ($AccessPackage.id -like 'plan-*' -or $CatalogResource.id -like 'plan-*' -or $Group.id -like 'plan-*') {
        Add-IgaOperation -Action 'create-role-scope' -Target $AccessPackage.displayName -Details $Group.displayName
        return [pscustomobject]@{
            id = Get-IgaPlaceholderId -Prefix 'plan-role-scope' -Value $AccessPackage.displayName
        }
    }

    $roleScopes = Get-IgaGraphCollection -Uri "/beta/identityGovernance/entitlementManagement/accessPackages/$($AccessPackage.id)/accessPackageResourceRoleScopes?`$expand=accessPackageResourceRole,accessPackageResourceScope&`$top=999"
    $existing = $roleScopes | Where-Object {
        $_.accessPackageResourceScope.originId -eq $Group.id
    } | Select-Object -First 1

    if ($null -ne $existing) {
        Add-IgaOperation -Action 'noop-role-scope' -Target $AccessPackage.displayName
        return $existing
    }

    Add-IgaOperation -Action 'create-role-scope' -Target $AccessPackage.displayName -Details $Group.displayName
    if (Test-IgaPlanOnly) {
        return [pscustomobject]@{
            id = Get-IgaPlaceholderId -Prefix 'plan-role-scope' -Value $AccessPackage.displayName
        }
    }

    Invoke-IgaGraphRequest -Method POST -Uri "/beta/identityGovernance/entitlementManagement/accessPackages/$($AccessPackage.id)/accessPackageResourceRoleScopes" -Body @{
        accessPackageResourceRole = @{
            originId = "Member_$($Group.id)"
            displayName = 'Member'
            originSystem = 'AadGroup'
            accessPackageResource = @{
                id = $CatalogResource.id
                resourceType = 'Security Group'
                originId = $Group.id
                originSystem = 'AadGroup'
            }
        }
        accessPackageResourceScope = @{
            originId = $Group.id
            originSystem = 'AadGroup'
        }
    }
}

function New-IgaAccessPackagePolicyBody {
    param(
        [Parameter(Mandatory)][object]$AccessPackage,
        [Parameter(Mandatory)][object]$Template,
        [Parameter(Mandatory)][object]$Config
    )

    $requestorIds = @(ConvertTo-IgaStringArray -Value $Config.requestorObjectIds)
    $approverIds = @(ConvertTo-IgaStringArray -Value $Config.approverObjectIds)
    $mode = [string]$Template.settings.approval.mode
    if ([string]$Template.settings.requestorScope -eq 'explicitSubjects' -and $requestorIds.Count -eq 0) {
        throw "Policy template '$($Template.id)' requires explicit requestorObjectIds."
    }
    if ($mode -ne 'none' -and $approverIds.Count -eq 0) {
        throw "Policy template '$($Template.id)' requires explicit approverObjectIds."
    }
    foreach ($requestorId in $requestorIds) {
        if (-not (Test-IgaDirectoryObjectId -Value $requestorId)) {
            throw "Policy requestorObjectId '$requestorId' is not a valid Entra object ID."
        }
    }
    foreach ($approverId in $approverIds) {
        if (-not (Test-IgaDirectoryObjectId -Value $approverId)) {
            throw "Policy approverObjectId '$approverId' is not a valid Entra object ID."
        }
    }

    $durationProperty = $Config.PSObject.Properties['durationInDays']
    $durationInDays = if ($null -ne $durationProperty -and $null -ne $durationProperty.Value) { [int]$durationProperty.Value } else { [int]$Template.settings.durationInDays }
    if ($durationInDays -lt 1) { throw 'Policy durationInDays must be at least 1.' }
    $marker = "[azd-entra-iga:policy:$($Template.id)]"
    $requestorSettings = if ([string]$Template.settings.requestorScope -eq 'none') {
        @{ scopeType = 'NoSubjects'; acceptRequests = $false; allowedRequestors = @() }
    }
    else {
        @{ scopeType = 'SpecificDirectorySubjects'; acceptRequests = $true; allowedRequestors = @($requestorIds | ForEach-Object { @{ '@odata.type' = '#microsoft.graph.singleUser'; id = $_; isBackup = $false } }) }
    }

    $stages = @()
    if ($mode -eq 'explicitApprovers' -or $mode -eq 'managerThenExplicitApprovers') {
        if ($mode -eq 'managerThenExplicitApprovers') {
            $stages += @{ approvalStageTimeOutInDays = [int]$Template.settings.approval.stageTimeoutDays; escalationApprovers = @(); escalationTimeInMinutes = 0; isApproverJustificationRequired = [bool]$Template.settings.approval.approverJustificationRequired; isEscalationEnabled = $false; primaryApprovers = @(@{ '@odata.type' = '#microsoft.graph.requestorManager'; managerLevel = 1; isBackup = $false }) }
        }
        $stages += @{ approvalStageTimeOutInDays = [int]$Template.settings.approval.stageTimeoutDays; escalationApprovers = @(); escalationTimeInMinutes = 0; isApproverJustificationRequired = [bool]$Template.settings.approval.approverJustificationRequired; isEscalationEnabled = $false; primaryApprovers = @($approverIds | ForEach-Object { @{ '@odata.type' = '#microsoft.graph.singleUser'; id = $_; isBackup = $false } }) }
    }

    @{
        accessPackageId = $AccessPackage.id
        displayName = "IGA $($Template.displayName)"
        description = "$marker $($Template.description)"
        expiration = @{ type = 'afterDuration'; duration = "P${durationInDays}D" }
        requestorSettings = $requestorSettings
        requestApprovalSettings = @{ isApprovalRequired = ($mode -ne 'none'); isApprovalRequiredForExtension = $false; isRequestorJustificationRequired = [bool]$Template.settings.requestJustificationRequired; approvalMode = if ($stages.Count -gt 0) { 'Serial' } else { 'NoApproval' }; approvalStages = $stages }
        accessPackageNotificationSettings = @{ isAssignmentNotificationDisabled = [bool]$Template.settings.notifications.assignmentNotificationsDisabled }
        accessReviewSettings = $null
    }
}

function Ensure-IgaConfiguredAccessPackagePolicies {
    param(
        [Parameter(Mandatory)][object]$Foundation,
        [Parameter(Mandatory)][object]$Solution,
        [Parameter(Mandatory)][object]$AccessPackage
    )

    $configs = @($Foundation.accessPackagePolicyConfigs | Where-Object { [string]$_.solutionId -eq [string]$Solution.id })
    if ($configs.Count -eq 0) { return }
    $duplicateTemplateIds = @($configs | Group-Object { [string]$_.templateId } | Where-Object Count -gt 1 | ForEach-Object Name)
    if ($duplicateTemplateIds.Count -gt 0) {
        throw "Multiple access-package policy configurations target solution '$($Solution.id)' and template(s): $($duplicateTemplateIds -join ', ')."
    }
    $templates = @((Read-IgaJsonFile -Path (Join-Path (Get-IgaConfigRoot) 'policy-templates.json')).templates)

    foreach ($config in $configs) {
        $template = $templates | Where-Object { $_.id -eq [string]$config.templateId } | Select-Object -First 1
        if ($null -eq $template) { throw "Unknown policy templateId '$($config.templateId)' for solution '$($Solution.id)'." }
        if (@($template.supportedSolutionKinds) -notcontains [string]$Solution.kind) { throw "Policy template '$($template.id)' does not support solution kind '$($Solution.kind)'." }
        $body = New-IgaAccessPackagePolicyBody -AccessPackage $AccessPackage -Template $template -Config $config
        $marker = "[azd-entra-iga:policy:$($template.id)]"
        if ($AccessPackage.id -like 'plan-*') {
            Add-IgaOperation -Action 'create-access-package-policy' -Target $body.displayName -Details $Solution.id
            continue
        }

        $policies = @(Get-IgaGraphCollection -Uri "/beta/identityGovernance/entitlementManagement/accessPackageAssignmentPolicies?`$filter=accessPackage/id eq '$($AccessPackage.id)'&`$select=id,displayName,description")
        $owned = @($policies | Where-Object { [string]$_.description -like "$marker*" })
        if ($owned.Count -gt 1) { throw "Multiple automation-owned policies use marker '$marker' for solution '$($Solution.id)'." }
        if ($owned.Count -eq 0) {
            $collision = $policies | Where-Object { $_.displayName -eq $body.displayName } | Select-Object -First 1
            if ($null -ne $collision) {
                Add-IgaWarning -Code 'policy-name-collision' -Target $Solution.id -Message "An unmanaged policy already uses display name '$($body.displayName)'; it was not adopted or changed."
                continue
            }
            Add-IgaOperation -Action 'create-access-package-policy' -Target $body.displayName -Details $Solution.id
            if (-not (Test-IgaPlanOnly)) { Invoke-IgaGraphRequest -Method POST -Uri '/beta/identityGovernance/entitlementManagement/accessPackageAssignmentPolicies' -Body $body | Out-Null }
            continue
        }

        Add-IgaOperation -Action 'update-access-package-policy' -Target $body.displayName -Details $Solution.id
        if (-not (Test-IgaPlanOnly)) { Invoke-IgaGraphRequest -Method PUT -Uri "/beta/identityGovernance/entitlementManagement/accessPackageAssignmentPolicies/$($owned[0].id)" -Body $body | Out-Null }
    }
}

function Ensure-IgaAutomationPolicy {
    param(
        [Parameter(Mandatory)]
        [object]$AccessPackage
    )

    if ($AccessPackage.id -like 'plan-*') {
        Add-IgaOperation -Action 'create-automation-policy' -Target $AccessPackage.displayName
        return [pscustomobject]@{
            id = Get-IgaPlaceholderId -Prefix 'plan-policy' -Value $AccessPackage.displayName
            displayName = 'Automation'
        }
    }

    $policies = Get-IgaGraphCollection -Uri "/beta/identityGovernance/entitlementManagement/accessPackageAssignmentPolicies?`$filter=accessPackage/id eq '$($AccessPackage.id)'&`$select=id,displayName"
    $policy = $policies | Where-Object { $_.displayName -eq 'Automation' } | Select-Object -First 1

    if ($null -ne $policy) {
        Add-IgaOperation -Action 'noop-automation-policy' -Target $AccessPackage.displayName
        return $policy
    }

    Add-IgaOperation -Action 'create-automation-policy' -Target $AccessPackage.displayName
    if (Test-IgaPlanOnly) {
        return [pscustomobject]@{
            id = Get-IgaPlaceholderId -Prefix 'plan-policy' -Value $AccessPackage.displayName
            displayName = 'Automation'
        }
    }

    Invoke-IgaGraphRequest -Method POST -Uri '/beta/identityGovernance/entitlementManagement/accessPackageAssignmentPolicies' -Body @{
        accessPackageId = $AccessPackage.id
        displayName = 'Automation'
        description = 'Policy for automated assignments'
        accessReviewSettings = $null
        requestorSettings = @{
            scopeType = 'NoSubjects'
            acceptRequests = $true
            allowedRequestors = @()
        }
        accessPackageNotificationSettings = @{
            isAssignmentNotificationDisabled = $true
        }
    }
}

function Get-IgaGroupMemberIds {
    param(
        [Parameter(Mandatory)]
        [string]$GroupId
    )

    if ($GroupId -like 'plan-*') {
        return @()
    }

    @(
        Get-IgaGraphCollection -Uri "/beta/groups/$GroupId/members?`$select=id&`$top=999" |
            ForEach-Object { $_.id } |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    )
}

function Sync-IgaAccessPackageAssignments {
    param(
        [Parameter(Mandatory)]
        [object]$AccessPackage,

        [Parameter(Mandatory)]
        [object]$Policy,

        [Parameter(Mandatory)]
        [object]$Group
    )

    if ($AccessPackage.id -like 'plan-*' -or $Policy.id -like 'plan-*' -or $Group.id -like 'plan-*') {
        Add-IgaOperation -Action 'skip-assignment-sync' -Target $AccessPackage.displayName -Details 'Group does not exist yet in plan-only mode.'
        return
    }

    $desiredMemberIds = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($memberId in (Get-IgaGroupMemberIds -GroupId $Group.id)) {
        [void]$desiredMemberIds.Add($memberId)
    }

    $existingAssignments = @(
        Get-IgaGraphCollection -Uri "/beta/identityGovernance/entitlementManagement/accessPackageAssignments?`$filter=accessPackageId eq '$($AccessPackage.id)'&`$expand=assignmentPolicy&`$select=id,targetId,state,assignmentPolicyId" |
            Where-Object {
                $_.assignmentPolicyId -eq $Policy.id -and
                ([string]::IsNullOrWhiteSpace([string]$_.state) -or $_.state -in @('Delivered', 'PartiallyDelivered'))
            }
    )
    $existingMemberIds = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($assignment in $existingAssignments) {
        [void]$existingMemberIds.Add($assignment.targetId)
    }

    foreach ($memberId in $desiredMemberIds) {
        if ($existingMemberIds.Contains($memberId)) {
            continue
        }

        $operation = Start-IgaMembershipOperation -Action 'add-access-package-assignment' -Target $AccessPackage.displayName -Details $memberId
        if (-not (Test-IgaPlanOnly)) {
            Invoke-IgaGraphRequest -Method POST -Uri '/v1.0/identityGovernance/entitlementManagement/assignmentRequests' -Body @{
                requestType = 'adminAdd'
                assignment = @{
                    targetId = $memberId
                    assignmentPolicyId = $Policy.id
                    accessPackageId = $AccessPackage.id
                }
            } | Out-Null
            Complete-IgaMembershipOperation -Operation $operation
        }
    }

    foreach ($assignment in $existingAssignments) {
        if ($desiredMemberIds.Contains($assignment.targetId)) {
            continue
        }

        $operation = Start-IgaMembershipOperation -Action 'remove-access-package-assignment' -Target $AccessPackage.displayName -Details $assignment.targetId
        if (-not (Test-IgaPlanOnly)) {
            Invoke-IgaGraphRequest -Method POST -Uri '/v1.0/identityGovernance/entitlementManagement/assignmentRequests' -Body @{
                requestType = 'adminRemove'
                assignment = @{
                    targetId = $assignment.targetId
                    assignmentPolicyId = $Policy.id
                    accessPackageId = $AccessPackage.id
                }
            } | Out-Null
            Complete-IgaMembershipOperation -Operation $operation
        }
    }

}

function Test-IgaExecutionMode {
    param(
        [Parameter(Mandatory)]
        [string[]]$Modes
    )

    $Modes -contains $script:IgaContext.executionMode
}

function Test-IgaSkippableBridgeSourceException {
    param(
        [Parameter(Mandatory)]
        [System.Exception]$Exception
    )

    $exceptionText = $Exception.ToString()
    $exceptionText -match 'Forbidden' -or
    $exceptionText -match 'not authorized' -or
    $exceptionText -match 'Authorization_RequestDenied'
}

function Get-IgaBridgeFailurePolicy {
    param([Parameter(Mandatory)][object]$Solution)

    $source = [string](Get-IgaOptionalObjectPropertyValue -InputObject $Solution -PropertyName 'bridgeSource')
    if ([string]::IsNullOrWhiteSpace($source)) {
        $source = if ([string]$Solution.graphCollectionPath -like 'deviceManagement/*') { 'intune' } else { '' }
    }
    if (@('intune', 'defender') -notcontains $source) {
        throw "Bridge solution '$($Solution.id)' must declare bridgeSource as intune or defender."
    }

    $policy = if ($source -eq 'intune') {
        [string]$script:IgaContext.foundation.bridgeIntuneFailurePolicy
    }
    else {
        [string]$script:IgaContext.foundation.bridgeDefenderFailurePolicy
    }

    if (@('warn', 'fail', 'skip') -notcontains $policy) {
        throw "Bridge failure policy '$policy' for source '$source' must be warn, fail, or skip."
    }

    [pscustomobject]@{ source = $source; policy = $policy }
}

function Invoke-IgaBridgeFailurePolicy {
    param(
        [Parameter(Mandatory)][object]$Solution,
        [Parameter(Mandatory)][string]$Phase,
        [Parameter(Mandatory)][System.Exception]$Exception
    )

    $decision = Get-IgaBridgeFailurePolicy -Solution $Solution
    if ($decision.policy -eq 'fail') { throw $Exception }

    $status = if ($decision.policy -eq 'skip') { 'skipped' } else { 'degraded' }
    Add-IgaCapabilityResult -Capability "$($decision.source)-bridge" -Status $status -Target $Solution.id -Message $Exception.Message
    if ($decision.policy -eq 'warn') {
        Add-IgaWarning -Code 'bridge-source-unavailable' -Target $Solution.id -Message "Skipping bridge $Phase because the $($decision.source) source is unavailable. $($Exception.Message)"
    }
    Add-IgaOperation -Action "skip-bridge-$Phase" -Target $Solution.id -Details "policy=$($decision.policy); source=$($decision.source)"
}

function Update-IgaAttributeSolutionState {
    param(
        [Parameter(Mandatory)]
        [object]$Solution,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Candidates
    )

    $state = Get-IgaSolutionState -SolutionId $Solution.id
    $now = Get-IgaUtcTimestamp
    $retirementGraceDays = [int]$script:IgaContext.foundation.retirementGraceDays

    $approvals = $null
    $priorEntries = @($state.entries) + @($state.staleEntries)
    $priorByValue = @{}
    $priorById = @{}
    foreach ($entry in $priorEntries) {
        if ($priorByValue.ContainsKey([string]$entry.value)) { throw 'Duplicate solution state value.' }
        $priorByValue[[string]$entry.value] = $entry
        $id = (Get-IgaObjectPropertyEntry -InputObject $entry -PropertyName 'objectId').value
        if ($id -is [string] -and $id) {
            if ($priorById.ContainsKey($id)) { throw 'Duplicate managed object ID in solution state.' }
            $priorById[$id] = $entry.value
        }
    }

    $activeEntries = New-Object System.Collections.Generic.List[object]
    $staleEntries = New-Object System.Collections.Generic.List[object]
    $currentValues = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($candidate in $Candidates) {
        $candidateId = (Get-IgaObjectPropertyEntry -InputObject $candidate -PropertyName 'objectId').value
        if ($candidateId -is [string] -and $candidateId -and $priorById.ContainsKey($candidateId) -and
            $priorById[$candidateId] -ne $candidate.value) {
            throw 'An active group cannot be retired under another value.'
        }
        [void]$currentValues.Add([string]$candidate.value)
        $priorEntry = $priorByValue[[string]$candidate.value]
        $activeEntries.Add([pscustomobject]@{
            value = $candidate.value
            memberCount = $candidate.memberCount
            displayName = $candidate.displayName
            mailNickname = $candidate.mailNickname
            objectId = $candidateId
            firstSeenAt = if ($null -ne $priorEntry) { $priorEntry.firstSeenAt } else { $now }
            lastSeenAt = $now
            staleSince = $null
            pendingApproval = $false
        }) | Out-Null
    }

    foreach ($priorEntry in $priorEntries) {
        if ($currentValues.Contains([string]$priorEntry.value)) {
            continue
        }

        $staleSince = if (-not [string]::IsNullOrWhiteSpace([string]$priorEntry.staleSince)) {
            [string]$priorEntry.staleSince
        }
        else {
            $now
        }

        $pendingApproval = $false
        try {
            $daysMissing = ((Get-Date).ToUniversalTime() - ([datetime]$staleSince).ToUniversalTime()).TotalDays
            $pendingApproval = $daysMissing -ge $retirementGraceDays
        }
        catch {
            $pendingApproval = $false
        }

        # A nickname is mutable. Never promote a nickname lookup to an ID,
        # including for legacy entries with no saved managed object ID.
        $savedId = (Get-IgaObjectPropertyEntry -InputObject $priorEntry -PropertyName 'objectId').value
        $parsedId = [guid]::Empty
        $objectId = ''
        if ($savedId -is [string] -and $savedId.Length -eq 36 -and
            [guid]::TryParseExact($savedId, 'D', [ref]$parsedId) -and $parsedId -ne [guid]::Empty -and
            -not (Get-IgaOptionalObjectPropertyValue -InputObject $priorEntry -PropertyName 'igaManagementExcluded')) {
            $objectId = $savedId
        }
        $approvalToken = ''
        $approval = $null
        $retirementStatus = 'stale'
        if ($pendingApproval) {
            $retirementStatus = 'ownership-unverified'
            if ($objectId -and $priorEntry.value -is [string] -and $priorEntry.mailNickname -is [string] -and
                (Test-IgaRetirementValueAllowed -Solution $Solution -Value $priorEntry.value)) {
                if ($null -eq $approvals) { $approvals = Get-IgaRetirementApprovals }
                $approval = $approvals[$objectId]
                $approvalToken = Get-IgaRetirementApprovalToken -SolutionId $Solution.id -Value $priorEntry.value -ObjectId $objectId -ReportId $script:IgaContext.report.reportId
                $retirementStatus = 'pending-approval'
            }
        }
        $staleEntry = [pscustomobject]@{
            value = $priorEntry.value
            memberCount = $priorEntry.memberCount
            displayName = $priorEntry.displayName
            mailNickname = $priorEntry.mailNickname
            objectId = $objectId
            firstSeenAt = $priorEntry.firstSeenAt
            lastSeenAt = $priorEntry.lastSeenAt
            staleSince = $staleSince
            pendingApproval = $pendingApproval
            approvalToken = $approvalToken
            retirementStatus = $retirementStatus
        }

        if ($null -ne $approval) {
            $issued = $approval.candidate
            if ($state.solutionId -isnot [string] -or -not $state.solutionId.Equals($Solution.id, [StringComparison]::Ordinal) -or
                -not $issued.solutionId.Equals($Solution.id, [StringComparison]::Ordinal) -or
                -not $issued.value.Equals($staleEntry.value, [StringComparison]::Ordinal) -or
                -not $issued.objectId.Equals($objectId, [StringComparison]::OrdinalIgnoreCase) -or
                @($state.retirementHistory | Where-Object { $_.approvalToken -eq $issued.approvalToken }).Count -gt 0) {
                throw 'Retirement approval does not match the current stale entry or has already been consumed.'
            }
            $group = Get-IgaGroupByMailNickname -MailNickname $staleEntry.mailNickname -RequireUnique
            if (-not (Test-IgaRetirementTarget -Group $group -Solution $Solution -Entry $staleEntry)) {
                throw 'Retirement requires one matching, owned, non-excluded group.'
            }

            $action = $approval.action
            $decision = [pscustomobject]@{
                solutionId = $Solution.id
                value = $staleEntry.value
                objectId = $objectId
                approvalToken = $issued.approvalToken
                action = $action
            }
            $beforeGate = [int](Get-IgaOptionalObjectPropertyValue -InputObject $script:IgaContext -PropertyName 'pendingMutationApprovals')
            Add-IgaOperation -Action "$action-retired-group" -Target $group.displayName -Details $issued.approvalToken
            if (-not (Test-IgaPlanOnly)) {
                # Checkpoint on the existing leased solution blob before dispatch.
                # A timeout, crash or failed final save must leave a durable hold.
                try {
                    $state | Add-Member -NotePropertyName retirementInFlight -NotePropertyValue $decision
                    Write-IgaPersistedJson -ContainerName $script:IgaContext.foundation.stateContainerName -BlobName "solutions/$($Solution.id).json" -Value $state -ErrorAction Stop
                    if ($action -ceq 'delete') {
                        Invoke-IgaGraphRequest -Method DELETE -Uri "/v1.0/groups/$objectId" -NoRetry -ErrorAction Stop | Out-Null
                    }
                    else {
                        Invoke-IgaGraphRequest -Method PATCH -Uri "/beta/groups/$objectId" -NoRetry -ErrorAction Stop -Body @{
                            membershipRuleProcessingState = 'Paused'
                            description = New-IgaManagedDescription -BaseDescription "Tombstoned retired group: $($staleEntry.value)" -SolutionId $Solution.id -Value $staleEntry.value -ObjectType 'group'
                        } | Out-Null
                    }
                }
                catch {
                    # Do not leave an unused mutation allowance on checkpoint failure.
                    $script:IgaContext.pendingMutationApprovals = $beforeGate
                    if ($_.Exception.Data['IgaGraphInvalid'] -or $_.Exception.Data['IgaLeaseLost']) { throw }
                    throw 'Retirement was not confirmed. Review the stored intent and exact object before further action.'
                }
                $state.PSObject.Properties.Remove('retirementInFlight')
                $state.retirementHistory = @($state.retirementHistory) + @([pscustomobject]@{
                    approvalToken = $issued.approvalToken
                    objectId = $objectId
                    action = $action
                    value = $staleEntry.value
                    completedAt = Get-IgaUtcTimestamp
                })
            }
            $script:IgaContext.report.lifecycle.approvedActions.Add($decision) | Out-Null
            if (-not (Test-IgaPlanOnly)) { continue }
        }

        $staleEntries.Add($staleEntry) | Out-Null
        Add-IgaLifecycleEntry -SolutionId $Solution.id -Value $staleEntry.value -DisplayName $staleEntry.displayName -StaleSince $staleEntry.staleSince -PendingApproval:$pendingApproval -ApprovalToken $approvalToken -RetirementStatus $retirementStatus -ObjectId $objectId
    }

    $state.entries = $activeEntries.ToArray()
    $state.staleEntries = $staleEntries.ToArray()

    if (-not (Test-IgaPlanOnly)) {
        Save-IgaSolutionState -SolutionId $Solution.id -State $state
    }
}

function Get-IgaBridgeExtensionAttributeName {
    param(
        [Parameter(Mandatory)]
        [int]$Index
    )

    if ($Index -lt 1 -or $Index -gt 15) {
        throw "bridgeExtensionAttributeIndex must be between 1 and 15. Received: $Index"
    }

    "extensionAttribute$Index"
}

function Initialize-IgaDeviceCache {
    if ($null -ne $script:IgaContext.deviceCache) {
        return
    }

    $script:IgaContext.deviceCache = @{}
    foreach ($device in @(Get-IgaGraphCollection -Uri '/v1.0/devices?$select=id,deviceId,displayName,extensionAttributes&$top=999')) {
        if (-not [string]::IsNullOrWhiteSpace([string]$device.deviceId)) {
            $script:IgaContext.deviceCache[[string]$device.deviceId] = $device
        }
    }
}

function Get-IgaDeviceByDeviceId {
    param(
        [Parameter(Mandatory)]
        [string]$DeviceId
    )

    Initialize-IgaDeviceCache

    if ($script:IgaContext.deviceCache.ContainsKey($DeviceId)) {
        return $script:IgaContext.deviceCache[$DeviceId]
    }

    $null
}

function Set-IgaDeviceExtensionAttributeValue {
    param(
        [Parameter(Mandatory)]
        [object]$Device,

        [Parameter(Mandatory)]
        [int]$Index,

        [AllowNull()]
        [string]$Value
    )

    if ($null -eq $Device) {
        return
    }

    $attributeName = Get-IgaBridgeExtensionAttributeName -Index $Index
    $currentValue = $null
    if ($null -ne $Device.extensionAttributes) {
        $currentValue = Get-IgaPropertyValueByPath -InputObject $Device -Path "extensionAttributes.$attributeName"
    }

    if (($null -eq $currentValue -and [string]::IsNullOrWhiteSpace($Value)) -or [string]$currentValue -eq [string]$Value) {
        return
    }

    Add-IgaOperation -Action 'set-device-extension-attribute' -Target $Device.displayName -Details "$attributeName=$Value"
    if (-not (Test-IgaPlanOnly)) {
        Invoke-IgaGraphRequest -Method PATCH -Uri "/v1.0/devices/$($Device.id)" -Body @{
            extensionAttributes = @{
                $attributeName = $Value
            }
        } | Out-Null
    }
}

function Sync-IgaBridgeDeviceAssignments {
    param(
        [Parameter(Mandatory)]
        [object]$Solution
    )

    $bridgeExtensionAttributeIndex = [int](Get-IgaOptionalObjectPropertyValue -InputObject $Solution -PropertyName 'bridgeExtensionAttributeIndex')
    $targetObjectKeyPath = [string](Get-IgaOptionalObjectPropertyValue -InputObject $Solution -PropertyName 'targetObjectKeyPath')
    if ([string]::IsNullOrWhiteSpace($targetObjectKeyPath)) {
        throw "Bridge solution '$($Solution.id)' must define targetObjectKeyPath."
    }

    $state = Get-IgaSolutionState -SolutionId $Solution.id
    $discoveryUri = Get-IgaAttributeSolutionDiscoveryUri -Solution $Solution
    $records = @(Get-IgaGraphCollection -Uri $discoveryUri)
    $discoveryResult = Resolve-IgaAttributeCandidates -Solution $Solution -Objects $records
    foreach ($suppressedValue in @($discoveryResult.suppressedValues)) {
        Add-IgaSuppressedValue -SolutionId $Solution.id -Value $suppressedValue.value -Reason $suppressedValue.reason -MemberCount $suppressedValue.memberCount
    }

    $currentAssignments = New-Object System.Collections.Generic.List[object]
    $currentKeySet = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($record in $records) {
        $targetObjectKey = Normalize-IgaAttributeValue -Value (Get-IgaPropertyValueByPath -InputObject $record -Path $targetObjectKeyPath)
        if ([string]::IsNullOrWhiteSpace($targetObjectKey)) {
            continue
        }

        $rawValue = Get-IgaPropertyValueByPath -InputObject $record -Path (Get-IgaAttributeSolutionValuePath -Solution $Solution)
        $normalizedValue = Normalize-IgaAttributeValue -Value $rawValue
        $device = Get-IgaDeviceByDeviceId -DeviceId $targetObjectKey
        if ($null -eq $device) {
            Add-IgaWarning -Code 'bridge-device-missing' -Target $targetObjectKey -Message "No Entra device object was found for bridge solution '$($Solution.id)'."
            continue
        }

        [void]$currentKeySet.Add($targetObjectKey)
        $currentAssignments.Add([pscustomobject]@{
            targetObjectKey = $targetObjectKey
            targetObjectId = $device.id
            targetDisplayName = $device.displayName
            value = $normalizedValue
        }) | Out-Null

        Set-IgaDeviceExtensionAttributeValue -Device $device -Index $bridgeExtensionAttributeIndex -Value $normalizedValue
    }

    foreach ($priorAssignment in @($state.bridgeAssignments)) {
        if ($currentKeySet.Contains([string]$priorAssignment.targetObjectKey)) {
            continue
        }

        $device = if (-not [string]::IsNullOrWhiteSpace([string]$priorAssignment.targetObjectKey)) {
            Get-IgaDeviceByDeviceId -DeviceId $priorAssignment.targetObjectKey
        }
        else {
            $null
        }

        if ($null -ne $device) {
            Set-IgaDeviceExtensionAttributeValue -Device $device -Index $bridgeExtensionAttributeIndex -Value $null
        }
    }

    $state.bridgeAssignments = $currentAssignments.ToArray()
    if (-not (Test-IgaPlanOnly)) {
        Save-IgaSolutionState -SolutionId $Solution.id -State $state
    }
}

function Invoke-IgaAttributeGroupSolution {
    param(
        [Parameter(Mandatory)]
        [object]$Foundation,

        [Parameter(Mandatory)]
        [AllowNull()]
        [object]$Catalog,

        [Parameter(Mandatory)]
        [object]$Solution
    )

    $objectType = Get-IgaAttributeSolutionObjectType -Solution $Solution
    $ruleProperty = Get-IgaAttributeSolutionRuleProperty -Solution $Solution
    $ruleObject = if ($objectType -eq 'device') { 'device' } else { 'user' }

    if ($objectType -eq 'device' -and [bool]$Solution.enableAccessPackageSync) {
        throw "Solution '$($Solution.id)' cannot enable access package sync for device-based dynamic groups."
    }

    if (Test-IgaExecutionMode -Modes @('maintenance')) {
        Add-IgaOperation -Action 'skip-discovery-in-maintenance' -Target $Solution.id -Details 'Native dynamic attribute groups are only evaluated during discovery or full reconcile runs.'
        return
    }

    Get-IgaSolutionState -SolutionId $Solution.id -PreflightOnly
    $discoveryResult = Resolve-IgaAttributeCandidates -Solution $Solution
    foreach ($suppressedValue in @($discoveryResult.suppressedValues)) {
        Add-IgaSuppressedValue -SolutionId $Solution.id -Value $suppressedValue.value -Reason $suppressedValue.reason -MemberCount $suppressedValue.memberCount
    }

    $attributeCandidates = @($discoveryResult.candidates)
    if ($attributeCandidates.Count -eq 0) {
        Add-IgaOperation -Action 'noop-attribute-discovery' -Target $Solution.id -Details 'No eligible attribute values were discovered.'
        Update-IgaAttributeSolutionState -Solution $Solution -Candidates @()
        return
    }

    $managedEntries = New-Object System.Collections.Generic.List[object]
    foreach ($candidate in $attributeCandidates) {
        $attributeValue = $candidate.value
        $valueSlug = ConvertTo-IgaSlug -Value $attributeValue -MaxLength 32
        $displayName = "$($Foundation.namePrefix)-$($Solution.nameSegment)-$valueSlug"
        $legacyMailNickname = ConvertTo-IgaSlug -Value $displayName -MaxLength 64
        $mailNickname = ConvertTo-IgaStableMailNickname -ReadableValue $displayName -StableKey "$($Solution.id)|$attributeValue" -MaxLength 64
        $legacyGroup = Get-IgaGroupByMailNickname -MailNickname $legacyMailNickname
        if ($null -ne $legacyGroup -and (Test-IgaManagedGroupOwnership -Group $legacyGroup -SolutionId $Solution.id)) {
            $mailNickname = $legacyMailNickname
        }
        $description = "$($Solution.descriptionPrefix): $attributeValue"
        $escapedAttributeValue = ConvertTo-IgaDynamicRuleLiteral -Value $attributeValue
        $membershipRule = "($ruleObject.$ruleProperty -eq `"$escapedAttributeValue`")"

        $group = Ensure-IgaGroup -DisplayName $displayName -MailNickname $mailNickname -Description $description -DynamicMembership:$true -MembershipRule $membershipRule -SolutionId $Solution.id -ManagedValue $attributeValue -ManagedObjectType $objectType
        $excludedProperty = $group.PSObject.Properties['igaManagementExcluded']
        $excluded = $null -ne $excludedProperty -and [bool]$excludedProperty.Value
        $managedEntries.Add([pscustomobject]@{
            value = $attributeValue
            memberCount = $candidate.memberCount
            displayName = $displayName
            mailNickname = $mailNickname
            objectId = if (-not $excluded -and $group.id -is [string]) { $group.id }
        }) | Out-Null

        if ($excluded) {
            continue
        }

        if (-not [bool]$Solution.enableAccessPackageSync) {
            continue
        }

        $resource = Ensure-IgaCatalogGroupResource -Catalog $Catalog -Group $group
        $accessPackage = Ensure-IgaAccessPackage -Catalog $Catalog -UniqueName $mailNickname -DisplayName $displayName -Description "Resources for $displayName." -IsHidden:$true
        Ensure-IgaAccessPackageRoleScope -AccessPackage $accessPackage -CatalogResource $resource -Group $group | Out-Null
        Ensure-IgaConfiguredAccessPackagePolicies -Foundation $Foundation -Solution $Solution -AccessPackage $accessPackage
        $policy = Ensure-IgaAutomationPolicy -AccessPackage $accessPackage
        Sync-IgaAccessPackageAssignments -AccessPackage $accessPackage -Policy $policy -Group $group
    }

    Update-IgaAttributeSolutionState -Solution $Solution -Candidates $managedEntries.ToArray()
}

function Invoke-IgaBridgeAttributeGroupSolution {
    param(
        [Parameter(Mandatory)]
        [object]$Foundation,

        [Parameter(Mandatory)]
        [AllowNull()]
        [object]$Catalog,

        [Parameter(Mandatory)]
        [object]$Solution
    )

    if (Test-IgaExecutionMode -Modes @('discovery', 'reconcile')) {
        try {
            Invoke-IgaAttributeGroupSolution -Foundation $Foundation -Catalog $Catalog -Solution $Solution
        }
        catch {
            if (-not (Test-IgaSkippableBridgeSourceException -Exception $_.Exception)) {
                throw
            }

            Invoke-IgaBridgeFailurePolicy -Solution $Solution -Phase 'discovery' -Exception $_.Exception
        }
    }

    if (Test-IgaExecutionMode -Modes @('maintenance', 'reconcile')) {
        try {
            Sync-IgaBridgeDeviceAssignments -Solution $Solution
        }
        catch {
            if (-not (Test-IgaSkippableBridgeSourceException -Exception $_.Exception)) {
                throw
            }

            Invoke-IgaBridgeFailurePolicy -Solution $Solution -Phase 'maintenance' -Exception $_.Exception
        }
    }
}

function Get-IgaServicePrincipalByAppId {
    param(
        [Parameter(Mandatory)]
        [string]$AppId,

        [bool]$AllowCreation = $false
    )

    $escapedAppId = ConvertTo-IgaODataLiteral -Value $AppId
    $matches = @(Get-IgaGraphCollection -Uri "/v1.0/servicePrincipals?`$filter=appId eq '$escapedAppId'&`$select=id,appId,displayName,appRoleAssignmentRequired,appRoles")
    if ($matches.Count -gt 1) {
        throw "Multiple service principals have the exact appId '$AppId'; refusing an ambiguous match."
    }

    $matches | Select-Object -First 1
}

function Ensure-IgaServicePrincipal {
    param(
        [Parameter(Mandatory)]
        [string]$AppId,

        [bool]$AllowCreation = $false
    )

    $servicePrincipal = Get-IgaServicePrincipalByAppId -AppId $AppId
    if ($null -eq $servicePrincipal) {
        if (-not $AllowCreation) {
            throw "No service principal with exact appId '$AppId' exists in the tenant; automatic creation is disabled for this solution."
        }

        Add-IgaOperation -Action 'create-service-principal' -Target $AppId
        if (Test-IgaPlanOnly) {
            return [pscustomobject]@{
                id = Get-IgaPlaceholderId -Prefix 'plan-sp' -Value $AppId
                appId = $AppId
                displayName = $AppId
                appRoleAssignmentRequired = $true
                appRoles = @()
            }
        }

        Invoke-IgaGraphRequest -Method POST -Uri '/v1.0/servicePrincipals' -Body @{
            appId = $AppId
        } | Out-Null

        $servicePrincipal = Get-IgaServicePrincipalByAppId -AppId $AppId
    }

    if (-not [bool]$servicePrincipal.appRoleAssignmentRequired) {
        Add-IgaOperation -Action 'require-app-assignment' -Target $servicePrincipal.displayName
        if (-not (Test-IgaPlanOnly)) {
            Invoke-IgaGraphRequest -Method PATCH -Uri "/v1.0/servicePrincipals/$($servicePrincipal.id)" -Body @{
                appRoleAssignmentRequired = $true
            } | Out-Null
            $servicePrincipal = Get-IgaServicePrincipalByAppId -AppId $AppId
        }
    }
    else {
        Add-IgaOperation -Action 'noop-app-assignment-required' -Target $servicePrincipal.displayName
    }

    $servicePrincipal
}

function Get-IgaPimGroupConfig {
            param(
                [Parameter(Mandatory)][object]$Foundation,
                [Parameter(Mandatory)][object]$Solution
            )

            $matches = @($Foundation.pimGroupConfigs | Where-Object { [string]$_.solutionId -eq [string]$Solution.id })
            if ($matches.Count -gt 1) {
                throw "Multiple PIM group configurations target solution '$($Solution.id)'."
            }

            $matches | Select-Object -First 1
        }

        function Get-IgaPimGroupSettings {
            param(
                [Parameter(Mandatory)][object]$Config
            )

            $principalObjectIds = @(ConvertTo-IgaStringArray -Value $Config.principalObjectIds)
            if ($principalObjectIds.Count -eq 0) {
                throw 'PIM group configuration requires explicit principalObjectIds.'
            }

            foreach ($principalObjectId in $principalObjectIds) {
                if (-not (Test-IgaDirectoryObjectId -Value $principalObjectId)) {
                    throw "PIM principalObjectId '$principalObjectId' is not a valid Entra object ID."
                }
            }

            $accessId = if ([string]$Config.accessId -eq 'owner') { 'owner' } else { 'member' }
            $eligibilityDurationDays = if ($null -ne $Config.PSObject.Properties['eligibilityDurationDays']) { [int]$Config.eligibilityDurationDays } else { 30 }
            $activationDurationHours = if ($null -ne $Config.PSObject.Properties['activationDurationHours']) { [int]$Config.activationDurationHours } else { 1 }
            if ($eligibilityDurationDays -lt 1) { throw 'PIM eligibilityDurationDays must be at least 1.' }
            if ($activationDurationHours -lt 1 -or $activationDurationHours -gt 24) { throw 'PIM activationDurationHours must be between 1 and 24.' }

            $requireApproval = $null -ne $Config.PSObject.Properties['requireApproval'] -and [bool]$Config.requireApproval
            $approverObjectIds = @(ConvertTo-IgaStringArray -Value $Config.approverObjectIds)
            if ($requireApproval -and $approverObjectIds.Count -eq 0) {
                throw 'PIM group approval requires explicit approverObjectIds.'
            }

            foreach ($approverObjectId in $approverObjectIds) {
                if (-not (Test-IgaDirectoryObjectId -Value $approverObjectId)) {
                    throw "PIM approverObjectId '$approverObjectId' is not a valid Entra object ID."
                }
            }

            [pscustomobject]@{
                principalObjectIds = $principalObjectIds
                accessId = $accessId
                eligibilityDurationDays = $eligibilityDurationDays
                activationDurationHours = $activationDurationHours
                requireMfa = $null -ne $Config.PSObject.Properties['requireMfa'] -and [bool]$Config.requireMfa
                authenticationContextId = [string]$Config.authenticationContextId
                requireJustification = $null -eq $Config.PSObject.Properties['requireJustification'] -or [bool]$Config.requireJustification
                requireApproval = $requireApproval
                approverObjectIds = $approverObjectIds
            }
        }

        function Get-IgaPimCapabilityStatus {
            param(
                [Parameter(Mandatory)][System.Exception]$Exception
            )

            $message = $Exception.Message
            if ($message -match '(?i)403|forbidden|authorization|permission|insufficient privileges') { return 'unauthorized' }
            if ($message -match '(?i)402|license|licensing|premium|P1|P2') { return 'license-unavailable' }
            if ($message -match '(?i)404|not found|unsupported|not available') { return 'api-unavailable' }
            'failed'
        }

        function Ensure-IgaPimGroupPolicy {
            param(
                [Parameter(Mandatory)][object]$Group,
                [Parameter(Mandatory)][object]$Settings
            )

            if ($Group.id -like 'plan-*') {
                Add-IgaOperation -Action 'configure-pim-group-policy' -Target $Group.displayName -Details $Settings.accessId
                return
            }

            $assignments = @(Get-IgaGraphCollection -Uri "/v1.0/policies/roleManagementPolicyAssignments?`$filter=scopeId eq '$($Group.id)' and scopeType eq 'Group'&`$expand=policy(`$expand=rules)")
            $assignment = $assignments | Where-Object { [string]$_.roleDefinitionId -eq [string]$Settings.accessId } | Select-Object -First 1
            if ($null -eq $assignment -or $null -eq $assignment.policy) {
                throw "PIM for Groups did not return a role management policy for '$($Group.displayName)' access '$($Settings.accessId)'."
            }

            $policyId = $assignment.policy.id
            $rules = @($assignment.policy.rules)
            $ruleBodies = @(
                @{
                    id = 'Expiration_EndUser_Assignment'
                    body = @{
                        '@odata.type' = '#microsoft.graph.unifiedRoleManagementPolicyExpirationRule'
                        id = 'Expiration_EndUser_Assignment'
                        isExpirationRequired = $true
                        maximumDuration = "PT$($Settings.activationDurationHours)H"
                        target = @{ '@odata.type' = 'microsoft.graph.unifiedRoleManagementPolicyRuleTarget'; caller = 'EndUser'; operations = @('All'); level = 'Assignment'; inheritableSettings = @(); enforcedSettings = @() }
                    }
                },
                @{
                    id = 'Enablement_EndUser_Assignment'
                    body = @{
                        '@odata.type' = '#microsoft.graph.unifiedRoleManagementPolicyEnablementRule'
                        id = 'Enablement_EndUser_Assignment'
                        enabledRules = @(
                            if ($Settings.requireJustification) { 'Justification' }
                            if ($Settings.requireMfa) { 'MultiFactorAuthentication' }
                        )
                        target = @{ '@odata.type' = 'microsoft.graph.unifiedRoleManagementPolicyRuleTarget'; caller = 'EndUser'; operations = @('All'); level = 'Assignment'; inheritableSettings = @(); enforcedSettings = @() }
                    }
                },
                @{
                    id = 'AuthenticationContext_EndUser_Assignment'
                    body = @{
                        '@odata.type' = '#microsoft.graph.unifiedRoleManagementPolicyAuthenticationContextRule'
                        id = 'AuthenticationContext_EndUser_Assignment'
                        isEnabled = -not [string]::IsNullOrWhiteSpace($Settings.authenticationContextId)
                        claimValue = $Settings.authenticationContextId
                        target = @{ '@odata.type' = 'microsoft.graph.unifiedRoleManagementPolicyRuleTarget'; caller = 'EndUser'; operations = @('All'); level = 'Assignment'; inheritableSettings = @(); enforcedSettings = @() }
                    }
                },
                @{
                    id = 'Approval_EndUser_Assignment'
                    body = @{
                        '@odata.type' = '#microsoft.graph.unifiedRoleManagementPolicyApprovalRule'
                        id = 'Approval_EndUser_Assignment'
                        setting = @{
                            isApprovalRequired = $Settings.requireApproval
                            isApprovalRequiredForExtension = $false
                            isRequestorJustificationRequired = $Settings.requireJustification
                            approvalMode = if ($Settings.requireApproval) { 'SingleStage' } else { 'NoApproval' }
                            approvalStages = if ($Settings.requireApproval) { @(@{ approvalStageTimeOutInDays = 1; escalationApprovers = @(); escalationTimeInMinutes = 0; isApproverJustificationRequired = $true; isEscalationEnabled = $false; primaryApprovers = @($Settings.approverObjectIds | ForEach-Object { @{ '@odata.type' = '#microsoft.graph.singleUser'; id = $_; isBackup = $false; description = '' } }) }) } else { @() }
                        }
                        target = @{ '@odata.type' = 'microsoft.graph.unifiedRoleManagementPolicyRuleTarget'; caller = 'EndUser'; operations = @('All'); level = 'Assignment'; inheritableSettings = @(); enforcedSettings = @() }
                    }
                }
            )

            foreach ($ruleBody in $ruleBodies) {
                if ($null -eq ($rules | Where-Object { $_.id -eq $ruleBody.id } | Select-Object -First 1)) {
                    throw "PIM policy rule '$($ruleBody.id)' was not returned for '$($Group.displayName)'."
                }
                Add-IgaOperation -Action 'update-pim-group-policy-rule' -Target $Group.displayName -Details $ruleBody.id
                if (-not (Test-IgaPlanOnly)) {
                    Invoke-IgaGraphRequest -Method PATCH -Uri "/v1.0/policies/roleManagementPolicies/$policyId/rules/$($ruleBody.id)" -Body $ruleBody.body | Out-Null
                }
            }
        }

        function Ensure-IgaPimGroupEligibility {
            param(
                [Parameter(Mandatory)][object]$Group,
                [Parameter(Mandatory)][object]$Settings
            )

            if ($Group.id -like 'plan-*') {
                foreach ($principalObjectId in $Settings.principalObjectIds) {
                    Add-IgaOperation -Action 'create-pim-group-eligibility' -Target $Group.displayName -Details "$($Settings.accessId):$principalObjectId"
                }
                return
            }

            $existing = @(Get-IgaGraphCollection -Uri "/v1.0/identityGovernance/privilegedAccess/group/eligibilitySchedules?`$filter=groupId eq '$($Group.id)'&`$select=principalId,accessId,status")
            foreach ($principalObjectId in $Settings.principalObjectIds) {
                $match = $existing | Where-Object { $_.principalId -eq $principalObjectId -and $_.accessId -eq $Settings.accessId } | Select-Object -First 1
                if ($null -ne $match) {
                    Add-IgaOperation -Action 'noop-pim-group-eligibility' -Target $Group.displayName -Details "$($Settings.accessId):$principalObjectId"
                    continue
                }

                Add-IgaOperation -Action 'create-pim-group-eligibility' -Target $Group.displayName -Details "$($Settings.accessId):$principalObjectId"
                if (-not (Test-IgaPlanOnly)) {
                    Invoke-IgaGraphRequest -Method POST -Uri '/v1.0/identityGovernance/privilegedAccess/group/eligibilityScheduleRequests' -Body @{
                        accessId = $Settings.accessId
                        principalId = $principalObjectId
                        groupId = $Group.id
                        action = 'adminAssign'
                        justification = 'Managed by azd-entra-iga explicit PIM group configuration.'
                        scheduleInfo = @{
                            startDateTime = Get-IgaUtcTimestamp
                            expiration = @{ type = 'afterDuration'; duration = "P$($Settings.eligibilityDurationDays)D" }
                        }
                    } | Out-Null
                }
            }
        }

        function Invoke-IgaPimGroupReconciliation {
            param(
                [Parameter(Mandatory)][object]$Foundation,
                [Parameter(Mandatory)][object]$Solution,
                [Parameter(Mandatory)][object]$Group
            )

            $config = Get-IgaPimGroupConfig -Foundation $Foundation -Solution $Solution
            if ($null -eq $config) { return }

            try {
                $settings = Get-IgaPimGroupSettings -Config $config
                Ensure-IgaPimGroupPolicy -Group $Group -Settings $settings
                Ensure-IgaPimGroupEligibility -Group $Group -Settings $settings
                Add-IgaCapabilityResult -Capability 'pim-for-groups' -Status 'configured' -Target $Solution.id -Message "Eligible $($settings.accessId) access is configured for $($settings.principalObjectIds.Count) explicit principal(s)."
            }
            catch {
                if ($_.Exception.Data['IgaGraphInvalid'] -or $_.Exception.Data['IgaLeaseLost']) { throw }
                $status = Get-IgaPimCapabilityStatus -Exception $_.Exception
                Add-IgaCapabilityResult -Capability 'pim-for-groups' -Status $status -Target $Solution.id -Message $_.Exception.Message
                Add-IgaWarning -Code "pim-for-groups-$status" -Target $Solution.id -Message $_.Exception.Message
            }
        }

function Get-IgaPreferredAppRoleId {
    param(
        [Parameter(Mandatory)]
        [object]$ServicePrincipal
    )

    $role = @($ServicePrincipal.appRoles) | Where-Object {
        $_.isEnabled -and $_.allowedMemberTypes -contains 'User'
    } | Select-Object -First 1

    if ($null -ne $role) {
        return $role.id
    }

    '00000000-0000-0000-0000-000000000000'
}

function Ensure-IgaGroupAppRoleAssignment {
    param(
        [Parameter(Mandatory)]
        [object]$ServicePrincipal,

        [Parameter(Mandatory)]
        [object]$Group
    )

    if ($ServicePrincipal.id -like 'plan-*' -or $Group.id -like 'plan-*') {
        Add-IgaOperation -Action 'create-app-role-assignment' -Target $Group.displayName -Details $ServicePrincipal.appId
        return
    }

    $existingAssignment = Get-IgaGraphCollection -Uri "/v1.0/servicePrincipals/$($ServicePrincipal.id)/appRoleAssignedTo?`$select=id,principalId,appRoleId&`$top=999" |
        Where-Object { $_.principalId -eq $Group.id } |
        Select-Object -First 1

    if ($null -ne $existingAssignment) {
        Add-IgaOperation -Action 'noop-app-role-assignment' -Target $Group.displayName -Details $ServicePrincipal.appId
        return
    }

    $appRoleId = Get-IgaPreferredAppRoleId -ServicePrincipal $ServicePrincipal
    Add-IgaOperation -Action 'create-app-role-assignment' -Target $Group.displayName -Details $ServicePrincipal.appId
    if (-not (Test-IgaPlanOnly)) {
        Invoke-IgaGraphRequest -Method POST -Uri "/v1.0/servicePrincipals/$($ServicePrincipal.id)/appRoleAssignedTo" -Body @{
            appRoleId = $appRoleId
            resourceId = $ServicePrincipal.id
            principalId = $Group.id
        } | Out-Null
    }
}

function Invoke-IgaSecureAppSolution {
    param(
        [Parameter(Mandatory)]
        [object]$Foundation,

        [Parameter(Mandatory)]
        [object]$Catalog,

        [Parameter(Mandatory)]
        [object]$Solution
    )

    $displayName = "$($Foundation.namePrefix)-$($Solution.groupNameSegment)"
    $mailNickname = ConvertTo-IgaSlug -Value $displayName -MaxLength 64
    $group = Ensure-IgaGroup -DisplayName $displayName -MailNickname $mailNickname -Description $Solution.groupDescription -SolutionId $Solution.id -ManagedValue $Solution.appId -ManagedObjectType 'group'
    $excludedProperty = $group.PSObject.Properties['igaManagementExcluded']
    if ($null -ne $excludedProperty -and [bool]$excludedProperty.Value) {
        return
    }

    Ensure-IgaGroupMembers -Group $group -MemberObjectIds $Foundation.resolvedSecureAppBootstrapMemberObjectIds

    $allowCreationProperty = $Solution.PSObject.Properties['allowServicePrincipalCreation']
    $allowCreation = $null -ne $allowCreationProperty -and [bool]$allowCreationProperty.Value
    $servicePrincipal = Ensure-IgaServicePrincipal -AppId $Solution.appId -AllowCreation:$allowCreation
    Ensure-IgaGroupAppRoleAssignment -ServicePrincipal $servicePrincipal -Group $group
    if ($null -ne $Foundation.emergencyGroup) {
        Ensure-IgaGroupAppRoleAssignment -ServicePrincipal $servicePrincipal -Group $Foundation.emergencyGroup
    }

    $resource = Ensure-IgaCatalogGroupResource -Catalog $Catalog -Group $group
    $accessPackage = Ensure-IgaAccessPackage -Catalog $Catalog -UniqueName $mailNickname -DisplayName $Solution.accessPackage.displayName -Description $Solution.accessPackage.description -IsHidden:$false
    Ensure-IgaAccessPackageRoleScope -AccessPackage $accessPackage -CatalogResource $resource -Group $group | Out-Null
    Ensure-IgaConfiguredAccessPackagePolicies -Foundation $Foundation -Solution $Solution -AccessPackage $accessPackage
    Invoke-IgaPimGroupReconciliation -Foundation $Foundation -Solution $Solution -Group $group

    if (-not $Foundation.secureAppPoliciesEnabledByDefault) {
        Add-IgaOperation -Action 'skip-default-policies' -Target $Solution.accessPackage.displayName -Details 'Starter secure app packages intentionally omit user-facing request policies.'
    }
}

function Invoke-IgaReconciliation {
    [CmdletBinding()]
    param(
        [bool]$PlanOnly = $false,

        [string[]]$RequestedSolutionIds = @(),

        [ValidateSet('reconcile', 'discovery', 'maintenance')]
        [string]$ExecutionMode = 'reconcile'
    )

    $foundation = Get-IgaFoundationConfig
    $solutions = Get-IgaSelectedSolutions -Foundation $foundation -RequestedSolutionIds $RequestedSolutionIds
    $permissionFeatures = Get-IgaSelectionPermissionFeatures -Solutions $solutions
    $script:IgaContext = @{
        planOnly = $PlanOnly
        foundation = $foundation
        executionMode = $ExecutionMode
        report = New-IgaReport -PlanOnly $PlanOnly -Foundation $foundation -Solutions $solutions -ExecutionMode $ExecutionMode
    }

    $retirementHeld = $false
    $reconciliationLock = $null
    try {
        $reconciliationLock = Enter-IgaReconciliationLock
        $script:IgaReconciliationLock = $reconciliationLock
        if ($null -eq $reconciliationLock) {
            $script:IgaContext.report.status = 'skipped-concurrent-run'
            Add-IgaWarning -Code 'reconciliation-lock-held' -Message 'Another reconciliation run is already active. This run was skipped.'
            Complete-IgaReportHealth -Report $script:IgaContext.report
            Write-IgaHealthTelemetry -Report $script:IgaContext.report
            Save-IgaLockObservation -Report $script:IgaContext.report
            return $script:IgaContext.report
        }

        # Shared bootstrap and catalog reconciliation can mutate before a driver runs.
        Assert-IgaReconciliationLock -RequireLock
        foreach ($solution in $solutions) {
            if ($solution.kind -in 'attribute-group', 'bridge-attribute-group') {
                Get-IgaSolutionState -SolutionId $solution.id -PreflightOnly
            }
        }

        $bootstrapReferences = @(Get-IgaOptionalObjectPropertyValue -InputObject $foundation -PropertyName 'secureAppBootstrapMemberObjectIds') + @(Get-IgaOptionalObjectPropertyValue -InputObject $foundation -PropertyName 'secureAppBootstrapIdentityReferences')
        $foundation | Add-Member -NotePropertyName resolvedSecureAppBootstrapMemberObjectIds -NotePropertyValue @(Resolve-IgaBootstrapUserReferences -References $bootstrapReferences) -Force

        if ([bool](Get-IgaOptionalObjectPropertyValue -InputObject $foundation -PropertyName 'emergencyGroupEnabled')) {
            $emergencyDisplayName = "$($foundation.namePrefix)-$($foundation.emergencyGroupNameSegment)"
            $emergencyGroup = Ensure-IgaGroup -DisplayName $emergencyDisplayName -MailNickname (ConvertTo-IgaSlug -Value $emergencyDisplayName -MaxLength 64) -Description 'Dedicated emergency/bootstrap access for restricted administrative tools.' -SolutionId 'secure-app-emergency-bootstrap' -ManagedValue 'shared' -ManagedObjectType 'group'
            $emergencyMemberIds = @(Resolve-IgaBootstrapUserReferences -References (Get-IgaOptionalObjectPropertyValue -InputObject $foundation -PropertyName 'emergencyBootstrapIdentityReferences'))
            Ensure-IgaGroupMembers -Group $emergencyGroup -MemberObjectIds $emergencyMemberIds
            $foundation | Add-Member -NotePropertyName emergencyGroup -NotePropertyValue $emergencyGroup -Force
        }

        $catalog = if ($permissionFeatures.catalog) { Ensure-IgaCatalog -DisplayName $foundation.catalogDisplayName } else { $null }

        foreach ($solution in $solutions) {
            Add-IgaOperation -Action 'begin-solution' -Target $solution.id -Details $solution.kind
            try {
                switch ($solution.kind) {
                    'attribute-group' {
                        Invoke-IgaAttributeGroupSolution -Foundation $foundation -Catalog $catalog -Solution $solution
                        break
                    }
                    'bridge-attribute-group' {
                        Invoke-IgaBridgeAttributeGroupSolution -Foundation $foundation -Catalog $catalog -Solution $solution
                        break
                    }
                    'secure-app-package' {
                        Invoke-IgaSecureAppSolution -Foundation $foundation -Catalog $catalog -Solution $solution
                        break
                    }
                    default {
                        throw "Unsupported solution kind '$($solution.kind)'."
                    }
                }
            }
            catch {
                if ($_.Exception.Data['IgaGraphInvalid'] -or $_.Exception.Data['IgaRetirementHeld'] -or $_.Exception.Data['IgaImpactBlocked'] -or $_.Exception.Data['IgaLeaseLost']) { throw }
                Add-IgaError -Code 'solution-reconciliation-failed' -Target $solution.id -Message $_.Exception.Message
                Write-Error 'solution_reconciliation_failed' -ErrorAction Continue
            }
        }

        $script:IgaContext.report.status = if ($script:IgaContext.report.impact.blocked) { 'blocked-impact' } elseif ($script:IgaContext.report.errors.Count -gt 0) { 'partial-failure' } else { 'succeeded' }
    }
    catch {
        $retirementHeld = [bool]$_.Exception.Data['IgaRetirementHeld']
        $impactBlocked = [bool]$_.Exception.Data['IgaImpactBlocked']
        $script:IgaContext.report.status = if ($impactBlocked) { 'blocked-impact' } else { 'failed' }
        Add-IgaError -Code $(if ($impactBlocked) { 'impact-gate-blocked' } else { 'reconciliation-failed' }) -Message $_.Exception.Message
        throw
    }
    finally {
        try {
            if ($null -ne $reconciliationLock) {
                Complete-IgaReportHealth -Report $script:IgaContext.report
                Write-IgaHealthTelemetry -Report $script:IgaContext.report
                try {
                    Assert-IgaReconciliationLock
                    if (-not $retirementHeld) { Save-IgaRunReport -Report $script:IgaContext.report }
                }
                catch {
                    if (-not $_.Exception.Data['IgaLeaseLost']) { throw }
                    $script:IgaContext.report.status = 'failed'
                    Add-IgaError -Code 'reconciliation-lease-lost' -Message 'Lease renewal was lost; the run stopped without replacing shared state or the latest report.'
                    Write-IgaHealthTelemetry -Report $script:IgaContext.report
                    if (-not $_.Exception.Data['IgaStorageInvalid']) { Save-IgaLockObservation -Report $script:IgaContext.report }
                }
            }
        }
        finally {
            Exit-IgaReconciliationLock -Lock $reconciliationLock
            $script:IgaReconciliationLock = $null
        }
    }

    $script:IgaContext.report
}

function Get-IgaLatestRunReport {
    [CmdletBinding()]
    param()

    $foundation = Get-IgaFoundationConfig
    $previousContext = $script:IgaContext
    try {
        # This path reads the already-produced restricted report through the same
        # storage identity and container used by reconciliation. It acquires no
        # lease and exposes no write or approval operation.
        $script:IgaContext = @{ foundation = $foundation }
        $latest = Read-IgaPersistedJson -ContainerName $foundation.reportsContainerName -BlobName 'latest.json'
        if ($null -eq $latest) { return $null }
        Assert-IgaPersistedRunReport -Report $latest -ExpectedPersistenceMode (Get-IgaPersistenceMode)
        $latestPath = [string](Get-IgaOptionalObjectPropertyValue -InputObject $latest -PropertyName 'persistedRunPath')
        $bound = Read-IgaPersistedJson -ContainerName $foundation.reportsContainerName -BlobName $latestPath
        if ($null -eq $bound) { throw 'The latest report references a missing bound run report.' }
        Assert-IgaPersistedRunReport -Report $bound -ExpectedPersistenceMode (Get-IgaPersistenceMode)
        if ([string](Get-IgaOptionalObjectPropertyValue -InputObject $bound -PropertyName 'reportId') -cne [string](Get-IgaOptionalObjectPropertyValue -InputObject $latest -PropertyName 'reportId') -or
            [string](Get-IgaOptionalObjectPropertyValue -InputObject $bound -PropertyName 'persistedRunPath') -cne $latestPath) {
            throw 'The latest report binding does not match its ID-bound historical run report.'
        }
        $bound
    }
    finally {
        $script:IgaContext = $previousContext
    }
}

function Assert-IgaPersistedRunReport {
    param(
        [Parameter(Mandatory)][object]$Report,
        [Parameter(Mandatory)][string]$ExpectedPersistenceMode
    )

    $reportId = [guid]::Empty
    $completedAt = [datetimeoffset]::MinValue
    $requiredCollections = @('solutions', 'operations', 'warnings', 'errors')
    if ([int](Get-IgaOptionalObjectPropertyValue -InputObject $Report -PropertyName 'reportSchemaVersion') -ne 1 -or
        -not [guid]::TryParseExact([string](Get-IgaOptionalObjectPropertyValue -InputObject $Report -PropertyName 'reportId'), 'D', [ref]$reportId) -or
        [string](Get-IgaOptionalObjectPropertyValue -InputObject $Report -PropertyName 'status') -notin @('succeeded', 'partial-failure', 'failed', 'skipped-concurrent-run', 'blocked-impact') -or
        [string](Get-IgaOptionalObjectPropertyValue -InputObject $Report -PropertyName 'executionMode') -notin @('reconcile', 'discovery', 'maintenance') -or
        [string](Get-IgaOptionalObjectPropertyValue -InputObject $Report -PropertyName 'persistenceMode') -cne $ExpectedPersistenceMode -or
        -not [datetimeoffset]::TryParse([string](Get-IgaOptionalObjectPropertyValue -InputObject $Report -PropertyName 'completedAt'), [ref]$completedAt) -or
        [string](Get-IgaOptionalObjectPropertyValue -InputObject $Report -PropertyName 'persistedRunPath') -cnotmatch '^runs/[0-9]{8}T[0-9]{9}Z-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.json$') {
        throw 'The persisted report failed its required provenance and terminal-shape contract.'
    }
    foreach ($name in $requiredCollections) {
        $propertyEntry = Get-IgaObjectPropertyEntry -InputObject $Report -PropertyName $name
        if (-not $propertyEntry.present -or $propertyEntry.ambiguous) {
            throw 'The persisted report failed its required provenance and terminal-shape contract.'
        }
    }
    $lifecycleEntry = Get-IgaObjectPropertyEntry -InputObject $Report -PropertyName 'lifecycle'
    $impactEntry = Get-IgaObjectPropertyEntry -InputObject $Report -PropertyName 'impact'
    if (-not $lifecycleEntry.present -or $lifecycleEntry.ambiguous -or -not $impactEntry.present -or $impactEntry.ambiguous) {
        throw 'The persisted report failed its required provenance and terminal-shape contract.'
    }
    $persistedRunPath = [string](Get-IgaOptionalObjectPropertyValue -InputObject $Report -PropertyName 'persistedRunPath')
    if (-not $persistedRunPath.EndsWith("-$($reportId.ToString('D')).json", [System.StringComparison]::Ordinal)) {
        throw 'The persisted report path is not bound to its report ID.'
    }
}

Export-ModuleMember -Function Invoke-IgaReconciliation, Get-IgaLatestRunReport, Get-IgaRuntimeStatus
