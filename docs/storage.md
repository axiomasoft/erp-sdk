# Storage and recovery

Define shared tables in `axioma-schema-gen`. Use `TenantTx` for tenant-scoped PostgreSQL access and paired `FORCE ROW LEVEL SECURITY` policies with the runtime roles. SQLite uses explicit tenant and organization predicates. Financial and temporal records are append-only. Correct them by superseding or reversing entries.

## PostgreSQL installation

1. Provision the roles in `PgRoleNames::AXIOMA_DEFAULT`. Run application queries under roles without superuser or `BYPASSRLS` privileges.
2. Apply [PG19 prerequisites](../crates/axioma-schema-gen/sql/pg19_prerequisites.sql), then the output of `compile_all_pg19_migration`. The installer needs privileges to install `btree_gist`, manage the schema and assign object ownership. Custom role names must match the prerequisites.
3. Use the [PG19 integration script](../crates/axioma-schema-gen/tests/pg19.sh) to check repeatable installation and access under the application role.

## Archive recovery

Use `create_backup_archive_with_vault(..., Some(&vault))` when archived documents live in the local file vault. The backup includes organization-scoped content and encrypted retention metadata. The recovered vault opens with the backup key. See the [archive round-trip test](../crates/axioma-store-sqlite/tests/archive_roundtrip.rs) for setup.

Backups can still read host tables with `artifact_sha256` and `custody_blob`. Hosts upgrading those tables to the current archive schema must migrate the existing rows separately. Reapplying SQLite's `CREATE TABLE IF NOT EXISTS` leaves existing `CHECK` constraints in place.
