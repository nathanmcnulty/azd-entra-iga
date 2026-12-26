function Invoke-IgaLeaseRenewal {
    param([string]$Uri, [string]$LeaseId, $State)
    $binding = Get-IgaStorageBinding
    if ($State.lost -or $binding.leaseUri -cne $Uri) { Stop-IgaStorageBinding }
    $headers = @{
        Authorization = "Bearer $(Get-IgaStorageAccessToken)"
        'x-ms-version' = '2023-11-03'
        'x-ms-date' = [datetime]::UtcNow.ToString('R')
        'x-ms-lease-action' = 'renew'
        'x-ms-lease-id' = $LeaseId
    }
    $null = Get-IgaStorageBinding
    if ($State.lost) { return }
    $renewedAt = [Environment]::TickCount64
    Invoke-WebRequest -Method PUT -Uri "${Uri}?comp=lease" -Headers $headers -Body ([byte[]]@()) -TimeoutSec 10 -MaximumRedirection 0 -ErrorAction Stop | Out-Null
    $null = Get-IgaStorageBinding
    # Use request start, not response time, to conservatively bound expiry.
    $State.lastRenewedAt = $renewedAt
}

# A separate runspace renews the finite lease while the caller waits on Graph.
# Shared state contains only health timestamps and flags, never bearer tokens.
function Start-IgaLeaseRenewal {
    param(
        [Parameter(Mandatory)][string]$Uri,
        [Parameter(Mandatory)][string]$LeaseId,
        [Parameter(Mandatory)][long]$AcquiredAt,
        [ValidateRange(1, 20)][int]$IntervalSeconds = 20
    )
    $binding = Get-IgaStorageBinding
    if ($binding.leaseUri -cne $Uri) { Stop-IgaStorageBinding }
    $state = [hashtable]::Synchronized(@{ bindingLost = $false; lost = $false; lastRenewedAt = $AcquiredAt })
    $cancel = [System.Threading.CancellationTokenSource]::new()
    $runspace = [runspacefactory]::CreateRunspace()
    $runner = [powershell]::Create()
    try {
        $runspace.Open()
        $runner.Runspace = $runspace
        [void]$runner.AddScript({
            param($Cancel, $State, $ModulePath, $Uri, $LeaseId, $Token, $ExpiresAt, $Interval, $Binding)
            $ErrorActionPreference = 'Stop'
            try {
                $module = Import-Module $ModulePath -Force -PassThru
                & $module {
                    param($Cancel, $State, $Uri, $LeaseId, $Token, $ExpiresAt, $Interval, $Binding)
                    $script:IgaStorageBinding = $Binding
                    $script:IgaStorageHealth = $State
                    $script:IgaStorageToken = $Token
                    $script:IgaStorageTokenExpiresAt = $ExpiresAt
                    while (-not $Cancel.IsCancellationRequested -and -not $State.lost) {
                        if ($Cancel.Token.WaitHandle.WaitOne($Interval * 1000)) { break }
                        Invoke-IgaLeaseRenewal -Uri $Uri -LeaseId $LeaseId -State $State
                    }
                } $Cancel $State $Uri $LeaseId $Token $ExpiresAt $Interval $Binding
            }
            catch { $State.lost = $true }
            finally { if (-not $Cancel.IsCancellationRequested) { $State.lost = $true } }
        }.ToString()).AddArgument($cancel).AddArgument($state).AddArgument((Join-Path $PSScriptRoot 'IgaCore.psm1')).AddArgument($Uri).AddArgument($LeaseId).AddArgument((Get-IgaStorageAccessToken)).AddArgument($script:IgaStorageTokenExpiresAt).AddArgument($IntervalSeconds).AddArgument($binding.Clone())
        $handle = $runner.BeginInvoke()
        return @{ state = $state; cancel = $cancel; runner = $runner; runspace = $runspace; handle = $handle }
    }
    catch {
        $runner.Dispose()
        $runspace.Dispose()
        $cancel.Dispose()
        throw 'Unable to start finite reconciliation lease renewal.'
    }
}

function Assert-IgaReconciliationLock {
    param([switch]$RequireLock)
    $lock = $script:IgaReconciliationLock
    if ($null -eq $lock) {
        if ($RequireLock) { throw 'A reconciliation lease is required before mutation.' }
        return
    }
    if ($lock.mode -in 'blob','filesystem') { $null = Get-IgaStorageBinding -Lock $lock }
    if ($lock.mode -ne 'blob') { return }
    $renewal = $lock.renewal
    if ($renewal.state.lost -or $renewal.handle.IsCompleted -or
        ([Environment]::TickCount64 - [long]$renewal.state.lastRenewedAt) -ge 35000) {
        $renewal.state.lost = $true
        $exception = [InvalidOperationException]::new('Reconciliation lease renewal was lost or became stale; further mutations are blocked.')
        $exception.Data['IgaLeaseLost'] = $true
        throw $exception
    }
}

function Stop-IgaLeaseRenewal {
    param([Parameter(Mandatory)][object]$Renewal)
    if ($null -eq $Renewal.runner) { return }
    $Renewal.cancel.Cancel()
    try {
        # Stop interrupts an in-flight bounded renewal before releasing its lease.
        $Renewal.runner.Stop()
        try { [void]$Renewal.runner.EndInvoke($Renewal.handle) } catch { }
    }
    finally {
        $Renewal.runner.Dispose()
        $Renewal.runspace.Dispose()
        $Renewal.cancel.Dispose()
    }
}
