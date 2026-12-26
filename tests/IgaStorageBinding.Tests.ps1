# Process-isolated synthetic deployment. No SDK, token service or Blob calls.
$ErrorActionPreference = 'Stop'
$corePath = Join-Path $PSScriptRoot '../src/modules/IgaCore/IgaCore.psm1'
$core = Import-Module $corePath -Force -PassThru
$checks = & $core {
    $script:checks = 0
    function Check([bool]$Condition, [string]$Name) {
        if (-not $Condition) { throw "Storage assertion failed: $Name" }
        $script:checks++
    }
    $client = '11111111-1111-4111-8111-111111111111'
    $other = '44444444-4444-4444-8444-444444444444'
    $base = 'https://fixture.blob.core.windows.net/'
    $settings = @{
        IGA_MANAGED_IDENTITY_CLIENT_ID=$client
        IGA_MANAGED_IDENTITY_PRINCIPAL_ID='22222222-2222-4222-8222-222222222222'
        IGA_MANAGED_IDENTITY_TENANT_ID='33333333-3333-4333-8333-333333333333'
        AzureWebJobsStorage__clientId=$client
        AzureWebJobsStorage__credential='managedidentity'
        AzureWebJobsStorage__blobServiceUri=$base
        IGA_BLOB_SERVICE_URI=$base
        IGA_PERSISTENCE_MODE='blob'
        IGA_STATE_CONTAINER_NAME='state'
        IGA_REPORTS_CONTAINER_NAME='reports'
        IDENTITY_ENDPOINT='http://127.0.0.1:8081/msi/token'
        IDENTITY_HEADER='SYNTHETIC_HEADER'
    }
    function Restore-Settings {
        foreach ($key in $settings.Keys) { [Environment]::SetEnvironmentVariable($key,$settings[$key]) }
    }
    function Reset-Fixture {
        Restore-Settings
        $script:IgaContext = @{ foundation=[pscustomobject]@{ stateContainerName='state'; reportsContainerName='reports' } }
        $script:IgaStorageBinding = $script:IgaStorageHealth = $script:IgaReconciliationLock = $null
        $script:IgaStorageToken = 'unbound'
        $script:IgaStorageTokenExpiresAt = [datetime]::UtcNow.AddHours(1)
        $script:IgaStorageInvalid = $script:changeOnToken = $script:wrongResponse = $false
        $script:tokens = $script:local = 0
        $script:calls = [Collections.Generic.List[string]]::new()
    }
    function Invoke-RestMethod {
        param($Method,$Uri,$Headers,$MaximumRedirection)
        $script:tokens++
        Check ($Method -eq 'GET' -and $Uri.StartsWith("$($settings.IDENTITY_ENDPOINT)?") -and
            $Uri.EndsWith("&client_id=$client") -and $MaximumRedirection -eq 0 -and
            $Headers['X-IDENTITY-HEADER'] -ceq 'SYNTHETIC_HEADER') 'explicit attached selector'
        if ($script:changeOnToken) { $env:IGA_MANAGED_IDENTITY_TENANT_ID = $other }
        [pscustomobject]@{
            access_token='SYNTHETIC_TOKEN'; expires_on=[DateTimeOffset]::UtcNow.AddHours(1).ToUnixTimeSeconds()
            client_id=if ($script:wrongResponse) { $other } else { $client }
        }
    }
    function Invoke-WebRequest {
        param($Uri,$Headers,$MaximumRedirection)
        $script:calls.Add("$($Headers['x-ms-lease-action']) $Uri")
        Check ($Uri.StartsWith($base) -and $MaximumRedirection -eq 0 -and
            $Headers.Authorization -ceq 'Bearer SYNTHETIC_TOKEN') 'bound dispatch'
        [pscustomobject]@{ StatusCode=201 }
    }
    function Get-IgaLocalPersistencePath { $script:local++; throw 'Unexpected local path' }
    function Start-IgaLeaseRenewal {
        param($Uri,$LeaseId,$AcquiredAt)
        @{ state=@{ bindingLost=$false; lost=$false; lastRenewedAt=$AcquiredAt }; handle=@{ IsCompleted=$false }; runner=$null }
    }
    function Acquire {
        $script:IgaReconciliationLock = Enter-IgaReconciliationLock
        Check ($script:calls.Count -eq 2 -and $script:tokens -eq 1 -and
            $script:calls[1] -ceq "acquire ${base}state/locks/reconciliation.lock?comp=lease") 'acquire with bound token'
    }
    function Renew {
        $lock = $script:IgaReconciliationLock
        Invoke-IgaLeaseRenewal -Uri $lock.uri -LeaseId $lock.leaseId -State $lock.renewal.state
    }
    function State-Write { Write-IgaPersistedJson state 'solutions/a.json' @{} }
    function Report-Write { Write-IgaPersistedJson reports 'runs/id.json' @{} -CreateOnly }
    function Expect-Stop([scriptblock]$Action) {
        $count = $script:calls.Count
        $blocked = $false
        try { & $Action | Out-Null } catch {
            $blocked = $_.Exception.Data['IgaLeaseLost'] -and $_.Exception.Data['IgaStorageInvalid'] -and
                $_.Exception.Message -notmatch 'SYNTHETIC_|unbound'
        }
        Check ($blocked -and !$script:IgaStorageToken -and !$script:local -and $script:calls.Count -eq $count) 'stop before transport and clear cached token'
        if ($script:IgaReconciliationLock) {
            Check ($script:IgaStorageHealth.lost -and $script:IgaStorageHealth.bindingLost) 'permanent binding loss'
        }
    }

    Reset-Fixture
    Acquire
    Renew
    State-Write
    Report-Write
    Write-IgaPersistedJson reports latest.json @{}
    Exit-IgaReconciliationLock $script:IgaReconciliationLock
    Check ($script:calls.Count -eq 7 -and $script:tokens -eq 1 -and
        $script:calls[2] -ceq "renew ${base}state/locks/reconciliation.lock?comp=lease" -and
        $script:calls[3] -ceq " ${base}state/solutions/a.json" -and
        $script:calls[4] -ceq " ${base}reports/runs/id.json" -and
        $script:calls[5] -ceq " ${base}reports/latest.json" -and
        $script:calls[6] -ceq "release ${base}state/locks/reconciliation.lock?comp=lease") 'stable deployment paths and release'

    foreach ($key in $settings.Keys) {
        Reset-Fixture
        [Environment]::SetEnvironmentVariable($key,$null)
        Expect-Stop { Acquire }
        Check (!$script:tokens) 'incomplete deployment before token acquisition'
        Reset-Fixture
        Acquire
        [Environment]::SetEnvironmentVariable($key,$null)
        Expect-Stop { Get-IgaStorageAccessToken }
        Restore-Settings
        Expect-Stop { State-Write }
        Expect-Stop { Report-Write }
        Expect-Stop { Renew }
        Exit-IgaReconciliationLock $script:IgaReconciliationLock
        Check ($script:calls.Count -eq 2 -and $script:tokens -eq 1) 'no release, refresh or resumed writes'
    }
    foreach ($case in 'blob','clear','endpoint','state','reports','client','host-client','principal','tenant','uri','renewal','release','mode','container') {
        Reset-Fixture
        Acquire
        switch ($case) {
            blob { $env:AzureWebJobsStorage__blobServiceUri = $env:IGA_BLOB_SERVICE_URI = 'https://changed.invalid/' }
            clear { $env:AzureWebJobsStorage__blobServiceUri = $null }
            endpoint { $env:IDENTITY_ENDPOINT = 'http://127.0.0.1:8082/msi/token' }
            state { $script:IgaContext.foundation.stateContainerName = 'changed' }
            reports { $script:IgaContext.foundation.reportsContainerName = 'changed' }
            client { $env:IGA_MANAGED_IDENTITY_CLIENT_ID = $env:AzureWebJobsStorage__clientId = $other }
            host-client { $env:AzureWebJobsStorage__clientId = $other }
            principal { $env:IGA_MANAGED_IDENTITY_PRINCIPAL_ID = $other }
            tenant { $env:IGA_MANAGED_IDENTITY_TENANT_ID = $other }
            uri { $script:IgaReconciliationLock.uri = 'https://changed.invalid/lock' }
            renewal { $env:IGA_REPORTS_CONTAINER_NAME = 'changed' }
            release { $env:IGA_MANAGED_IDENTITY_CLIENT_ID = $other }
            mode { foreach ($key in $settings.Keys) { [Environment]::SetEnvironmentVariable($key,$null) } }
        }
        switch ($case) {
            renewal { Expect-Stop { Renew } }
            reports { Expect-Stop { Report-Write } }
            container { Expect-Stop { Invoke-IgaStorageRequest PUT reports 'solutions/a.json' '{}' } }
            release { Exit-IgaReconciliationLock $script:IgaReconciliationLock }
            default { Expect-Stop { State-Write } }
        }
        Expect-Stop { Assert-IgaReconciliationLock }
        if ($case -ne 'release') { Exit-IgaReconciliationLock $script:IgaReconciliationLock }
        Check ($script:calls.Count -eq 2 -and $script:tokens -eq 1) "lease left to expire on $case"
    }
    Reset-Fixture
    $env:AzureWebJobsStorage__clientId = $other
    Expect-Stop { Acquire }
    Reset-Fixture
    $env:AzureWebJobsStorage__blobServiceUri = 'https://different.invalid/'
    Expect-Stop { Acquire }
    Reset-Fixture
    $script:changeOnToken = $true
    Expect-Stop { Acquire }
    Reset-Fixture
    $script:wrongResponse = $true
    Expect-Stop { Acquire }
    Reset-Fixture
    foreach ($key in $settings.Keys) { [Environment]::SetEnvironmentVariable($key,$null) }
    Check ((Get-IgaPersistenceMode) -ceq 'filesystem') 'local fixtures remain local'
    Restore-Settings
    Expect-Stop { Report-Write }
    $script:checks
}

# The actual renewal runspace imports this temporary copy with inert transports.
$fixture = Join-Path ([IO.Path]::GetTempPath()) "iga-renew-$([guid]::NewGuid().ToString('N'))"
try {
    $null = New-Item -ItemType Directory -Path $fixture
    foreach ($file in 'IgaCore.psm1','IgaLease.ps1','IgaPermissions.ps1') {
        Copy-Item -LiteralPath (Join-Path (Split-Path $corePath -Parent) $file) -Destination $fixture
    }
    $moduleFile = Join-Path $fixture 'IgaCore.psm1'
    Add-Content -LiteralPath $moduleFile -Value @'

function Invoke-RestMethod { throw 'No refresh expected' }
function Invoke-WebRequest {
    param($Uri,$Headers)
    if ($Uri -cne 'https://fixture.blob.core.windows.net/state/locks/reconciliation.lock?comp=lease' -or
        $Headers['x-ms-lease-action'] -cne 'renew' -or $Headers.Authorization -cne 'Bearer SYNTHETIC_TOKEN') {
        throw 'Unexpected renewal'
    }
    $script:IgaStorageHealth.calls = 1 + [int]$script:IgaStorageHealth['calls']
}
'@
    $renewCore = Import-Module $moduleFile -Force -PassThru
    & $renewCore {
        $binding = Get-IgaStorageBinding
        $script:IgaStorageToken = 'SYNTHETIC_TOKEN'
        $script:IgaStorageTokenExpiresAt = [datetime]::UtcNow.AddHours(1)
        $renewal = Start-IgaLeaseRenewal $binding.leaseUri 'fixture' ([Environment]::TickCount64) -IntervalSeconds 1
        $script:IgaStorageHealth = $renewal.state
        try {
            $until = [Environment]::TickCount64 + 12000
            while (!$renewal.state['calls'] -and !$renewal.state.lost -and [Environment]::TickCount64 -lt $until) {
                Start-Sleep -Milliseconds 50
            }
            if (!$renewal.state['calls'] -or $renewal.state.lost) { throw 'Stable renewal did not run.' }
            $before = $renewal.state.calls
            $env:IGA_MANAGED_IDENTITY_PRINCIPAL_ID = '55555555-5555-4555-8555-555555555555'
            while (!$renewal.state.lost -and [Environment]::TickCount64 -lt $until) { Start-Sleep -Milliseconds 50 }
            if (!$renewal.state.bindingLost -or !$renewal.state.lost -or $before -ne $renewal.state.calls) {
                throw 'Renewal failed to stop on drift.'
            }
            $env:IGA_MANAGED_IDENTITY_PRINCIPAL_ID = $binding.principal
            $blocked = $false
            try { Get-IgaStorageAccessToken | Out-Null } catch { $blocked = [bool]$_.Exception.Data['IgaStorageInvalid'] }
            if (!$blocked -or $script:IgaStorageToken) { throw 'Caller reused stale cache after renewal detected drift.' }
        }
        finally { Stop-IgaLeaseRenewal $renewal }
    }
}
finally {
    if (Test-Path -LiteralPath $fixture) { Remove-Item -LiteralPath $fixture -Recurse -Force }
}
Write-Host "IGA storage binding offline tests passed ($checks assertions)."
