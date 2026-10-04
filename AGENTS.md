# Deployment-agent working agreements

## Authority

- Treat the administrator's request as the authority boundary. Inspection and offline validation do not authorize Azure deployment, Graph grants, tenant reconciliation, PIM, retirement, or cleanup.
- Before mutation, report the selected account, tenant, subscription, cloud, profile/solution IDs, Graph permissions, post-deploy behavior, mutation limits, bootstrap identities, and expected tenant objects.
- Use the staged plan-only deployment unless the administrator explicitly authorizes immediate reconciliation.
- Do not enable broader profiles, emergency membership, access-package policies, PIM, or retirement approvals without explicit approval.

## Authentication and secrets

- Never use, initiate, or recommend device-code authentication.
- Reuse normal cached Azure Developer CLI/Azure CLI sessions and operating-system broker or browser authentication.
- Stop on account, tenant, subscription, audience, consent, or authorization mismatch.
- Never print or persist tokens, credentials, raw Graph payloads, member identifiers from reports, or other bearer secrets.

## Workflow

- The public quickstart is `azd init -t nathanmcnulty/azd-entra-iga && azd up`, but it may invoke tenant reconciliation once permissions exist.
- For a controlled pilot, set `IGA_STAGED_PILOT_MODE=true`, `IGA_RUN_POSTDEPLOY_RECONCILE=false`, and `IGA_AUTO_GRANT_GRAPH_PERMISSIONS=false` before `azd up`.
- Grant only permissions resolved for enabled solutions, invoke `planOnly=true`, and present the durable report before apply.
- Respect ownership markers, mutation limits, blob leases, and exact report-issued retirement approvals.
- Explain what Azure teardown preserves and resolve exact object IDs before cleanup.

See `docs/agent-assisted-deployment.md` for the human-facing workflow.
