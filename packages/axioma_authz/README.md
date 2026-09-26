# axioma_authz

Synchronous policy decisions over committed, versioned authorization state.
The public contract is `Authz.can(subject, action, resource, context)`, `canBatch`,
`effectiveAbilities` and `explain`. `effectiveAbilities` is an optimistic composition
hint; execution must always call `can` on the actual resource.

Host wiring:

1. Compose `AuthzSchemaModule` with core/sys/ext and the application's resource
   modules. Seed active abilities and immutable builtin role templates; expand
   `builtinRoleTemplates` against the catalog rather than interpreting wildcards.
2. Create tenant-bound `AuthzStorage`, `RoleRepository`, `Pdp` and `AuthzAudit`.
   `loadSubject` reads authoritative profiles; `loadOrgAttributes` resolves declared
   `SettingsRepository` values from org > installation > defaults. Prepare a snapshot
   at each entry point before calling the synchronous PDP. The repository persists
   and restores a monotonic installation anchor in `sys_setting`.
3. Bind core's `commandAuthzResolverProvider`, `commandDecisionRecorderProvider`
   and `commandObligationExecutorProvider`. The resolver loads stored resource
   attributes and human identity, and derives AI tier/ceiling/confirmation from
   trusted host state. `AuthzAudit.recordWrite` records every decision before the
   handler. Enforce nonblank reason, use `ApprovalRepository` for two distinct
   approvers, and supply the UI confirmation executor. Missing executors deny.
4. Install `OrgDataAccess.authorized(RepositoryReadAuthorization(...))` in user
   contexts. Bind `auditRead` to `AuthzAudit.read`. Every returned row passes the
   PDP; audit failure prevents release. Raw host storage is a privileged capability.
5. Mutate roles through `RoleRepository`; use `changeOrgSettings` and `changeSubject`
   to couple settings/profile changes with version invalidation. Do not write these
   inputs through an independent transaction. Global catalog/template changes use
   the privileged deployment lane and must invalidate every affected org.

Policies use the shared serializable AXF AST. Undeclared paths are rejected on save;
missing runtime attributes fail closed. Host-declared custom profile/extension paths
are explicit `declaredAttributes`; deploy/environment attributes are not policy data.
Delegation is depth one and always rechecks the delegant's direct rights. Versions,
expiry boundaries and a persisted clock prevent stale privileges.

The default `policies/sources.json` is an empty, deny-all deployment manifest. Replace
it with the reviewed org-wide source configuration (including direct delegant sources),
then generate `policies/generated.sql` using `dart run bin/rls_generate.dart`.
Deploy with an owner connection through the data migration lane. Runtime connections
must not be superusers or BYPASSRLS roles. Resource deployment removes bootstrap
scopes; never leave an unrestricted permissive policy alongside resource scopes.

`dart run bin/rls_ci_diff.dart <database>` checks compiler output against the committed
SQL, then compares independently installed `expected` and `actual` PostgreSQL schemas.
Set `AXIOMA_AUTHZ_PG_URL` for the CI server; local default is the SDK test container.
The PG harness creates/drops an isolated database and roles. Tests include 120,000
PDP/RLS comparisons and intentional policy drift. `python3 tool_mutations.py` runs
M1–M12 with byte-for-byte restoration of mutated sources. Run it without concurrent
source edits. `dart compile exe benchmark/bench.dart` measures the AOT acceptance lane.
