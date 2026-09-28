# P5.4 root review

Review method: direct root inspection plus adversarial integration tests; no
independent agent review is claimed. Product schema and shared state require
checking deployment, role, scope, transaction and replay boundaries.

- D49 replaces the failing PG expression predicate with a generated column.
  EXPLAIN runs under the forced-RLS application role, never a privileged bypass.
- Index migration tests preserve a party's ext data and a referencing document;
  SQLite FK toggles precede the outer transaction and integrity is checked before
  commit. Existing indexes/triggers are restored by Drift. Index creation is
  idempotent across multiple generated fields in a single SQLite table rebuild.
- A legacy registry with values fails before replacement; the enclosing migration
  rolls back earlier column/index operations. Temporal metadata is not invented.
- Mixed registry visibility is an SQL predicate on both engines. PG adds
  field_scope RLS; scope_key mirrors nullable org identity, with a composite
  temporal lineage FK. Codec metadata remains repository-owned.
- Settings read/write/reset are permanently scoped, with exact type and module
  validation; incompatible declarations fail on both reads and writes. Defaults
  and submitted values are detached from caller mutation. D50 records the missing
  value migration policy explicitly, as required by item Scope Excluded/If-then.
- Projection updates serialize per org/key. Rebuild/invalidations/version changes
  start from empty state; pure reducer/source failure rolls back watermark and
  payload. Source head and ordered event range are checked before persistence.
- New raw SQL and dialect branching stay inside db/dialect. Private Drift types
  do not appear in the public barrel. Host/admin API owners enforce access policy;
  P5.4 does not resolve PDP attributes or introduce domain projections.

Remaining host responsibilities: declare migrations on the schemaVersion lane,
provide a policy for populated legacy registry backfill / setting value revision,
validate JSON on domain-specific extension write paths, wire ensureReady into
projectionsReady, and supply a replayable org-scoped journal source. These are
explicit boundaries, not claims of automatically migrated content or kernel wiring.

Final numeric revision review: the public aiToolSchemaVersion lane remains an
integer. It derives from immutable scoped row count + 1; supersede appends and
rollback removes the whole attempted append. The exact time-slice hash is a
separate schemaFingerprint, so there is no hash masquerading as the numeric lane.
Independent PG application connections confirm per-projection serialization.
