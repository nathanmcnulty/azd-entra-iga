# azd Entra IGA

`azd-entra-iga` is an `azd`-first starter for provisioning Azure-hosted automation that creates and maintains Entra operational groups, access packages, and secure application assignments.

## What this starter includes

- **Azure Developer CLI + Bicep foundation** for a managed-identity-backed PowerShell Function App
- **Configuration-driven solution catalog** with stable string `solutionId` values and optional profiles
- **Dedicated access package catalog** with deterministic naming
- **Operational group reconciliation** for self-building user and device attribute groups
- **Secure app starter packages** for Azure CLI, Azure PowerShell, and Graph tools
- **Safe reruns with `azd up`** through idempotent infra and a desired-state reconciliation engine

## Architecture

The starter uses the runtime that best fits each scenario:

- **Native Entra dynamic groups** when Entra supports the rule directly
- **Logic Apps first** for future small event-driven workflows and custom extensions
- **Azure Functions** for heavier reconciliation and scheduled compare/apply operations

The first milestone in this repo implements the Function-based reconciliation foundation and the starter solution catalog. Logic Apps remain a first-class pattern in the config model, but the initial code path uses the reconciler so `azd up` can safely converge state.

> [!IMPORTANT]
> This is a starter implementation for controlled tenant pilots, not a turnkey least-privilege IGA product. `azd up` can create or update groups, access packages, app assignments, Logic Apps, and Graph permissions according to the selected profiles. Review the plan and required permissions before enabling additional profiles.

## Quickstart

Use an administrator who can deploy the Azure resources and approve the tenant permissions required by the selected solutions:

```powershell
azd init -t nathanmcnulty/azd-entra-iga && azd up
```

The default `starter-core` profile is the smallest supported starting point. Rerun `azd up` for idempotent updates; retirement and destructive teardown remain explicit operations. The resource-group delete lock is enabled by default, and `azd down` does not infer permission revocation or tenant-object retirement.

## Solution selection

Tenants opt into capabilities with **stable string IDs**, not numeric arrays.

### Environment variables

| Variable | Purpose | Default |
| --- | --- | --- |
| `IGA_NAME_PREFIX` | Prefix applied to groups, access packages, and catalog names | `iga-<azd-env>` |
| `IGA_CATALOG_DISPLAY_NAME` | Dedicated catalog display name | `<prefix>-catalog` |
| `IGA_SOLUTION_IDS` | Comma-separated solution IDs to enable directly | empty |
| `IGA_PROFILE_IDS` | Comma-separated profile IDs to expand into solutions | `starter-core` |
| `IGA_RECONCILE_SCHEDULE` | Timer schedule for the reconciler | `0 */30 * * * *` |
| `IGA_DISCOVERY_SCHEDULE` | Timer schedule for discovery-only runs | `0 10 2 * * *` |
| `IGA_STATE_CONTAINER_NAME` | Blob container used to persist per-solution state | `iga-state` |
| `IGA_REPORTS_CONTAINER_NAME` | Blob container used to persist latest and historical run reports | `iga-reports` |
| `IGA_RETIREMENT_GRACE_DAYS` | Days a stale discovered value waits before it is flagged for retirement approval | `14` |
| `IGA_MAX_MUTATIONS_PER_RUN` | Blocks a non-plan run before projected mutations exceed this total; `0` disables the limit | `100` |
| `IGA_MAX_MUTATIONS_PER_TARGET` | Blocks a non-plan run before projected mutations against one target exceed this value; `0` disables the limit | `25` |
| `IGA_INTUNE_BRIDGE_FAILURE_POLICY` | Intune source failure behavior: `warn`, `skip`, or `fail` | `warn` |
| `IGA_DEFENDER_BRIDGE_FAILURE_POLICY` | Defender source failure behavior: `warn`, `skip`, or `fail` | `warn` |
| `IGA_RETIREMENT_APPROVALS_JSON` | Explicit retirement approvals containing a report-issued `approvalToken` and `tombstone` or `delete` action | `[]` |
| `IGA_GROUP_OWNER_OBJECT_IDS` | Comma-separated owner object IDs applied to managed groups | empty |
| `IGA_SECURE_APP_BOOTSTRAP_MEMBER_OBJECT_IDS` | Legacy comma-separated Entra user object IDs added to each secure-app allow-group | empty |
| `IGA_SECURE_APP_BOOTSTRAP_IDENTITY_REFERENCES` | Comma-separated Entra user object IDs or UPNs added to each secure-app allow-group | empty |
| `IGA_EMERGENCY_GROUP_ENABLED` | Creates one optional bootstrap/emergency group assigned across enabled restricted administrative apps | `false` |
| `IGA_EMERGENCY_GROUP_NAME_SEGMENT` | Name segment for the shared emergency group | `emergency-bootstrap` |
| `IGA_EMERGENCY_BOOTSTRAP_IDENTITY_REFERENCES` | Explicit enabled member-user object IDs or UPNs added to the emergency group | empty |
| `IGA_ACCESS_PACKAGE_POLICY_CONFIG_JSON` | Explicit access-package policy instances keyed by solution and template | `[]` |
| `IGA_PIM_GROUP_CONFIG_JSON` | Explicit opt-in PIM for Groups settings keyed by secure-app solution | `[]` |
| `IGA_DO_NOT_MANAGE_TAG` | Description marker that excludes an existing group from automation | `[iga:do-not-manage]` |
| `IGA_AUTO_GRANT_GRAPH_PERMISSIONS` | When `true`, the post-provision hook attempts to grant Graph app roles to the managed identity | `false` |
| `IGA_RUN_POSTDEPLOY_RECONCILE` | When `true`, the post-deploy hook invokes the HTTP reconcile function after code deployment | `true` |
| `IGA_FUNCTION_AUTH_AUDIENCE` | Entra token audience used by Logic Apps and Azure CLI postdeploy | Azure Resource Manager |
| `IGA_FUNCTION_AUTH_REGISTRATION_CLIENT_ID` | Client ID owning the accepted audience; keep aligned with the audience | Azure Resource Manager |
| `IGA_ALLOW_LOCAL_POSTDEPLOY_CALLER` | Allow the current azd principal, through the Azure CLI public client, to invoke reconciliation | `true` |
| `IGA_FUNCTION_AUTH_ADDITIONAL_CLIENT_IDS` | Additional comma-separated caller application/client IDs | empty |
| `IGA_FUNCTION_AUTH_ADDITIONAL_PRINCIPAL_IDS` | Additional comma-separated caller principal object IDs | empty |
| `IGA_MONITORING_ALERTS_ENABLED` | Deploy reconciliation scheduled-query alerts | `true` |
| `IGA_MONITORING_ACTION_GROUP_IDS` | Optional comma-separated Azure Monitor action group resource IDs | empty |
| `IGA_MONITORING_EVALUATION_FREQUENCY` | Alert evaluation frequency | `PT5M` |
| `IGA_MONITORING_WINDOW_SIZE` | Alert query lookback window | `PT15M` |
| `IGA_MONITORING_SEVERITY` | Common Azure Monitor alert severity | `2` |
| `IGA_FAILED_RUN_ALERT_THRESHOLD` | Failed or partial runs required to alert | `1` |
| `IGA_STALE_LEASE_ALERT_THRESHOLD` | Concurrent skips required to flag a possibly stale lease | `3` |
| `IGA_AUTHORIZATION_WARNING_ALERT_THRESHOLD` | Authorization/capability warnings required to alert | `3` |
| `IGA_UNRESOLVED_BOOTSTRAP_ALERT_THRESHOLD` | Unresolved bootstrap identities required to alert | `1` |
| `IGA_PENDING_RETIREMENT_ALERT_THRESHOLD` | Retirement candidates beyond grace required to alert | `1` |
| `IGA_LARGE_MEMBERSHIP_CHANGE_ALERT_THRESHOLD` | Membership mutations in one run considered unexpectedly large | `25` |
| `IGA_ENABLE_DELETE_LOCK` | Protect the resource group with a `CanNotDelete` lock | `true` |
| `IGA_LOGICAPP_SCENARIO_IDS` | Comma-separated Logic App scenarios to deploy | `maintenance-webhook,daily-discovery-reconcile` |

### Built-in profile

`starter-core` expands to:

- `dynamic-department`
- `dynamic-jobtitle`
- `secure-app-azure-cli`
- `secure-app-azure-powershell`
- `secure-app-graph-tools`

Additional optional profiles:

- `user-attribute-core` for a broader self-building user catalog (`department`, `jobTitle`, `city`, `country`, `companyName`, `usageLocation`)
- `device-attribute-core` for native Entra device groups (`deviceOwnership`, `trustType`, `operatingSystem`, `deviceCategory`, `enrollmentProfileName`)
- `device-bridge-core` for the first Intune-backed bridge example (`bridge-device-compliance-state`)

## Azure resources

The Bicep foundation provisions:

- resource group
- storage account with retention/versioning and deployment-compatible access settings
- Application Insights + Log Analytics
- Flex Consumption plan
- user-assigned managed identity
- dedicated user-assigned managed identity for Azure-hosted workflow callers
- PowerShell Function App
- App Service Authentication authorization policy for the reconcile endpoint
- optional Azure Monitor scheduled-query alerts

It also creates the `iga-state` and `iga-reports` blob containers used by the reconciler for persisted solution state and historical run reporting.

## Discovery, maintenance, and persisted state

The reconciler now supports three execution modes:

- `reconcile` - run both discovery and maintenance
- `discovery` - discover and create/update self-building group definitions without bridge writebacks
- `maintenance` - skip native attribute discovery and only run maintenance paths such as access-package sync or bridge writeback

Each run writes or emits:

- `iga-reports/latest.json` plus a timestamped copy under `iga-reports/runs/`
- per-solution state under `iga-state/solutions/<solutionId>.json`
- a secret-free `health` summary and `IgaReconciliationHealth` Application Insights trace
- concurrent lock observations under `iga-reports/lock-observations/` without replacing the active run's `latest.json`

The state records discovered values, stale values, bridge assignments, retirement history, and the last successful execution mode. State version 1 is migrated in memory to version 2; plan-only runs report but do not persist the migration, and unknown future versions fail safely. Configuration files declare schema version 1 and future unknown versions are rejected rather than guessed.

Every report includes a projected mutation impact summary by action and target. Non-plan runs stop before the Graph request that would exceed `IGA_MAX_MUTATIONS_PER_RUN` or `IGA_MAX_MUTATIONS_PER_TARGET`; review a plan-only report before explicitly increasing either threshold.

Retirement is never triggered by elapsed time alone. After the grace period, the durable report emits a deterministic `approvalToken`. Copy that token into `IGA_RETIREMENT_APPROVALS_JSON` with action `tombstone` to pause the dynamic rule or `delete` to remove the exact automation-owned group. Approvals do not adopt unmanaged objects, and the reconciler never removes the Azure resource-group deletion lock.

## Graph permissions

The Function App uses a managed identity and Microsoft Graph REST through `Microsoft.Graph.Authentication` + `Invoke-MgGraphRequest`.

On Linux Flex Consumption, PowerShell managed dependencies are not supported for this workload. The app vendors `Microsoft.Graph.Authentication` under `src\modules\` and imports it explicitly at runtime.

The vendored dependency is pinned to version `2.38.0`. Its PowerShell Gallery source, upstream MIT license, exact packaged file inventory, sizes, and SHA-256 digests are documented under `src\modules\Microsoft.Graph.Authentication.PROVENANCE.md` and `src\modules\Microsoft.Graph.Authentication.integrity.json`. No other Graph PowerShell modules are included in the Function package.

The managed identity needs Microsoft Graph **application** permissions for the enabled solutions:

- `Application.ReadWrite.All`
- `AppRoleAssignment.ReadWrite.All`
- `EntitlementManagement.ReadWrite.All`
- `Group.ReadWrite.All`
- `GroupMember.Read.All`
- `User.Read.All`

When you enable `device-attribute-core`, the grant script also adds:

- `Device.Read.All`

When `IGA_PIM_GROUP_CONFIG_JSON` contains a configuration, the grant script also adds `PrivilegedAccess.ReadWrite.AzureADGroup`. PIM for Groups additionally depends on tenant licensing, API availability, and the caller's effective authorization. Those limitations are recorded as capability results and do not abort unrelated reconciliation.

Use the provided script after deployment if you want to grant them from your workstation:

```powershell
pwsh .\scripts\grant-graph-permissions.ps1 -ManagedIdentityPrincipalId <principal-id>
```

If `IGA_AUTO_GRANT_GRAPH_PERMISSIONS=true`, the post-provision hook will attempt that step automatically during `azd up`. The grant step now resolves the selected profiles and solutions first, so optional device permissions are only requested when those solutions are enabled.

## Starter solutions

### Operational groups

The attribute-group engine is now metadata-driven. Each solution can declare:

- object type (`user` or `device`)
- Graph select properties and value path for discovery
- the dynamic rule property to target
- guardrails such as `minMemberCount`, `maxDistinctValues`, and deny lists

The repo currently ships these self-building user attributes:

- `department`
- `jobTitle`
- `city`
- `country`
- `companyName`
- `usageLocation`

For each enabled user attribute solution, the reconciler will:

- enumerate distinct attribute values from Entra
- create one dynamic group per value

The repo also ships native self-building device attributes:

- `deviceOwnership`
- `trustType`
- `operatingSystem`
- `deviceCategory`
- `enrollmentProfileName`

For each enabled device attribute solution, the reconciler will:

- enumerate distinct device values from Entra `device` objects
- create one dynamic device group per value

These starter dynamic solutions intentionally stop at the **group foundation** layer. Dynamic groups are rule-driven, so they are not used as access-package-managed target groups in the starter config.

### Intune and Defender bridge pattern

Some useful attributes are **not** valid native dynamic-rule inputs even though Graph exposes them. Examples include:

- Intune `managedDevices.complianceState`
- Intune `managedDevices.deviceEnrollmentType`
- Defender device risk, exposure, and tags
- nested user data such as `employeeOrgData.costCenter`

The recommended pattern for those scenarios is:

1. discover the distinct values from Intune, Defender, or other sources
2. normalize and filter them with the same guardrails used for native attributes
3. write a stable marker into `device.extensionAttributes` or user extension attributes
4. let a native Entra dynamic rule target that extension attribute

That keeps the group catalog self-building while moving only the unsupported attribute calculation into automation.

The repo now includes `bridge-device-compliance-state` as the first bridge example. Every bridge must explicitly identify `bridgeSource` as `intune` or `defender`; unknown source families fail closed instead of inheriting a policy. `IGA_INTUNE_BRIDGE_FAILURE_POLICY` and `IGA_DEFENDER_BRIDGE_FAILURE_POLICY` control unavailable sources: `warn` records a degraded capability and warning, `skip` records an intentional skip without degrading unrelated work, and `fail` fails only that solution through the existing per-solution isolation.

For controlled teardown, first disable automatic postdeploy reconciliation and run a final plan-only reconciliation. Retirement approvals are bound to the exact managed group object ID as well as the solution and discovered value; a recreated or replaced group requires a new approval token. Retire Entra objects only through explicit report-issued approvals, then deliberately remove or disable the resource-group `CanNotDelete` lock before `azd down`. Repeated `azd up` does not remove the lock or infer teardown intent.

### Secure application packages

The secure app solutions:

- create a dedicated allow-group
- ensure the enterprise app exists in the tenant
- require assignment on the app
- assign the group to the app
- add the group to the dedicated catalog
- create an access package for that group

Requiring assignment is intentional for these commonly abused administrative clients. Users receive access by temporary allow-group membership, ideally through an access package and/or PIM for Groups. Set `IGA_SECURE_APP_BOOTSTRAP_IDENTITY_REFERENCES` to Entra user object IDs, UPNs, or both. The legacy `IGA_SECURE_APP_BOOTSTRAP_MEMBER_OBJECT_IDS` setting remains supported and is combined with the new setting.

Bootstrap references resolve through Microsoft Graph before membership changes. Only enabled member users are accepted; malformed, missing, ambiguous, guest, disabled, and otherwise unusable identities are skipped and recorded in the durable report's `identityResolution` collection. Reconciliation is additive and never removes existing members.

The opt-in restricted catalog includes Azure CLI, Azure PowerShell, Microsoft Graph PowerShell, Exchange Online PowerShell/REST administration, Microsoft Teams PowerShell, and SharePoint Online PowerShell. Each solution uses a stable solution ID and an exact configured first-party `appId`. The reconciler refuses ambiguous exact matches and reports missing principals rather than falling back to display-name matching or creating a principal by default. Azure Developer CLI is not modeled as a separate client because no authoritative distinct first-party app registration was verified; use the Azure CLI solution when `azd` authenticates through that client identity.

An optional shared emergency group can be enabled with `IGA_EMERGENCY_GROUP_ENABLED=true`. Its explicit identities are resolved with the same checks and are added to every enabled restricted app; existing membership is never removed.

### Access-package policy templates

Policies remain inert until `IGA_ACCESS_PACKAGE_POLICY_CONFIG_JSON` explicitly selects a solution and template. Shipped templates are `short-lived-admin-approval`, `manager-security-approval`, `administrator-assigned`, and `emergency-short-duration`. Requestors, approvers, and durations are tenant inputs, for example:

```json
[
  {
    "solutionId": "secure-app-azure-cli",
    "templateId": "short-lived-admin-approval",
    "requestorObjectIds": ["11111111-1111-1111-1111-111111111111"],
    "approverObjectIds": ["22222222-2222-2222-2222-222222222222"],
    "durationInDays": 1
  }
]
```

The reconciler marks policies with `[azd-entra-iga:policy:<templateId>]`, updates only policies carrying that exact ownership marker, and refuses unmanaged display-name collisions. It does not infer tenant scopes or approvers.

### PIM for Groups

PIM is opt-in per secure-app group. Principal and approver object IDs are explicit; activation and eligibility durations are bounded configuration:

```json
[
  {
    "solutionId": "secure-app-azure-cli",
    "principalObjectIds": ["11111111-1111-1111-1111-111111111111"],
    "accessId": "member",
    "eligibilityDurationDays": 30,
    "activationDurationHours": 1,
    "requireMfa": true,
    "requireJustification": true,
    "requireApproval": true,
    "approverObjectIds": ["22222222-2222-2222-2222-222222222222"],
    "authenticationContextId": "c1"
  }
]
```

Unsupported licensing, unavailable APIs, and insufficient authorization are isolated in the durable report's `capabilities` collection. They do not corrupt or roll back the other identity and access reconciliation paths.

**Migration:** `IGA_SECURE_APP_BOOTSTRAP_MEMBER_OBJECT_IDS` remains accepted, but its values are now resolved and validated as enabled member users. A legacy service-principal object ID in that variable is reported as unusable rather than added to groups.

## Config files

Runtime config is bundled with the Function App under `src\config\`:

- `foundation.json` - default profiles, Graph permissions, and baseline behavior
- `profiles.json` - profile-to-solution mapping
- `policy-templates.json` - reusable access-package request policy scaffolds
- `solutions\*.json` - individual solution definitions
- `workflow-scenarios.json` - reusable Logic App workflow scaffolds

Attribute-group solutions can use metadata such as:

- `objectType`
- `graphSelectProperties`
- `valuePath`
- `ruleProperty`
- `minMemberCount`
- `maxDistinctValues`
- `allowList` / `denyList`

Some solutions also include:

- `recommendedPolicyTemplateIds`
- `recommendedWorkflowScenarioIds`

Those recommendations are consumed by the export scripts under `scripts\`.

## Policy and Logic App scaffolds

This repo now ships scaffold assets for the scenarios that should stay tenant-specific instead of being deployed automatically:

- `policy-templates.json` for access-package request and approval patterns
- `workflow-scenarios.json` for lightweight Logic App definitions that call the reconcile endpoint

Export helpers:

```powershell
pwsh .\scripts\export-policy-template.ps1 -TemplateId short-lived-admin-approval
pwsh .\scripts\export-logicapp-scenario.ps1 -ScenarioId maintenance-webhook
pwsh .\scripts\export-solution-blueprint.ps1 -SolutionId secure-app-azure-cli
```

`export-solution-blueprint.ps1` resolves a solution plus its recommended policy templates and Logic App scenarios, which makes it easier to selectively adopt only the examples that fit a tenant.

The same workflow scenario catalog now also drives real Logic App deployments in Azure. By default, `azd up` provisions:

- `maintenance-webhook` - a request-triggered Logic App that posts a `maintenance` run to the reconcile endpoint
- `daily-discovery-reconcile` - a recurrence-triggered Logic App that posts a `discovery` run once per day

Those workflows pass an empty `solutionIds` array by default, which means the Function reconciler uses the currently enabled solution/profile configuration. Clear `IGA_LOGICAPP_SCENARIO_IDS` if you do not want the Logic Apps deployed.

Both workflows use the same dedicated user-assigned managed identity and request an Entra bearer token for `IGA_FUNCTION_AUTH_AUDIENCE`. The Function App requires HTTPS and App Service Authentication validates the audience, caller application, and caller principal object ID. No Function host key is retrieved, injected, or retained as a fallback.

The ARM-native default uses the Azure Resource Manager audience because managed identities and Azure CLI can obtain that token without creating tenant application objects during `azd up`. Authorization remains limited to the deployed workflow identity plus the current azd principal when `IGA_ALLOW_LOCAL_POSTDEPLOY_CALLER=true`. This is a migration boundary, not the final least-privilege audience: tenants with an application-registration lifecycle should provision a dedicated API application exposing a `Reconcile.Invoke` app role, assign that role to the workflow identity and approved automation principals, then set `IGA_FUNCTION_AUTH_AUDIENCE`, `IGA_FUNCTION_AUTH_REGISTRATION_CLIENT_ID`, and the allowed client/principal lists to those dedicated values.

## Safe updates with `azd up`

This starter is designed so `azd up` can be the normal update path:

1. Bicep updates Azure resources idempotently.
2. The Function App deployment updates the reconciliation code and bundled config.
3. The post-provision hook waits for Azure RBAC propagation and can grant missing Graph app roles.
4. The post-deploy hook triggers reconciliation only after the Function code is available.
5. The HTTP reconcile function also supports `planOnly=true` for dry-run style reporting.

That gives you one flow for first deployment, bug fixes, and incremental solution additions.

Set `IGA_PROFILE_IDS` to an explicit empty value when you want `IGA_SOLUTION_IDS` to be the complete selection rather than layering direct solutions on the default profile.

Reconciliation uses a blob lease to prevent overlapping timers, Logic Apps, or deployment hooks from mutating the same Entra state concurrently. Run reports include `succeeded`, `partial-failure`, `failed`, or concurrent-skip status and persist the current retirement candidates to `iga-reports/pending-approval.json`.

Azure Monitor rules query only the compact health trace. They cover failed/partial runs, repeated lock contention, authorization/capability warnings, unresolved bootstrap identities, retirement candidates beyond grace, and large membership changes. Action groups are optional; empty `IGA_MONITORING_ACTION_GROUP_IDS` still deploys evaluable alerts without notification endpoints. Health telemetry contains counts, statuses, warning codes, and timing only. It does not include bearer tokens, request bodies, member IDs, raw Graph payloads, or error text.

The resource-group delete lock is enabled by default. Set `IGA_ENABLE_DELETE_LOCK=false` and run `azd provision` before `azd down`, or remove the lock explicitly for disposable environments.

The self-building guardrails are meant to keep reruns resilient:

- value normalization trims and collapses whitespace before distincting
- deny lists suppress known junk values
- `minMemberCount` filters out one-off typos
- `maxDistinctValues` prevents accidental group explosions for high-cardinality attributes

## Usage

```powershell
azd auth login
azd env new <environment-name>
azd up
```

## Development and validation

The test suite is dependency-free and does not contact Azure or Microsoft Graph. It exercises Graph pagination and retry semantics, Blob lease concurrency, ownership safeguards, additive bootstrap membership, assignment filtering, discovery and partial-failure paths, durable reports, HTTP payload/error contracts, dynamic-rule escaping, metadata parsing, and Graph permission selection.

```powershell
pwsh .\tests\IgaCore.Tests.ps1
pwsh .\scripts\Test-Repository.ps1
az bicep build --file .\infra\main.bicep --stdout | Out-Null
```

`Test-Repository.ps1` also parses PowerShell and JSON, verifies config references and private helper scope, rejects tracked generated output, compares runtime solution selection with permission-grant selection, and verifies the vendored module integrity manifest. GitHub Actions runs the same checks on pull requests.

When updating the vendored authentication module, review the upstream release and license first, then run:

```powershell
pwsh .\scripts\Update-VendoredGraphAuthentication.ps1 -Version <version>
```

Commit the updated module files, provenance version, and regenerated integrity manifest together. The Function deployment excludes tests and repository documentation through `.funcignore`, while retaining only the application modules and config required at runtime.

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
