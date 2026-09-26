# Temporal guards

Executable DDL is owned by `lib/src/db/dialect/temporal_dialect.dart` and is
invoked by core creation and typed `CreateTable` migrations. Keeping one emitter
avoids drift between SQL templates and the runtime SchemaModule composition.

Declare `temporalKey` and `temporalColumns` in the owning module. Both engines
receive `<table>_key_valid` and non-unique `<table>_current` indexes. PostgreSQL
also receives immutable generated `daterange`, `btree_gist`, partial deferred
EXCLUDE and restricted application-role column grants. Pass the application
role to the dedicated PostgreSQL migration host. Ordinary app nodes do no DDL.

Existing non-temporal tables are not automatically converted or backfilled.
Their owning module must declare and qualify an explicit migration; no runtime
schema inference or raw-SQL escape hatch is introduced. See ADR-099.
