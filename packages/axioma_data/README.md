# axioma_data

единственная точка SQL/Drift-доступа платформы

- **Публичная поверхность:** `lib/axioma_data.dart` (баррел; пуст до P2+).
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
