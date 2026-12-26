#Requires -Version 7.6
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

class HttpResponseContext {
    [System.Net.HttpStatusCode]$StatusCode
    [hashtable]$Headers
    [string]$Body
}

$root = Split-Path $PSScriptRoot -Parent
$canary = 'PRIVATE_USER bearer=PRIVATE_TOKEN https://private.invalid/?sig=PRIVATE_SAS'
$originalMode = $env:IGA_STAGED_PILOT_MODE
$script:checks = 0
function Assert-Privacy { param([bool]$Condition, [string]$Name) $script:checks++; if (-not $Condition) { throw "Privacy assertion failed: $Name" } }
try {
    $env:IGA_STAGED_PILOT_MODE = 'false'
    foreach ($timer in @('reconcileTimer', 'discoveryTimer')) {
        foreach ($failure in @('import', 'reconcile')) {
            $caught = $null
            $global:igaPrivacyTerminal = $null
            $global:igaPrivacyObservedCalls = 0
            $captured = & {
                function Import-Module { param($Name, [switch]$Force) if ($failure -eq 'import') { throw [System.Exception]::new($canary, [System.Exception]::new($canary)) } }
                function Invoke-IgaReconciliation { param([bool]$PlanOnly, [string]$ExecutionMode) $global:igaPrivacyObservedCalls++; throw [System.Exception]::new($canary, [System.Exception]::new($canary)) }
                try { & (Join-Path $root "src/$timer/run.ps1") ([pscustomobject]@{ IsPastDue = $false }) }
                catch { $global:igaPrivacyTerminal = $_ }
            } *>&1 | Out-String
            $caught = $global:igaPrivacyTerminal
            Assert-Privacy ($null -ne $caught) "$timer remains terminal on $failure"
            Assert-Privacy ($caught.Exception.ToString() -notmatch 'PRIVATE_|private.invalid') "$timer sanitized exception chain"
            Assert-Privacy ($captured -notmatch 'PRIVATE_|private.invalid') "$timer all streams"
            Assert-Privacy ($caught.Exception.Message -eq "iga_$($timer.ToLowerInvariant())_failed") "$timer finite code"
            Assert-Privacy ($global:igaPrivacyObservedCalls -eq $(if ($failure -eq 'import') { 0 } else { 1 })) "$timer no retry"
        }
    }
    foreach ($failure in @('import', 'parse', 'reconcile')) {
        $global:igaPrivacyResponse = $null
        $global:igaPrivacyObservedCalls = 0
        $captured = & {
            function Import-Module { param($Name, [switch]$Force) if ($failure -eq 'import') { throw $canary } }
            function ConvertFrom-IgaRequestBody { param($Body) if ($failure -eq 'parse') { throw $canary }; $Body }
            function Invoke-IgaReconciliation { param([bool]$PlanOnly, [string[]]$RequestedSolutionIds, [string]$ExecutionMode) $global:igaPrivacyObservedCalls++; throw [System.Exception]::new($canary, [System.Exception]::new($canary)) }
            function Push-OutputBinding { param($Name, $Value) $global:igaPrivacyResponse = $Value }
            & (Join-Path $root 'src/reconcileHttp/run.ps1') -Request ([pscustomobject]@{ Body = [pscustomobject]@{ planOnly = $true } }) -TriggerMetadata @{}
        } *>&1 | Out-String
        Assert-Privacy ($null -ne $global:igaPrivacyResponse -and [int]$global:igaPrivacyResponse.StatusCode -eq 500) "HTTP $failure status"
        $body = $global:igaPrivacyResponse.Body | ConvertFrom-Json
        Assert-Privacy ($body.error -eq 'reconciliation_failed' -and $body.errorId -cmatch '\A[a-f0-9]{32}\z') "HTTP $failure closed error"
        Assert-Privacy (($captured + $global:igaPrivacyResponse.Body) -notmatch 'PRIVATE_|private.invalid') "HTTP $failure streams and body"
        Assert-Privacy ($global:igaPrivacyObservedCalls -eq $(if ($failure -eq 'reconcile') { 1 } else { 0 })) "HTTP $failure no retry"
    }
    foreach ($status in @('succeeded', 'partial-failure')) {
        $global:igaPrivacyResponse = $null
        $expected = [ordered]@{ status = $status; planOnly = $true; identityResolution = @(@{ userPrincipalName = 'retained-contract@example.invalid' }); lifecycle = @{ pendingApproval = @(@{ token = 'retained-approval-contract' }) } }
        & {
            function Import-Module { param($Name, [switch]$Force) }
            function ConvertFrom-IgaRequestBody { param($Body) $Body }
            function Invoke-IgaReconciliation { param([bool]$PlanOnly, [string[]]$RequestedSolutionIds, [string]$ExecutionMode) $expected }
            function Push-OutputBinding { param($Name, $Value) $global:igaPrivacyResponse = $Value }
            & (Join-Path $root 'src/reconcileHttp/run.ps1') -Request ([pscustomobject]@{ Body = [pscustomobject]@{ planOnly = $true } }) -TriggerMetadata @{}
        }
        Assert-Privacy ($global:igaPrivacyResponse.Body -ceq ($expected | ConvertTo-Json -Depth 20)) "HTTP $status full contract preserved"
        Assert-Privacy ([int]$global:igaPrivacyResponse.StatusCode -eq $(if ($status -eq 'partial-failure') { 207 } else { 200 })) "HTTP $status status preserved"
    }
    $module = Import-Module (Join-Path $root 'src/modules/IgaCore/IgaCore.psm1') -Force -PassThru
    $coreOutput = & $module {
        param($PrivateValue)
        Set-Item Function:Get-IgaFoundationConfig { [pscustomobject]@{ namePrefix='x'; catalogDisplayName='c' } }
        Set-Item Function:Get-IgaSelectedSolutions { @([pscustomobject]@{ id='bad'; kind='attribute-group' }) }
        Set-Item Function:Get-IgaSolutionState { }
        Set-Item Function:Enter-IgaReconciliationLock { [pscustomobject]@{ mode='test' } }
        Set-Item Function:Exit-IgaReconciliationLock { param($Lock) $global:igaPrivacyReleased = $true }
        Set-Item Function:Assert-IgaReconciliationLock { }
        Set-Item Function:Resolve-IgaBootstrapUserReferences { @() }
        Set-Item Function:Ensure-IgaCatalog { [pscustomobject]@{ id='catalog' } }
        $script:privacyCanary = $PrivateValue
        Set-Item Function:Invoke-IgaAttributeGroupSolution { throw $script:privacyCanary }
        Set-Item Function:Save-IgaRunReport { param($Report) $global:igaPrivacySaved = $Report }
        $global:igaPrivacyReport = Invoke-IgaReconciliation
    } $canary *>&1 | Out-String
    Assert-Privacy ($coreOutput -notmatch 'PRIVATE_|private.invalid') 'core controlled failure log'
    Assert-Privacy ($coreOutput -match 'solution_reconciliation_failed') 'core finite failure code'
    Assert-Privacy ($global:igaPrivacyReport.status -eq 'partial-failure') 'core original failure status'
    Assert-Privacy ($global:igaPrivacySaved.errors[0].message -eq $canary) 'durable report details preserved'
    Assert-Privacy $global:igaPrivacyReleased 'original lease release retained'
}
finally {
    $env:IGA_STAGED_PILOT_MODE = $originalMode
    foreach ($variable in @('igaPrivacyObservedCalls', 'igaPrivacyResponse', 'igaPrivacyTerminal', 'igaPrivacyReleased', 'igaPrivacySaved', 'igaPrivacyReport')) {
        Remove-Variable -Name $variable -Scope Global -ErrorAction SilentlyContinue
    }
}
Write-Output "IGA failure privacy checks passed ($script:checks assertions)."
