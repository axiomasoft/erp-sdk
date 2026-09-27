# axioma_mcp

`HostMcpRegistry` is the MCP policy-enforcement boundary. The authenticated host
injects identity, PDP, authoritative resource/revision resolution, durable audit,
obligation handling and the existing command bus/envelope factory. Metadata fixes
tier and permission; model text cannot provide them. Closed finite input schemas
are validated at registration and invocation. Canonical inputs contain integer
JSON numbers, with explicit size/depth budgets; no arbitrary JSON Schema keywords
are silently ignored. Batch registration is atomic and unloading invalidates proofs.

Tier 0 reads recheck authorization before releasing data. Tier 1 writes are draft
only. Tier 2/3 effects require an inspected, audited opaque confirmation bound to
principal, tenant, tool, argument hash, resource/revision, policy trace and expiry.
A proof is consumed before dispatch and cannot authorize concurrent distinct steps.
For Tier 3, `authorizeStanding` signs one finite batch of inspected effects
(maximum 64, expiry at most 15 minutes). Its opaque grant provides one proof per
exact tool/argument pair; unplanned effects have no proof. Registration requires
an injected durable post-hoc review sink, which receives the command receipt
binding after dispatch. Review delivery failure returns an explicit reconcile
reason; it never claims the already dispatched effect was rolled back. Policy/context changes,
unloading, tenant changes, cancellation and stale revisions prevent dispatch.
Every write goes through core CommandBus authorization and idempotency; executed
or failed outcomes are audited. Money-execution tools are excluded at every tier.

`registerSemanticTools` registers owner callbacks via `AxiomaContext.mcp`:
list/describe metrics, validate/run query, explain tax and explain access. Data/tax
implementations stay in their owning packages; the host supplies schemas and
permissions. The playground binds actual `SemanticQuery` and checks result/denial
parity using SQLite. Legacy `AxiomaMcpServer` catalog prototypes remain compatible,
but its unbound invoke returns `host_authorization_required`; migrate execution to
the host registry rather than bypassing PDP.

Run `dart test` through the workspace's Flutter-matched Dart SDK.
