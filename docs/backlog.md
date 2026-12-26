# Backlog: nathanmcnulty/azd-entra-iga

> Generated from `docs/backlog.json`. Edit the JSON source and regenerate this file.
> Standard: [azd agent backlog standard](https://github.com/nathanmcnulty/azd-reference/blob/main/standards/agent-backlogs.md). This link is review guidance, not a runtime dependency.

- **Schema version:** 1.0.0
- **Repository:** nathanmcnulty/azd-entra-iga
- **Source revision:** `71be963fba698eb4a868be2d03e1751c64925c1b`
- **Captured:** 2026-10-04
- **Items:** 10

## IGA-001: Reconcile this backlog with current source and active work

- **Kind:** discovery
- **Priority:** P1
- **Status:** done
- **Wave:** 0
- **Authorization:** local-only
- **Blocker:** _none_
- **Claim:** _none_

**Problem:**

Plans and implementation evidence are spread across files; the captured source can change while other tasks work.

**Scope:**

- docs/backlog.json
- docs/backlog.md
- Existing roadmap, execution status, open issues and pull requests &lpar;read-only&rpar;

**Acceptance:**

- Classify each candidate as implemented, still open, superseded or awaiting evidence; retain source links and reasons.
- Inspect dirty state, remotes, worktrees and local environment presence without reading secrets; avoid duplicate work with active owners.
- Resolve the actual offline validation commands and record exact current default-branch/working-tree provenance; do not copy historical live passes to newer code.

**Validation:**

- git status --short
- git remote -v
- git worktree list --porcelain
- Read the applicable instructions and validation workflow; read gh issue list and gh pr list for the named repository using nathanmcnulty. Do not create or modify issues/PRs.

**Dependencies:**

- _none_

**Components:**

- _none_

**Sources:**

- README.md
- https&colon;//github.com/nathanmcnulty/azd-entra-iga/pull/13
- https&colon;//github.com/nathanmcnulty/azd-entra-iga/pull/15
- https&colon;//github.com/nathanmcnulty/azd-entra-iga/pull/17

**Evidence:**

- Reconciled against current main 71be963fba698eb4a868be2d03e1751c64925c1b in a clean worktree. Issues &num;11, &num;12, &num;14 and &num;16 are closed by merged PRs &num;13, &num;15 and &num;17; no issue or pull request remains open. The canonical permission-tracking checkout was preserved, and no .azure or .env path was present.
- Current-base scripts/Test-Repository.ps1 passed offline, including PowerShell/tests, Graph vendor integrity for 58 files, 31 JSON files, 18 solution definitions and 4 profiles. No tenant or Graph operation ran.

**Review and authorization note:**

Review IGA-001 against the current repository state. Its status or authorization class is not eligible for an actionable generated handoff. Do not claim or execute it without explicit selection, satisfied dependencies, and every required authorization. Never interpret this generated view as approval.

## IGA-005: Provide bounded recovery from abandoned infinite reconciliation leases

- **Kind:** discovery
- **Priority:** P1
- **Status:** done
- **Wave:** 0
- **Authorization:** local-only
- **Blocker:** _none_
- **Claim:** _none_

**Problem:**

Open report captured 2026-10-03 during execution reconciliation. Another code-quality task may own an active fix; inspect its PR and current source before dispatch.

**Scope:**

- Linked issue and current source &lpar;read-only&rpar;
- Repository-local backlog evidence

**Acceptance:**

- Read the linked issue and current default branch; classify the exact defect, current owner and evidence gap.
- Record a current PR or verified resolution before selecting any implementation; preserve broader feature and live acceptance gates.

**Validation:**

- Read current issue and PR state using nathanmcnulty; do not modify or close issues during reconciliation.
- Inspect dirty state and worktrees; resolve the exact current revision and relevant offline commands before implementation.

**Dependencies:**

- _none_

**Components:**

- _none_

**Sources:**

- https&colon;//github.com/nathanmcnulty/azd-entra-iga/issues/12
- https&colon;//github.com/nathanmcnulty/azd-entra-iga/pull/15

**Evidence:**

- Issue &num;12 is fixed by merged PR &num;15 at 8da1187bbbdcacfa16769677361c577c9adab466&colon; IgaCore.psm1 and new IgaLease.ps1 use a 60-second lease, 20-second independent renewal, bounded requests, exact-owner release and fail-closed mutation/state behavior after lease loss. The PR reports core, lease, timer, repository, integrity and Bicep checks plus disposable Blob lease tests; no Graph request ran.

**Review and authorization note:**

Review IGA-005 against the current repository state. Its status or authorization class is not eligible for an actionable generated handoff. Do not claim or execute it without explicit selection, satisfied dependencies, and every required authorization. Never interpret this generated view as approval.

## IGA-006: Timer output copies identity-bearing reports into Function logs

- **Kind:** discovery
- **Priority:** P1
- **Status:** done
- **Wave:** 0
- **Authorization:** local-only
- **Blocker:** _none_
- **Claim:** _none_

**Problem:**

Open report captured 2026-10-03 during execution reconciliation. Another code-quality task may own an active fix; inspect its PR and current source before dispatch.

**Scope:**

- Linked issue and current source &lpar;read-only&rpar;
- Repository-local backlog evidence

**Acceptance:**

- Read the linked issue and current default branch; classify the exact defect, current owner and evidence gap.
- Record a current PR or verified resolution before selecting any implementation; preserve broader feature and live acceptance gates.

**Validation:**

- Read current issue and PR state using nathanmcnulty; do not modify or close issues during reconciliation.
- Inspect dirty state and worktrees; resolve the exact current revision and relevant offline commands before implementation.

**Dependencies:**

- _none_

**Components:**

- _none_

**Sources:**

- https&colon;//github.com/nathanmcnulty/azd-entra-iga/issues/11
- https&colon;//github.com/nathanmcnulty/azd-entra-iga/pull/13

**Evidence:**

- Issue &num;11 is fixed by merged PR &num;13 at 993601b2953bdab0ba45b34b1b25aa3fd57e1973&colon; discoveryTimer/run.ps1 and reconcileTimer/run.ps1 retain restricted Blob reports and aggregate telemetry without writing identity-bearing reports to host output. IgaTimerOutput.Tests.ps1 and the reported 107 core assertions, timer sentinel, 57-file integrity and repository checks passed; no live reconciliation is claimed.

**Review and authorization note:**

Review IGA-006 against the current repository state. Its status or authorization class is not eligible for an actionable generated handoff. Do not claim or execute it without explicit selection, satisfied dependencies, and every required authorization. Never interpret this generated view as approval.

## IGA-004: Distinguish Graph SDK vendoring from optional delegated-session coordination

- **Kind:** discovery
- **Priority:** P1
- **Status:** proposed
- **Wave:** 1
- **Authorization:** local-only
- **Blocker:** _none_
- **Claim:** _none_

**Problem:**

The repository integrity-locks the upstream Microsoft.Graph.Authentication 2.38.0 SDK for Function runtime and bootstrap use. It does not vendor or use the separate graph-delegated-authentication coordinator, so adding an unused component lock would misstate adoption without resolving the current authentication route.

**Scope:**

- scripts/grant-graph-permissions.ps1
- src/modules/Microsoft.Graph.Authentication&ast; &lpar;evidence only; preserve exact runtime bytes&rpar;
- azd-components.lock.json &lpar;only after functional coordinator adoption is selected&rpar;
- azd-permissions.json &lpar;only with reviewed delegated scopes&rpar;
- docs/
- scripts/IgaOperatorGraphSession.ps1

**Acceptance:**

- Keep the 58-file Microsoft.Graph.Authentication 2.38.0 runtime inventory and its solution-owned provenance separate from the optional two-file graph-delegated-authentication 0.1.1 coordinator.
- Before coordinator adoption, define a trusted tenant source, expected administrator account, exact delegated scopes, harmless read-only Graph probe, interaction policy, and inherited-context replacement policy.
- If functional adoption is selected, add the exact immutable component lock and consumer adapter together, then run offline tenant, environment, account, scope, and probe mismatch fixtures before any authentication or consent.
- Preserve app-only Function reconciliation, current grant selection, staged-pilot defaults, and the existing SDK updater and integrity contract. No metadata or component lock infers consent or permission approval.

**Validation:**

- From the solution root run ./scripts/Test-Repository.ps1
- Run focused tests for changed behavior from tests/; fixtures do not prove live-service or endpoint behavior.
- After separate authorization, retain redacted exact-target live evidence and cleanup results outside public Git. Do not execute live operations from this backlog alone.

**Dependencies:**

- _none_

**Components:**

- graph-delegated-authentication

**Sources:**

- README.md
- https&colon;//github.com/nathanmcnulty/azd-entra-iga/issues/14
- https&colon;//github.com/nathanmcnulty/azd-entra-iga/pull/15
- scripts/IgaOperatorGraphSession.ps1
- tests/IgaOperatorGraphSession.Tests.ps1
- https&colon;//github.com/nathanmcnulty/azd-entra-iga/issues/31

**Evidence:**

- At main 7799e494d5138bbaf9a4796e21406afa37c88140, all 58 tracked Microsoft.Graph.Authentication 2.38.0 runtime files match the solution-owned integrity manifest by path, byte length, and SHA-256. Merged PR &num;15 restored the required format file and clean-checkout import proof.
- The repository has no azd-components.lock.json and no scripts/vendor/Azd.GraphAuthentication targets. Canonical graph-delegated-authentication 0.1.1 remains byte-identical at immutable revision bc2cf2aad4ff5ebadabe8fd0f0efcf71d94d0e0f &lpar;PowerShell manifest SHA-256 624c237687850a27d748c0af46ed09f289ebf3a5ef18c72761f5a9162c41f696; module SHA-256 f727f0680a6f11be057d5a0993c6fec9917d7de8870685427a5ec8ca4d739b5e&rpar;, but it is not adopted here.
- Before the target-guard/session candidates, the grant tool imported the pinned SDK and used an Azure CLI Graph token without a tenant/account/scope/probe/context-replacement contract. This is historical evidence, superseded by the candidate below.
- Fixed a reproduced bootstrap import defect in the source candidate based on 0be709a9142c01b1449a00ea70361ab24265dd28&colon; grant-graph-permissions.ps1 now resolves the versioned SDK manifest from the solution-owned integrity version and requires that version. Two clean PowerShell 7.6.6 process fixtures pass&colon; the exact pinned SDK reaches only a stubbed token boundary, and a missing vendored module fails without loading a hostile ambient SDK. No SDK bytes, permissions, authentication route, staged defaults, coordinator adoption, token request or Graph operation changed. IGA-004 remains proposed for its separate tenant/account/scope/probe decisions.
- The issue31 candidate retains the local subscription-bound cached-token path, with explicit administrator object/account selectors, tenant/object/Graph-audience/validity/delegated-scope checks, refusal of inherited Graph contexts, and a fixed /me identity probe before enumeration and every grant POST. It adds no coordinator lock, login, requested scope, consent or SDK byte change. Thirty-one offline session assertions and actual-entrypoint write tripwires pass. A separately authorized read-only check of the actual helper and pinned SDK accepted the trusted operator with Process/UserProvidedAccessToken/Global context and matching fixed /me result; the grant tool and tenant workload were not invoked. New independent review and native grant/workload acceptance remain open; do not infer consent or effective administrator authority from this source pass.

**Review and authorization note:**

Review IGA-004 against the current repository state. Its status or authorization class is not eligible for an actionable generated handoff. Do not claim or execute it without explicit selection, satisfied dependencies, and every required authorization. Never interpret this generated view as approval.

## IGA-007: Add staged runtime-only validation before workload authentication

- **Kind:** feature
- **Priority:** P1
- **Status:** done
- **Wave:** 1
- **Authorization:** local-only
- **Blocker:** _none_
- **Claim:** _none_

**Problem:**

The actual HTTP function can perform a staged plan but cannot separately qualify runtime startup and the vendored SDK import before Graph authentication or report storage access.

**Scope:**

- src/reconcileHttp/run.ps1
- src/modules/IgaCore/IgaCore.psm1
- tests/IgaRuntime.Tests.ps1
- scripts/Test-Repository.ps1
- azd-permissions.json
- docs/operations.md
- docs/backlog.json
- docs/backlog.md

**Acceptance:**

- An explicit Boolean runtimeValidationOnly request on the actual HTTP entrypoint succeeds only in staged-pilot mode, uses the normal vendored SDK loader and returns bounded actual runtime/module metadata without workload authentication, report storage, reconciliation or persistent output.
- Reject malformed/ambiguous options and conflicting workload selectors, fail closed on import/binding errors with existing sanitized responses, and preserve missing/false default behavior and normal identity/retry/connection caching between ordinary calls; invalidate cached connection state whenever the SDK reloads.
- Register actual-entrypoint and real-import controls in the maintained validator, retain existing source/SDK/infrastructure gates, document permission gaps and obtain independent review before commit/push. Do not close the native selected-profile pilot or grant permissions.

**Validation:**

- ./tests/IgaCore.Tests.ps1; ./tests/IgaTimerOutput.Tests.ps1; ./tests/IgaStagedPilot.Tests.ps1; ./tests/IgaLease.Tests.ps1; ./scripts/Test-Repository.ps1
- Compile infra/main.bicep to a private output and run tests/IgaRuntimeTemplate.Tests.ps1 -CompiledTemplatePath against it.
- Validate the canonical backlog and permission schemas and generated Markdown, then review the exact final diff.

**Dependencies:**

- _none_

**Components:**

- _none_

**Sources:**

- AGENTS.md
- src/reconcileHttp/run.ps1
- docs/operations.md

**Evidence:**

- 2026-10-18 source preparation from current main 83ba3922448d43b4e73f5a47456cbb2045c21da6&colon; runtimeValidationOnly is default-off, exclusive of other recognized request selectors and requires staged-pilot mode. The shared vendored loader is reused by ordinary Graph connection and the diagnostic; only the latter returns metadata before authentication. Existing EasyAuth policy, SDK bytes, profiles, infrastructure and ordinary workload behavior are unchanged.
- Actual HTTP-script/real SDK controls passed 118 assertions on PowerShell 7.6.6/.NET 10.0.12&colon; staged-pilot absence/off, strict Boolean and ambiguous fields, conflicting selectors, actual SDK import and command bindings, wrong bindings, sanitized failures, missing/corrupt local SDK despite an already loaded SDK, no Graph-connected flag, ordinary default/false request paths and ordinary selected-identity/retry caching and connect-to-real-diagnostic-to-reconnect sequencing after cache invalidation. Workload/report/Graph/storage/HTTP tripwires protect the diagnostic path.
- All existing CI offline scripts passed, including 110 core assertions, timer output, staged entrypoints and finite leases. Final maintained repository validation passed with 32 JSON files/18 solutions/4 profiles, all 58 SDK 2.38.0 file hashes, positive/negative SDK bootstrap, 41 privacy assertions, 118 runtime assertions and 222 operator-summary assertions. Real Bicep 0.42.1 compilation and the compiled FC1/Flex PowerShell 7.6 contract passed; canonical permission/backlog schemas and generated view were checked.
- This completes source preparation only. IGA-002 retains native startup, managed-identity/Graph permissions, plan/apply/retirement, durable reports, recovery and cleanup qualification. The new permission inventory is partial with explicit baseline/operator/storage/consent gaps and authorizes no grant. No Azure operation, authentication, tenant mutation, profile change, timer enablement, deployment, merge or release occurred.

**Review and authorization note:**

Review IGA-007 against the current repository state. Its status or authorization class is not eligible for an actionable generated handoff. Do not claim or execute it without explicit selection, satisfied dependencies, and every required authorization. Never interpret this generated view as approval.

## IGA-008: Order Function authentication after site creation

- **Kind:** maintenance
- **Priority:** P1
- **Status:** done
- **Wave:** 1
- **Authorization:** local-only
- **Blocker:** _none_
- **Claim:** _none_

**Problem:**

A disposable staged native deployment failed because authsettingsV2 was submitted before its Function site existed.

**Scope:**

- infra/app/api.bicep
- tests/IgaRuntimeTemplate.Tests.ps1

**Acceptance:**

- The compiled reconciler authentication resource explicitly depends on the Function site deployment.
- The compiled-template check rejects the original missing dependency and accepts the corrected template without weakening runtime or authentication settings.
- Retain the failed native attempt and prove its resource cleanup; distinguish deployment ordering from actual runtime and workload acceptance.

**Validation:**

- Compile infra/main.bicep and run tests/IgaRuntimeTemplate.Tests.ps1 against original and corrected compiled templates.
- Run scripts/Test-Repository.ps1; verify native cleanup separately.

**Dependencies:**

- IGA-007

**Components:**

- _none_

**Sources:**

- infra/app/api.bicep
- tests/IgaRuntimeTemplate.Tests.ps1

**Evidence:**

- Disposable staged deployment of commit 1376ece6e63dafb1a5c490ebe9e4086da22f554b in approved sub-mvp/tenant 847b5907-ca15-40f4-b171-eb18619dbfab failed with ResourceNotFound for the authsettingsV2 child before package upload. The compiled child lacked a site deployment dependency. No workload request or Graph grant occurred.
- The corrected source adds only dependsOn&colon; site. The compiled regression rejects the original missing dependency and accepts the corrected template. Full runtime and IGA-002 workload acceptance remain separate open gates.
- The failed attempt resource group and exact subscription deployment metadata were verified absent on 2026-10-18. Cleanup waited for terminal provisioning state and submitted each delete once; package upload, HTTP workload invocation and Graph grants never ran.
- The corrected immutable source f66d9013056e2c8b79acf359b56d0cce29f615fd subsequently deployed successfully in a fresh disposable group. AuthsettingsV2 and the Function site both provisioned, and the actual authenticated runtime-only endpoint succeeded. Both attempts have verified group and subscription-deployment cleanup; source fix and hosted validation are retained in draft PR &num;27.

**Review and authorization note:**

Review IGA-008 against the current repository state. Its status or authorization class is not eligible for an actionable generated handoff. Do not claim or execute it without explicit selection, satisfied dependencies, and every required authorization. Never interpret this generated view as approval.

## IGA-009: Inventory current permission declarations and detect source drift

- **Kind:** maintenance
- **Priority:** P1
- **Status:** done
- **Wave:** 1
- **Authorization:** local-only
- **Blocker:** _none_
- **Claim:** _none_

**Problem:**

The partial permission manifest inventories no normal workload roles, leaving agents unable to compare declared Graph and Azure RBAC requirements before a selected pilot.

**Scope:**

- azd-permissions.json and pinned canonical schema
- Offline inventory checker, registered negative controls and source byte policy
- Current permission-inventory guidance

**Acceptance:**

- Record the current foundation, selected-solution and optional PIM Graph roles plus deployed Azure RBAC principal/phase/scope declarations with exact source hashes.
- Compare inventory roles to actual resolver results for all profiles/solutions, defaults, empty selection and PIM; reject role, source-hash and schema drift without cloud calls.
- Keep incomplete operator, API and cleanup coverage explicit; do not change configured roles, runtime, grant behavior or authorization.

**Validation:**

- ./tests/IgaPermissionInventory.Tests.ps1
- ./scripts/Test-Repository.ps1
- Verify canonical permission/backlog schemas and generated Markdown, and preserve evidence bytes in a fresh Windows-style checkout.

**Dependencies:**

- IGA-007

**Components:**

- _none_

**Sources:**

- azd-permissions.json
- scripts/Get-IgaRequiredGraphPermissions.ps1
- infra/app/rbac.bicep

**Evidence:**

- The inventory records 18 current source declarations&colon; six always-included foundation Graph roles, seven per-solution Graph role requirements, one optional PIM role and four Azure RBAC assignments. Foundation roles remain broad even for empty selection; this is not a least-privilege recommendation, consent approval or live effective-permission claim. No permission or feature configuration changed.
- The offline checker uses the unchanged canonical schema pinned to reviewed Reference revision 2b2e784ba11822272c0e4b8389976f95afafa9b9, verifies source hashes, and compares all 25 actual resolver selections. Nine negative controls reject missing/extra/duplicate roles, stale hashes, unsafe paths, wrong defaults/scopes/principals and unrelated evidence. It is registered in ordinary repository validation and makes no cloud call.

**Review and authorization note:**

Review IGA-009 against the current repository state. Its status or authorization class is not eligible for an actionable generated handoff. Do not claim or execute it without explicit selection, satisfied dependencies, and every required authorization. Never interpret this generated view as approval.

## IGA-010: Fail closed on the selected Azure target before operator writes

- **Kind:** maintenance
- **Priority:** P1
- **Status:** done
- **Wave:** 1
- **Authorization:** local-only
- **Blocker:** _none_
- **Claim:** _none_

**Problem:**

Maintained deployment hooks and the Graph grant script relied on ambient Azure CLI selection and did not prove the current enabled subscription, expected tenant, exact Function resource, or its intended managed identity binding before operator writes.

**Scope:**

- Solution-local operator target guard and maintained azd hook entry points
- Graph app-role grant and post-deploy reconciliation write boundaries
- Offline fail-closed and native/HTTP tripwire fixtures

**Acceptance:**

- Require explicit expected subscription and tenant IDs, then use a fresh subscription-scoped ARM GET to verify exact identity and current Enabled state before deployment or operator mutation.
- Before service deployment, Graph grants and post-deploy reconciliation, bind the exact Function ARM resource to the supplied user-assigned managed identity resource, principal and tenant; reject foreign or malformed targets.
- Scope token requests to the intended subscription, verify returned tenant/subscription metadata, never change the global CLI account, and recheck fresh state immediately before each POST.
- Preserve staged-pilot skips, pinned Graph SDK loading, permission selection, infrastructure resources and role assignments. Add no runtime dependency on Reference.

**Validation:**

- ./tests/IgaOperatorTargetGuard.Tests.ps1
- ./tests/IgaGrantModule.Tests.ps1 and ./tests/IgaStagedPilot.Tests.ps1
- ./scripts/Test-Repository.ps1
- Validate canonical backlog and permission schemas and regenerate docs/backlog.md with the pinned Reference tooling.

**Dependencies:**

- IGA-007

**Components:**

- _none_

**Sources:**

- scripts/IgaOperatorTargetGuard.ps1
- scripts/grant-graph-permissions.ps1
- scripts/postdeploy.ps1
- azure.yaml

**Evidence:**

- Source implementation adds preprovision and predeploy guards plus repeated target checks at the actual Graph-role and HTTP POST boundaries. ARM and token commands carry the expected subscription explicitly; no account selection, login fallback, permission, role, resource or reconciliation behavior was added.
- Offline fixtures cover missing/wrong expected IDs, fresh disabled state despite any stale context, missing/malformed/query-failed metadata, different ambient default, wrong Function/identity/principal and token metadata, and a state change after the first Graph write that blocks all later writes. Pinned and missing SDK controls remain separate.
- This is source-level protection and offline validation only. It does not prove Azure deployment, token acquisition, effective permissions, Graph grants, endpoint execution or workload behavior. IGA-002 remains open for live workload acceptance and IGA-004 remains open for delegated-session design.

**Review and authorization note:**

Review IGA-010 against the current repository state. Its status or authorization class is not eligible for an actionable generated handoff. Do not claim or execute it without explicit selection, satisfied dependencies, and every required authorization. Never interpret this generated view as approval.

## IGA-002: Qualify selected-profile plan/apply/retirement behavior

- **Kind:** verification
- **Priority:** P1
- **Status:** proposed
- **Wave:** 2
- **Authorization:** tenant-write
- **Blocker:** _none_
- **Claim:** _none_

**Problem:**

The pilot can reconcile immediately once permissions exist; plan-only and ownership evidence are essential.

**Scope:**

- docs/
- scripts/
- tests/

**Acceptance:**

- Start with postdeploy reconcile and auto-grants off; report exact profile permissions before separately authorized apply.
- Test leases, mutation limits, owned-object drift, approval-issued retirement and partial recovery.
- Retain managed-identity assignments and exact teardown evidence; no broad profile expansion.

**Validation:**

- From the solution root run ./scripts/Test-Repository.ps1
- Run focused tests for changed behavior from tests/; fixtures do not prove live-service or endpoint behavior.
- After separate authorization, retain redacted exact-target live evidence and cleanup results outside public Git. Do not execute live operations from this backlog alone.

**Dependencies:**

- _none_

**Components:**

- _none_

**Sources:**

- AGENTS.md
- README.md
- https&colon;//github.com/nathanmcnulty/azd-entra-iga/issues/16
- https&colon;//github.com/nathanmcnulty/azd-entra-iga/pull/17

**Evidence:**

- Merged PR &num;17 at current main adds IGA&lowbar;STAGED&lowbar;PILOT&lowbar;MODE to disable both timers and Logic Apps, suppress automatic Graph grants/postdeploy reconciliation, reject HTTP apply and retain explicit plan-only reports. The selected-profile apply, retirement and authorized live pilot acceptance in this item remain unproven, so it stays proposed.
- 2026-10-18 bounded staged native qualification at source f66d9013056e2c8b79acf359b56d0cce29f615fd in approved sub-mvp&colon; the actual 97-file ZIP &lpar;SHA-256 2ece8b64fdca21e53f48a4941b2236bb2915a58bed3ec9d63351ea2c2ee5b618&rpar; deployed and the authorized runtime-only HTTP request returned 200 with PowerShell 7.6.5/.NET 10.0.11/Graph Authentication 2.38.0 and verified command bindings. Anonymous access returned 401. Both timers and both Logic Apps remained disabled; iga-state and iga-reports were empty. No Graph grant or reconciliation ran. The resource group and exact subscription deployment metadata were verified absent; global CLI context was unchanged. This closes only the selected startup/diagnostic evidence gap, not managed-identity Graph, permissions, plan/apply/retirement, durable reports, failure recovery or scheduled workload acceptance.

**Review and authorization note:**

Review IGA-002 against the current repository state. Its status or authorization class is not eligible for an actionable generated handoff. Do not claim or execute it without explicit selection, satisfied dependencies, and every required authorization. Never interpret this generated view as approval.

## IGA-003: Add optional operator status and failure notification contracts

- **Kind:** feature
- **Priority:** P2
- **Status:** done
- **Wave:** 3
- **Authorization:** local-only
- **Blocker:** _none_
- **Claim:** _none_

**Problem:**

Reports contain useful authorization, membership-change and retirement decisions that need consistent status.

**Scope:**

- scripts/
- infra/
- docs/
- azd-components.lock.json
- azd-permissions.json
- src/ &lpar;production operator-summary and optional envelope boundaries&rpar;
- tests/ &lpar;actual handler and domain regressions&rpar;

**Acceptance:**

- Bound and redact membership-related reports, separating plan warnings from applied changes.
- Optional notification-contracts/Azure Monitor report lease conflicts, failure and pending approval without performing reconciliation.
- Disabled paths add no permission delta and preserve ownership/approval controls.

**Validation:**

- From the solution root run ./scripts/Test-Repository.ps1
- Run focused tests for changed behavior from tests/; fixtures do not prove live-service or endpoint behavior.

**Dependencies:**

- _none_

**Components:**

- deployment-validation
- notification-contracts
- azure-monitor-scheduled-query-notifications

**Sources:**

- README.md

**Evidence:**

- Partial privacy improvement&colon; controlled HTTP failure responses/logs and timer terminal exceptions use fixed safe codes, including module-import and nested-provider failures. Per-solution partial-failure logging is sanitized; successful HTTP full reports, detailed durable reports, original statuses, ownership, leases and exact approvals remain unchanged. PowerShell 7.6.6 actual entrypoint fixtures&colon; 41 assertions; registered validator and all four existing offline scripts plus exact Bicep compilation pass. This does not close optional envelopes, bounded summaries or plan/applied attribution; IGA-003 remains proposed. Fixtures do not prove Azure Functions host-level redaction or alert/recipient delivery.
- Source acceptance completed in https&colon;//github.com/nathanmcnulty/azd-entra-iga/pull/21, merged as 62343029d6d273ba8ea0f043dfe0590a5fe68e98. Independently reviewed bounded operator and notification projections separate plan warnings, attempted changes, and provider-acknowledged changes; private administrative reports remain restricted. Default-off notification report reads return before reconciliation, and existing native Azure Monitor rules cover failure, lease conflict and pending approval. Optional controls add no permissions and preserve ownership, approval, leases and immutable report history. Relevant canonical components were evaluated; no transport or consent expansion was adopted.
- Exact-head and published-main validation passed on PowerShell 7.6.6&colon; Core 110, privacy 41 and operator 222 assertions; timer, staged-pilot and finite-lease checks; 58 vendored SDK files; 34 JSON files, 18 solutions and four profiles; hosted Bicep build and compiled FC1/FlexConsumption PowerShell 7.6. Independent request-boundary probes passed 15 additional cases. This done state is local source acceptance only&colon; native hosting, live storage/Graph behavior, effective permissions, Azure Monitor ingestion, action-group or recipient delivery, temporal behavior and lifecycle completion remain unproven.

**Review and authorization note:**

Review IGA-003 against the current repository state. Its status or authorization class is not eligible for an actionable generated handoff. Do not claim or execute it without explicit selection, satisfied dependencies, and every required authorization. Never interpret this generated view as approval.
