$ErrorActionPreference = 'Stop'
$corePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'src/modules/IgaCore/IgaCore.psm1'
$module = Import-Module $corePath -Force -PassThru
& $module {
    $script:IgaContext = @{ pendingMutationApprovals = 1; foundation = @{ stateContainerName = 'state' } }
    $state = [hashtable]::Synchronized(@{ lost = $true; lastRenewedAt = [Environment]::TickCount64 })
    $script:IgaReconciliationLock = @{ mode = 'blob'; renewal = @{ state = $state; handle = @{ IsCompleted = $false } } }
    $script:graphCalls = 0
    $script:storageCalls = 0
    # Exercise lease health independently of the storage binding suite.
    Set-Item Function:Get-IgaStorageBinding { @{ mode='blob' } }
    Set-Item Function:Connect-IgaGraph { }
    Set-Item Function:Get-MgRequestContext { [pscustomobject]@{ MaxRetry=0 } }
    Set-Item Function:Invoke-MgGraphRequest { $script:graphCalls++; throw 'Unexpected Graph request' }
    Set-Item Function:Invoke-IgaStorageRequest { $script:storageCalls++ }
    foreach ($action in @(
        { Invoke-IgaGraphRequest -Method POST -Uri '/v1.0/groups' -Body @{} },
        { Write-IgaPersistedJson -ContainerName state -BlobName 'solutions/a.json' -Value @{} },
        { Write-IgaPersistedJson -ContainerName reports -BlobName latest.json -Value @{} }
    )) {
        $blocked = $false
        try { & $action } catch { $blocked = [bool]$_.Exception.Data['IgaLeaseLost'] }
        if (-not $blocked) { throw 'Lease loss did not block a mutation or shared-state write.' }
    }
    if ($script:graphCalls -ne 0 -or $script:storageCalls -ne 0) { throw 'Lease loss reached a remote writer.' }
    Write-IgaPersistedJson -ContainerName reports -BlobName 'lock-observations/unique.json' -Value @{}
    if ($script:storageCalls -ne 1) { throw 'A separate loss observation was blocked.' }

    $state.lost = $false
    $state.lastRenewedAt = [Environment]::TickCount64 - 35000
    try { Assert-IgaReconciliationLock; throw 'Expected stale lease guard' } catch {
        if (-not $_.Exception.Data['IgaLeaseLost']) { throw }
    }
    $state.lastRenewedAt = [Environment]::TickCount64
    try { Assert-IgaReconciliationLock; throw 'Expected permanent lease loss' } catch {
        if (-not $_.Exception.Data['IgaLeaseLost']) { throw }
    }

    $state.lost = $false
    $script:IgaContext.pendingMutationApprovals = 1
    Set-Item Function:Invoke-MgGraphRequest { $script:graphCalls++; $state.lost = $true; @{ accepted = $true } }
    try { Invoke-IgaGraphRequest -Method PATCH -Uri '/v1.0/groups/owned' -Body @{}; throw 'Expected post-request loss guard' } catch {
        if (-not $_.Exception.Data['IgaLeaseLost']) { throw }
    }
    if ($script:graphCalls -ne 1) { throw 'Lost lease repeated a Graph mutation.' }
    $script:IgaReconciliationLock = $null
}
# Validate the module can import from a clean checkout without authentication.
$manifest = Join-Path (Split-Path $PSScriptRoot -Parent) 'src/modules/Microsoft.Graph.Authentication/2.38.0/Microsoft.Graph.Authentication.psd1'
Import-Module $manifest -Force -ErrorAction Stop
if ((Get-Module Microsoft.Graph.Authentication).Version -ne [version]'2.38.0') { throw 'Vendored Graph module import selected the wrong version.' }
Write-Host 'Finite lease loss and vendored module import checks passed.'
