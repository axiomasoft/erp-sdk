# P5.3 implementation review

Scope: temporal write/read path, composed schema/DDL, PG role and tenant boundary,
SQLite/PG transaction composition, public exports and affected package tests.
Performed in the implementing root using quality:code-review; no independent
agent review is claimed.

- Frozen repository contract has exactly supersede/asOf. Internal asOfKey,
  retryOnBusy, StorageDatabase, DriftTemporalRepository and Drift DSL mixin are
  absent from the public barrel. Codec/schema/factory glue is necessary to use
  the frozen contract with domain rows through the ADR-098 composition.
- Dates validated before transaction; targets copied before awaiting; keys are
  scalar and complete; tenant identity cannot be changed by an input row.
- Lock precedes re-read. Replacement IDs/timestamps are assigned internally.
  Historical intervals/content are preserved, target updates are guarded, and
  the retired instant equals the successor recording instant. Savepoint rollback
  covers late write failures and guard mapping before the caller resumes.
- PG EXCLUDE is partial, deferred only while the pair is inconsistent, then
  immediately checked. The guard-only error test injects an owner trigger and
  checks the mapped cause plus usability of the enclosing transaction.
- Core fresh schema and forward CreateTable migration install the same guards.
  Tenant FK/RLS and restricted app writes exercised through the public facade.
- Independent PBT model uses day coverage sets, full snapshot comparison and
  chain traversal. Test-only timezone conversion bug in cached coverage was
  corrected to UTC before the final seeded run. Golden inputs remain byte-identical.
- SQL locale order is not canonical dump order: identical canonical sorting on
  both engines preserves every stored value. No per-dialect expected dump exists.

Validation limits: production SQLite intentionally has one writer; the internal
engine harness opens two independent executors to test violating that deployment
assumption. Multi-key outer transactions are outside the no-deadlock contract;
callers use one key per temporal batch. Raw SQLite writes are not protected by
EXCLUDE. Domain content/schema migrations and distributed content installation
remain downstream work. No additional product defect found in this review.
