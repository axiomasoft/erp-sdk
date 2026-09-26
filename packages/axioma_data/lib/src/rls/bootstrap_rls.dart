part of '../db/axioma_database.dart';

// Bootstrap tenant isolation uses the same policy renderer as authz deployment.
// Explicit resource scopes replace the bootstrap scope during host deployment.
final class _BootstrapRls {
  _BootstrapRls(this.db);
  final StorageDatabase db;
  Future<void> tenant(String table) => _install(table, 'tenant_scope');

  Future<void> fields() => mixed('ext_field_def', name: 'field_scope');

  Future<void> mixed(String table, {String name = 'tenant_scope'}) => _install(
    table,
    name,
    mixed: true,
  );

  Future<void> _install(String table, String name, {bool mixed = false}) async {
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
    const scope = "NULLIF(current_setting('axioma.org_id', true), '')";
    for (final sql in renderRls(
      table: table,
      tenantName: name,
      tenantUsing: mixed
          ? 'org_id IS NULL OR org_id = $scope'
          : 'org_id = $scope',
      tenantCheck: mixed
          ? '(org_id IS NULL AND $scope IS NULL) OR org_id = $scope'
          : null,
      scopePrefix: 'bootstrap_scope_',
      scopes: installed.isEmpty ? const {'ALL': 'TRUE'} : const {},
    )) {
      await db.customStatement(sql);
    }
  }
}
