[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$TemplateId,

    [string]$OutputPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path $PSScriptRoot -Parent
$templatePath = Join-Path $repoRoot 'src\config\policy-templates.json'
$templateConfig = Get-Content -Raw -Path $templatePath | ConvertFrom-Json -Depth 100
$template = @($templateConfig.templates | Where-Object { $_.id -eq $TemplateId }) | Select-Object -First 1
if ($null -eq $template) {
    throw "Unknown policy template '$TemplateId'."
}

$json = ($template | ConvertTo-Json -Depth 100)
if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $json
    return
}

$directory = Split-Path -Parent $OutputPath
if (-not [string]::IsNullOrWhiteSpace($directory) -and -not (Test-Path -Path $directory)) {
    [void](New-Item -ItemType Directory -Path $directory -Force)
}

Set-Content -Path $OutputPath -Value $json -Encoding UTF8
Write-Host "Exported policy template '$TemplateId' to $OutputPath"
