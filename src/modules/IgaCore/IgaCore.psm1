Set-StrictMode -Version Latest

$script:IgaContext = $null
$script:GraphConnected = $false
$script:IgaStorageToken = $null
$script:IgaStorageTokenExpiresAt = [datetime]::MinValue

function Read-IgaJsonFile {
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    Get-Content -Raw -Path $Path | ConvertFrom-Json -Depth 100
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

function Get-IgaOptionalObjectPropertyValue {
    param(
        [Parameter(Mandatory)]
        [object]$InputObject,

        [Parameter(Mandatory)]
        [string]$PropertyName
    )

    $property = $InputObject.PSObject.Properties[$PropertyName]
    if ($null -eq $property) {
        return $null
    }

    $property.Value
}

function Get-IgaPersistenceMode {
    if (-not [string]::IsNullOrWhiteSpace($env:AzureWebJobsStorage__blobServiceUri)) {
        return 'blob'
    }

    'filesystem'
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
        suppressedValues = New-Object System.Collections.Generic.List[object]
        lifecycle = [ordered]@{
            staleEntries = New-Object System.Collections.Generic.List[object]
            pendingApproval = New-Object System.Collections.Generic.List[object]
        }
        health = $null
    }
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
    $membershipChanges = @($operations | Where-Object { $membershipActions -contains [string]$_.action })
    $largestMembershipChange = 0
    if ($membershipChanges.Count -gt 0) {
        $largestMembershipChange = [int](($membershipChanges | Group-Object -Property target | Sort-Object -Property Count -Descending | Select-Object -First 1).Count)
    }

    $Report.completedAt = $completedAt
    $Report.durationMs = [math]::Max(0, [long]($completedAtValue - $startedAtValue).TotalMilliseconds)
    $Report.health = [ordered]@{
        schemaVersion = 1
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
        unresolvedBootstrapCount = @($warnings | Where-Object { $_.code -eq 'bootstrap-identity-unresolved' }).Count
        pendingRetirementCount = $pendingRetirements.Count
        membershipChangeCount = $membershipChanges.Count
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

    $script:IgaContext.report.operations.Add([pscustomobject]@{
        action = $Action
        target = $Target
        details = $Details
    }) | Out-Null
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

        [bool]$PendingApproval = $false
    )

    $entry = [pscustomobject]@{
        solutionId = $SolutionId
        value = $Value
        displayName = $DisplayName
        staleSince = $StaleSince
        pendingApproval = $PendingApproval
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

function Connect-IgaGraph {
    if ($script:GraphConnected) {
        return
    }

    $modulesRoot = Split-Path $PSScriptRoot -Parent
    $graphModuleRoot = Join-Path $modulesRoot 'Microsoft.Graph.Authentication'
    $graphModuleManifest = Get-ChildItem -Path $graphModuleRoot -Filter 'Microsoft.Graph.Authentication.psd1' -Recurse |
        Sort-Object FullName |
        Select-Object -First 1

    if ($null -eq $graphModuleManifest) {
        throw 'Unable to locate the vendored Microsoft.Graph.Authentication module.'
    }

    Import-Module $graphModuleManifest.FullName -Force

    if (-not [string]::IsNullOrWhiteSpace($env:IGA_MANAGED_IDENTITY_CLIENT_ID)) {
        Connect-MgGraph -Identity -ClientId $env:IGA_MANAGED_IDENTITY_CLIENT_ID -NoWelcome | Out-Null
    }
    else {
        Connect-MgGraph -Identity -NoWelcome | Out-Null
    }

    $script:GraphConnected = $true
}

function Invoke-IgaGraphRequest {
    param(
        [Parameter(Mandatory)]
        [string]$Method,

        [Parameter(Mandatory)]
        [string]$Uri,

        [AllowNull()]
        [object]$Body
    )

    Connect-IgaGraph
    $maxAttempts = 5

    for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
        try {
            if ($PSBoundParameters.ContainsKey('Body')) {
                return Invoke-MgGraphRequest -Method $Method -Uri $Uri -Body $Body -OutputType PSObject
            }

            return Invoke-MgGraphRequest -Method $Method -Uri $Uri -OutputType PSObject
        }
        catch {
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
            Start-Sleep -Seconds $retryDelaySeconds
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

function Get-IgaFoundationConfig {
    $configRoot = Get-IgaConfigRoot
    $foundationFile = Join-Path $configRoot 'foundation.json'
    $foundation = Read-IgaJsonFile -Path $foundationFile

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
        catalogDisplayName = $catalogDisplayName
        directSolutions = $directSolutions
        profileIds = $profileIds
        requiredGraphApplicationPermissions = @($foundation.requiredGraphApplicationPermissions)
        secureAppPoliciesEnabledByDefault = [bool]$foundation.secureAppPoliciesEnabledByDefault
        stateContainerName = if (-not [string]::IsNullOrWhiteSpace($env:IGA_STATE_CONTAINER_NAME)) { $env:IGA_STATE_CONTAINER_NAME } else { 'iga-state' }
        reportsContainerName = if (-not [string]::IsNullOrWhiteSpace($env:IGA_REPORTS_CONTAINER_NAME)) { $env:IGA_REPORTS_CONTAINER_NAME } else { 'iga-reports' }
        discoverySchedule = if (-not [string]::IsNullOrWhiteSpace($env:IGA_DISCOVERY_SCHEDULE)) { $env:IGA_DISCOVERY_SCHEDULE } else { '0 10 2 * * *' }
        maintenanceSchedule = if (-not [string]::IsNullOrWhiteSpace($env:IGA_MAINTENANCE_SCHEDULE)) { $env:IGA_MAINTENANCE_SCHEDULE } else { $env:IGA_RECONCILE_SCHEDULE }
        retirementGraceDays = if (-not [string]::IsNullOrWhiteSpace($env:IGA_RETIREMENT_GRACE_DAYS)) { [int]$env:IGA_RETIREMENT_GRACE_DAYS } else { 14 }
        groupOwnerObjectIds = @(Get-IgaStringList -Value $env:IGA_GROUP_OWNER_OBJECT_IDS)
        secureAppBootstrapMemberObjectIds = @(Get-IgaStringList -Value $env:IGA_SECURE_APP_BOOTSTRAP_MEMBER_OBJECT_IDS)
        doNotManageTag = if (-not [string]::IsNullOrWhiteSpace($env:IGA_DO_NOT_MANAGE_TAG)) { $env:IGA_DO_NOT_MANAGE_TAG } else { '[iga:do-not-manage]' }
    }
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

    $solutionMap = @{}
    foreach ($solution in $allSolutions) {
        $solutionMap[$solution.id] = $solution
    }

    $enabledIds = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    $requestedIds = @($RequestedSolutionIds)
    if ($requestedIds.Count -gt 0) {
        foreach ($id in $requestedIds) {
            [void]$enabledIds.Add($id)
        }
    }
    else {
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

    $root = Join-Path ([System.IO.Path]::GetTempPath()) 'azd-entra-iga'
    $path = Join-Path $root $ContainerName
    foreach ($segment in $BlobName.Split('/', [System.StringSplitOptions]::RemoveEmptyEntries)) {
        $path = Join-Path $path $segment
    }

    $path
}

function Get-IgaStorageAccessToken {
    if ($script:IgaStorageToken -and $script:IgaStorageTokenExpiresAt -gt (Get-Date).ToUniversalTime().AddMinutes(5)) {
        return $script:IgaStorageToken
    }

    $resource = [uri]::EscapeDataString('https://storage.azure.com/')
    $clientId = $env:IGA_MANAGED_IDENTITY_CLIENT_ID
    $tokenUri = $null
    $headers = @{}

    if (-not [string]::IsNullOrWhiteSpace($env:IDENTITY_ENDPOINT) -and -not [string]::IsNullOrWhiteSpace($env:IDENTITY_HEADER)) {
        $tokenUri = "$($env:IDENTITY_ENDPOINT)?api-version=2019-08-01&resource=$resource"
        if (-not [string]::IsNullOrWhiteSpace($clientId)) {
            $tokenUri = "$tokenUri&client_id=$([uri]::EscapeDataString($clientId))"
        }

        $headers['X-IDENTITY-HEADER'] = $env:IDENTITY_HEADER
    }
    else {
        $tokenUri = "http://169.254.169.254/metadata/identity/oauth2/token?api-version=2019-08-01&resource=$resource"
        if (-not [string]::IsNullOrWhiteSpace($clientId)) {
            $tokenUri = "$tokenUri&client_id=$([uri]::EscapeDataString($clientId))"
        }

        $headers['Metadata'] = 'true'
    }

    $tokenResponse = Invoke-RestMethod -Method GET -Uri $tokenUri -Headers $headers -TimeoutSec 10
    $script:IgaStorageToken = $tokenResponse.access_token
    $script:IgaStorageTokenExpiresAt = (Get-Date '1970-01-01T00:00:00Z').AddSeconds([double]$tokenResponse.expires_on).ToUniversalTime()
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
        [string]$Body
    )

    $mode = Get-IgaPersistenceMode
    if ($mode -eq 'filesystem') {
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
                Set-Content -Path $path -Value $Body -Encoding UTF8
                return $null
            }
            default { throw "Unsupported filesystem persistence method '$Method'." }
        }
    }

    $blobUri = "{0}{1}/{2}" -f $env:AzureWebJobsStorage__blobServiceUri, $ContainerName, (ConvertTo-IgaBlobRelativePath -BlobName $BlobName)
    $headers = @{
        Authorization = "Bearer $(Get-IgaStorageAccessToken)"
        'x-ms-version' = '2023-11-03'
        'x-ms-date' = (Get-Date).ToUniversalTime().ToString('R')
    }
    if ($Method -eq 'PUT') {
        $headers['x-ms-blob-type'] = 'BlockBlob'
    }

    try {
        if ($PSBoundParameters.ContainsKey('Body')) {
            return Invoke-WebRequest -Method $Method -Uri $blobUri -Headers $headers -Body $Body -ContentType 'application/json; charset=utf-8'
        }
        return Invoke-WebRequest -Method $Method -Uri $blobUri -Headers $headers
    }
    catch {
        $statusCode = Get-IgaExceptionStatusCode -ErrorRecord $_
        if ($Method -eq 'GET' -and $statusCode -eq 404) {
            return $null
        }
        throw
    }
}

function Enter-IgaReconciliationLock {
    $mode = Get-IgaPersistenceMode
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

    $blobUri = "{0}{1}/{2}" -f $env:AzureWebJobsStorage__blobServiceUri, $script:IgaContext.foundation.stateContainerName, (ConvertTo-IgaBlobRelativePath -BlobName 'locks/reconciliation.lock')
    $headers = @{
        Authorization = "Bearer $(Get-IgaStorageAccessToken)"
        'x-ms-version' = '2023-11-03'
        'x-ms-date' = (Get-Date).ToUniversalTime().ToString('R')
        'x-ms-blob-type' = 'BlockBlob'
        'If-None-Match' = '*'
    }
    try {
        try {
            Invoke-WebRequest -Method PUT -Uri $blobUri -Headers $headers -Body '{}' -ContentType 'application/json' | Out-Null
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
            'x-ms-lease-duration' = '-1'
            'x-ms-proposed-lease-id' = $proposedLeaseId
        }
        Invoke-WebRequest -Method PUT -Uri "${blobUri}?comp=lease" -Headers $leaseHeaders -Body ([byte[]]@()) | Out-Null
        return @{ mode = $mode; uri = $blobUri; leaseId = $proposedLeaseId }
    }
    catch {
        $statusCode = Get-IgaExceptionStatusCode -ErrorRecord $_
        if ($statusCode -eq 409) { return $null }
        throw
    }
}

function Exit-IgaReconciliationLock {
    param([AllowNull()][object]$Lock)
    if ($null -eq $Lock) { return }
    if ($Lock.mode -eq 'filesystem') {
        $Lock.stream.Dispose()
        return
    }
    [string]$lockUri = $Lock.uri
    [string]$leaseId = $Lock.leaseId
    $headers = @{
        Authorization = "Bearer $(Get-IgaStorageAccessToken)"
        'x-ms-version' = '2023-11-03'
        'x-ms-date' = (Get-Date).ToUniversalTime().ToString('R')
        'x-ms-lease-action' = 'release'
        'x-ms-lease-id' = $leaseId
    }
    Invoke-WebRequest -Method PUT -Uri "${lockUri}?comp=lease" -Headers $headers -Body ([byte[]]@()) | Out-Null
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
        [object]$Value
    )

    $json = $Value | ConvertTo-Json -Depth 100
    Invoke-IgaStorageRequest -Method PUT -ContainerName $ContainerName -BlobName $BlobName -Body $json | Out-Null
}

function Get-IgaSolutionState {
    param(
        [Parameter(Mandatory)]
        [string]$SolutionId
    )

    $state = Read-IgaPersistedJson -ContainerName $script:IgaContext.foundation.stateContainerName -BlobName "solutions/$SolutionId.json"
    if ($null -ne $state) {
        return $state
    }

    [pscustomobject]@{
        solutionId = $SolutionId
        version = 1
        entries = @()
        staleEntries = @()
        bridgeAssignments = @()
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
}

function Save-IgaRunReport {
    param(
        [Parameter(Mandatory)]
        [object]$Report
    )

    $timestampKey = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssfffZ')
    Write-IgaPersistedJson -ContainerName $script:IgaContext.foundation.reportsContainerName -BlobName 'latest.json' -Value $Report
    Write-IgaPersistedJson -ContainerName $script:IgaContext.foundation.reportsContainerName -BlobName "runs/$timestampKey.json" -Value $Report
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
        [string]$MailNickname
    )

    $escapedMailNickname = ConvertTo-IgaODataLiteral -Value $MailNickname
    $groups = Get-IgaGraphCollection -Uri "/beta/groups?`$filter=mailNickname eq '$escapedMailNickname'&`$select=id,displayName,mailNickname,description,groupTypes,membershipRule,membershipRuleProcessingState"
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

        Add-IgaOperation -Action 'add-bootstrap-group-member' -Target $Group.displayName -Details $memberId
        if (-not (Test-IgaPlanOnly)) {
            try {
                Invoke-IgaGraphRequest -Method POST -Uri "/v1.0/groups/$($Group.id)/members/`$ref" -Body @{
                    '@odata.id' = "https://graph.microsoft.com/v1.0/directoryObjects/$memberId"
                } | Out-Null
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
    if ($null -ne $existingGroup -and -not [string]::IsNullOrWhiteSpace($script:IgaContext.foundation.doNotManageTag) -and -not [string]::IsNullOrWhiteSpace($existingGroup.description) -and $existingGroup.description.Contains($script:IgaContext.foundation.doNotManageTag)) {
        Add-IgaOperation -Action 'skip-group-management' -Target $DisplayName -Details "Existing group contains exclusion tag $($script:IgaContext.foundation.doNotManageTag)."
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

        Add-IgaOperation -Action 'add-access-package-assignment' -Target $AccessPackage.displayName -Details $memberId
        if (-not (Test-IgaPlanOnly)) {
            Invoke-IgaGraphRequest -Method POST -Uri '/v1.0/identityGovernance/entitlementManagement/assignmentRequests' -Body @{
                requestType = 'adminAdd'
                assignment = @{
                    targetId = $memberId
                    assignmentPolicyId = $Policy.id
                    accessPackageId = $AccessPackage.id
                }
            } | Out-Null
        }
    }

    foreach ($assignment in $existingAssignments) {
        if ($desiredMemberIds.Contains($assignment.targetId)) {
            continue
        }

        Add-IgaOperation -Action 'remove-access-package-assignment' -Target $AccessPackage.displayName -Details $assignment.targetId
        if (-not (Test-IgaPlanOnly)) {
            Invoke-IgaGraphRequest -Method POST -Uri '/v1.0/identityGovernance/entitlementManagement/assignmentRequests' -Body @{
                requestType = 'adminRemove'
                assignment = @{
                    targetId = $assignment.targetId
                    assignmentPolicyId = $Policy.id
                    accessPackageId = $AccessPackage.id
                }
            } | Out-Null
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

    $priorEntries = @($state.entries) + @($state.staleEntries)
    $priorByValue = @{}
    foreach ($entry in $priorEntries) {
        $priorByValue[[string]$entry.value] = $entry
    }

    $activeEntries = New-Object System.Collections.Generic.List[object]
    $staleEntries = New-Object System.Collections.Generic.List[object]
    $currentValues = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($candidate in $Candidates) {
        [void]$currentValues.Add([string]$candidate.value)
        $priorEntry = $priorByValue[[string]$candidate.value]
        $activeEntries.Add([pscustomobject]@{
            value = $candidate.value
            memberCount = $candidate.memberCount
            displayName = $candidate.displayName
            mailNickname = $candidate.mailNickname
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

        $staleEntry = [pscustomobject]@{
            value = $priorEntry.value
            memberCount = $priorEntry.memberCount
            displayName = $priorEntry.displayName
            mailNickname = $priorEntry.mailNickname
            firstSeenAt = $priorEntry.firstSeenAt
            lastSeenAt = $priorEntry.lastSeenAt
            staleSince = $staleSince
            pendingApproval = $pendingApproval
        }

        $staleEntries.Add($staleEntry) | Out-Null
        Add-IgaLifecycleEntry -SolutionId $Solution.id -Value $staleEntry.value -DisplayName $staleEntry.displayName -StaleSince $staleEntry.staleSince -PendingApproval:$pendingApproval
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
        $managedEntries.Add([pscustomobject]@{
            value = $attributeValue
            memberCount = $candidate.memberCount
            displayName = $displayName
            mailNickname = $mailNickname
        }) | Out-Null

        $excludedProperty = $group.PSObject.Properties['igaManagementExcluded']
        if ($null -ne $excludedProperty -and [bool]$excludedProperty.Value) {
            continue
        }

        if (-not [bool]$Solution.enableAccessPackageSync) {
            continue
        }

        $resource = Ensure-IgaCatalogGroupResource -Catalog $Catalog -Group $group
        $accessPackage = Ensure-IgaAccessPackage -Catalog $Catalog -UniqueName $mailNickname -DisplayName $displayName -Description "Resources for $displayName." -IsHidden:$true
        Ensure-IgaAccessPackageRoleScope -AccessPackage $accessPackage -CatalogResource $resource -Group $group | Out-Null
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

            Add-IgaWarning -Code 'bridge-source-unavailable' -Target $Solution.id -Message "Skipping bridge discovery because the source Graph collection is not available with the current tenant or permissions. $($_.Exception.Message)"
            Add-IgaOperation -Action 'skip-bridge-discovery' -Target $Solution.id -Details $_.Exception.Message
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

            Add-IgaWarning -Code 'bridge-source-unavailable' -Target $Solution.id -Message "Skipping bridge maintenance because the source Graph collection is not available with the current tenant or permissions. $($_.Exception.Message)"
            Add-IgaOperation -Action 'skip-bridge-maintenance' -Target $Solution.id -Details $_.Exception.Message
        }
    }
}

function Get-IgaServicePrincipalByAppId {
    param(
        [Parameter(Mandatory)]
        [string]$AppId
    )

    $escapedAppId = ConvertTo-IgaODataLiteral -Value $AppId
    Get-IgaGraphCollection -Uri "/v1.0/servicePrincipals?`$filter=appId eq '$escapedAppId'&`$select=id,appId,displayName,appRoleAssignmentRequired,appRoles" |
        Select-Object -First 1
}

function Ensure-IgaServicePrincipal {
    param(
        [Parameter(Mandatory)]
        [string]$AppId
    )

    $servicePrincipal = Get-IgaServicePrincipalByAppId -AppId $AppId
    if ($null -eq $servicePrincipal) {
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

    Ensure-IgaGroupMembers -Group $group -MemberObjectIds $Foundation.secureAppBootstrapMemberObjectIds

    $servicePrincipal = Ensure-IgaServicePrincipal -AppId $Solution.appId
    Ensure-IgaGroupAppRoleAssignment -ServicePrincipal $servicePrincipal -Group $group

    $resource = Ensure-IgaCatalogGroupResource -Catalog $Catalog -Group $group
    $accessPackage = Ensure-IgaAccessPackage -Catalog $Catalog -UniqueName $mailNickname -DisplayName $Solution.accessPackage.displayName -Description $Solution.accessPackage.description -IsHidden:$false
    Ensure-IgaAccessPackageRoleScope -AccessPackage $accessPackage -CatalogResource $resource -Group $group | Out-Null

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
    $script:IgaContext = @{
        planOnly = $PlanOnly
        foundation = $foundation
        executionMode = $ExecutionMode
        report = New-IgaReport -PlanOnly $PlanOnly -Foundation $foundation -Solutions $solutions -ExecutionMode $ExecutionMode
    }

    $reconciliationLock = $null
    try {
        $reconciliationLock = Enter-IgaReconciliationLock
        if ($null -eq $reconciliationLock) {
            $script:IgaContext.report.status = 'skipped-concurrent-run'
            Add-IgaWarning -Code 'reconciliation-lock-held' -Message 'Another reconciliation run is already active. This run was skipped.'
            Complete-IgaReportHealth -Report $script:IgaContext.report
            Write-IgaHealthTelemetry -Report $script:IgaContext.report
            Save-IgaLockObservation -Report $script:IgaContext.report
            return $script:IgaContext.report
        }

        $catalog = Ensure-IgaCatalog -DisplayName $foundation.catalogDisplayName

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
                Add-IgaError -Code 'solution-reconciliation-failed' -Target $solution.id -Message $_.Exception.Message
                Write-Error -ErrorRecord $_ -ErrorAction Continue
            }
        }

        $script:IgaContext.report.status = if ($script:IgaContext.report.errors.Count -gt 0) { 'partial-failure' } else { 'succeeded' }
    }
    catch {
        $script:IgaContext.report.status = 'failed'
        Add-IgaError -Code 'reconciliation-failed' -Message $_.Exception.Message
        throw
    }
    finally {
        try {
            if ($null -ne $reconciliationLock) {
                Complete-IgaReportHealth -Report $script:IgaContext.report
                Write-IgaHealthTelemetry -Report $script:IgaContext.report
                Save-IgaRunReport -Report $script:IgaContext.report
            }
        }
        finally {
            Exit-IgaReconciliationLock -Lock $reconciliationLock
        }
    }

    $script:IgaContext.report
}

Export-ModuleMember -Function Invoke-IgaReconciliation
