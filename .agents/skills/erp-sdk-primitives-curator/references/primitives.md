# Shared Rust primitives

| Purpose | Public symbols | Consumer contract |
| --- | --- | --- |
| Typed identity | `axioma_core::{PrefixedUlid, TenantId, OrgId}`, `axioma_core::define_typed_id!` | Validate prefixes and carry typed IDs across boundaries. |
| Money and quantities | `axioma_core::{Money, WireMoney, RationalRate, RoundingMode, QtyScaled11, QtyMicro}` | Use integer arithmetic, explicit rounding and string minor units on the wire. |
| Exact allocation | `axioma_core::MoneyAllocation` | Reuse deterministic largest-remainder allocation and cumulative target deltas. |
| Wire and errors | `axioma_core::{canonicalize_jcs_bytes, ProblemDetails, Redacted}` | Canonicalize signed or hashed JSON and reuse the SDK's error and redaction contracts. |
| Execution scope | `axioma_core::TenantCtx`, `axioma_ports::cqrs::{CommandBus, SemanticQuery}`, `axioma_ports::DualDbSqlTx` | Carry typed scope into application dispatch and storage. |
| Dual-DB schema | `axioma_schema_gen::{TableSpec, MutabilityPolicy, DualDbDdlCompiler}` | Compile shared schema specifications into PostgreSQL and SQLite DDL. |
| PostgreSQL transaction | `axioma_store_pg::{TenantTx, begin_read_tx, begin_write_tx}` | Apply the tenant prologue and keep work inside the scoped transaction. |
| SQLite write transaction | `axioma_store_sqlite::standalone_db_opener::LocalImmediateTx` | Reuse the standalone store's immediate transaction wrapper. |
| PostgreSQL fixture | `axioma_testkit::TestPg19` | Provision PostgreSQL for integration tests that need real database behavior. |
