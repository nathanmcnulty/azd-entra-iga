#Requires -Version 7.6
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$checker = Join-Path $root 'scripts/Test-IgaPermissionInventory.ps1'
function az { throw 'Permission inventory must not invoke Azure CLI.' }
function azd { throw 'Permission inventory must not invoke Azure Developer CLI.' }
function Invoke-RestMethod { throw 'Permission inventory must not make HTTP requests.' }
function Invoke-WebRequest { throw 'Permission inventory must not make HTTP requests.' }
& $checker
$temporary = Join-Path ([IO.Path]::GetTempPath()) ('iga-permission-inventory-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $temporary | Out-Null
$checks = 0
try {
    foreach ($variant in @('missing-role','extra-role','duplicate-role','stale-hash','unsafe-path','wrong-default','wrong-scope','wrong-principal','unrelated-evidence')) {
        $inventory = Get-Content -Raw (Join-Path $root 'azd-permissions.json') | ConvertFrom-Json -Depth 100
        switch ($variant) {
            'missing-role' { $inventory.requirements = @($inventory.requirements | Select-Object -Skip 1) }
            'extra-role' { $inventory.requirements[0].permission = 'Unreviewed.Permission.All' }
            'duplicate-role' { $inventory.requirements = @($inventory.requirements) + $inventory.requirements[0] }
            'stale-hash' { $inventory.requirements[0].evidence[0].sha256 = '0' * 64 }
            'unsafe-path' { $inventory.requirements[0].evidence[0].path = '../outside.json' }
            'wrong-default' { $inventory.requirements[0].defaultEnabled = $false }
            'wrong-scope' { $inventory.requirements[0].scope = 'one user only' }
            'wrong-principal' { $inventory.requirements[0].principal = 'deployer' }
            'unrelated-evidence' {
                $inventory.requirements[0].evidence[0].path = 'docs/operations.md'
                $inventory.requirements[0].evidence[0].sha256 = (Get-FileHash (Join-Path $root 'docs/operations.md')).Hash.ToLowerInvariant()
            }
        }
        $path = Join-Path $temporary "$variant.json"
        $inventory | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $path
        $rejected = $false
        try { & $checker -InventoryPath $path | Out-Null } catch { $rejected = $true }
        if (-not $rejected) { throw "Inventory accepted negative control: $variant" }
        $checks++
    }
} finally {
    $resolved = [IO.Path]::GetFullPath($temporary)
    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\','/') + [IO.Path]::DirectorySeparatorChar
    if (-not $resolved.StartsWith($tempRoot,[StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetFileName($resolved) -notlike 'iga-permission-inventory-*') { throw 'Unsafe temporary cleanup path.' }
    Remove-Item -LiteralPath $resolved -Recurse -Force
}
Write-Output "Permission inventory negative controls passed ($checks rejected; no cloud operations)."
