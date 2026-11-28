# axioma_data

единственная точка SQL/Drift-доступа платформы

- **Публичная поверхность:** `lib/axioma_data.dart` (поддерживаемый public entrypoint).
- **Слой:** data.

Канон — `plans/erp/`. Инварианты и запреты — `CLAUDE.md`/`AGENTS.md` в корне репо.

### Temporal versions

A domain module declares `SchemaTable(temporalKey: [...], columns:
[...temporalColumns, ...domainColumns])`. Key columns are non-null TEXT or int64;
a tenant key starts with `org_id`. Temporal seeds are rejected: content enters
through `supersede`. Domain codecs implement `TemporalCodec<T>` and encode only
domain columns. The repository assigns ULID and recording/retirement metadata.

```dart
final versions = db.temporal(
  codec: rulesCodec,
  clock: clock,
  ids: ids,
  // orgId: orgId, // required for tenant tables; omitted for global content
);
final replacement = await versions.supersede(nextRule, supersedes: [oldRule.id]);
final knownThen = await versions.asOf(effectiveDate, knowledgeAt: recordedInstant);
```

Dates are strict `YYYY-MM-DD` with a null open end. `asOf` uses the supplied
calendar components; knowledge instants use UTC microseconds. A replacement
preserves the original interval and content. To close an interval and append
an adjacent version, execute both calls inside `db.transaction`. Temporal
batches address one business key; multiple keys belong in separate transactions.
A failed nested `supersede` rolls back its savepoint even if the caller catches
it. `OverlapViolation` represents both application and PG exclusion conflicts;
its optional `cause` preserves the database exception. Other database failures
propagate unchanged. Busy retry belongs around the complete operation.

PostgreSQL migration hosts install generated ranges and partial EXCLUDE and
provision the configured application role's restricted writes. Application nodes
only verify deployed guards. SQLite relies on the repository and its serialized
transaction; direct SQL bypass is outside the supported write contract. See
[migrations](migrations/README.md) and ADR-099.

## Extensions, settings and disposable projections (P5.4)

Hosts compose extension indexes before opening storage, using
`ExtIndexGenerator.apply(module, indexes)` and a single schemaVersion lane.
`indexed: true` registration requires a matching typed descriptor in that
schema. Both engines store a generated scalar derived from the ext JSON and
index it (D49 / ADR-100); tenant runtime never creates columns or indexes.
`CreateExtIndex` is a host migration operation. SQLite rebuilds preserve rows,
indexes and foreign keys; PostgreSQL adds the generated column and index.
Indexed user keys share one deployed type across organizations in shared-schema
PG. Direct JSON values are written only after `ExtFieldRegistry.validate` (or
through its bounded `write` API); domain repositories/commands remain responsible
for calling validation on their own write paths. Financial/temporal writes are
never delegated to this generic updater.

`database.extFields(clock: ..., ids: ..., orgId: ...)` returns an immutable
organization scope; omitting orgId denotes global deployment declarations.
Only plugin-owned fields are global; user fields carry orgId. `declare` appends
through TemporalRepository, `asOf` includes global plus current-org declarations,
and `aiToolSchemaVersion()` returns a persistent integer revision for MCP.
`schemaFingerprint(date)` identifies the exact historical/current slice, including
scheduled expiration; neither value depends on process-local counters.
Labels, enum values, required fields, namespace keys and scalar values are checked.
The previous empty P5.2 registry scaffold upgrades with `UpgradeExtRegistry`.
A populated legacy registry requires an explicit validity/backfill policy and
is rejected without data loss; the framework never invents historical dates.

`database.settings(definitions: ..., clock: ..., ids: ..., orgId: ...)` resolves
org > installation > declaration default. Writes require a known key, exact JSON
type and the module's validator. Values carry declaration_version; incompatible
revisions fail until an explicit host value migration is supplied (D50). `reset`
removes only this scope's override. The installation repository is a host/admin
boundary; access policy enforcement belongs to the P5.5 consumer.

`database.projection(...)` binds one organization, key, reducer version and a
read-only ProjectionSource. Reducers receive detached JSON values. A host wires
`ensureReady` into the kernel's `projectionsReady` bootstrap callback. It checks
persisted version, validity and watermark, then catches up to a captured journal
head. `rebuild` starts from empty state and replaces the entire result;
`invalidate` forces the next startup to rebuild. State and watermark commit in
one transaction. Source implementations supply every scoped event through their
captured head and stable, increasing positions; the builder rejects bad ordering,
missing tail and regressing heads. Journal retention must preserve rebuild inputs.
