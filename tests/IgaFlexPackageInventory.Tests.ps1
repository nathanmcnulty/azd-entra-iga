#Requires -Version 7.6
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Assert-Rejected([string]$Hook, [string]$Reason) {
    try { & $Hook }
    catch {
        if (!$_.Exception.Message.StartsWith($Reason, [StringComparison]::Ordinal)) { throw }
        return
    }
    throw "Expected rejection by $Hook for $Reason"
}

$root = Split-Path $PSScriptRoot -Parent
$fixture = [IO.Directory]::CreateTempSubdirectory('iga-package-')
try {
    # Simulate an extracted source archive without Git or any real local settings.
    $scripts = New-Item -ItemType Directory -Path (Join-Path $fixture.FullName 'scripts')
    $src = New-Item -ItemType Directory -Path (Join-Path $fixture.FullName 'src')
    foreach ($file in 'Test-IgaFlexPackage.ps1','flex-package-files.txt','assert-flex-package-modes.sh','predeploy.ps1') {
        Copy-Item -LiteralPath (Join-Path $root "scripts/$file") -Destination $scripts.FullName
    }
    Set-Content (Join-Path $scripts.FullName 'IgaOperatorTargetGuard.ps1') "throw 'Target guard reached'"
    $hook = Join-Path $scripts.FullName 'Test-IgaFlexPackage.ps1'
    $deploy = Join-Path $scripts.FullName 'predeploy.ps1'
    $inventory = Join-Path $scripts.FullName 'flex-package-files.txt'
    if (@(Get-Content -LiteralPath $inventory).Count -ne 99) { throw 'Review the changed runtime package inventory.' }
    # Use independent synthetic names. Never use a manifest entry as a write destination.
    $fixtureFiles = @('host.json', 'config/profiles.json', 'modules/.signature.p7s')
    Set-Content -LiteralPath $inventory -Value $fixtureFiles
    foreach ($file in $fixtureFiles) {
        $path = Join-Path $src.FullName $file
        [void][IO.Directory]::CreateDirectory((Split-Path $path -Parent))
        [IO.File]::WriteAllText($path, '{}')
        if (!$IsWindows) { [IO.File]::SetUnixFileMode($path, [IO.UnixFileMode][Convert]::ToInt32('644', 8)) }
    }
    $private = Join-Path $src.FullName 'local.settings.json'
    Set-Content -LiteralPath $private 'fixture'
    if (!$IsWindows) { [IO.File]::SetUnixFileMode($private, [IO.UnixFileMode][Convert]::ToInt32('600', 8)) }
    & $hook
    Assert-Rejected $deploy 'Target guard reached'
    foreach ($extra in 'appsettings.json','AppSettings.json','config/local.settings.json','.overlay','modules/extra.psm1') {
        $path = Join-Path $src.FullName $extra
        Set-Content -LiteralPath $path 'synthetic'
        Assert-Rejected $hook 'Unexpected Flex package input'
        Assert-Rejected $deploy 'Unexpected Flex package input'
        Remove-Item -LiteralPath $path -Force
    }
    $extraDirectory = New-Item -ItemType Directory -Path (Join-Path $src.FullName 'node_modules')
    Assert-Rejected $hook 'Unexpected directory'
    Remove-Item -LiteralPath $extraDirectory.FullName
    $required = Join-Path $src.FullName 'host.json'
    Remove-Item -LiteralPath $required
    Assert-Rejected $hook 'Required Flex package input is missing'
    if (!$IsWindows) {
        [void](New-Item -ItemType SymbolicLink -Path $required -Target $private)
        Assert-Rejected $hook 'Links are not allowed'
        if ([IO.File]::GetUnixFileMode($private) -ne [Convert]::ToInt32('600', 8)) { throw 'Private settings mode changed.' }
    }
    Add-Content -LiteralPath $inventory 'host.json'
    Assert-Rejected $hook 'Invalid or duplicate'
    Write-Host 'Flex package inventory, source archive and predeploy checks passed.'
}
finally { Remove-Item -LiteralPath $fixture.FullName -Recurse -Force }
