Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

class HttpResponseContext {
    [System.Net.HttpStatusCode]$StatusCode
    [hashtable]$Headers
    [string]$Body
}

$root = Split-Path $PSScriptRoot -Parent
$localSettings = (Get-Content (Join-Path $root 'src/local.settings.example.json') -Raw |
    ConvertFrom-Json -AsHashtable).Values
$expectedLocalSettings = @{
    FUNCTIONS_WORKER_RUNTIME = 'powershell'
    FUNCTIONS_WORKER_RUNTIME_VERSION = '7.6'
    AzureWebJobsStorage = 'UseDevelopmentStorage=true'
    'AzureWebJobs.reconcileTimer.Disabled' = 'true'
    'AzureWebJobs.discoveryTimer.Disabled' = 'true'
    IGA_AUTO_GRANT_GRAPH_PERMISSIONS = 'false'
    IGA_RUN_POSTDEPLOY_RECONCILE = 'false'
    IGA_STAGED_PILOT_MODE = 'true'
    IGA_PROFILE_IDS = ''
    IGA_SOLUTION_IDS = 'dynamic-department'
}
foreach ($setting in $expectedLocalSettings.GetEnumerator()) {
    if (-not $localSettings.Contains($setting.Key) -or
        $localSettings[$setting.Key] -cne $setting.Value) {
        throw "The local settings example must set '$($setting.Key)' to '$($setting.Value)'."
    }
}

$originalMode = $env:IGA_STAGED_PILOT_MODE
$originalAutoGrant = $env:IGA_AUTO_GRANT_GRAPH_PERMISSIONS
$originalPostdeploy = $env:IGA_RUN_POSTDEPLOY_RECONCILE
$originalResourceGroup = $env:AZURE_RESOURCE_GROUP_NAME
$originalFunctionName = $env:AZURE_FUNCTION_NAME
$originalStorageName = $env:AZURE_FUNCTION_STORAGE_ACCOUNT_NAME
$originalSubscription = $env:AZURE_SUBSCRIPTION_ID
$originalTenant = $env:AZURE_TENANT_ID

try {
    foreach ($staged in @($true, $false)) {
        $env:IGA_STAGED_PILOT_MODE = if ($staged) { 'true' } else { 'false' }

        foreach ($timer in @('reconcileTimer', 'discoveryTimer')) {
            $global:timerCalls = 0
            $global:timerPlanOnly = $true
            $global:timerMode = ''
            $path = Join-Path $root "src/$timer/run.ps1"
            & {
                function Import-Module { param($Name, [switch]$Force) }
                function Invoke-IgaReconciliation {
                    param([bool]$PlanOnly, [string]$ExecutionMode)
                    $global:timerCalls++
                    $global:timerPlanOnly = $PlanOnly
                    $global:timerMode = $ExecutionMode
                }
                & $path ([pscustomobject]@{ IsPastDue = $false }) | Out-Null
            }
            $expectedCalls = if ($staged) { 0 } else { 1 }
            if ($global:timerCalls -ne $expectedCalls) { throw "$timer called reconciliation $($global:timerCalls) times with staged=$staged; expected $expectedCalls." }
            if (-not $staged -and ($global:timerPlanOnly -or $global:timerMode -ne $(if ($timer -eq 'reconcileTimer') { 'maintenance' } else { 'discovery' }))) {
                throw "$timer did not retain its normal non-plan execution mode."
            }
        }
    }

    $httpPath = Join-Path $root 'src/reconcileHttp/run.ps1'
    foreach ($case in @(
        @{ staged = 'true'; body = [pscustomobject]@{ planOnly = $false }; status = [System.Net.HttpStatusCode]::Conflict; calls = 0 },
        @{ staged = 'true'; body = $null; status = [System.Net.HttpStatusCode]::Conflict; calls = 0 },
        @{ staged = 'true'; body = [pscustomobject]@{ planOnly = $true }; status = [System.Net.HttpStatusCode]::OK; calls = 1 },
        @{ staged = 'false'; body = [pscustomobject]@{ planOnly = $false }; status = [System.Net.HttpStatusCode]::OK; calls = 1 },
        @{ staged = 'true'; body = [pscustomobject]@{ planOnly = $true; solutionIds = @('unavailable') }; status = [System.Net.HttpStatusCode]::BadRequest; calls = 1 }
    )) {
        $env:IGA_STAGED_PILOT_MODE = $case.staged
        $global:response = $null
        $global:httpCalls = 0
        $global:httpPlanOnly = $null
        $request = [pscustomobject]@{ Body = $case.body }
        & {
            function Import-Module { param($Name, [switch]$Force) }
            function ConvertFrom-IgaRequestBody { param($Body) return $Body }
            function Invoke-IgaReconciliation {
                param([bool]$PlanOnly, [string[]]$RequestedSolutionIds, [string]$ExecutionMode)
                $global:httpCalls++
                $global:httpPlanOnly = $PlanOnly
                if ($RequestedSolutionIds -contains 'unavailable') {
                    throw [System.ArgumentException]::new('Synthetic selection error.', 'RequestedSolutionIds')
                }
                [pscustomobject]@{ status = 'succeeded'; planOnly = $PlanOnly }
            }
            function Push-OutputBinding { param($Name, $Value) $global:response = $Value }
            function New-IgaSanitizedErrorResponse { param($ErrorId) throw "Unexpected handler error: $ErrorId" }
            & $httpPath -Request $request -TriggerMetadata @{}
        }
        if ($null -eq $global:response -or $global:response.StatusCode -ne $case.status -or $global:httpCalls -ne $case.calls) {
            throw "HTTP staged=$($case.staged), planOnly=$($case.body.planOnly) returned unexpected status or called reconciliation."
        }
        if ($case.status -eq [System.Net.HttpStatusCode]::BadRequest -and
            ($global:response.Body | ConvertFrom-Json).error -cne 'solution_ids_not_enabled') {
            throw 'HTTP did not return the bounded solution selection error.'
        }
        if ($global:httpCalls -eq 1 -and $global:httpPlanOnly -ne [bool]$case.body.planOnly) {
            throw 'HTTP planOnly value was not forwarded to reconciliation.'
        }
    }

    $env:IGA_STAGED_PILOT_MODE = 'true'
    $env:IGA_AUTO_GRANT_GRAPH_PERMISSIONS = 'true'
    $env:IGA_RUN_POSTDEPLOY_RECONCILE = 'true'
    $env:AZURE_RESOURCE_GROUP_NAME = 'test-rg'
    $env:AZURE_FUNCTION_NAME = 'test-function'
    $env:AZURE_SUBSCRIPTION_ID = '11111111-1111-4111-8111-111111111111'
    $env:AZURE_TENANT_ID = '22222222-2222-4222-8222-222222222222'
    $env:AZURE_FUNCTION_STORAGE_ACCOUNT_NAME = $null
    $global:externalCalls = 0
    & {
        function az {
            $global:externalCalls++
            if ($args[0] -ne 'rest') { throw 'Unexpected Azure CLI call.' }
            $global:LASTEXITCODE = 0
            @{ id = '/subscriptions/11111111-1111-4111-8111-111111111111'; subscriptionId = '11111111-1111-4111-8111-111111111111'; tenantId = '22222222-2222-4222-8222-222222222222'; state = 'Enabled'; displayName = 'fixture' } | ConvertTo-Json -Compress
        }
        function Invoke-RestMethod { $global:externalCalls++; throw 'Unexpected HTTP call.' }
        & (Join-Path $root 'scripts/postprovision.ps1') | Out-Null
        & (Join-Path $root 'scripts/postdeploy.ps1') | Out-Null
    }
    if ($global:externalCalls -ne 1) { throw 'Staged hooks did not retain one fresh subscription guard while skipping grants and reconciliation.' }

    $env:AZURE_FUNCTION_STORAGE_ACCOUNT_NAME = 'teststorage'
    $global:externalCalls = 0
    & {
        function az {
            $global:externalCalls++
            $global:LASTEXITCODE = 0
            if ($args[0] -eq 'rest') {
                return @{ id = '/subscriptions/11111111-1111-4111-8111-111111111111'; subscriptionId = '11111111-1111-4111-8111-111111111111'; tenantId = '22222222-2222-4222-8222-222222222222'; state = 'Enabled'; displayName = 'fixture' } | ConvertTo-Json -Compress
            }
        }
        function Start-Sleep { throw 'Unexpected storage readiness retry.' }
        & (Join-Path $root 'scripts/postprovision.ps1') | Out-Null
    }
    if ($global:externalCalls -ne 2) { throw 'Staged post-provision skipped the target guard or deployment-storage readiness check.' }
    $env:AZURE_FUNCTION_STORAGE_ACCOUNT_NAME = $null

    $env:IGA_STAGED_PILOT_MODE = 'false'
    $env:IGA_RUN_POSTDEPLOY_RECONCILE = 'false'
    & (Join-Path $root 'scripts/postdeploy.ps1') | Out-Null

    $templateJson = if (-not [string]::IsNullOrWhiteSpace($env:IGA_BICEP_EXE)) {
        & $env:IGA_BICEP_EXE build (Join-Path $root 'infra/main.bicep') --stdout
    }
    else {
        & az bicep build --file (Join-Path $root 'infra/main.bicep') --stdout
    }
    if ($LASTEXITCODE -ne 0) { throw 'Main Bicep build failed.' }
    $template = $templateJson | ConvertFrom-Json -Depth 100
    $app = $template.resources | Where-Object name -eq 'reconciler'
    $settings = $app.properties.parameters.appSettings.value
    foreach ($name in @('IGA_STAGED_PILOT_MODE', 'AzureWebJobs.reconcileTimer.Disabled', 'AzureWebJobs.discoveryTimer.Disabled')) {
        if ($settings.$name -ne "[parameters('igaStagedPilotMode')]") { throw "Bicep does not bind $name to staged-pilot mode." }
    }
    $logicAppDeployment = $template.resources | Where-Object name -eq 'logicApps'
    if ($logicAppDeployment.properties.parameters.stagedPilotMode.value -ne "[equals(parameters('igaStagedPilotMode'), 'true')]") {
        throw 'Bicep does not pass staged-pilot mode to Logic Apps.'
    }
    $workflows = @($logicAppDeployment.properties.template.resources | Where-Object type -eq 'Microsoft.Logic/workflows')
    if ($workflows.Count -ne 2) { throw 'Expected both Logic App workflow definitions.' }
    foreach ($workflow in $workflows) {
        if ($workflow.properties.state -ne "[if(parameters('stagedPilotMode'), 'Disabled', 'Enabled')]") {
            throw "Logic App $($workflow.name) does not honor staged-pilot mode."
        }
    }

    Write-Output 'IGA staged-pilot entry-point and infrastructure checks passed.'
}
finally {
    $env:IGA_STAGED_PILOT_MODE = $originalMode
    $env:IGA_AUTO_GRANT_GRAPH_PERMISSIONS = $originalAutoGrant
    $env:IGA_RUN_POSTDEPLOY_RECONCILE = $originalPostdeploy
    $env:AZURE_RESOURCE_GROUP_NAME = $originalResourceGroup
    $env:AZURE_FUNCTION_NAME = $originalFunctionName
    $env:AZURE_FUNCTION_STORAGE_ACCOUNT_NAME = $originalStorageName
    $env:AZURE_SUBSCRIPTION_ID = $originalSubscription
    $env:AZURE_TENANT_ID = $originalTenant
}
