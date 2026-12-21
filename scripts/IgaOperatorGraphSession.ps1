#Requires -Version 7.6
Set-StrictMode -Version Latest

function Assert-IgaOperatorToken {
    param(
        [Parameter(Mandatory)][string]$AccessToken,
        [Parameter(Mandatory)][string]$ExpectedTenantId,
        [Parameter(Mandatory)][string]$ExpectedOperatorObjectId
    )
    # These claims constrain the cached credential; Graph validates the bearer token.
    # Never include token content or parser exceptions in an error or return value.
    try {
        $parts = $AccessToken.Split('.')
        if ($parts.Count -ne 3 -or $parts[1].Length -gt 65536) { throw 'shape' }
        $payload = $parts[1].Replace('-', '+').Replace('_', '/')
        $payload = $payload.PadRight($payload.Length + ((4 - $payload.Length % 4) % 4), '=')
        $claims = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($payload)) | ConvertFrom-Json -AsHashtable -Depth 10
        if ($claims -isnot [Collections.IDictionary]) { throw 'shape' }
        $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        if ([string]$claims['tid'] -ine $ExpectedTenantId -or
            [string]$claims['oid'] -ine $ExpectedOperatorObjectId -or
            [string]$claims['aud'] -cnotin @('https://graph.microsoft.com', 'https://graph.microsoft.com/', '00000003-0000-0000-c000-000000000000') -or
            [long]$claims['exp'] -le ($now + 60) -or
            ($claims.Contains('nbf') -and [long]$claims['nbf'] -gt $now)) { throw 'claims' }
        $scopes = @(([string]$claims['scp']).Split(' ', [StringSplitOptions]::RemoveEmptyEntries))
        if ('AppRoleAssignment.ReadWrite.All' -notin $scopes -or
            @($scopes | Where-Object { $_ -in @('Application.Read.All', 'Application.ReadWrite.All', 'Directory.Read.All', 'Directory.ReadWrite.All') }).Count -eq 0 -or
            @($scopes | Where-Object { $_ -in @('User.Read', 'User.Read.All', 'User.ReadWrite', 'User.ReadWrite.All') }).Count -eq 0) { throw 'scopes' }
    }
    catch { throw 'Cached Graph token does not meet the explicit administrator tenant, object, audience, validity and delegated-scope contract. No login or consent was started.' }
}

function Assert-IgaOperatorGraphContext {
    $context = Get-MgContext
    if ($null -eq $context -or [string]$context.ContextScope -cne 'Process' -or
        [string]$context.AuthType -cne 'UserProvidedAccessToken' -or [string]$context.Environment -cne 'Global') {
        throw 'The Graph SDK context is not the required Process-scoped Global user-provided token context.'
    }
}

function Assert-IgaOperatorGraphProbe {
    param([Parameter(Mandatory)][string]$ExpectedOperatorObjectId, [Parameter(Mandatory)][string]$ExpectedOperatorAccount)
    Assert-IgaOperatorGraphContext
    try { $me = Invoke-MgGraphRequest -Method GET -Uri '/v1.0/me?$select=id,userPrincipalName' -OutputType Hashtable -ErrorAction Stop }
    catch { throw 'The fixed read-only Graph administrator probe failed. No login or consent was started.' }
    if ($me -isnot [Collections.IDictionary] -or [string]$me['id'] -ine $ExpectedOperatorObjectId -or
        [string]$me['userPrincipalName'] -ine $ExpectedOperatorAccount) {
        throw 'The fixed Graph administrator probe returned a different identity.'
    }
}

function Connect-IgaOperatorGraphSession {
    param(
        [Parameter(Mandatory)][string]$AccessToken,
        [Parameter(Mandatory)][string]$ExpectedTenantId,
        [Parameter(Mandatory)][string]$ExpectedOperatorObjectId,
        [Parameter(Mandatory)][string]$ExpectedOperatorAccount
    )
    $actor = [guid]::Empty
    if (-not [guid]::TryParse($ExpectedOperatorObjectId, [ref]$actor) -or $actor -eq [guid]::Empty -or
        $ExpectedOperatorAccount -notmatch '^[^@\s]+@[^@\s]+$') {
        throw 'An explicit administrator object GUID and user principal name are required.'
    }
    Assert-IgaOperatorToken -AccessToken $AccessToken -ExpectedTenantId $ExpectedTenantId -ExpectedOperatorObjectId $actor.ToString()
    if ($null -ne (Get-MgContext)) { throw 'An inherited Graph context is present. Run the grant tool in a fresh PowerShell process; automatic context replacement is disabled.' }
    $secureToken = ConvertTo-SecureString $AccessToken -AsPlainText -Force
    try {
        # The pinned SDK AccessToken parameter set has no ContextScope parameter.
        Connect-MgGraph -AccessToken $secureToken -NoWelcome -ClientTimeout 30 -ErrorAction Stop | Out-Null
    }
    catch { throw 'The pinned Graph SDK could not establish the noninteractive cached-token session.' }
    finally { $secureToken = $null }
    Assert-IgaOperatorGraphProbe -ExpectedOperatorObjectId $actor.ToString() -ExpectedOperatorAccount $ExpectedOperatorAccount
}
