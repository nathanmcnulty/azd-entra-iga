# Microsoft.Graph.Authentication provenance

The Function package vendors `Microsoft.Graph.Authentication` version **2.42.0** from the [PowerShell Gallery](https://www.powershellgallery.com/packages/Microsoft.Graph.Authentication/2.42.0). No other Microsoft Graph PowerShell modules are vendored or required.

- Upstream project: [microsoftgraph/msgraph-sdk-powershell](https://github.com/microsoftgraph/msgraph-sdk-powershell)
- Package source: PowerShell Gallery
- Package version: `2.42.0`
- Gallery package SHA-256: `25b730d422c9fd41e10543ed524794a16a501ad47d300dfbb8ea861c30f3b802`
- License: [MIT](https://github.com/microsoftgraph/msgraph-sdk-powershell/blob/dev/LICENSE)
- Integrity manifest: `Microsoft.Graph.Authentication.integrity.json`

The integrity manifest records every packaged file, byte length, and SHA-256 digest. Run `pwsh ./scripts/Test-GraphAuthenticationIntegrity.ps1` before packaging. To intentionally refresh the same installed bytes, run `pwsh ./scripts/Update-GraphAuthenticationIntegrity.ps1`. To update upstream, review the release and license, then run `pwsh ./scripts/Update-VendoredGraphAuthentication.ps1 -Version <version>` and commit the module directory, provenance version, and regenerated manifest together.
