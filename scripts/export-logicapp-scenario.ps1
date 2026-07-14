[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$ScenarioId,

    [string]$OutputPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path $PSScriptRoot -Parent
$scenarioPath = Join-Path $repoRoot 'src\config\workflow-scenarios.json'
$scenarioConfig = Get-Content -Raw -Path $scenarioPath | ConvertFrom-Json -Depth 100
$scenario = @($scenarioConfig.scenarios | Where-Object { $_.id -eq $ScenarioId }) | Select-Object -First 1
if ($null -eq $scenario) {
    throw "Unknown workflow scenario '$ScenarioId'."
}

$result = [ordered]@{
    id = $scenario.id
    displayName = $scenario.displayName
    description = $scenario.description
    supportedSolutionKinds = @($scenario.supportedSolutionKinds)
    parameterHints = $scenario.parameterHints
    definition = $scenario.definition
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
Write-Host "Exported workflow scenario '$ScenarioId' to $OutputPath"
