# SP-17 — semantic-query performance / UV-10

Date: 2026-09-24. Reusable implementation and exact CLI:
[tools/perf](../../tools/perf/README.md). No SDK production API changes.

## Workload and volume model

Accepted [P2 model](../../plans/ERP-IMPL/findings/P2-volume-model.md), lines per
organization per year (estimated workloads, not measured customer telemetry):

| Product | Segment | Journal | Receipts | Metric values |
|---|---|---:|---:|---:|
| AiFina | micro | 1,920 | 0 | 4,380 |
| AiFina | small | 19,200 | 0 | 13,140 |
| AiFina | medium | 192,000 | 0 | 43,800 |
| AiResto | micro | 32,400 | 10,800 | 8,760 |
| AiResto | small | 162,000 | 54,000 | 21,900 |
| AiResto | medium | 648,000 | 216,000 | 65,700 |

The baseline contains 100k lines **per organization**, two organizations / 200k
total / 50,069 entries. Q3 selects 67,010 lines (one tenant, two branches,
full year). The growth point is 1M per org / 2M total. Q3 joins entries → lines
→ accounts → account groups; grouping happens before the reference joins.
Q4 is the same metric restricted to March. All amounts are integer functional
minor units. Rollup retains org/branch/day/account, not just org totals.

Seed 42 baseline: SUM(amount)=105034397766, SUM(account_id*id)=808448451237,
checksum `c91184e4c1fa9448c0a6b48c32ef638bb2da7f27b3c84939b98f374410363670`.
Seed 43: 200k lines / 49,996 entries, SUM(amount)=104894609498,
SUM(account_id*id)=808121128844,
checksum `f88bfdac8d8ffce39c6e1118da97c08079f1171b8e5ac4a2bec9188b589b9457`.
The generator and tests prove repeatability for the same seed and SDK.

## Measurement

Host: Linux x64, Intel i7-14700K, ext4 NVMe, governor `powersave`, other containers
running. Dart 3.13.4, SQLite 3.53.4, PG local Docker (full engine string in JSON).
WAL/NORMAL, 64,000 KiB cache, temp memory, FK enabled; exact env/PRAGMAs/compile
options and every sample are in [reports](reports/). No planner hints or
`enable_seqscan=off`. This is a development-host baseline, not mobile or a
production SLO certification.

W=10, M=1000; baseline R=5 independent processes. Nearest-rank p95;
median of five baseline p95 = **18.780 ms**, range **18.686–18.928 ms**.
Raw sqlite3 baseline p95 median **18.799 ms**: at this workload the small Drift
difference is within run variation; this does not establish zero wrapper cost.
Cold Q3/Q4 reopen a connection each time (M=50, W=0, includes setup), without
evicting OS cache. Q5 in those files is a warm read.

| Dataset / scenario | Q3 year p95 ms | Q4 month p95 ms | Q5 warm rollup p95 ms |
|---|---:|---:|---:|
| SQLite 100k/org, seed42, median R=5 | 18.780 | 1.596 | 6.620 |
| SQLite 100k/org, seed43, R=1 | 18.965 | 1.562 | 6.744 |
| SQLite 100k/org, connection-cold, M=50 | 20.400 | 2.478 | 6.574 |
| SQLite 100k/org, writer, R=1 | 19.016 | 1.649 | — |
| SQLite 1M/org, seed42, R=1 | 299.270 | 17.525 | 19.164 |
| SQLite 1M/org, connection-cold, M=50 | 345.974 | 23.149 | 19.068 |
| PostgreSQL 100k/org, seed42, R=1 | 16.786 | 9.692 | 11.498 |

Working thresholds: warm 200ms, connection-cold 500ms, writer 250ms, 10k
refresh 1s; these are engineering assumptions, **not approved product SLOs**.
100k/org passes live, rollup optional. At 1M/org the annual live query exceeds
the working warm budget: **use rollup for this profile**, whose p95 is 19.164ms.
No architecture escalation is needed: the already designed fallback works.
The 1M/other-scenario numbers are single-run sensitivity results, not R=5.

Writer committed 21 batches / 2,100 lines while reads ran; WAL grew from 0 to
3,489,672 bytes and was checkpointed after the series. SQLite incremental
refresh of a further 10k lines took **11.051ms**, with exact full-recompute
parity. This is one refresh duration, not a latency percentile. Its following
read measurements include the appended rows and are not a fixed-volume
comparison to the initial 100k baseline.

PostgreSQL 16.14 refresh of 10k lines took **94.113ms**, with exact
full-recompute parity. Results and index plans are retained in the JSON files.
On the 1M/org dataset a 10k-line refresh took **21.109ms**; subsequent rollup
read p95 was **19.863ms** (M=1000). Both fallback budgets pass at the growth point.
UV-10 now has measured evidence for this prototype/host/volume model; the
broader R-3 data-layer risk and release/mobile budgets are not declared closed.

## Correctness and scope

Seven tests: nearest-rank/warmup, seed/volume/skew/dates/balanced entries, exact
amounts above 2^53 and foreign-org FK rejection on both engines, indexed access,
rollup equality, transaction rollback, watermark/no-op refresh, stale/rebuilding
fallback, and SQLite/PG byte-identical metric serialization. Fault injection
after rollup writes but before watermark leaves both unchanged on rollback.

SQLite uses the tenant/period and covering line indexes; PG uses the tenant/
period index and chooses a sequential (sometimes parallel) line scan/hash join.
The full observed plan is evidence, not an identical-plan claim. The item asks
for indexed access on both engines; the blueprint's stronger ban on any PG fact
scan is not supported by these measurements. Dropping the required access index
fails the executable gate. No SQL optimizer setting was changed to pass it.

Rollup assumes a single append writer with IDs in commit order and immutable
dimensions. Multi-writer out-of-order commits, historical/as-of dimensions,
production schema, RLS and real PDP compilation are outside this PoC. SP-18
owns the governed query boundary. P3.2/H10 receives a versioned methodology and
CLI; P5.2 needs production integration and a committed-prefix watermark.

Validation from repository root:

```bash
PERF_PG_URL=postgres://postgres@127.0.0.1:55441/sp17 bash spikes/sp17_semantic_perf/validate.sh
```

This validates correctness and recorded samples without rerunning noisy
performance budgets in CI. Full remeasurement: generate a fresh PG database,
then run `bin/suite.dart` from `tools/perf` as documented there.
