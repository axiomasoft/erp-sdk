# SP-2 — Drift namespace / org isolation

Verdict (2026-09-24): **confirmed for the tested SP-2 scope**. The same
org-scoped Drift operations run on SQLite native and PostgreSQL. Cross-org
reads return no rows; updates/deletes affect zero foreign rows; composite
foreign keys reject cross-org references. Typed JSON transcripts match byte
for byte, including signed minor units above JavaScript's exact integer range.

This is an isolated PoC, not a public SDK API. `NamespaceIsolator.inOrg` and
`TenantStore` are the candidate boundary; database/generated Drift types stay
inside `src/`. No existing package API or root dependency is changed.

## Reproduce

Use a disposable PostgreSQL 16 instance. `PARITY_PG_URL` must identify a test
administrator able to create databases and roles, e.g. a local Docker
`postgres:16` with a loopback port and a test password. The harness creates a
fresh database and restricted role per fixture and drops only those objects.
It never clears or migrates the database named in the URL.

```bash
cd spikes/sp2_namespace
dart pub get --enforce-lockfile
dart run build_runner build
dart analyze --fatal-infos .
dart format --output=none --set-exit-if-changed .
PARITY_PG_URL=postgres://postgres:TEST_PASSWORD@127.0.0.1:PORT/postgres dart test
```

PG tests fail explicitly without the environment variable; a SQLite-only run
cannot accidentally certify R-3. For a partial developer check use
`dart test --name '^sqlite '`, which is not item acceptance.

## Evidence and limits

- Dart 3.13.4 Linux x64; drift **2.34.4**, drift_dev **2.34.5**,
  drift_postgres **1.3.1**, postgres **3.5.16**, sqlite3 **3.6.0** (lockfile);
  PostgreSQL **16.14**. Analyzer, format, generation, enforced lockfile and
  all **14 tests** pass.
- Generator 2.34.5 accepts drift `>=2.30.0 <2.35.0`; there is no drift 2.34.5
  release. The actual compatible 2.34 line is pinned explicitly, without
  upgrading the root or assuming generator/runtime patch versions coincide.
- Composite `(org_id, id)` keys permit repeated local IDs in different orgs;
  `(org_id, account_id)` FK enforces I8. SQLite FK enforcement is enabled in
  `dialect/`; org columns are database `NOT NULL`.
- PG RLS uses `axioma.org_id`, `set_config(..., true)` in a Drift transaction,
  `ENABLE` + `FORCE ROW LEVEL SECURITY`, `USING` + `WITH CHECK`. Tests connect
  as a separate non-owner `NOSUPERUSER NOBYPASSRLS` role and exercise direct
  unscoped queries/writes, commit and rollback cleanup.
- Concurrent calls on one database retain immutable org scopes. Nested tenant
  scopes and using an escaped store after its callback ends are rejected.
  Callers must await operations and supply an authenticated org identity;
  this PoC does not implement authentication or an RLS compiler (SP-12).
- `build.yaml` enables both dialects with SQLite version 3.34; generated schema
  and `createAll` execute on both. ALTER migrations, pooling, temporal writes,
  every SQL operator and other platforms remain outside this result. SP-10
  and SP-12 remain necessary; R-3 is not globally retired by this spike.
- No PG fallback layer is needed for this scope. SQLite application code with
  direct database access can bypass repository scope; it is not a hostile SQL
  client security boundary. Production consumers must use the data facade.

Sources: [Drift PostgreSQL guide](https://drift.simonbinder.eu/platforms/postgres/),
[PG row security](https://www.postgresql.org/docs/16/ddl-rowsecurity.html),
[generator constraints](https://pub.dev/api/packages/drift_dev/versions/2.34.5).
