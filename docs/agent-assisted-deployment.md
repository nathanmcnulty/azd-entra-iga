# Agent-assisted deployment

An agent can reduce command-line friction, validate the repository offline, inspect prerequisites, deploy Azure infrastructure, explain a plan-only report, and compare authoritative state. The administrator remains responsible for the selected identity, tenant, subscription, Graph grants, tenant mutations, retirement approvals, and cleanup. Microsoft Graph application-role consent/assignment is a separate **Global Administrator or Privileged Role Administrator** responsibility from Azure deployment and feature reconciliation.

## Safe workflow

1. Ask the agent to run the offline tests and summarize the selected profile, permissions, default post-deploy reconcile, tenant objects, and cleanup behavior.
2. Confirm the exact Azure CLI account, tenant, subscription, and cloud.
3. Use the staged deployment in [operations](operations.md#staged-plan-only-deployment) with post-deploy reconciliation and automatic Graph grants disabled.
4. Complete normal broker/browser authentication yourself. Never provide a token or credential to the agent.
5. Have a **Global Administrator or Privileged Role Administrator** review and grant/assign the Graph application roles for the exact enabled solutions.
6. Invoke only `planOnly=true`; require the agent to summarize projected mutations, ownership collisions, unresolved identities, capabilities, and retirement candidates.
7. Explicitly authorize a non-plan reconciliation only when the plan matches the intended pilot.
8. Verify the durable report and authoritative tenant objects.
9. Before cleanup, retain the final report, approve retirements individually, and resolve the exact Azure lock and tenant-object IDs.

## Authority boundaries

Permission to deploy Azure infrastructure does not authorize Graph role grants or tenant reconciliation. Permission to reconcile does not authorize broader profiles, emergency/bootstrap membership, access-package policies, PIM, increased mutation limits, retirement, or cleanup. An agent must stop rather than work around authentication, consent, audience, tenant, ownership, or capability failures.
