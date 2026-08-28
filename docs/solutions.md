# Solutions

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
