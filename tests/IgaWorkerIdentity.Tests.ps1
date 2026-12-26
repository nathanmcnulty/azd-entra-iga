# Run in an isolated process. SDK import, authentication, requests and delays are inert.
$ErrorActionPreference = 'Stop'
$core = Import-Module (Join-Path $PSScriptRoot '../src/modules/IgaCore/IgaCore.psm1') -Force -PassThru
& $core {
    $script:checks = 0
    function Check([bool]$Condition, [string]$Name) {
        if (-not $Condition) { throw "Worker identity assertion failed: $Name" }
        $script:checks++
    }
    function Check-Gate { Check ([Threading.Monitor]::IsEntered($script:IgaGraphGate)) 'serialized SDK access' }
    function Import-Module {
        Check-Gate
        $script:sdk = [pscustomobject]@{ Version=[version]'2.38.0' }
        $script:sdk
    }
    function Get-Module { $script:sdk }
    function Get-Command { [pscustomobject]@{ Module=$script:sdk } }
    function Set-MgRequestContext {
        param($MaxRetry,$ClientTimeout)
        Check-Gate
        Check ($MaxRetry -eq 0 -and $ClientTimeout -eq 20) 'SDK retries disabled'
    }
    function Connect-MgGraph {
        param([switch]$Identity,$ClientId,$ContextScope,$Environment,[switch]$NoWelcome)
        Check-Gate
        $script:connects++
        Check ($Identity -and $NoWelcome -and $ClientId -ceq $client -and $ContextScope -ceq 'Process' -and
            $Environment -ceq 'Global') 'only explicit worker selector'
    }
    function Get-MgRequestContext {
        Check-Gate
        $script:policyReads++
        if ($script:policyError) { throw 'Synthetic policy unavailable' }
        return ,$script:policy
    }
    function Get-MgContext { Check-Gate; return ,$script:context }
    function Invoke-MgGraphRequest {
        Check-Gate
        $script:calls++
        if ($script:driftDuringCall) { $script:context.ClientId = $other }
        if ($script:transient -and $script:calls -eq 1) { throw '503' }
        'accepted'
    }
    function Start-Sleep {
        $script:sleeps++
        Check (-not [Threading.Monitor]::IsEntered($script:IgaGraphGate)) 'sleep outside SDK critical section'
        if ($script:driftDuringSleep) { $script:context.TenantId = $other }
    }
    function Add-IgaWarning {}
    $client = '11111111-1111-4111-8111-111111111111'
    $tenant = '22222222-2222-4222-8222-222222222222'
    $principal = '33333333-3333-4333-8333-333333333333'
    $other = '44444444-4444-4444-8444-444444444444'
    function Reset-Fixture {
        $script:IgaGraphSession = $null
        $script:IgaGraphInvalid = $false
        $script:policy = [pscustomobject]@{ MaxRetry=0 }
        $script:policyReads = 0
        $script:policyError = $false
        $script:IgaContext = @{ pendingMutationApprovals=1 }
        $script:IgaReconciliationLock = @{ mode='test' }
        $script:calls = $script:sleeps = $script:connects = 0
        $script:transient = $script:driftDuringSleep = $script:driftDuringCall = $false
        $env:IGA_MANAGED_IDENTITY_CLIENT_ID = $client
        $env:IGA_MANAGED_IDENTITY_PRINCIPAL_ID = $principal
        $env:IGA_MANAGED_IDENTITY_TENANT_ID = $tenant
        $script:context = [pscustomobject]@{
            ClientId=$client; ManagedIdentityId=$client; TenantId=$tenant; AuthType='ManagedIdentity'
            TokenCredentialType='ManagedIdentity'; ContextScope='Process'; Environment='Global'
        }
    }
    function Read-Worker { Invoke-IgaGraphRequest GET '/fixture' }
    function Write-Worker { Invoke-IgaGraphRequest PATCH '/fixture' @{} }
    function Expect-Stop([scriptblock]$Action, [int]$Calls = 0) {
        $blocked = $false
        try { & $Action | Out-Null } catch { $blocked = [bool]$_.Exception.Data['IgaGraphInvalid'] }
        Check ($blocked -and $script:IgaGraphInvalid -and !$script:IgaGraphSession -and $script:calls -eq $Calls) 'drift invalidates session'
        $count = $script:connects
        $blocked = $false
        try { Read-Worker | Out-Null } catch { $blocked = [bool]$_.Exception.Data['IgaGraphInvalid'] }
        Check ($blocked -and $script:connects -eq $count -and $script:calls -eq $Calls) 'no silent recovery'
    }

    Reset-Fixture
    Check ((Read-Worker) -eq 'accepted' -and (Write-Worker) -eq 'accepted' -and
        $script:calls -eq 2 -and $script:connects -eq 1) 'valid context reused for approved PATCH'
    foreach ($name in 'CLIENT','TENANT','PRINCIPAL') {
        $setting = "IGA_MANAGED_IDENTITY_${name}_ID"
        foreach ($value in '', 'invalid', ([guid]::Empty.ToString()), " $client") {
            Reset-Fixture
            [Environment]::SetEnvironmentVariable($setting,$value)
            Expect-Stop { Write-Worker }
            Check (!$script:connects) 'incomplete configuration before auth'
        }
        Reset-Fixture
        Connect-IgaGraph
        [Environment]::SetEnvironmentVariable($setting,$other)
        Expect-Stop { Write-Worker }
    }
    foreach ($field in 'ClientId','ManagedIdentityId','TenantId','AuthType','TokenCredentialType','ContextScope','Environment') {
        foreach ($case in 'missing','array','wrong') {
            Reset-Fixture
            Connect-IgaGraph
            switch ($case) {
                missing { $script:context.PSObject.Properties.Remove($field) }
                array { $script:context.$field = @($script:context.$field) }
                wrong { $script:context.$field = $other }
            }
            Expect-Stop { Write-Worker }
        }
    }
    foreach ($case in 'cleared','delegated','many','reload','module','other-runspace','both') {
        Reset-Fixture
        Connect-IgaGraph
        switch ($case) {
            cleared { $script:context = $null }
            delegated { $script:context = $script:context.PSObject.Copy(); $script:context.AuthType = 'Delegated' }
            many { $script:context = @($script:context,$script:context) }
            reload { Import-IgaGraphModule | Out-Null }
            module { $script:sdk = $script:sdk.PSObject.Copy() }
            other-runspace { [AppDomain]::CurrentDomain.SetData($script:IgaGraphGate,'changed') }
            both {
                $env:IGA_MANAGED_IDENTITY_CLIENT_ID = $other
                $script:context.ManagedIdentityId = $script:context.ClientId = $other
            }
        }
        Expect-Stop { Write-Worker }
    }
    Reset-Fixture
    $script:context.ManagedIdentityId = $other
    Expect-Stop { Write-Worker }
    Reset-Fixture
    $script:transient = $true
    Check ((Read-Worker) -eq 'accepted' -and $script:calls -eq 2 -and $script:sleeps -eq 1) 'stable read retry'
    Reset-Fixture
    $script:transient = $script:driftDuringSleep = $true
    Expect-Stop { Read-Worker } 1
    Reset-Fixture
    $script:driftDuringCall = $true
    Expect-Stop { Write-Worker } 1
    Reset-Fixture
    $script:transient = $true
    $failed = $false
    try { Write-Worker } catch { $failed = $_.Exception.Message -eq '503' }
    Check ($failed -and $script:calls -eq 1 -and !$script:sleeps) 'uncertain mutation never repeated'
    Reset-Fixture
    Connect-IgaGraph
    $original = $script:context
    $script:context = $original.PSObject.Copy()
    Check (-not [object]::ReferenceEquals($original,$script:context) -and
        ($original | ConvertTo-Json) -ceq ($script:context | ConvertTo-Json)) 'identical values, different object'
    Expect-Stop { Write-Worker }
    foreach ($case in 'changed','missing','null','text','array','multiple','error') {
        Reset-Fixture
        Connect-IgaGraph
        switch ($case) {
            changed { $script:policy.MaxRetry = 2 }
            missing { $script:policy = [pscustomobject]@{} }
            null { $script:policy = $null }
            text { $script:policy.MaxRetry = '0' }
            array { $script:policy.MaxRetry = @(0) }
            multiple { $script:policy = @($script:policy,$script:policy) }
            error { $script:policyError = $true }
        }
        Expect-Stop { Write-Worker }
        Check ($script:policyReads -ge 1) "checked live SDK retry policy on $case"
    }
    Reset-Fixture
    Connect-IgaGraph
    $before = $script:policyReads
    Check ((Write-Worker) -eq 'accepted' -and $script:policyReads -gt $before -and $script:calls -eq 1) 'stable object and zero retries'
    Write-Host "IGA worker identity offline tests passed ($script:checks assertions)."
}
