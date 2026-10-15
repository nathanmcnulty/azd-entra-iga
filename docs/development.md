# Development

## Development and validation

The test suite is dependency-free and does not contact Azure or Microsoft Graph. It exercises Graph pagination and retry semantics, Blob lease concurrency, ownership safeguards, additive bootstrap membership, assignment filtering, discovery and partial-failure paths, durable reports, HTTP payload/error contracts, bounded operator summaries and notification envelopes, dynamic-rule escaping, metadata parsing, and Graph permission selection.

```powershell
pwsh .\tests\IgaCore.Tests.ps1
pwsh .\scripts\Test-Repository.ps1
az bicep build --file .\infra\main.bicep --stdout | Out-Null
```

`Test-Repository.ps1` also parses PowerShell and JSON, verifies config references and private helper scope, rejects tracked generated output, compares runtime solution selection with permission-grant selection, and verifies the vendored module integrity manifest. GitHub Actions runs the same checks on pull requests.

It also runs `IgaGrantModule.Tests.ps1` in clean PowerShell 7.6+ processes. The
permission-grant entry point imports the exact SDK version recorded in the
integrity manifest from its versioned repository path. The fixtures stop at a
stubbed token boundary and reject a missing vendored module despite an ambient
installation. They do not request tokens, connect to Graph, grant roles, or
qualify the separate delegated-session coordinator.

The deployed Flex Consumption Function is pinned to PowerShell 7.6. CI compiles
the complete template and runs `IgaRuntimeTemplate.Tests.ps1` against the emitted
ARM JSON so the FC1 plan and Function runtime cannot drift apart unnoticed.

When updating the vendored `Microsoft.Graph.Authentication` SDK, review the upstream release and license first, then run:

```powershell
pwsh .\scripts\Update-VendoredGraphAuthentication.ps1 -Version <version>
```

Commit the updated module files, provenance version, and regenerated integrity manifest together. The Function deployment excludes tests and repository documentation through `.funcignore`, while retaining only the application modules and config required at runtime.

This updater does not install or update the optional `azd-reference` delegated-session coordinator. That component has separate source ownership and would require its own immutable component lock, consumer adapter, and offline tenant, environment, account, scope, and probe tests before use.

To enable only specific solutions:

```powershell
azd env set IGA_PROFILE_IDS ""
azd env set IGA_SOLUTION_IDS "dynamic-department,secure-app-azure-cli"
azd up
```

To enable the broader self-building user or device profiles:

```powershell
azd env set IGA_PROFILE_IDS "starter-core,user-attribute-core,device-attribute-core"
azd up
```

To preview intended changes without applying them after deployment:

```powershell
$body = @{ planOnly = $true } | ConvertTo-Json
$token = az account get-access-token --resource $env:IGA_FUNCTION_AUTH_AUDIENCE --query accessToken --output tsv
Invoke-RestMethod -Method Post -Uri "https://<functionapp>.azurewebsites.net/api/reconcile" -Authentication Bearer -Token (ConvertTo-SecureString $token -AsPlainText -Force) -ContentType 'application/json' -Body $body
```

The current Azure CLI principal must be present in the Function authorization policy. Set `IGA_RUN_POSTDEPLOY_RECONCILE=false` to opt out of local postdeploy invocation. If postdeploy remains enabled while `IGA_ALLOW_LOCAL_POSTDEPLOY_CALLER=false`, the hook fails before token acquisition with configuration guidance; there is no shared-key fallback. Azure Functions Core Tools does not emulate App Service Authentication, so the local HTTP trigger remains host-anonymous for development and must not be exposed beyond the local machine.

## Publication

Before publishing, validate every relative link, scan for credentials and device-code authentication, initialize the public template in a fresh directory, use the staged plan-only path in a disposable environment, and confirm hosted CI passes. Keep `main` deployable because the quickstart does not pin a release.
