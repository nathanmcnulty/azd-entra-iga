# Deployment-agent working agreements

## Authority

- Treat the administrator's request as the authority boundary. Inspection and offline validation do not authorize Azure deployment, Graph grants, tenant reconciliation, PIM, retirement, or cleanup.
- Before mutation, report the selected account, tenant, subscription, cloud, profile/solution IDs, Graph permissions, post-deploy behavior, mutation limits, bootstrap identities, and expected tenant objects.
- Follow the local guide's separate authorization gates for reconciliation, broader profiles, emergency membership, access-package policies, PIM, and retirement.

## Authentication and secrets

- Never use, initiate, or recommend device-code authentication.
- Reuse normal cached Azure Developer CLI/Azure CLI sessions and operating-system broker or browser authentication.
- Stop on account, tenant, subscription, audience, consent, or authorization mismatch.
- Never print or persist tokens, credentials, raw Graph payloads, member identifiers from reports, or other bearer secrets.

## Workflow

- The public quickstart is `azd init -t nathanmcnulty/azd-entra-iga && azd up`, but it may invoke tenant reconciliation once permissions exist.
- Default to the staged plan-only pilot. Set `IGA_STAGED_PILOT_MODE=true`, `IGA_RUN_POSTDEPLOY_RECONCILE=false`, and `IGA_AUTO_GRANT_GRAPH_PERMISSIONS=false` before `azd up`.
- Grant only permissions resolved for enabled solutions, invoke `planOnly=true`, and present the durable report before apply.
- Respect ownership markers, mutation limits, blob leases, and exact report-issued retirement approvals.
- Explain what Azure teardown preserves and resolve exact object IDs before cleanup.

Follow the local [deployment guide](docs/agent-assisted-deployment.md) for administrator review.

Maintainers can use the shared `azd-maintain` skill from `azd-reference` if installed.
