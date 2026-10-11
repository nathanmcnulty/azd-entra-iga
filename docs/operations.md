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

Staged-pilot mode deploys both Function timers and both Logic App workflows disabled, skips automatic Graph grants and post-deploy reconciliation, and rejects HTTP requests unless `planOnly=true`. It does not grant Graph roles or make a plan safe to apply automatically. Keep the mode enabled while reviewing permissions and reports. For an existing deployment, disabling triggers does not cancel Function executions or Logic App runs already in progress; verify both have drained before relying on the mode. Set `IGA_STAGED_PILOT_MODE=false` and redeploy only after explicitly authorizing automatic non-plan runs and checking each workflow's pending trigger state. Re-enabling a disabled workflow can process unhandled trigger items.

After reviewing the Azure outputs, have a **Global Administrator or Privileged Role Administrator** explicitly grant/assign the selected Microsoft Graph application roles:

```powershell
$principalId = azd env get-value AZURE_FUNCTION_MANAGED_IDENTITY_PRINCIPAL_ID
pwsh .\scripts\grant-graph-permissions.ps1 -ManagedIdentityPrincipalId $principalId
```

Invoke the authenticated endpoint with `planOnly=true`:

```powershell
$body = @{ planOnly = $true } | ConvertTo-Json
$audience = azd env get-value IGA_FUNCTION_AUTH_AUDIENCE
$functionName = azd env get-value AZURE_FUNCTION_NAME
$token = az account get-access-token --resource $audience --query accessToken --output tsv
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

Azure Monitor rules query only the compact health trace. They cover failed/partial runs, repeated lock contention, authorization/capability warnings, unresolved bootstrap identities, retirement candidates beyond grace, and large membership changes. Action groups are optional; empty `IGA_MONITORING_ACTION_GROUP_IDS` still deploys evaluable alerts without notification endpoints. Health telemetry contains counts, statuses, warning codes, and timing only. It does not include bearer tokens, request bodies, member IDs, raw Graph payloads, or error text.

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

After a worker crashes, allow the finite lease to expire and rerun; do not break an active lease. Leases acquired by older releases were infinite and do not become finite during an upgrade. For a retained infinite lease, stop every old Function worker and caller, verify no reconciliation is still executing, and then break only `locks/reconciliation.lock` in the exact deployment's state container using the selected tenant/subscription. Never delete solution state or break a lease while an old worker can still submit Graph requests. Subsequent runs acquire renewable finite leases. Release always uses that run's exact lease ID, so a late exiting worker cannot release a replacement lease.

## Retirement

Elapsed grace time only creates a candidate. Use the deterministic token from the current report and bind approval to the exact solution, discovered value, object ID, and `tombstone` or `delete` action. A recreated group needs a new approval. Disable post-deploy reconciliation before a controlled final retirement pass.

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
Successful HTTP responses, detailed durable reports, exact retirement approvals,
ownership checks and lease behavior remain unchanged. Those full reports can
contain identity information and require restricted access; this change does not
make them safe to forward as notifications or publish in logs.

This is partial IGA-003 privacy work. Optional normalized envelopes, bounded
operator summaries and plan-versus-applied attribution remain proposed. Offline
entrypoint fixtures prove the controlled code paths, not Azure Functions host
redaction, alert ingestion or recipient delivery.
