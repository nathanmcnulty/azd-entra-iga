# Backlog: nathanmcnulty/azd-entra-iga

> Generated from `docs/backlog.json`. Edit the JSON source and regenerate this file.
> Standard: [azd agent backlog standard](https://github.com/nathanmcnulty/azd-reference/blob/main/standards/agent-backlogs.md). This link is review guidance, not a runtime dependency.

- **Schema version:** 1.0.0
- **Repository:** nathanmcnulty/azd-entra-iga
- **Source revision:** `71be963fba698eb4a868be2d03e1751c64925c1b`
- **Captured:** 2026-10-04
- **Items:** 6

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

## IGA-004: Reconcile unlocked delegated-Graph vendoring with canonical lock adoption

- **Kind:** discovery
- **Priority:** P1
- **Status:** proposed
- **Wave:** 1
- **Authorization:** local-only
- **Blocker:** _none_
- **Claim:** _none_

**Problem:**

The repository contains vendored-Graph update tooling without a root component lock, so formal adoption is not yet established.

**Scope:**

- scripts/
- azd-components.lock.json &lpar;new if absent&rpar;
- azd-permissions.json
- docs/

**Acceptance:**

- Compare existing vendored coordinator bytes with graph-delegated-authentication 0.1.1 and document drift.
- Only compatible delegated bootstrap behavior is eligible; app-only reconciliation remains solution-owned.
- If adoption is selected, record exact immutable source/hash ownership and run tenant/audience/scope mismatch fixtures; no new consent is inferred.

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

**Evidence:**

- Merged PR &num;15 restores the exact omitted Microsoft.Graph.Authentication.format.ps1xml file, updates its integrity inventory and checks module import. That repairs issue &num;14 without adopting the broader canonical component lock requested by this item, so the remaining lock decision stays proposed.

**Review and authorization note:**

Review IGA-004 against the current repository state. Its status or authorization class is not eligible for an actionable generated handoff. Do not claim or execute it without explicit selection, satisfied dependencies, and every required authorization. Never interpret this generated view as approval.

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

**Review and authorization note:**

Review IGA-002 against the current repository state. Its status or authorization class is not eligible for an actionable generated handoff. Do not claim or execute it without explicit selection, satisfied dependencies, and every required authorization. Never interpret this generated view as approval.

## IGA-003: Add optional operator status and failure notification contracts

- **Kind:** feature
- **Priority:** P2
- **Status:** proposed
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

- _none_

**Review and authorization note:**

Review IGA-003 against the current repository state. Its status or authorization class is not eligible for an actionable generated handoff. Do not claim or execute it without explicit selection, satisfied dependencies, and every required authorization. Never interpret this generated view as approval.
