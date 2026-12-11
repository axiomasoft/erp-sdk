# SP-18 — governed metric SQL, human/MCP parity

2026-09-24. The bounded proof passes on SQLite 3.53.4 and PostgreSQL 16.14.
Human-drill and MCP invoke one `SemanticQuery.run`, with runtime authorization
before compiling an exact tenant/branch predicate into SQL. Missing predicate
or ability produces an explicit `Reject` before a metric query is issued.

## Canon and implementation

The item uses the earlier shorthand “same subject / compile-time PDP”. Its
required source, **08 §4/§9.2 RV-9**, specifies **same subject AND context** and
two stages: runtime `can()` with obligations, then row-scope compilation. This
PoC implements that clarified canon; different channel/actor_kind/ai_tier can
legitimately yield different decisions. No design decision or SDK API changes.

`FixtureAuthz` reuses SP-12's `compileSources`/`decide` and expression model for
runtime conditions; it does not build another full PDP. Its typed row scope is
an exact branch set (or explicit tenant-wide scope). There is a separate grant
for every relation ability: journal, account, account group. The shared path
requires their union and intersects their row scopes before constructing SQL.
Every query also binds `org_id` from the host's actor. Missing `RowScope` is
denied; an explicitly empty intersection returns a successful empty result.
Unsupported resource-dependent runtime conditions evaluate to deny; they are
never silently widened to TRUE for an aggregate.

The simplified SP-17 schema/generator/DB fixture is reused as a path dependency.
The compiler here owns its SQL, parameters and fixed join path; caller input is
only a certified metric key and a strict ISO date interval. It rejects unknown
keys, SQL/predicate/identity/context fields, unknown metrics and malformed dates.
Numeric fixture tenant IDs must be canonical (`01`, `+1`, whitespace aliases
are rejected). No user text becomes an SQL identifier or expression.

`org_turnover` denies row-limited visibility. `visible_turnover` explicitly opts
into filtered results and marks `appliedGovernance.filtered`. `turnover` is a
row-scoped metric. Masking replaces measures with typed NULL **in SELECT** and
marks column metadata. `auditRead` is deduplicated across abilities; the trusted
PEP callback must complete before response delivery, otherwise `Reject`.
The callback models enforcement ordering; durable audit storage is downstream.

Compiled SQL/bindings go only to an optional host diagnostic sink. The serialized
response carries semantic explanation and governance metadata, not SQL or table
names. Minimal `HumanDrill` and `McpMetricTool` adapters forward to the same
service and bind a host-authenticated initiator/context outside request JSON.
This is not an actual MCP transport or UI implementation.

## Evidence

21 tests, including the following on each engine:

- Same actor/context gives identical outcome, predicate, parameter order and
  rows for both adapters; an independent Dart row reducer checks the actual sum.
- Missing any relation ability, missing predicate, ungranted actor and context
  restriction deny before SQL. Tenant aliases and unsupported conditions fail closed.
- Cross-tenant identities, malicious dates/metrics and attempted subject/org/
  SQL injection via payload are rejected.
- Scopes intersect across relations; org-wide aggregates cannot silently shrink;
  opt-in results are marked; authorized empty results remain distinct from deny.
- Missing/failing obligation handlers block delivery. Column masks are applied
  in the projection; caller explanation has no SQL/table names.
- Seed 240918: **60 cases per engine**, both tenants, varying branch sets,
  subjects and contexts. Both adapters match an independent row-by-row reducer.

Cross-dialect serialized allowed/masked/denied responses are byte-identical;
[artifacts/parity.json](artifacts/parity.json) records the deterministic output.
The fixture has 1,000 balanced lines per org / 2,000 total; performance is SP-17.

```bash
# From repository root; starts only the dedicated disposable spike service.
docker compose -f spikes/sp17_semantic_perf/docker-compose.yaml up -d --wait
PERF_PG_URL=postgres://postgres@127.0.0.1:55441/sp17 bash spikes/sp18_pdp_inject/validate.sh
```

The validator uses enforced lockfile, analyze, format and tests. PG is mandatory;
tests do not silently skip it, and each PG fixture owns a separate temporary DB.

## Trust boundary and limits

Assets are synthetic financial aggregates and diagnostic SQL. Untrusted input
is the metric request; trusted host inputs are actor/context, grants, diagnostic
sink and obligation handler. The tests target tenant disclosure, predicate/SQL
injection, missing authorization, silent partial totals and premature delivery.
AI receives no independent principal or privilege-granting request field.

The exact scope compiler handles tenant plus branch sets only. It does not use
SP-12's conservative PG RLS superset as the exact application filter. Full AXF
row compilation, policy revision/revocation races, live PDP/cache integration,
FORCE RLS/non-owner deployment, real authentication, real MCP transport, durable
read audit, report version/as-of pinning, multi-metric dependency graphs and
transaction-currency aggregation remain outside this item. Only functional
minor-unit turnover is in the catalog; unsupported requests are rejected.
The host diagnostic sink is trusted and must not be exposed as a tool response.

No production auth boundary is deployed by this spike. Public types belong only
to this standalone PoC (`Actor`, grants/scopes, query outcomes and adapters);
the SDK contracts and existing SP-12/SP-17 packages are unchanged.
