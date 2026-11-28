# Semantic performance harness (SP-17 / UV-10)

Run from `tools/perf` (standalone Dart package, outside the SDK workspace):

```bash
dart pub get --enforce-lockfile
dart run bin/generator.dart --rows 100000 --seed 42 --out journal.db
dart run bin/runner.dart --db journal.db --scenario warm --json warm.json
dart run bin/runner.dart --db journal.db --scenario cold --iterations 50 --json cold.json
dart run bin/runner.dart --db journal.db --scenario writer --json writer.json
dart run bin/runner.dart --db journal.db --scenario rollup --json rollup.json
PERF_PG_URL=postgres://postgres@127.0.0.1:55441/sp17 dart test
```

The disposable PG service is started from the repository root with
`docker compose -f spikes/sp17_semantic_perf/docker-compose.yaml up -d --wait`.
For a fresh PG database use generator `--dialect pg --out unused`; connection
comes only from `PERF_PG_URL` and is never included in reports. Generator fails
on an existing schema. Tests create and remove their own uniquely named databases.

`PERF_PG_URL=... dart run bin/suite.dart` runs the measurement matrix. Generate
the PG baseline first. The suite uses fresh temporary SQLite files and prints
their location; files are retained for inspection. Every measured run is a
separate process. `suite.dart` expects the current working directory `tools/perf`.
Reuse runner/generator on new seeds, volumes or database files; no code edits needed.
`--queries q3,q4,q5,raw` selects measured paths; e.g. `--scenario rollup --queries q5`
measures delta refresh and rollup reads without repeating the live benchmarks.

## Dataset and query

`--rows` means journal lines **per organization**, default 100k; two organizations
give 200k total, with three branches each. Seed 42/43; 365 days of 2025, 200
accounts in five groups; 20% of accounts receive ~80% of lines. Every entry has
1–3 debit/credit pairs of equal integer functional-currency amounts. Amounts
are an integer mixture (80% small, 20% large); no financial double arithmetic.
Full-year selected scope is one tenant, two of three branches (~1/3 of the total).
Q3 traverses entries → lines → accounts → groups; Q4 changes only the date range
to March. Q5 reads the same tenant/branch/day/account grain from the rollup.
This is an intentionally simplified journal, not the production D-schema.

Volume rationale: [accepted model](https://github.com/axiomasoft/erp-sdk/blob/73cf647462003aee38d9df15b08326fa71d16c4b/plans/archive/ERP-IMPL/findings/P2-volume-model.md).
100k is ~5.2 years of AiFina-small, 6.2 months of AiFina-medium, 7.4 months of
AiResto-small, 1.9 months of AiResto-medium. The 1M-per-org point probes growth.
These are estimates, not customer telemetry.

## Method

Warm: W=10 discarded, M=1000 measured, nearest-rank p50/p95/p99. Baseline R=5
fresh processes, summary = median of five run-level p95 values plus min/max.
Other scenarios/seed/1M/PG are single-run sensitivity evidence (not R=5 claims).
Cold: M=50, no warmup, close/reopen a connection each operation, setup included.
The OS page cache and PostgreSQL shared buffers are **not evicted**; this is
connection-cold, not a power-on/storage-cold result. In cold reports Q3/Q4 are
cold; Q5 is still a warm read, explicitly not a cold-rollup measurement.
No latency assertion belongs in portable correctness tests.

Configuration is part of the result: engine version, SQLite compile options,
PRAGMAs, Dart SDK, CPU, governor, OS, filesystem, seed, counts/selectivity,
EXPLAIN and every latency sample. Lockfile pins dependencies. SQLite profile:
WAL, synchronous=NORMAL, cache_size=-64000, temp_store=MEMORY, foreign_keys=ON,
busy_timeout=5000; mmap is recorded. No OFF journal/sync or exclusive locking.
ANALYZE after load; PG VACUUM ANALYZE establishes a static visibility baseline.
Compare the same SQL/schema/seed/rows/PRAGMAs/SDK/machine/W/M/R; change one axis
at a time. Use a quiet pinned reference machine for release budgets. Current
results honestly identify the shared development host and background containers.

Index gate: SQLite requires the tenant/branch/date and covering line indexes;
PG requires the tenant/branch/date index, unforced, for Q3 and Q4. Full plans
are retained. PG may choose a parallel sequential line scan + hash join at the
observed selectivity. This refines the blueprint's overstrict universal
no-seqscan heuristic; the item's indexed-plan requirement holds, identical
physical plans are not claimed. A dropped required index makes the gate fail.

Writer: separate isolate/connection, batches of 100 balanced lines followed by
one second pause (target ~100/s, not an exact rate guarantee). WAL size before/
after and actual appended lines are reported; short reads, checkpoint between
series. Writer mutates its dataset, so use fresh generation for comparisons.
Rollup scenario appends 10k rows and measures refresh once, then verifies full
recomputation equality. It is a duration sample, **not** a refresh p95.

## Rollup contract and limits

Refresh reserves a writer/state-row lock, reads the upper watermark, applies
the delta and updates watermark atomically. Tests inject failure between
aggregate and watermark writes and prove rollback. Repeat refresh is a no-op.
Reader checks freshness and reads in one snapshot (PG repeatable-read); a stale
or rebuilding rollup falls back to live aggregation. Grain includes branch:
rollup cannot widen the selected PDP scope.

The PoC requires immutable dimensions and a **single append writer with IDs in
commit order**. Arbitrary out-of-order identity commits, updates/deletes,
dimension supersession, as-of queries and production rollout are not covered.
Production needs a committed-prefix watermark/invalidation contract before reuse.
The harness's fixed SQL predicate is not a production PDP; SP-18 owns governance.
`perf.dart` exposes only the tool's GenConfig/generate, PerfDb/index gate and
bench/nearestRank; `fixture.dart` is a test utility. No SDK package export changes.

Working thresholds, not approved product SLOs: warm 200ms, connection-cold 500ms,
writer 250ms, refresh 10k ≤1s. Rollup remains optional where live passes.

## Annual live-query measurement, November 2026

SQLite's covering line index stores the integer debit and credit expressions
consumed by the aggregate. The annual live query divides its half-open period
into four adjacent ranges. SQLite groups each range by account, then sums the
partial totals in the same statement and snapshot. This limits the size of the
temporary sorts. EXPLAIN shows a covering seek on both the entry and line indexes
for each range. The monthly query and PostgreSQL use one live aggregation.
Generate a fresh fixture to measure the new index layout. Existing fixtures
still return the same amounts.

The seed-42 comparison used 100,000 lines per organization, 67,010 selected
lines and checksum `c91184e4c1fa9448c0a6b48c32ef638bb2da7f27b3c84939b98f374410363670`.
With the project's other validation jobs idle, five pairs of fresh processes
alternated old/new and new/old order. Each of the ten processes ran all four
warm queries on its own database copy, with ten warmups and 1,000 measured
iterations per query. Both versions used SQLite 3.53.4, Dart 3.13.7 and the
same i7-14700K host, Linux 7.0.0-44, powersave governor and SQLite PRAGMAs.
Annual live p95 fell **15.8%** in the paired comparison. The September baseline
used Dart 3.13.4 and Linux 7.0.0-31. [September SP-17 results](../../spikes/sp17_semantic_perf/README.md)

| Annual live p95 (ms) | Run 1 | Run 2 | Run 3 | Run 4 | Run 5 | Median |
|---|---:|---:|---:|---:|---:|---:|
| September reference | 18.928 | 18.780 | 18.921 | 18.686 | 18.764 | 18.780 |
| Previous implementation | 18.847 | 20.821 | 20.458 | 20.478 | 21.153 | 20.478 |
| Covering expressions and range aggregation | 17.147 | 17.245 | 17.945 | 17.528 | 17.240 | 17.245 |

In the same pairs, median monthly p95 moved from 1.640 to 1.603 ms, rollup
read p95 from 6.883 to 6.927 ms and raw SQLite annual p95 from 20.764 to
17.449 ms. The initial R5 series during concurrent workspace validation
measured 20.256 and 19.019 ms for annual live p95. The intermediate version
with the index alone measured 20.292 ms under that load.

Single-run sensitivity checks used separate copies of the fresh dataset for
each scenario. Connection-cold Q3 p95 moved from 23.231 to 26.152 ms and
concurrent-writer Q3 p95 from 20.763 to 17.250 ms. Refreshing 10,000 new
lines took 20.534 and 32.916 ms respectively. Both refreshes produced exactly
the full-recomputation result. A separate paired append check alternated
the old and new schemas using identical seeds. With five warmups and 100
measured transactions of 100 lines each, append p50 moved from 409 to 402 µs
and p95 from 4,661 to 4,544 µs.

## Checks and downstream

```bash
dart analyze --fatal-infos .
dart format --output=none --set-exit-if-changed lib bin test
PERF_PG_URL=postgres://postgres@127.0.0.1:55441/sp17 dart test --reporter expanded
```

P3.2/H10 can adopt this CLI and methodology; P5.2 must supply the actual schema
and workload. This standalone package is not yet in root CI/workspace: explicit
checks above are required; production CI wiring is a downstream integration.
