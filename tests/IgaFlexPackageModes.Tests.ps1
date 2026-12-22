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

        foreach ($case in @(
            @{ Mode = '640'; Expected = '-rw-r-----' }
            @{ Mode = '604'; Expected = '-rw----r--' }
            @{ Mode = '044'; Expected = '----r--r--' }
        )) {
            & chmod $case.Mode host.json
            if ($LASTEXITCODE -ne 0) { throw "Could not set host.json mode $($case.Mode)." }
            $result = (& sh $hook 2>&1 | Out-String)
            if ($LASTEXITCODE -ne 1 -or $result -notmatch 'not readable by the worker: ./host.json') {
                throw "Expected packaging to reject host.json mode $($case.Mode) before creating a ZIP."
            }
            if ((Get-Item -LiteralPath 'host.json').UnixMode -cne $case.Expected) {
                throw 'Package validation changed the checkout permissions.'
            }
        }
        Write-Host 'Flex packaging mode validation passed.'
    }
    finally { Pop-Location }
}
finally { Remove-Item -LiteralPath $fixture.FullName -Recurse -Force }
exit 0
