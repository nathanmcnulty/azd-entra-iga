# azd-entra-iga

Deploy Azure-hosted automation for controlled Microsoft Entra identity-governance pilots.

This template helps an administrator:

1. Build self-maintaining operational groups from selected user and device attributes.
2. Create restricted administrative-application groups, assignments, access packages, and optional approval policies.
3. Reconcile desired state on schedules or authenticated workflows while retaining reports, ownership markers, and retirement approvals.
4. Monitor failures, authorization warnings, unexpected membership changes, and pending retirement decisions.

> [!IMPORTANT]
> This is a pilot-oriented starter, not a turnkey least-privilege IGA product. Once its managed identity has the selected Microsoft Graph permissions, the default post-deploy reconcile can create or update groups, access packages, application assignments, and related tenant configuration. Review the profile and use the staged plan-only workflow for a controlled first deployment.

## Quickstart

### Before you begin

Install:

- [Azure Developer CLI](https://learn.microsoft.com/azure/developer/azure-developer-cli/install-azd)
- [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli)
- PowerShell 7.6+

Use an Azure deployment operator who can deploy resources and role assignments, plus a feature operator who can administer the affected Entra groups, enterprise applications, entitlement-management objects, and optional PIM for Groups configuration. Some environments already have the required Microsoft Graph permissions consented and assigned. If Graph consent has not been completed previously, the deployment may require a **Global Administrator or Privileged Role Administrator**. Review [identity and authentication](docs/identity-and-authentication.md) for the exact permissions and role boundaries.

The deployment reuses the selected Azure CLI session and normal operating-system broker or browser authentication. Device-code authentication is not required or supported by this deployment guidance.

### Deploy

```powershell
azd init -t nathanmcnulty/azd-entra-iga && azd up
```

The default `starter-core` profile deploys the Azure automation platform and selects department/job-title groups plus restricted Azure CLI, Azure PowerShell, and Microsoft Graph tooling packages. Graph permission auto-grant is disabled unless you choose otherwise; the default post-deploy hook still attempts reconciliation and reports missing authorization safely.

For a controlled tenant pilot, use the [staged plan-only deployment](docs/operations.md#staged-plan-only-deployment), which disables automatic triggers and permits only plan-only HTTP reconciliation until the Azure infrastructure, permissions, and first plan have been reviewed.

## What gets deployed

```mermaid
flowchart LR
  Admin[Administrator] --> azd[azd up]
  azd --> Function[PowerShell Function App<br/>managed identity]
  azd --> State[Storage<br/>state and reports]
  azd --> Logic[Authenticated Logic Apps]
  azd --> Monitor[Application Insights<br/>and Azure Monitor]
  Function --> Graph[Microsoft Graph]
  Graph --> Tenant[Groups, applications,<br/>access packages, optional PIM]
  Logic --> Function
  Function --> State
```

Azure includes a Flex Consumption Function App, storage, Log Analytics, Application Insights, managed identities, authenticated Logic Apps, optional alert rules, and a resource-group delete lock. The Function reconciler uses configuration under `src/config` and persists secret-free health summaries, detailed run reports, per-solution state, and retirement candidates.

## Important choices

| Choice | Default | Administrator impact |
| --- | --- | --- |
| Profile | `starter-core` | Selects two dynamic user attributes and three restricted admin-tool packages |
| Graph permission auto-grant | Disabled | Existing Graph consent and assignments are reused; if they are not already present, the first run may require a **Global Administrator or Privileged Role Administrator** |
| Post-deploy reconcile | Enabled | Invokes tenant reconciliation after Function deployment |
| Secure-app bootstrap users | Empty | No user is added unless explicitly supplied |
| Access-package policies | Empty | Policy templates remain inert until configured |
| PIM for Groups | Empty | No PIM configuration is applied unless explicitly supplied |
| Retirement | Approval required | Grace expiry alone never tombstones or deletes a group |
| Mutation limits | 100 per run, 25 per target | Non-plan runs stop before exceeding either projection |
| Resource-group lock | Enabled | Must be removed explicitly before `azd down` |

See [configuration](docs/configuration.md) and [solutions](docs/solutions.md) before enabling broader profiles.

## Verify the deployment

1. Inspect `azd env get-values` and confirm the tenant, subscription, Function name, managed identity, selected profiles, and reconcile behavior.
2. If the required Graph permissions are not already consented and assigned, have a **Global Administrator or Privileged Role Administrator** complete that setup when auto-grant was not approved:

   ```powershell
   $principalId = azd env get-value AZURE_FUNCTION_MANAGED_IDENTITY_PRINCIPAL_ID
   pwsh .\scripts\grant-graph-permissions.ps1 -ManagedIdentityPrincipalId $principalId
   ```

3. Run a plan-only reconciliation and inspect `iga-reports/latest.json`, the timestamped report, projected mutations, warnings, and unresolved identities.
4. Approve a non-plan reconciliation only after the plan matches the intended tenant scope.
5. Confirm the managed objects carry the expected ownership markers and that Application Insights health traces contain no identifiers, payloads, or secrets.

A successful Azure deployment is not proof that tenant reconciliation succeeded. Treat the durable report as the authoritative completion record.

## Documentation

| Guide | Use it for |
| --- | --- |
| [Identity and authentication](docs/identity-and-authentication.md) | Administrator authority, workload identities, Graph permissions, caller authorization, and secret boundaries |
| [Configuration](docs/configuration.md) | Complete environment variables, profiles, config files, defaults, and examples |
| [Solutions](docs/solutions.md) | Operational groups, bridge patterns, secure apps, access packages, PIM, and Logic App scenarios |
| [Architecture](docs/architecture.md) | Azure components, execution modes, persisted state, ownership, and trust boundaries |
| [Operations](docs/operations.md) | Staged planning, verification, reruns, retirement, monitoring, and precise cleanup |
| [Agent-assisted deployment](docs/agent-assisted-deployment.md) | Safely deploying while working with an agent |
| [Development](docs/development.md) | Offline tests, repository validation, Bicep, vendored dependencies, and publishing |

## Cleanup

First retain a final plan, retire only tenant objects approved from that exact report, and stop the Function so timers and workflows cannot begin another reconciliation. Then remove the exact Azure lock and deployment:

```powershell
azd env set IGA_RUN_POSTDEPLOY_RECONCILE false
$resourceGroup = azd env get-value AZURE_RESOURCE_GROUP_NAME
$functionName = azd env get-value AZURE_FUNCTION_NAME
az functionapp stop --name $functionName --resource-group $resourceGroup
az lock delete --name protect-from-accidental-delete --resource-group $resourceGroup
azd down --purge --force
```

This removes the Azure Function, managed identities, workflows, storage, monitoring, reports, and other ARM-managed resources. It does **not** delete or restore Entra groups, enterprise service principals, app assignments, access-package catalog/resources/policies, PIM assignments/settings, bridge extension-attribute values, or other tenant objects created or adopted by reconciliation. Review [operations](docs/operations.md#cleanup) before teardown.

## Security

The Function managed identity can hold broad Microsoft Graph application permissions. Select the smallest profile, keep bootstrap and emergency memberships empty unless required, use plan-only reconciliation before writes, protect storage and reports, and never treat a display-name match as proof of ownership.

## Local template upgrades

From the initialized project's root, use the helper from a separate trusted
Git checkout of the approved target. The checkout must have both version tags.
Use versions that match the installed source and approved target.

```powershell
../upstream/scripts/Update-Solution.ps1 -Source ../upstream -From v0.1.0 -To v0.1.1
```

Review the preview and migration notes before repeating with `-Apply`.
The helper updates project source and preserves `.azure/`, local reports,
and GitHub workflows. Follow [Operations](docs/operations.md) before
any deployment or recovery operation. An installation without a verified
source tag needs manual review.

To prepare update metadata, check out the exact approved tag and confirm the
version in `azure.yaml` matches it. Set `NOTES` to the migration guidance.
Choose `routine`, `permissions`, `configuration`, `both`, or `review` when
uncertain, including changes to host-specific configuration.

```powershell
$env:NOTES = '<release and migration guidance>'
python3 scripts/solution_release.py 0.1.1 (git rev-parse HEAD) review > azd-solution-update.json
```

The generator describes the previous stable release when one exists. Attach
the notice through the approved release process for the same tag.
