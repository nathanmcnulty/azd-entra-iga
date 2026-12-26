# Operations

## Staged plan-only deployment

To separate Azure deployment from tenant reconciliation:

```powershell
azd init -t nathanmcnulty/azd-entra-iga
azd env set IGA_STAGED_PILOT_MODE true
azd env set IGA_RUN_POSTDEPLOY_RECONCILE false
azd env set IGA_AUTO_GRANT_GRAPH_PERMISSIONS false
azd up
```

Staged-pilot mode deploys both Function timers and both Logic App workflows disabled, skips automatic Graph grants and post-deploy reconciliation, and rejects HTTP reconciliation unless `planOnly=true`. It does not grant Graph roles or make a plan safe to apply automatically. Keep the mode enabled while reviewing permissions and reports. For an existing deployment, disabling triggers does not cancel Function executions or Logic App runs already in progress; verify both have drained before relying on the mode. Set `IGA_STAGED_PILOT_MODE=false` and redeploy only after explicitly authorizing automatic non-plan runs and checking each workflow's pending trigger state. Re-enabling a disabled workflow can process unhandled trigger items.

### Reconciler package inputs

Use a fresh checkout or extracted source archive in a private staging
directory. On Linux use `umask 022` while materializing files. Azure Developer
CLI preserves Unix file modes in the ZIP. The POSIX check rejects runtime files
missing any owner, group or other read bit and leaves permissions unchanged.

The service checks `src/` against the case-sensitive
[runtime inventory](../scripts/flex-package-files.txt) before and after
packaging. Predeploy repeats the check before any target read. These checks
work without Git. Keep the 99 listed files, including the hidden SDK signature.
Review inventory changes alongside any intentional runtime file additions,
renames or removals. Git ignore rules do not control ZIP membership.

Only the regular file `src/local.settings.json` may be present as an unlisted
local input. It can remain private and azd excludes it. Keep `appsettings.json`,
other overlays, links and extra directories outside `src/`. If a check fails,
discard any output and prepare a clean staging copy. Keep that copy unchanged
throughout packaging and deployment. These hooks check the source tree and
cannot attest the contents of a separately supplied ZIP.

Every normal `azd provision` now starts with a fresh, explicitly subscription-scoped ARM read that verifies the selected subscription ID, tenant ID, and current `Enabled` state. Service deployment also verifies the exact existing Function resource and its binding to the emitted user-assigned managed identity resource and principal. Missing, malformed, stale, disabled, or mismatched target metadata stops the hook. The hooks never change the global Azure CLI default. The same guard is repeated immediately before every Graph app-role POST and immediately before the optional post-deploy reconciliation POST.

### Check runtime startup before Graph grants

With staged-pilot mode enabled, an authorized caller can POST this body to the
existing authenticated `/api/reconcile` endpoint:

```json
{"runtimeValidationOnly": true}
```

This explicit diagnostic imports the same vendored Graph authentication SDK
used by reconciliation. It returns a bounded `runtimeValidationOnly` receipt
with actual PowerShell, .NET and SDK versions plus verified command bindings.
It requires PowerShell 7.6+/.NET 10+ and the existing API authentication policy;
it does not authenticate the workload to Graph, read report storage, reconcile,
write a report, grant a role or enable a timer/workflow.

The option must be a JSON Boolean and cannot be combined with plan, report,
solution or execution-mode selectors. Disabled staged-pilot mode returns 409;
conflicting selectors or a malformed option return 400. Missing/corrupt SDK or
binding failures use the existing sanitized 500 response. Missing or false
`runtimeValidationOnly` preserves the ordinary request path.
The diagnostic reloads the SDK and invalidates the worker's cached connection
flag, so the next workload call must establish its identity again. Ordinary
calls still reuse their connection until a reload.

The bounded Azure qualification on 2026-10-18 used source revision
`f66d9013056e2c8b79acf359b56d0cce29f615fd` and an exact 97-file deployment ZIP
with SHA-256 `2ece8b64fdca21e53f48a4941b2236bb2915a58bed3ec9d63351ea2c2ee5b618`.
The authenticated diagnostic returned HTTP 200 with PowerShell 7.6.5, .NET
10.0.11, Graph Authentication 2.38.0 and verified command bindings. An anonymous
request returned 401. Both Function timers and both Logic Apps remained disabled;
the state and report containers were empty after the diagnostic. The disposable
resource group and subscription deployment record were verified absent after
cleanup, and the global CLI context was unchanged.

This proves the selected staged deployment and diagnostic path. It does not
qualify managed-identity Graph authentication, effective Graph permissions,
plan/apply or retirement behavior, durable workload reports, or automatic triggers.
No Graph role grant or reconciliation ran. The earlier attempt exposed a missing
site dependency for authentication settings; the tested revision includes that
ordering fix. IGA-002 remains open for workload acceptance.

A successful deployed receipt qualifies this bounded startup/import path only.
It does not prove managed-identity authentication, Graph permissions, plan/apply,
retirement, storage or recovery behavior. Offline tests do not prove Azure host
startup. Keep the selected-profile pilot gate open for those separate checks.
The diagnostic adds no grant. The partial `azd-permissions.json` separately
inventories current Graph role declarations and resource-scoped Azure role
assignments. It is review metadata; no grant or runtime path consumes it.

The resolver returns zero roles for an explicitly empty selection. Selected
solutions determine the base roles and optional device and catalog roles. PIM
adds a role only when its configuration targets a selected secure-app solution.
`defaultEnabled` describes default feature selection. Staged mode suppresses
automatic grants. Operator authority, API caller access and tenant cleanup
remain inventory gaps. Effective permissions still need live qualification.

Registered offline validation checks the inventory against the actual permission
resolver for the default selection, every profile and solution, an explicitly
empty selection and the optional PIM branch. It also checks source hashes,
template role bindings and the canonical permission schema, vendored unchanged
from Reference revision `2b2e784ba11822272c0e4b8389976f95afafa9b9`. Source evidence
uses LF bytes on all platforms. After a permission-related source change, review
the role and feature conditions before refreshing its hash; a hash refresh is
not authorization to grant it.

### Review and grant Graph roles

Use the values reviewed for the deployed azd environment. Check them privately
in that environment and confirm they match what was provisioned. Stop if the
selection is uncertain. The example below uses the deployment's default
`starter-core` profile and no direct solutions or PIM configuration. Replace the
values with your reviewed selection. For explicitly empty profiles, use
`ProfileIds = ''` and keep `ProfileSelectionWasProvided = $true`. If the
deployment left profiles unset and used the template default, pass the effective
`starter-core` value shown here. The resolver also supports an absent profile
selection via an empty profile string and `$false`; in that case it uses the
foundation default only when no direct solutions are selected.

```powershell
$reviewedSelection = @{
  ProfileIds = 'starter-core'
  ProfileSelectionWasProvided = $true
  SolutionIds = ''
  PimGroupConfigJson = '[]'
}
. .\scripts\Get-IgaRequiredGraphPermissions.ps1
Get-IgaRequiredGraphPermissions -ConfigRoot ./src/config @reviewedSelection
```

After approving the displayed roles and reviewing the Azure outputs, have a
**Global Administrator or Privileged Role Administrator** run the grant command
in the same PowerShell session with the same selection.

```powershell
$principalId = azd env get-value AZURE_FUNCTION_MANAGED_IDENTITY_PRINCIPAL_ID
$identityId = azd env get-value AZURE_FUNCTION_MANAGED_IDENTITY_RESOURCE_ID
$subscriptionId = azd env get-value AZURE_SUBSCRIPTION_ID
$tenantId = azd env get-value AZURE_TENANT_ID
$resourceGroup = azd env get-value AZURE_RESOURCE_GROUP_NAME
$functionName = azd env get-value AZURE_FUNCTION_NAME
& .\scripts\grant-graph-permissions.ps1 @reviewedSelection `
  -ManagedIdentityPrincipalId $principalId `
  -ManagedIdentityResourceId $identityId `
  -ExpectedSubscriptionId $subscriptionId `
  -ExpectedTenantId $tenantId `
  -ResourceGroupName $resourceGroup `
  -FunctionName $functionName `
  -ExpectedOperatorObjectId $env:IGA_EXPECTED_OPERATOR_OBJECT_ID `
  -ExpectedOperatorAccount $env:IGA_EXPECTED_OPERATOR_ACCOUNT
```

Invoke the authenticated endpoint with `planOnly=true`. A nonempty
`solutionIds` selector can narrow the run to enabled solutions. Use a string or
an array of nonblank strings. An omitted selector or empty array runs the
configured selection. A malformed selector receives HTTP 400 before reconciliation.

```powershell
$body = @{ planOnly = $true } | ConvertTo-Json
$audience = azd env get-value IGA_FUNCTION_AUTH_AUDIENCE
$functionName = azd env get-value AZURE_FUNCTION_NAME
$subscriptionId = azd env get-value AZURE_SUBSCRIPTION_ID
$tenantId = azd env get-value AZURE_TENANT_ID
$resourceGroup = azd env get-value AZURE_RESOURCE_GROUP_NAME
$identityId = azd env get-value AZURE_FUNCTION_MANAGED_IDENTITY_RESOURCE_ID
$principalId = azd env get-value AZURE_FUNCTION_MANAGED_IDENTITY_PRINCIPAL_ID
$predeploy = @{
  ExpectedSubscriptionId = $subscriptionId
  ExpectedTenantId = $tenantId
  ResourceGroupName = $resourceGroup
  FunctionName = $functionName
  ManagedIdentityResourceId = $identityId
  ManagedIdentityPrincipalId = $principalId
}
& .\scripts\predeploy.ps1 @predeploy
$tokenMetadata = az account get-access-token --resource $audience --subscription $subscriptionId --output json | ConvertFrom-Json
if ($tokenMetadata.subscription -ne $subscriptionId -or $tokenMetadata.tenant -ne $tenantId) { throw 'Token target mismatch.' }
$token = $tokenMetadata.accessToken
& .\scripts\predeploy.ps1 @predeploy
Invoke-RestMethod -Method Post -Uri "https://$functionName.azurewebsites.net/api/reconcile" -Authentication Bearer -Token (ConvertTo-SecureString $token -AsPlainText -Force) -ContentType 'application/json' -Body $body
```

Review `iga-reports/latest.json`, the timestamped run, projected impact, authorization/capability warnings, identity resolution, and pending retirements before authorizing a non-plan run.

## Safe updates with `azd up`

This starter is designed so `azd up` can be the normal update path:

1. Bicep updates Azure resources idempotently.
2. The Function App deployment updates the reconciliation code and bundled config.
3. The post-provision hook waits for Azure RBAC propagation and can grant missing Graph app roles when its current Graph context has the required consent and authority.
4. The post-deploy hook triggers reconciliation only after the Function code is available.
5. The HTTP reconcile function also supports `planOnly=true` for dry-run style reporting.

That gives you one flow for first deployment, bug fixes, and incremental solution additions.

Set `IGA_PROFILE_IDS` to an explicit empty value when you want `IGA_SOLUTION_IDS` to be the complete selection rather than layering direct solutions on the default profile.

Reconciliation uses a blob lease to prevent overlapping timers, Logic Apps, or deployment hooks from mutating the same Entra state concurrently. Run reports include `succeeded`, `partial-failure`, `failed`, or concurrent-skip status and persist the current retirement candidates to `iga-reports/pending-approval.json`.

The template's reconciliation alert rules query only the compact health trace. They cover failed/partial runs, repeated lock contention, authorization/capability warnings, unresolved bootstrap identities, retirement candidates beyond grace, and large membership changes. Action groups are optional; empty `IGA_MONITORING_ACTION_GROUP_IDS` deploys these rules without notification endpoints. Health telemetry contains counts, statuses, warning codes, and timing only. It does not include bearer tokens, request bodies, member IDs, raw Graph payloads, or error text.

`IGA_MONITORING_ALERTS_ENABLED=false` disables those reconciliation rules. Azure can separately create a [Failure Anomalies rule](https://learn.microsoft.com/en-us/azure/azure-monitor/alerts/proactive-failure-diagnostics) for Application Insights and associate it with an existing shared action group. Inspect the resulting alert scopes and notification targets during a staged pilot. Teardown may remove the owned rule with the application resource group; preserve preexisting shared action groups outside that scope.

The resource-group delete lock is enabled by default. Set `IGA_ENABLE_DELETE_LOCK=false` and run `azd provision` before `azd down`, or remove the lock explicitly for disposable environments.

The self-building guardrails are meant to keep reruns resilient:

- value normalization trims and collapses whitespace before distincting
- deny lists suppress known junk values
- `minMemberCount` filters out one-off typos
- `maxDistinctValues` prevents accidental group explosions for high-cardinality attributes

## Verify and monitor

- Treat `succeeded`, `partial-failure`, `failed`, and concurrent-skip reports distinctly.
- Confirm the Function and workflow identities match the authorization policy.
- Inspect the latest report and Application Insights `IgaReconciliationHealth` trace after configuration changes.
- Review Azure Monitor alerts for failures, stale leases, authorization warnings, unresolved bootstrap identities, pending retirement, and large changes.
- Verify exact ownership metadata on a sample of groups, catalog resources, access packages, and policies.

## Rerun and recover

Reruns are idempotent for exact owned objects. A blob lease prevents overlapping writers. State version 1 migrates in memory; plan-only runs do not persist the migration. Unknown future state/config versions fail safely. Do not delete state as a generic recovery step: investigate the durable report and the specific per-solution failure.

Blob reconciliation leases expire after 60 seconds. A separate runspace renews every 20 seconds, including while Graph requests or retry waits block the caller. Graph client calls have a 20-second timeout and no hidden SDK retries; the reconciler checks lease health before every request/retry and shared-state write. A failed renewal or 35 seconds without a confirmed renewal permanently stops further writes for that run. Its failure observation is written separately, preserving the current owner's state and latest report. An already submitted request cannot be withdrawn or rolled back.

The deployment sets `IGA_PERSISTENCE_MODE=blob` and binds the host and worker to the same Blob service and managed identity client. State, reports and lease renewal use that binding for the whole run. Configuration drift invalidates cached storage access and stops requests, including loss observations and release. Allow the 60-second lease to expire. Verify the original account, containers, tenant and attached identity before restarting. Filesystem persistence is reserved for local fixtures with no deployment settings.

After a worker crashes, allow the finite lease to expire and rerun; do not break an active lease. Leases acquired by older releases were infinite and do not become finite during an upgrade. For a retained infinite lease, stop every old Function worker and caller, verify no reconciliation is still executing, and then break only `locks/reconciliation.lock` in the exact deployment's state container using the selected tenant/subscription. Never delete solution state or break a lease while an old worker can still submit Graph requests. Subsequent runs acquire renewable finite leases. Release always uses that run's exact lease ID, so a late exiting worker cannot release a replacement lease.

## Retirement

Elapsed grace time only creates a candidate. Retirement is off by default. Review the latest successful report and its ID-bound historical copy. Each eligible pending entry has an immutable object ID and a token bound to that report, solution, value and object ID. A new report, including another plan, supersedes the old tokens. Tokens from older versions without a report binding cannot authorize retirement.

Keep `IGA_RETIREMENT_APPROVALS_JSON` at `[]` unless separately authorized. Each approved entry must have exactly one `approvalToken` and one `action`, either `tombstone` or `delete`. Duplicate tokens are invalid even when the actions agree. A plan projects the operation without consuming approval or writing solution state. Disable post-deploy reconciliation before a controlled final retirement pass.

A nickname lookup must return one group matching the stored object ID, nickname and exact ownership markers. A missing group does not prove deletion. Neither a nickname nor a replacement group can supply a missing ID. Both `[iga:do-not-manage]` and the configured exclusion tag prevent retirement. Values outside the solution's allow list or on its deny list are ineligible.

The reconciler records `retirementInFlight` in the existing leased solution state before a retirement write. It submits the write once. A confirmed response and successful state save replace the marker with completion history. An unresolved marker blocks further attribute state updates for that solution, including retirement retries. Preserve the report and state, and have the administrator reconcile the exact object and outcome before recovery. Do not clear the marker or replay the request based on a timeout or nickname lookup.

## Cleanup

1. Set `IGA_STAGED_PILOT_MODE=true` and `IGA_RUN_POSTDEPLOY_RECONCILE=false` before a later deployment, then verify no prior workflow or Function run remains in progress.
2. Produce and retain a final plan-only report.
3. Apply only report-issued retirement approvals for tenant objects that should be retired.
4. Resolve the exact resource group and Function, then stop the Function so its timers and authenticated workflows cannot begin another reconciliation:

   ```powershell
   $resourceGroup = azd env get-value AZURE_RESOURCE_GROUP_NAME
   $functionName = azd env get-value AZURE_FUNCTION_NAME
   az functionapp stop --name $functionName --resource-group $resourceGroup
   ```

5. Remove the exact resource-group lock:

   ```powershell
   az lock delete --name protect-from-accidental-delete --resource-group $resourceGroup
   ```

6. Remove Azure resources:

   ```powershell
   azd down --purge --force
   ```

Azure teardown removes the Function, managed identities, Logic Apps, storage/state/reports, monitoring, and other ARM resources. It does not revoke or remove tenant configuration already reconciled: Entra groups, group memberships, extension-attribute bridge values, enterprise service principals, assignment-required settings, app assignments, access-package catalog/resources/packages/policies, or PIM for Groups configuration. Review those exact objects before any manual cleanup. A matching display name is not sufficient evidence of ownership.

### Controlled failure diagnostics

Timer entrypoints fail with fixed `iga_reconciletimer_failed` or
`iga_discoverytimer_failed` codes. HTTP failures retain status 500 and the
`reconciliation_failed` response with an opaque error ID; controlled failure
logs omit provider messages and nested exceptions. Per-solution partial failures
log `solution_reconciliation_failed` and retain their original report status.
Default successful reconciliation responses, detailed durable reports, exact
retirement approvals, ownership checks and lease behavior remain unchanged.
Those full reports can contain identity information and require restricted
access; this change does not make them safe to forward as notifications or
publish in logs.

Callers that need a bounded operator view may set `operatorSummary=true` in the
reconcile request. The response contains status, execution mode, aggregate
counts, allowlisted warning/error codes, lease conflict, pending-approval, and
impact-gate signals. Membership operations are represented only as action/count
pairs; object IDs, user references, provider text, approval tokens, and error
messages are excluded. `plannedChanges`, `attemptedChanges`,
`providerAcknowledgedChanges`, and `unknownChanges` are distinct. Provider
acknowledgement means only that the request returned; it does not prove effective
membership or downstream delivery.

`notificationContract=true` is a separate read-only request. It never starts
reconciliation. When `IGA_OPERATOR_NOTIFICATION_READ_ENABLED=true`, it reads the
already-produced `latest.json` through the Function's existing restricted report
storage identity and returns an `IgaOperatorNotification` envelope with event
types `status`, `failure`, `lease-conflict`, or `pending-approval`. The switch is
off by default and grants no new caller or storage authority. New private reports
carry an opaque run ID and an internal timestamped-run path containing that ID.
The historical path is created once (`FileMode.CreateNew` locally and
`If-None-Match: *` for Blob writes) before `latest.json` advances; collisions fail
without replacing the existing historical bytes. The reader accepts only a
terminal, same-persistence-mode report with the fixed run-path shape, then reads
that bound run copy and verifies the same ID before projection. Request payloads
cannot select a container, blob, run ID, or approval. This is a source-level
creation-only contract, not proof of cryptographic immutability or live Azure
Storage enforcement. When
`IGA_OPERATOR_SUMMARY_TELEMETRY_ENABLED=true`, timer runs emit the same bounded
post-run summary for Azure Monitor; this switch is also off by default and sends
no notification itself. Existing action groups remain the only configured alert
delivery path.

When present, `planOnly`, `operatorSummary`, `notificationContract`, and
`runtimeValidationOnly` must be
JSON Booleans. Strings, numbers, nulls, arrays, and objects receive a fixed HTTP
400 response before report storage is read or reconciliation is invoked.
The request body itself must be one JSON object. JSON arrays, scalars, explicit
`null`, incomplete JSON, invalid JSON, invalid UTF-8, and duplicate critical
flags are rejected with `invalid_request_body` before either path is selected.
An absent or empty body retains the existing default reconciliation request for
compatibility. Function-provided dictionary and `PSCustomObject` bodies are also
accepted as objects, including generic string/object dictionaries. Recognized
request fields use ordinal case-insensitive lookup. Duplicate recognized fields,
including case variants, receive the same `invalid_request_body` response. The
handler checks the raw request when the worker supplies it.

Offline fixtures prove the controlled projection and entrypoint paths, not Azure
Functions host redaction, alert ingestion, or recipient delivery. Full durable
reports remain restricted artifacts and continue to carry the authoritative
ownership and approval records.
