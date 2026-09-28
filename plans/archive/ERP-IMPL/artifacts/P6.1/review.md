# P6.1 self-review

Reviewed domain/port/schema boundaries against the P6 blueprint, canonical §3.3–3.4
and accepted D53. Product commit is limited to tax, affected data integration and
ADR-103; foreign workspace changes and the owner's independently shortened
CLAUDE.md remain outside that commit.

Concrete findings resolved and covered:

- Literal schedule gaps/closed upper bounds must be rejected rather than repaired.
- Replay hash cannot depend on retirement metadata written after the calculation.
- Empty-schema PostgreSQL replacement must detach both legacy and current FKs,
  then restore all current FKs inside the migration transaction. Populated
  preimages reject before DDL; rollback and reopening are tested on both dialects.
- Concurrent package invalidation must prevent an older async miss from being
  published back into the cache. Different basis dates, jurisdiction, regime and
  organization cannot reuse an incompatible slot. Applicability is re-evaluated.
- Special-zone membership is explicit even when its path prefixes the territory.
- Activity prefixes include scheme identity and segment boundaries. Set versions
  and annual coefficients replay independently of rule revisions.
- PostgreSQL cold reads use one repeatable-read snapshot; a peer inserts content
  between two reads without changing that snapshot.

The tax benchmark measures warm domain resolution and hashing over a synthetic
5,000-rule corpus, three hierarchy levels and 25 winning rules. It is not a cold
SQL or production-hardware SLA. The data adapter's cold path currently loads
valid-time slices; future indexed narrowing is an optimization, not benchmarked
here. All content values remain data; formula/calculation/rounding execution and
production content remain subsequent work.
