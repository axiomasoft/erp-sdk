# SP-3 — QueryBuilder → Drift

Verdict (2026-09-24): **confirmed for the tested SP-3 scope**, using the
parity rules already prescribed in `RAG-P2-pg-parity.md`. One small typed DSL
compiles to Drift's `selectOnly`, expressions, `innerJoin`, ordering and limit
APIs. The compiler builds no SQL strings. SQLite and PostgreSQL return an
identical JSON transcript for the shared fixtures; no custom PG query layer
is needed for these operations.

## Reproduce

```bash
cd spikes/sp3_querybuilder
dart pub get --enforce-lockfile
dart run build_runner build
dart analyze --fatal-infos .
dart format --output=none --set-exit-if-changed .
PARITY_PG_URL=postgres://postgres:TEST_PASSWORD@127.0.0.1:PORT/postgres dart test
```

Use a disposable PostgreSQL 16 administrator connection. Every fixture creates
and drops its own `sp3_<pid>_<timestamp>` database; the URL database is not reset.
PG tests fail if `PARITY_PG_URL` is absent. `dart test --name '^sqlite '` is a
partial local check only. Root workspace constraints and SDK APIs are unchanged.

## Verified

Dart 3.13.4 Linux x64; drift 2.34.4 + drift_dev 2.34.5 + drift_postgres 1.3.1;
postgres 3.5.16; sqlite3 3.6.0; PostgreSQL 16.14. All **17 tests**, analyzer,
format, generation and enforced lockfile checks pass.

- `OrderQuery`: enum-based projection, AND filters (`AmountAtLeast`, `IdEquals`,
  `ActiveEquals`, `NameContains`), optional account join, limit/offset.
  Invalid projections and pagination are rejected. This is a PoC API, not a
  new public ERP SDK contract or a full QueryBuilder implementation.
- Trusted org scope is always in WHERE; join matches both account ID and org.
  A second tenant has colliding account/order IDs to expose missing predicates.
  Inputs resembling SQL injection stay bound values and match nothing.
- Nullable priority uses explicit NULLS LAST; ULID is the deterministic tie
  breaker. Epoch timestamps and minor units use integer storage. Values above
  2^53 remain exact Dart integers; bool values decode identically.
- SQLite FK checking is explicitly enabled. Missing references fail on both.
- One operation transcript compares SQLite/PG byte-for-byte; shared expected
  assertions also verify results, avoiding an equal-but-wrong parity verdict.

## Measured parity traps

The raw diagnostic queries in tests intentionally bypass the DSL to measure
the unresolved findings. On identical rows:

| Probe | SQLite | PostgreSQL |
|:--|:--|:--|
| `SUM(amount_minor)` | `9007199254741190` (`int`) | `9007199254741190` (`String`) |
| `AVG(amount_minor)` | `2251799813685297.5` (`double`) | `2251799813685297.5000` (`String`) |
| `lower('ФИРМА')` | `ФИРМА` | `фирма` |

The DSL's `totals` uses Drift `sum().cast<int>()`, giving a SQL BIGINT result on
PG. It returns an exact `(sumMinor, count)` pair for a rational average; money
rounding stays in Dart. Empty input returns `(null, 0)`. There is no financial
`double` computation in the implementation. This proof covers sums that fit
signed 64-bit storage, not overflow or a rounding policy (SP-4).

`NameContains` searches an application-normalized shadow column `name_norm`.
Both stored text and input use Dart `toLowerCase`; `%`, `_` and backslash are
escaped before binding a LIKE pattern. This proves ASCII/Cyrillic fixture
parity, not complete Unicode case folding, accent handling or locale-aware
search. Production normalization/versioning remains for the relevant design.

These findings confirm the existing guardrails, so no design-canon correction
is required. Raw numeric aggregates and engine-native Cyrillic folding must
not be treated as portable. Physical optimizer plans, arbitrary SQL, temporal
queries, RLS compilation, indexes and performance are outside SP-3; SP-10,
SP-12 and SP-17 remain necessary before retiring R-3 for the full data layer.

Source: [Drift PostgreSQL support](https://drift.simonbinder.eu/platforms/postgres/).
Tested package versions are pinned in `pubspec.lock`; this result makes no
claim about a newer runtime or other platforms.
