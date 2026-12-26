# Identity and authentication

## Administrator authority

The deployment operator needs Azure deployment and role-assignment authority in the selected subscription. A separate **Global Administrator or Privileged Role Administrator** must grant or assign the selected Microsoft Graph application permissions to the Function identity. Optional capabilities also require the feature operator to have effective authority for entitlement management, enterprise application assignments, and PIM for Groups. These are separate responsibilities.

## Authentication flow

Hooks reuse the selected Azure CLI identity and acquire resource-specific tokens in process. Use standard `azd auth login`, `az login`, `Connect-AzAccount`, or normal operating-system broker/browser authentication. Never use device-code authentication. Stop on account, tenant, subscription, audience, consent, or authorization mismatch.

## Graph permissions

The Function App uses a managed identity and Microsoft Graph REST through `Microsoft.Graph.Authentication` + `Invoke-MgGraphRequest`.

ARM supplies the attached Function identity’s client, principal and tenant IDs. The worker requests that client explicitly and checks the Global, Process-scoped managed identity context on every Graph attempt. A changed configuration, replaced or mutated context, or SDK reload invalidates the session. The worker checks that the live SDK retry limit is zero before each write. Only GET requests can retry. The SDK selector and client ID cannot attest the principal. Provider evidence tying the deployed identity to its principal, tenant and effective permissions remains required before enabling writes.

On Linux Flex Consumption, PowerShell managed dependencies are not supported for this workload. The app vendors `Microsoft.Graph.Authentication` under `src\modules\` and imports it explicitly at runtime.

The vendored dependency is pinned to version `2.38.0`. Its PowerShell Gallery source, upstream MIT license, exact packaged file inventory, sizes, and SHA-256 digests are documented under `src\modules\Microsoft.Graph.Authentication.PROVENANCE.md` and `src\modules\Microsoft.Graph.Authentication.integrity.json`. No other Graph PowerShell modules are included in the Function package.

This runtime dependency is distinct from the optional `graph-delegated-authentication` component in `azd-reference`. That component coordinates an operator-selected delegated Graph session; it is not vendored or used here. The permission-grant script retains its local, subscription-bound Azure CLI cached-token path; it does not adopt the separate coordinator or add a component lock. Supply the trusted tenant/subscription and exact Function/identity selectors explicitly. Also supply `-ExpectedOperatorObjectId` and `-ExpectedOperatorAccount`, or private process environment values `IGA_EXPECTED_OPERATOR_OBJECT_ID` and `IGA_EXPECTED_OPERATOR_ACCOUNT`; automatic post-provision grants use the same environment values. Missing selectors fail closed. Run the grant tool in a fresh PowerShell process: any inherited Graph context is refused without replacement.

Before Graph requests, the token must match the expected tenant/object, Global Graph audience and current validity, and contain delegated `AppRoleAssignment.ReadWrite.All`, an application-read scope (`Application.Read.All`, `Application.ReadWrite.All`, `Directory.Read.All` or `Directory.ReadWrite.All`) and a self-read scope (`User.Read`, `User.Read.All`, `User.ReadWrite` or `User.ReadWrite.All`). Existing broader listed alternatives are accepted; the tool never requests scopes, starts a login, switches accounts or obtains consent. These operator scopes are separate from the Function application roles below. The [Graph assignment API documents its permission requirements](https://learn.microsoft.com/en-us/graph/api/serviceprincipal-post-approleassignments).

The pinned SDK must establish a Global, Process-scoped UserProvidedAccessToken context. A fixed GET `/v1.0/me?$select=id,userPrincipalName` must return the expected object and account before grant enumeration and again immediately before each assignment POST, alongside renewed token-validity and exact ARM-target checks. Graph validates the bearer token; local claim checks do not verify a signature or prove effective administrator roles. A mismatch, read failure or expiry stops the operation without an alternate authentication route. No token or raw probe result is logged. Offline tests do not prove live consent or native workload behavior.

The managed identity's Microsoft Graph **application** permissions follow the enabled selection:

| Selection | Permissions |
| --- | --- |
| Any non-empty selection | `Group.ReadWrite.All`, `GroupMember.Read.All`, `User.Read.All` |
| At least one secure-app solution | Also `Application.ReadWrite.All` and `AppRoleAssignment.ReadWrite.All` |
| Secure-app or enabled user-group access-package sync | Also `EntitlementManagement.ReadWrite.All` |
| Explicitly empty profiles and solutions | No roles; the grant tool stops before SDK import or Graph token acquisition |

The default `starter-core` selection retains its existing six-role set. A department-only selection requests the three group/user roles and does not read or create an access catalog. A user-group solution with access-package sync adds entitlement management without adding application or app-role write authority. Device-based access-package sync is rejected before reconciliation effects. Conditional foundation declarations are shared by the grant resolver and runtime catalog selection; they do not authorize consent.

These app roles are not granted by Azure RBAC or by the feature-operation roles. The tenant-wide Graph consent/assignment step must be completed by a **Global Administrator or Privileged Role Administrator**. If `IGA_AUTO_GRANT_GRAPH_PERMISSIONS=true`, the post-provision hook attempts the step with a Microsoft Graph token obtained from the selected Azure CLI session; if it is disabled, use the staged procedure in [operations](operations.md#staged-plan-only-deployment) before enabling reconciliation.

When you enable `device-attribute-core`, the grant script also adds:

- `Device.Read.All`

When `IGA_PIM_GROUP_CONFIG_JSON` contains a configuration for a selected secure-app solution, the grant script also adds `PrivilegedAccess.ReadWrite.AzureADGroup`. Unselected configurations add no role. PIM for Groups additionally depends on tenant licensing, API availability, and the caller's effective authorization. Those limitations are recorded as capability results and do not abort unrelated reconciliation.

Follow the [staged grant procedure](operations.md#review-and-grant-graph-roles) to pass the reviewed deployment selection and verify the exact Function, managed identity and operator before granting roles.

If `IGA_AUTO_GRANT_GRAPH_PERMISSIONS=true`, the post-provision hook will attempt that step automatically during `azd up`. The grant step now resolves the selected profiles and solutions first, so optional device permissions are only requested when those solutions are enabled.

The tool adds missing selected roles; it does not revoke existing grants. Review legacy assignments separately rather than treating a narrower selection as automatic cleanup. Source/inventory validation does not establish effective managed-identity access or a native workload pass.

## Workload identities

| Identity | Responsibility | Boundary |
| --- | --- | --- |
| Function user-assigned managed identity | Microsoft Graph reconciliation | Receives only the application roles resolved for enabled solutions |
| Logic App user-assigned managed identity | Calls the reconcile endpoint | Accepted only when its client and principal IDs match Function authorization |
| Current azd/Azure CLI principal | Deployment and optional post-deploy invocation | Included only when `IGA_ALLOW_LOCAL_POSTDEPLOY_CALLER=true` |

The default Function audience is Azure Resource Manager for ARM-native managed-identity and Azure CLI token acquisition. Tenants with an application-registration lifecycle should replace it with a dedicated API application and app role as documented in [solutions](solutions.md#policy-and-logic-app-scaffolds).

## Security boundaries

- No Function host key is retrieved or retained as an authorization fallback.
- Tokens, request bodies, member IDs, raw Graph payloads, and provider error text are excluded from health telemetry.
- Bootstrap identities must resolve to enabled member users; guest, disabled, ambiguous, or missing identities are skipped and reported.
- Matching names are not ownership. Unmanaged collisions fail closed.
- The vendored Graph authentication module is pinned and integrity-checked.
