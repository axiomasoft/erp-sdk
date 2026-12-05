part of '../db/axioma_database.dart';

// Bootstrap tenant isolation uses the same policy renderer as authz deployment.
// Explicit resource scopes replace the bootstrap scope during host deployment.
final class _BootstrapRls {
  _BootstrapRls(this.db);
  final StorageDatabase db;
  Future<void> tenant(String table, {SchemaTable? schemaTable}) =>
      _install(table, 'tenant_scope', schemaTable: schemaTable);

  Future<void> fields() => mixed('ext_field_def', name: 'field_scope');

  Future<void> mixed(String table, {String name = 'tenant_scope'}) => _install(
    table,
    name,
    mixed: true,
  );

  Future<void> _install(
    String table,
    String name, {
    bool mixed = false,
    SchemaTable? schemaTable,
  }) async {
    final target = db._dialectAdapter.quote(table);
    await db.customStatement('DROP POLICY IF EXISTS $name ON $target');
    await db.customStatement(
      'DROP POLICY IF EXISTS bootstrap_scope_all ON $target',
    );
    final installed = await db
        .customSelect(
          r'SELECT 1 FROM pg_policy WHERE polrelid = $1::regclass '
          "AND polname LIKE 'axg_scope_%' LIMIT 1",
          variables: [Variable<String>(table)],
        )
        .get();
    String? directionColumn;
    String? sensitiveColumn;
    if (!mixed) {
      final resolvedTable = schemaTable ?? db._catalog[table]?.definition;
      final cols = resolvedTable != null
          ? {for (final col in resolvedTable.columns) col.name}
          : {
              for (final row
                  in await db
                      .customSelect(
                        'SELECT column_name FROM information_schema.columns '
                        'WHERE table_schema = current_schema() '
                        r'AND table_name = $1',
                        variables: [Variable<String>(table)],
                      )
                      .get())
                row.read<String>('column_name'),
            };
      if (cols.contains('direction_id')) {
        directionColumn = 'direction_id';
      }
      if (cols.contains('is_sensitive_entry')) {
        sensitiveColumn = 'is_sensitive_entry';
      } else if (cols.contains('is_sensitive')) {
        sensitiveColumn = 'is_sensitive';
      }
    }
    const scope = "NULLIF(current_setting('axioma.org_id', true), '')";
    for (final sql in renderRls(
      table: table,
      role: mixed ? null : defaultAppRole,
      guardRole: mixed ? null : defaultGuardRole,
      tenantName: name,
      tenantUsing: mixed
          ? 'org_id IS NULL OR org_id = $scope'
          : 'org_id = $scope',
      tenantCheck: mixed
          ? '(org_id IS NULL AND $scope IS NULL) OR org_id = $scope'
          : null,
      scopePrefix: 'bootstrap_scope_',
      scopes: installed.isEmpty ? const {'ALL': 'TRUE'} : const {},
      directionColumn: directionColumn,
      sensitiveColumn: sensitiveColumn,
    )) {
      await db.customStatement(sql);
    }
    final runtimeRole = db.runtimeRole;
    if (!mixed && runtimeRole != null && runtimeRole != defaultAppRole) {
      await db.customStatement(
        'GRANT ${db._dialectAdapter.quote(defaultAppRole)} '
        'TO ${db._dialectAdapter.quote(runtimeRole)}',
      );
    }
  }
}
