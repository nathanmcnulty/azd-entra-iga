#Requires -Version 7.6
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
    [string]$CompiledTemplatePath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$template = Get-Content -Raw -LiteralPath $CompiledTemplatePath | ConvertFrom-Json -Depth 100 -AsHashtable
$powerShellRuntimes = [System.Collections.Generic.List[object]]::new()
$flexSkus = [System.Collections.Generic.List[object]]::new()

function Find-IgaCompiledRuntimeContract {
    param([AllowNull()][object]$Node, [string]$Path = '')

    if ($null -eq $Node) { return }
    if ($Node -is [System.Collections.IDictionary]) {
        if ($Node.Contains('runtime') -and $Node.runtime -is [System.Collections.IDictionary] -and $Node.runtime.Contains('name') -and [string]$Node.runtime.name -ceq 'powershell') {
            $version = if ($Node.runtime.Contains('version')) { [string]$Node.runtime.version } else { '' }
            $powerShellRuntimes.Add([pscustomobject]@{ path="$Path/runtime"; version=$version }) | Out-Null
        }
        if ($Node.Contains('sku') -and $Node.sku -is [System.Collections.IDictionary]) {
            $sku = if ($Node.sku.Contains('value') -and $Node.sku.value -is [System.Collections.IDictionary]) { $Node.sku.value } else { $Node.sku }
            if ($sku.Contains('name') -and $sku.Contains('tier') -and [string]$sku.name -ceq 'FC1' -and [string]$sku.tier -ceq 'FlexConsumption') {
                $flexSkus.Add([pscustomobject]@{ path="$Path/sku"; name=[string]$sku.name; tier=[string]$sku.tier }) | Out-Null
            }
        }
        foreach ($key in $Node.Keys) { Find-IgaCompiledRuntimeContract -Node $Node[$key] -Path "$Path/$key" }
        return
    }
    if ($Node -is [System.Collections.IEnumerable] -and $Node -isnot [string]) {
        $index = 0
        foreach ($item in $Node) {
            Find-IgaCompiledRuntimeContract -Node $item -Path "$Path/$index"
            $index++
        }
    }
}

Find-IgaCompiledRuntimeContract -Node $template
if ($flexSkus.Count -lt 1) { throw 'The compiled deployment does not contain an FC1 Flex Consumption plan.' }
if ($powerShellRuntimes.Count -ne 1) { throw "Expected exactly one compiled PowerShell Function runtime configuration; found $($powerShellRuntimes.Count)." }
if ($powerShellRuntimes[0].version -cne '7.6') { throw "Expected compiled PowerShell runtime 7.6; found '$($powerShellRuntimes[0].version)'." }
$apiModules = @($template.resources | Where-Object { $_.type -ceq 'Microsoft.Resources/deployments' -and $_.name -ceq 'reconciler' })
if ($apiModules.Count -ne 1) { throw 'Expected exactly one compiled reconciler deployment.' }
$worker = $apiModules[0].properties.parameters
$settings = $worker.appSettings.value
$attachment = $worker.identityId.value
$site = @($apiModules[0].properties.template.resources | Where-Object { $_.name -ceq 'site' })
$storage = $site[0].properties.parameters.appSettingsKeyValuePairs.value
if (-not $storage.Contains("'IGA_PERSISTENCE_MODE', 'blob'") -or
    -not $storage.Contains("'AzureWebJobsStorage__clientId', parameters('identityClientId')") -or
    -not $storage.Contains("'AzureWebJobsStorage__credential', 'managedidentity'") -or
    $storage -cnotmatch "'IGA_BLOB_SERVICE_URI', (?<blob>reference\(resourceId\('Microsoft\.Storage/storageAccounts', parameters\('storageAccountName'\)\), '[^']+'\)\.primaryEndpoints\.blob), " -or
    -not $storage.Contains("'AzureWebJobsStorage__blobServiceUri', $($Matches.blob),")) {
    throw 'Storage must select the attached client and the deployed Blob service.'
}
$ids = $site[0].properties.parameters.managedIdentities.value.userAssignedResourceIds
$identity = @($template.resources | Where-Object { $_.name -ceq 'managedIdentity' })
if ($ids.Count -ne 1 -or $ids[0] -cne "[parameters('identityId')]" -or
    $attachment -cnotlike "*'managedIdentity'*outputs.resourceId.value*" -or
    $settings.IGA_MANAGED_IDENTITY_CLIENT_ID -cne $attachment.Replace('.outputs.resourceId.', '.outputs.clientId.') -or
    $worker.identityClientId.value -cne $settings.IGA_MANAGED_IDENTITY_CLIENT_ID -or
    $settings.IGA_MANAGED_IDENTITY_PRINCIPAL_ID -cne $attachment.Replace('.outputs.resourceId.', '.outputs.principalId.') -or
    $identity.Count -ne 1 -or $identity[0].properties.parameters.name.value -cne "[variables('resolvedManagedIdentityName')]" -or
    $settings.IGA_MANAGED_IDENTITY_TENANT_ID -cnotmatch "'Microsoft\.ManagedIdentity/userAssignedIdentities', variables\('resolvedManagedIdentityName'\)\), '[^']+'\)\.tenantId\]$") {
    throw 'Worker identity settings must follow the attached Function UAMI.'
}
$authSettings = @($apiModules[0].properties.template.resources | Where-Object { $_.type -ceq 'Microsoft.Web/sites/config' -and $_.name -clike '*authsettingsV2*' })
if ($authSettings.Count -ne 1) { throw 'Expected exactly one compiled Function authentication configuration.' }
$siteDependency = "[resourceId('Microsoft.Resources/deployments', 'site')]"
if (-not $authSettings[0].Contains('dependsOn') -or @($authSettings[0].dependsOn) -cnotcontains $siteDependency) {
    throw 'Function authentication must wait for the site deployment to complete.'
}

Write-Output "Compiled Flex Function runtime and authentication-order checks passed (FC1/FlexConsumption, PowerShell $($powerShellRuntimes[0].version))."
