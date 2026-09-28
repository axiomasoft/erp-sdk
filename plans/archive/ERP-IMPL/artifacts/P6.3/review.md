# P6.3 — focused full self-review

D55 explicitly accepted by owner. No agent delegation requested. Review covers
pure fold, exact representation, journal/facts boundaries, tenant persistence,
rollback, migration, restart and deterministic rebuild.

- Raw amounts never pass through int/nano or floating-point. Exact decimal
  addition preserves arbitrary finite precision. Integer sums use checked BigInt.
- An immutable map copy makes partial event application unobservable on failure.
  Every metric, including emitted, uses the same reducer for increment/rebuild.
- Source position is injected from ProjectionEvent, never trusted from payload.
  The source contract requires the complete ascending committed tenant journal;
  empty contributions preserve coverage. Duplicates are skipped by the checkpoint.
- Effective date selects year/person buckets; retro inserts advance journal
  freshness while leaving previously captured facts unchanged. Fact certification
  covers each selected metric through the processed prefix, including no-ops.
  Missing buckets stay missing. calculate still checks every accumulator.
- Storage binds org and rejects foreign payloads, unknown fields, duplicate keys,
  noncanonical raw, mixed denominations and inconsistent year/date. Composite FK
  blocks foreign-person writes. Authorized user facets cannot access the port.
- Outer transaction and the existing projection lock cover the fold/checkpoint
  and replacement rows. A foreign-party failure after checkpoint processing rolls
  back both copies. Verified on SQLite and PG; two independent PG connections
  produce the same state. No shared generic projection code was changed.
- Rebuild starts at zero even when BOTH JSON checkpoint and materialized rows
  have been corrupted with valid-looking values (T-15). Restart consumes only the
  tail. Duplicate catch-up preserves tax-row metadata even after the clock moves.
- AddColumn migration leaves legacy raw null rather than inventing precision;
  a full journal fold replaces old integer raw. Host chooses its schema revision.
- N7: 500 series × 500 emissions. N8: 500 line sets over unit/mode/scope/currency
  factor combinations. N9: 500 journals, exact independent integer-scaled oracle,
  signed reversals, retro years, person buckets, duplicates and JSON roundtrips.
  Full shrinking/stateful/golden lane remains the explicitly excluded P6.4 scope.
- Product diff is limited to tax, narrow data integration and ADR-105. Existing
  foreign dirty changes and the unrelated Layout v2 migration are preserved.

Implementation choices/limits: materialization currently replaces all rows for
one org atomically (batch catch-up), prioritizing simple correctness; no unmeasured
throughput claim. Host supplies journal classification and committed emissions;
finance adapter integration remains P7. Historical replay uses saved TaxFacts and
as-of rulesets, not current payer-state rows. No push/release or tax content added.
