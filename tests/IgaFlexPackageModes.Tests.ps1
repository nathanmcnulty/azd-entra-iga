#Requires -Version 7.6
$ErrorActionPreference = 'Stop'
if (-not ($IsLinux -or $IsMacOS)) { return }

$fixture = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString()))
$hook = Join-Path $PSScriptRoot '../scripts/assert-flex-package-modes.sh'
try {
    Push-Location -LiteralPath $fixture.FullName
    try {
        Set-Content -LiteralPath 'host.json' -Value '{}'
        Set-Content -LiteralPath 'local.settings.json' -Value '{}'
        & chmod 644 host.json
        if ($LASTEXITCODE -ne 0) { throw 'Could not set readable host.json mode.' }
        & chmod 600 local.settings.json
        if ($LASTEXITCODE -ne 0) { throw 'Could not set fixture local.settings.json mode.' }
        & sh $hook
        if ($LASTEXITCODE -ne 0) { throw 'Readable payload with private local settings was rejected.' }

        & chmod 640 host.json
        if ($LASTEXITCODE -ne 0) { throw 'Could not set restrictive host.json mode.' }
        $result = (& sh $hook 2>&1 | Out-String)
        if ($LASTEXITCODE -ne 1 -or $result -notmatch 'not readable by the worker: ./host.json') {
            throw 'Expected packaging to reject the unreadable host.json before creating a ZIP.'
        }
        if ((Get-Item -LiteralPath 'host.json').UnixMode -notmatch '^[-]rw-r-----$') {
            throw 'Package validation changed the checkout permissions.'
        }
        Write-Host 'Flex packaging mode validation passed.'
    }
    finally { Pop-Location }
}
finally { Remove-Item -LiteralPath $fixture.FullName -Recurse -Force }
exit 0
