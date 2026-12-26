# Architecture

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

Retirement is never triggered by elapsed time alone. After the grace period, eligible candidates receive an `approvalToken` bound to the immutable report ID, solution, value and stored object ID. Only the latest successful bound report can support a [retirement decision](operations.md#retirement). The existing solution blob records intent before the single write attempt. Approvals do not adopt unmanaged objects, and the reconciler never removes the Azure resource-group deletion lock.

## Deployment lifecycle

1. Bicep deploys Azure resources, identities, caller authorization, storage, monitoring, workflows, and the delete lock.
2. The post-provision hook optionally grants the selected Graph application roles.
3. azd deploys the PowerShell Function package.
4. The post-deploy hook invokes reconciliation unless disabled.
5. The reconciler acquires a blob lease, loads configuration and state, discovers desired objects, projects mutation impact, applies permitted changes, and writes reports.
6. Timer triggers and authenticated Logic Apps continue discovery and maintenance.

## Ownership and trust boundaries

Automation updates only objects matching its exact ownership metadata and refuses unmanaged display-name collisions. Retirement approvals bind the solution, discovered value, exact managed object ID, and report-issued token. Azure state and reports live in storage; tenant objects survive Azure teardown. Function authorization validates HTTPS, audience, caller application, and principal. There is no Function host-key fallback.
