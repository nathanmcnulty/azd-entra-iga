#Requires -Version 7.6

Set-StrictMode -Version Latest

function ConvertTo-IgaRequiredGuid {
    param([Parameter(Mandatory)][string]$Value, [Parameter(Mandatory)][string]$Name)

    $parsed = [guid]::Empty
    if (-not [guid]::TryParse($Value, [ref]$parsed) -or $parsed -eq [guid]::Empty) {
        throw "$Name must be an explicit non-empty GUID."
    }
    $parsed.ToString()
}

function Invoke-IgaAzJson {
    param([Parameter(Mandatory)][string[]]$Arguments, [Parameter(Mandatory)][string]$FailureMessage)

    $json = & az @Arguments 2>$null
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace(($json -join "`n"))) {
        throw $FailureMessage
    }
    try {
        $metadata = ($json -join "`n") | ConvertFrom-Json -AsHashtable -Depth 20 -ErrorAction Stop
    }
    catch {
        throw "$FailureMessage The response was not valid JSON."
    }
    if ($metadata -isnot [System.Collections.IDictionary]) {
        throw "$FailureMessage The response was not a JSON object."
    }
    $metadata
}

function Assert-IgaSubscriptionTarget {
    param(
        [Parameter(Mandatory)][string]$ExpectedSubscriptionId,
        [Parameter(Mandatory)][string]$ExpectedTenantId
    )

    $subscriptionId = ConvertTo-IgaRequiredGuid $ExpectedSubscriptionId 'ExpectedSubscriptionId'
    $tenantId = ConvertTo-IgaRequiredGuid $ExpectedTenantId 'ExpectedTenantId'
    $uri = "https://management.azure.com/subscriptions/${subscriptionId}?api-version=2022-12-01"
    $metadata = Invoke-IgaAzJson -Arguments @('rest', '--method', 'get', '--url', $uri, '--subscription', $subscriptionId, '--output', 'json') -FailureMessage "Unable to read current ARM metadata for subscription '$subscriptionId'."

    $actualTenant = [guid]::Empty
    if ([string]$metadata.subscriptionId -ine $subscriptionId -or
        [string]$metadata.id -ine "/subscriptions/$subscriptionId" -or
        -not [guid]::TryParse([string]$metadata.tenantId, [ref]$actualTenant) -or
        $actualTenant -eq [guid]::Empty) {
        throw "ARM returned missing or invalid identity metadata for subscription '$subscriptionId'."
    }
    if ($actualTenant.ToString() -ine $tenantId) {
        throw "Subscription '$subscriptionId' belongs to a different tenant than '$tenantId'."
    }
    if ([string]$metadata.state -cne 'Enabled') {
        throw "Subscription '$subscriptionId' must currently be Enabled; ARM returned '$($metadata.state)'."
    }

    [pscustomobject]@{ SubscriptionId = $subscriptionId; TenantId = $tenantId }
}

function Assert-IgaFunctionTarget {
    param(
        [Parameter(Mandatory)][string]$ExpectedSubscriptionId,
        [Parameter(Mandatory)][string]$ExpectedTenantId,
        [Parameter(Mandatory)][string]$ResourceGroupName,
        [Parameter(Mandatory)][string]$FunctionName,
        [Parameter(Mandatory)][string]$ManagedIdentityResourceId,
        [Parameter(Mandatory)][string]$ManagedIdentityPrincipalId
    )

    $target = Assert-IgaSubscriptionTarget -ExpectedSubscriptionId $ExpectedSubscriptionId -ExpectedTenantId $ExpectedTenantId
    if ($ResourceGroupName -cnotmatch '^[A-Za-z0-9._()\-]{1,90}$' -or $FunctionName -cnotmatch '^[A-Za-z0-9-]{2,60}$') {
        throw 'ResourceGroupName or FunctionName is malformed.'
    }
    $principalId = ConvertTo-IgaRequiredGuid $ManagedIdentityPrincipalId 'ManagedIdentityPrincipalId'
    $expectedIdentityId = "/subscriptions/$($target.SubscriptionId)/resourceGroups/$ResourceGroupName/providers/Microsoft.ManagedIdentity/userAssignedIdentities/"
    $identityName = if ($ManagedIdentityResourceId.StartsWith($expectedIdentityId, [StringComparison]::OrdinalIgnoreCase)) { $ManagedIdentityResourceId.Substring($expectedIdentityId.Length) } else { '' }
    if ($identityName -cnotmatch '^[A-Za-z0-9_-]{3,128}$') {
        throw 'ManagedIdentityResourceId must identify one user-assigned identity in the expected subscription and resource group.'
    }

    $functionId = "/subscriptions/$($target.SubscriptionId)/resourceGroups/$ResourceGroupName/providers/Microsoft.Web/sites/$FunctionName"
    $function = Invoke-IgaAzJson -Arguments @('rest', '--method', 'get', '--url', "https://management.azure.com${functionId}?api-version=2024-04-01", '--subscription', $target.SubscriptionId, '--output', 'json') -FailureMessage "Unable to read the intended Function resource '$functionId'."
    if ([string]$function.id -ine $functionId -or [string]$function.type -ine 'Microsoft.Web/sites' -or
        [string]$function.name -ine $FunctionName -or $function['kind'] -isnot [string] -or
        'functionapp' -notin @($function.kind.Split(',').Trim())) {
        throw 'ARM returned a different or malformed Function resource.'
    }
    $bindings = $function.identity.userAssignedIdentities
    if ($bindings -isnot [System.Collections.IDictionary] -or -not @($bindings.Keys | Where-Object { $_ -ieq $ManagedIdentityResourceId })) {
        throw 'The intended Function is not bound to the supplied user-assigned managed identity.'
    }

    $identity = Invoke-IgaAzJson -Arguments @('rest', '--method', 'get', '--url', "https://management.azure.com${ManagedIdentityResourceId}?api-version=2023-01-31", '--subscription', $target.SubscriptionId, '--output', 'json') -FailureMessage "Unable to read the intended managed identity '$ManagedIdentityResourceId'."
    if ([string]$identity.id -ine $ManagedIdentityResourceId -or
        [string]$identity.type -ine 'Microsoft.ManagedIdentity/userAssignedIdentities' -or
        [string]$identity.properties.principalId -ine $principalId -or
        [string]$identity.properties.tenantId -ine $target.TenantId) {
        throw 'The supplied principal is not the intended Function managed identity in the expected tenant.'
    }

    [pscustomobject]@{
        SubscriptionId = $target.SubscriptionId
        TenantId = $target.TenantId
        FunctionResourceId = $functionId
        ManagedIdentityResourceId = [string]$identity.id
        ManagedIdentityPrincipalId = $principalId
    }
}

function Get-IgaScopedAccessToken {
    param(
        [Parameter(Mandatory)][string]$Resource,
        [Parameter(Mandatory)][string]$ExpectedSubscriptionId,
        [Parameter(Mandatory)][string]$ExpectedTenantId
    )

    $target = Assert-IgaSubscriptionTarget -ExpectedSubscriptionId $ExpectedSubscriptionId -ExpectedTenantId $ExpectedTenantId
    $token = Invoke-IgaAzJson -Arguments @('account', 'get-access-token', '--resource', $Resource, '--subscription', $target.SubscriptionId, '--output', 'json') -FailureMessage "Unable to acquire an explicitly scoped Azure CLI token for '$Resource'."
    if ([string]::IsNullOrWhiteSpace([string]$token.accessToken) -or
        [string]$token.subscription -ine $target.SubscriptionId -or
        [string]$token.tenant -ine $target.TenantId) {
        throw 'Azure CLI returned token metadata for a different or malformed target.'
    }
    [string]$token.accessToken
}
