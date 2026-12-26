#Requires -Version 7.6
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
class HttpResponseContext {
    [System.Net.HttpStatusCode]$StatusCode
    [hashtable]$Headers
    [string]$Body
}
$root = Split-Path $PSScriptRoot -Parent
$corePath = Join-Path $root 'src/modules/IgaCore/IgaCore.psm1'
$core = Import-Module $corePath -Force -PassThru
Import-Module (Join-Path $root 'src/modules/IgaHttp/IgaHttp.psm1') -Force
$global:igaRuntimeCalls = [Collections.Generic.List[string]]::new()
$script:checks = 0
function Assert-Runtime { param([bool]$Condition, [string]$Name) $script:checks++; if (-not $Condition) { throw "Runtime validation assertion failed: $Name" } }
function Push-OutputBinding { param($Name, $Value) $global:igaRuntimeResponse = $Value }
function Invoke-IgaReconciliation {
    param($PlanOnly, $RequestedSolutionIds, $ExecutionMode)
    $global:igaRuntimeCalls.Add("reconcile:$PlanOnly")
    [pscustomobject]@{ status = 'succeeded' }
}
function Get-IgaLatestRunReport { $global:igaRuntimeCalls.Add('report'); throw 'FORBIDDEN_REPORT_READ' }
& $core {
    function script:Connect-IgaGraph { throw 'FORBIDDEN_GRAPH_AUTHENTICATION' }
    function script:Invoke-IgaGraphRequest { throw 'FORBIDDEN_GRAPH_REQUEST' }
    function script:Get-IgaStorageToken { throw 'FORBIDDEN_STORAGE_TOKEN' }
    function script:Invoke-RestMethod { throw 'FORBIDDEN_HTTP' }
    function script:Invoke-WebRequest { throw 'FORBIDDEN_HTTP' }
}
function Invoke-RuntimeRequest {
    param([object]$Body, [int]$ExpectedStatus, [string]$RawBody)
    $global:igaRuntimeResponse = $null
    $request = [pscustomobject]@{ Body = $Body }
    if ($PSBoundParameters.ContainsKey('RawBody')) { $request | Add-Member -NotePropertyName RawBody -NotePropertyValue $RawBody }
    $captured = & {
        # Keep the imported real modules/transport tripwires; execute the actual HTTP script.
        function Import-Module {
            param($Name, [switch]$Force)
            if ($Name -notin @($corePath, (Join-Path $root 'src/modules/IgaHttp/IgaHttp.psm1'))) { throw 'UNEXPECTED_MODULE_IMPORT' }
        }
        & (Join-Path $root 'src/reconcileHttp/run.ps1') -Request $request -TriggerMetadata @{}
    } *>&1 | Out-String
    Assert-Runtime ($null -ne $global:igaRuntimeResponse) 'HTTP response produced'
    Assert-Runtime ([int]$global:igaRuntimeResponse.StatusCode -eq $ExpectedStatus) "HTTP $ExpectedStatus"
    Assert-Runtime ($captured -notmatch 'PRIVATE_RUNTIME_CANARY') 'failure output redacted'
    Assert-Runtime ($global:igaRuntimeResponse.Body -notmatch 'PRIVATE_RUNTIME_CANARY') 'failure response redacted'
    $global:igaRuntimeResponse.Body | ConvertFrom-Json
}
$originalMode = $env:IGA_STAGED_PILOT_MODE
$originalClient = $env:IGA_MANAGED_IDENTITY_CLIENT_ID
$originalPrincipal = $env:IGA_MANAGED_IDENTITY_PRINCIPAL_ID
$originalTenant = $env:IGA_MANAGED_IDENTITY_TENANT_ID
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('iga-runtime-test-' + [guid]::NewGuid().ToString('N'))
try {
    foreach ($mode in @($null, 'false', 'TRUE ')) {
        $env:IGA_STAGED_PILOT_MODE = $mode
        $response = Invoke-RuntimeRequest @{ runtimeValidationOnly = $true } 409
        Assert-Runtime ($response.error -eq 'runtime_validation_requires_staged_pilot') 'staged pilot is mandatory'
    }
    $env:IGA_STAGED_PILOT_MODE = 'true'
    foreach ($value in @('true', 1, $null)) {
        $null = Invoke-RuntimeRequest @{ runtimeValidationOnly = $value } 400
    }
    foreach ($body in '{"runtimeValidationOnly":[]}', '{"runtimeValidationOnly":{}}') {
        $null = Invoke-RuntimeRequest $body 400
    }
    foreach ($field in 'planOnly', 'operatorSummary', 'notificationContract', 'solutionIds', 'executionMode') {
        $request = @{ runtimeValidationOnly = $true }
        $request[$field] = switch ($field) { 'solutionIds' { ,@() }; 'executionMode' { 'reconcile' }; default { $true } }
        $response = Invoke-RuntimeRequest $request 400
        Assert-Runtime ($response.error -eq 'runtime_validation_requires_exclusive_request') 'workload options cannot be combined'
    }
    $null = Invoke-RuntimeRequest '{"runtimeValidationOnly":true,"RUNTIMEVALIDATIONONLY":false}' 400
    foreach ($raw in @(
        '{"planOnly":true,"solutionIds":["one"],"solutionIds":[]}',
        '{"planOnly":true,"executionMode":"discovery","executionMode":"reconcile"}',
        '{"planOnly":true,"runtimeValidationOnly":true,"runtimeValidationOnly":false}'
    )) {
        $response = Invoke-RuntimeRequest -Body @{planOnly=$true} -ExpectedStatus 400 -RawBody $raw
        Assert-Runtime ($response.error -ceq 'invalid_request_body') 'duplicate raw fields cannot be hidden by a parsed request object'
    }
    foreach ($body in @(
        '{"planOnly":true,"solutionIds":null}',
        '{"planOnly":true,"solutionIds":{}}',
        '{"planOnly":true,"solutionIds":[[]]}',
        '{"planOnly":true,"solutionIds":[["one"]]}',
        '{"planOnly":true,"solutionIds":[true]}',
        '{"planOnly":true,"solutionIds":[""]}'
    )) {
        $response = Invoke-RuntimeRequest $body 400
        Assert-Runtime ($response.error -ceq 'invalid_solution_ids') 'malformed selector rejected before workload execution'
    }
    Assert-Runtime ($global:igaRuntimeCalls.Count -eq 0) 'invalid requests have no workload calls'
    Assert-Runtime ($null -eq (& $core { Get-Module Microsoft.Graph.Authentication })) 'invalid requests do not import the SDK'

    $response = Invoke-RuntimeRequest @{ runtimeValidationOnly = $true } 200
    Assert-Runtime ($response.mode -eq 'runtimeValidationOnly' -and $response.status -eq 'succeeded') 'runtime receipt'
    Assert-Runtime ([version]$response.powershell -ge [version]'7.6' -and ([version]$response.dotnet).Major -ge 10) 'actual supported runtime'
    Assert-Runtime ($response.graphAuthenticationVersion -eq '2.38.0' -and $response.commandBindingsVerified) 'real vendored SDK loaded'
    Assert-Runtime ($global:igaRuntimeCalls.Count -eq 0) 'diagnostic has no workload calls'
    Assert-Runtime ($global:igaRuntimeResponse.Body -notmatch 'ModuleBase|[A-Z]:\\|/home/|tenant|token') 'receipt omits paths and identities'
    Assert-Runtime (@($response.PSObject.Properties).Count -eq 7) 'bounded receipt shape'
    Assert-Runtime (-not (& $core { $script:IgaGraphSession })) 'diagnostic does not mark Graph authenticated'

    $sdkModule = & $core { Get-Module Microsoft.Graph.Authentication }
    & $core { Assert-IgaGraphSdk (Get-Module Microsoft.Graph.Authentication) }
    foreach ($binding in @(
        @{ Version = [version]'0.0'; Base = $sdkModule.ModuleBase },
        @{ Version = $sdkModule.Version; Base = 'unrelated-module' },
        @{ Version = $sdkModule.Version; Base = $sdkModule.ModuleBase.ToUpperInvariant() }
    )) {
        try {
            & $core {
                param($Version, $Base)
                $script:bindingVersion = $Version
                $script:bindingBase = $Base
                function script:Get-Command {
                    param($Name, $ErrorAction)
                    [pscustomobject]@{ Version = $script:bindingVersion; Module = [pscustomobject]@{ ModuleBase = $script:bindingBase } }
                }
            } $binding.Version $binding.Base
            $response = Invoke-RuntimeRequest @{ runtimeValidationOnly = $true } 500
            Assert-Runtime ($response.error -eq 'reconciliation_failed') 'wrong command bindings cannot produce success'
            $bindingFailure = & $core { try { $null = Get-IgaRuntimeStatus } catch { $_.Exception.Message } }
            Assert-Runtime ($bindingFailure -eq 'Graph authentication command binding does not match the vendored module.') 'binding mismatch is the actual failure boundary'
        }
        finally { & $core { Remove-Item Function:Get-Command } }
    }

    foreach ($body in @(@{ planOnly = $true }, @{ planOnly = $true; runtimeValidationOnly = $false }, @{ planOnly = $true; solutionIds = @() })) {
        $null = Invoke-RuntimeRequest $body 200
    }
    Assert-Runtime (($global:igaRuntimeCalls -join ',') -eq 'reconcile:True,reconcile:True,reconcile:True') 'missing and false options and empty selector retain ordinary path'
    $env:IGA_STAGED_PILOT_MODE = 'false'
    $null = Invoke-RuntimeRequest @{} 200
    Assert-Runtime ($global:igaRuntimeCalls[-1] -eq 'reconcile:False') 'ordinary default apply selection is unchanged outside staged pilot'
    $env:IGA_STAGED_PILOT_MODE = 'true'
    $global:igaRuntimeCalls.Clear()
    $importer = & $core { (Get-Command Import-IgaGraphModule).ScriptBlock }
    try {
        & $core { function script:Import-IgaGraphModule { throw 'PRIVATE_RUNTIME_CANARY' } }
        $response = Invoke-RuntimeRequest @{ runtimeValidationOnly = $true } 500
        Assert-Runtime ($response.error -eq 'reconciliation_failed') 'import failure remains a sanitized failure'
    }
    finally { & $core { param($Body) Set-Item Function:Import-IgaGraphModule $Body } $importer }

    # The actual shared loader must fail if the local SDK is missing/corrupt, even with a good SDK already loaded.
    New-Item -ItemType Directory -Path (Join-Path $fixture 'IgaCore') | Out-Null
    Copy-Item $corePath, (Join-Path (Split-Path $corePath -Parent) 'IgaLease.ps1'), (Join-Path (Split-Path $corePath -Parent) 'IgaPermissions.ps1') -Destination (Join-Path $fixture 'IgaCore')
    $isolatedCore = Import-Module (Join-Path $fixture 'IgaCore/IgaCore.psm1') -Force -PassThru
    foreach ($case in 'missing', 'corrupt') {
        if ($case -eq 'corrupt') {
            $sdk = Join-Path $fixture 'Microsoft.Graph.Authentication/2.38.0'
            New-Item -ItemType Directory -Path $sdk -Force | Out-Null
            Set-Content (Join-Path $sdk 'Microsoft.Graph.Authentication.psd1') 'not a valid manifest'
        }
        $failed = $false
        try { $null = & $isolatedCore { Get-IgaRuntimeStatus } }
        catch { $failed = $true }
        Assert-Runtime $failed "$case vendored SDK cannot borrow the ambient SDK"
    }
    Assert-Runtime ($global:igaRuntimeCalls.Count -eq 0) 'failures have no workload calls'
    $core = Import-Module $corePath -Force -PassThru
    $env:IGA_MANAGED_IDENTITY_PRINCIPAL_ID = '22222222-2222-4222-8222-222222222222'
    $env:IGA_MANAGED_IDENTITY_TENANT_ID = '33333333-3333-4333-8333-333333333333'
    $env:IGA_MANAGED_IDENTITY_CLIENT_ID = '11111111-1111-4111-8111-111111111111'
    & $core {
        $script:runtimeOriginalImporter = (Get-Command Import-IgaGraphModule).ScriptBlock
        function script:Import-IgaGraphModule {
            $global:igaRuntimeCalls.Add('import')
            & $script:runtimeOriginalImporter
        }
        $registerAuthenticationStubs = {
            # These commands deliberately replace the SDK. Check real bindings separately.
            function script:Assert-IgaGraphSdk {}
            $script:runtimeWorkerContext = [pscustomobject]@{
                ClientId=$env:IGA_MANAGED_IDENTITY_CLIENT_ID; ManagedIdentityId=$env:IGA_MANAGED_IDENTITY_CLIENT_ID
                TenantId=$env:IGA_MANAGED_IDENTITY_TENANT_ID; AuthType='ManagedIdentity'
                TokenCredentialType='ManagedIdentity'; ContextScope='Process'; Environment='Global'
            }
            function script:Get-MgContext { $script:runtimeWorkerContext }
            function script:Set-MgRequestContext {
                param($MaxRetry, $ClientTimeout)
                if ($MaxRetry -ne 0 -or $ClientTimeout -ne 20) { throw 'Unexpected request settings.' }
                $global:igaRuntimeCalls.Add('request-settings')
            }
            function script:Connect-MgGraph {
                param([switch]$Identity, $ClientId, [switch]$NoWelcome)
                if (-not $Identity -or -not $NoWelcome -or $ClientId -ne $env:IGA_MANAGED_IDENTITY_CLIENT_ID) { throw 'Unexpected identity binding.' }
                $global:igaRuntimeCalls.Add('connect')
            }
        }
        & $registerAuthenticationStubs
        Connect-IgaGraph
        Connect-IgaGraph
        Remove-Item Function:Set-MgRequestContext, Function:Connect-MgGraph, Function:Get-MgContext
        $diagnostic = Get-IgaRuntimeStatus
        if ($diagnostic.status -ne 'succeeded' -or $script:IgaGraphSession) { throw 'SDK diagnostic reload left stale connection state.' }
        & $registerAuthenticationStubs
        $blocked = $false
        try { Connect-IgaGraph } catch { $blocked = [bool]$_.Exception.Data['IgaGraphInvalid'] }
        if (-not $blocked) { throw 'Diagnostic reload did not stop the active worker.' }
    }
    Assert-Runtime (($global:igaRuntimeCalls -join ',') -eq 'import,request-settings,connect,import') 'diagnostic reload invalidates the cached session without reconnecting'
    Write-Host "IGA runtime-only checks passed ($script:checks assertions; actual HTTP entrypoint and real SDK import)."
}
finally {
    $env:IGA_STAGED_PILOT_MODE = $originalMode
    $env:IGA_MANAGED_IDENTITY_CLIENT_ID = $originalClient
    $env:IGA_MANAGED_IDENTITY_PRINCIPAL_ID = $originalPrincipal
    $env:IGA_MANAGED_IDENTITY_TENANT_ID = $originalTenant
    if (Test-Path $fixture) {
        $resolved = [IO.Path]::GetFullPath($fixture)
        $prefix = Join-Path ([IO.Path]::GetTempPath()) 'iga-runtime-test-'
        if (-not $resolved.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { throw 'Unexpected runtime fixture cleanup path.' }
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
