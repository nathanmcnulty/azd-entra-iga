# Configuration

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
| `IGA_RETIREMENT_APPROVALS_JSON` | Array of unique `approvalToken` and `action` pairs from the [current report](operations.md#retirement). Actions are `tombstone` or `delete` | `[]` |
| `IGA_GROUP_OWNER_OBJECT_IDS` | Comma-separated owner object IDs applied to managed groups | empty |
| `IGA_SECURE_APP_BOOTSTRAP_MEMBER_OBJECT_IDS` | Legacy comma-separated Entra user object IDs added to each secure-app allow-group | empty |
| `IGA_SECURE_APP_BOOTSTRAP_IDENTITY_REFERENCES` | Comma-separated Entra user object IDs or UPNs added to each secure-app allow-group | empty |
| `IGA_EMERGENCY_GROUP_ENABLED` | Creates one optional bootstrap/emergency group assigned across enabled restricted administrative apps | `false` |
| `IGA_EMERGENCY_GROUP_NAME_SEGMENT` | Name segment for the shared emergency group | `emergency-bootstrap` |
| `IGA_EMERGENCY_BOOTSTRAP_IDENTITY_REFERENCES` | Explicit enabled member-user object IDs or UPNs added to the emergency group | empty |
| `IGA_ACCESS_PACKAGE_POLICY_CONFIG_JSON` | Explicit access-package policy instances keyed by solution and template | `[]` |
| `IGA_PIM_GROUP_CONFIG_JSON` | Explicit opt-in PIM for Groups settings keyed by secure-app solution | `[]` |
| `IGA_DO_NOT_MANAGE_TAG` | Description marker that excludes an existing group from automation. The built-in marker always applies | `[iga:do-not-manage]` |
| `IGA_AUTO_GRANT_GRAPH_PERMISSIONS` | When `true`, the post-provision hook attempts to grant Graph app roles to the managed identity | `false` |
| `IGA_RUN_POSTDEPLOY_RECONCILE` | When `true`, the post-deploy hook invokes the HTTP reconcile function after code deployment | `true` |
| `IGA_STAGED_PILOT_MODE` | When `true`, disables both Function timers and Logic Apps, skips automatic Graph grants and post-deploy reconciliation, and allows only plan-only HTTP requests | `false` |
| `IGA_OPERATOR_NOTIFICATION_READ_ENABLED` | Allow authenticated callers to read a bounded notification projection of the existing latest report; never starts reconciliation | `false` |
| `IGA_OPERATOR_SUMMARY_TELEMETRY_ENABLED` | Emit a bounded post-run operator summary from timer runs for Azure Monitor queries | `false` |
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

## Common examples

Use only selected solutions, without layering the default profile:

```powershell
azd env set IGA_PROFILE_IDS ""
azd env set IGA_SOLUTION_IDS "dynamic-department,secure-app-azure-cli"
```

Enable broader native user and device discovery:

```powershell
azd env set IGA_PROFILE_IDS "starter-core,user-attribute-core,device-attribute-core"
```

Run `azd up` after reviewing the projected permissions and the tenant-write behavior.

## Automation

Noninteractive deployment requires preselected environment values and an already authorized identity. It cannot bypass Graph consent, Function caller authorization, mutation limits, ownership checks, retirement approval tokens, or the resource-group delete lock.
