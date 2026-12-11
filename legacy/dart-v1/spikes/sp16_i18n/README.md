# SP-16 — Drift locale-map indexability

Verdict (2026-09-24): **confirmed within this PoC**. Ten tests pass on SQLite
3.53.4 and PostgreSQL 16.14 through Drift 2.34.4 / drift_postgres 1.3.1.
Dart 3.13.4, postgres client 3.5.17; dependencies are locked. No SDK API or
bearing schema was changed. Code uses Drift `customStatement`/`customSelect`
with explicit dialect SQL; it does not prove generated Drift table mappings.

## Reproduce

From the repository root:

```bash
docker compose -p erp-sp16 -f spikes/sp16_i18n/docker-compose.yaml up -d --wait
cd spikes/sp16_i18n
dart pub get --enforce-lockfile
dart analyze --fatal-infos .
SP16_PG_URL=postgresql://postgres@127.0.0.1:55440/postgres SP16_RESULTS=artifacts/results.json dart test --reporter expanded
dart format --output=none --set-exit-if-changed lib test
```

The URL must point to a disposable test administrator. Each fixture creates
and drops only its own `sp16_<pid>_<timestamp>` database. The URL database is
not modified. PG tests fail if the URL is missing. The dedicated compose
service binds trust authentication to loopback. To remove that fixture after
testing, run from the repository root:

```bash
docker compose -p erp-sp16 -f spikes/sp16_i18n/docker-compose.yaml down -v
```

## Semantics and physical query

D44 resolves the erroneous item wording in favor of canon §4.2 / ADR-060:
`uiLanguage → originating package's default language → ru`. Format locale and
jurisdiction are not data-language fallbacks. An exact BCP 47 key such as
`en-GB` is supported; no implicit `en-GB → en` negotiation was invented.
The content boundary rejects empty/whitespace/nontext translations, NUL and
unsafe/unsupported language tags before storage. A completely missing chain
returns NULL, sorted last, without inventing another language.
Locale keys/defaults/lookups are lowercased consistently; duplicate keys that
differ only in case are rejected rather than silently overwriting translations.

`default_language` models the source package manifest default as row-local
metadata. Different packages can coexist in the catalog; changes to that
metadata and to translations update the indexed projection automatically.
The importer must keep this projection in sync with package metadata.
This is a PoC storage model, not a frozen new public schema contract.

For `uiLanguage=en`, PostgreSQL indexes:

```sql
CREATE INDEX catalog_name_en_idx ON catalog (
  org_id,
  (COALESCE(name_i18n ->> 'en', name_i18n ->> default_language,
            name_i18n ->> 'ru')) COLLATE "C",
  id COLLATE "C"
);
```

SQLite appends a `name_en TEXT COLLATE BINARY GENERATED ALWAYS AS
(COALESCE(json_extract(name_i18n, '$."en"'), json_extract(name_i18n,
'$."' || default_language || '"'), json_extract(name_i18n, '$.ru'))) VIRTUAL`
column, then indexes `(org_id, name_en COLLATE BINARY, id COLLATE BINARY)`.
The SQLite query orders/filters by that generated column. The PostgreSQL
query uses the identical expression. User search/org/limit values are bound;
SQL language literals and physical names pass the limited language-tag grammar.

**The whole fallback expression matters.** An index on only `name_i18n->>'en'`
does not establish indexed ordering of the fallback result. Each indexed
active language gets its own physical projection; query-language switches do
not mutate one shared "active language" column. Unknown/unindexed languages
use the equivalent runtime expression.

## Evidence

[artifacts/results.json](artifacts/results.json) records full unforced query
plans, engine versions, timings and the parity digest. Fixtures contain
10,000 catalog rows, 9 edge cases and 100 rows of another org with colliding
IDs. Equal labels use ID as a tie breaker. Accents, Cyrillic, CJK, private-use
and supplementary Unicode, missing translations and NULL ordering are covered.

The three ordered transcripts (`ru`, `en`, unindexed `fr`) match byte for byte:
1,307,521 UTF-8 bytes, SHA-256
`545e67c401d7e34757f8c6a192cf4759739d5754b8d610e4d7787d88683c316c`.
Small fixtures also assert independently specified expected results, including
mixed package defaults, preventing parity alone from hiding equal wrong output.

Before the English append index, SQLite uses a temporary B-tree for sorting;
PG uses Seq Scan + Sort. After it, both engines naturally select
`catalog_name_en_idx` for ordered LIMIT 50 and equality search. The Russian
index also passes both checks. Tests reject Sort/Seq Scan/temp-sort plans;
there is no `INDEXED BY`, `enable_seqscan=off`, or other optimizer forcing.

| Local warm query, 30 samples after 5 warmups | SQLite p95, µs | PG p95, µs |
|:--|--:|--:|
| First 50 English labels before English index | 2242 | 2582 |
| First 50 English labels after English index | 37 | 166 |
| Exact English-label lookup after index | 18 | 119 |

These are observed Dart round trips on one Linux host, not an SLA. SQLite is
in-memory; PG is a local Docker connection. Full EXPLAIN results concern the
page/equality query, not a claim that the optimizer always chooses an index
for every unlimited query.

The append test snapshots catalog payloads/defaults and a bearing-table
sentinel (schema and rows, including an integer above 2^53). Adding English
changes neither. Reads, later inserts and updates maintain both languages.
A negative SQLite probe confirms that appending a STORED generated column to
the populated catalog fails; VIRTUAL is the demonstrated append path.

## Limits and pre-freeze decision

Keep locale-map as the candidate confirmed by SP-16. The explicit
[Plan B](../../plans/ERP-IMPL/findings/P2-i18n-plan-b.md) exists before the
schema freeze and defines triggers and an alternate normalized schema.

Sort parity is deterministic UTF-8 byte order (`BINARY` / `C`), **not** natural
language collation. Search here is exact, case-sensitive label equality;
prefix/substring/full-text search, Unicode case folding/normalization and ICU
collation parity are not proved. The language-tag grammar is deliberately
limited, not full BCP 47 canonicalization. Online index builds, migration
locks, device performance, arbitrary language counts, RLS, temporal catalogs
and production package-import integration remain outside this PoC. Raw SQL
must move into `axioma_data` when implementing the production data layer.

Official references checked through Perplexity and direct documentation on
2026-09-24: [SQLite generated columns](https://www.sqlite.org/gencol.html),
[SQLite expression indexes](https://sqlite.org/expridx.html),
[PostgreSQL expression indexes](https://www.postgresql.org/docs/16/indexes-expressional.html),
[Drift PostgreSQL support](https://drift.simonbinder.eu/platforms/postgres/).
The executable tests establish the pinned-runtime claims above.
