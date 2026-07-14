[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$SolutionId,

    [string]$OutputPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path $PSScriptRoot -Parent
$configRoot = Join-Path $repoRoot 'src\config'

$solutionFiles = Get-ChildItem -Path (Join-Path $configRoot 'solutions') -Filter '*.json' | Sort-Object Name
$solutions = @($solutionFiles | ForEach-Object { Get-Content -Raw -Path $_.FullName | ConvertFrom-Json -Depth 100 })
$solution = @($solutions | Where-Object { $_.id -eq $SolutionId }) | Select-Object -First 1
if ($null -eq $solution) {
    throw "Unknown solution '$SolutionId'."
}

$policyTemplates = (Get-Content -Raw -Path (Join-Path $configRoot 'policy-templates.json') | ConvertFrom-Json -Depth 100).templates
$workflowScenarios = (Get-Content -Raw -Path (Join-Path $configRoot 'workflow-scenarios.json') | ConvertFrom-Json -Depth 100).scenarios

$recommendedPolicyTemplateIds = @()
$policyProperty = $solution.PSObject.Properties['recommendedPolicyTemplateIds']
if ($null -ne $policyProperty -and $null -ne $policyProperty.Value) {
    $recommendedPolicyTemplateIds = @($policyProperty.Value)
}

$recommendedWorkflowScenarioIds = @()
$workflowProperty = $solution.PSObject.Properties['recommendedWorkflowScenarioIds']
if ($null -ne $workflowProperty -and $null -ne $workflowProperty.Value) {
    $recommendedWorkflowScenarioIds = @($workflowProperty.Value)
}

$result = [ordered]@{
    solution = $solution
    recommendedPolicyTemplates = @(
        $policyTemplates | Where-Object { $recommendedPolicyTemplateIds -contains $_.id }
    )
    recommendedWorkflowScenarios = @(
        $workflowScenarios | Where-Object { $recommendedWorkflowScenarioIds -contains $_.id }
    )
}

$json = $result | ConvertTo-Json -Depth 100
if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $json
    return
}

$directory = Split-Path -Parent $OutputPath
if (-not [string]::IsNullOrWhiteSpace($directory) -and -not (Test-Path -Path $directory)) {
    [void](New-Item -ItemType Directory -Path $directory -Force)
}

Set-Content -Path $OutputPath -Value $json -Encoding UTF8
Write-Host "Exported blueprint for solution '$SolutionId' to $OutputPath"
