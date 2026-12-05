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

  Future<bool> _hasValidPairedRls(
    String table, {
    required String? directionColumn,
    required String? sensitiveColumn,
    required bool isTemporal,
  }) async {
    final rows = await db
        .customSelect(
          'SELECT p.polname, p.polcmd::text AS polcmd, p.polpermissive, '
          "ARRAY(SELECT CASE WHEN r = 0 THEN 'public' "
          'ELSE pg_get_userbyid(r)::text END '
          'FROM unnest(p.polroles) r ORDER BY 1)::text AS polroles, '
          'pg_get_expr(p.polqual, p.polrelid) AS using_expr, '
          'pg_get_expr(p.polwithcheck, p.polrelid) AS check_expr '
          'FROM pg_policy p '
          r'WHERE p.polrelid = $1::regclass',
          variables: [Variable<String>(table)],
        )
        .get();
    if (rows.isEmpty) return false;
    final byName = <String, QueryRow>{};
    for (final row in rows) {
      final polName = row.read<String>('polname');
      if (!polName.startsWith('axg_')) return false;
      byName[polName] = row;
    }

    List<String> parseRoles(QueryRow row) {
      final raw = row.readNullable<String>('polroles');
      if (raw == null || raw.length < 2 || !raw.startsWith('{')) {
        return const [];
      }
      final inner = raw.substring(1, raw.length - 1).trim();
      if (inner.isEmpty) return const [];
      return inner
          .split(',')
          .map((item) => item.trim().replaceAll('"', ''))
          .where((item) => item.isNotEmpty)
          .toList(growable: false);
    }

    bool matchesShape(
      String name, {
      required bool permissive,
      required String cmd,
      required String requiredRole,
    }) {
      final row = byName[name];
      if (row == null) return false;
      if (row.read<bool>('polpermissive') != permissive) return false;
      if (row.read<String>('polcmd') != cmd) return false;
      final roles = parseRoles(row);
      return roles.contains(requiredRole) && !roles.contains('public');
    }

    if (!matchesShape(
          'axg_tenant',
          permissive: false,
          cmd: '*',
          requiredRole: defaultAppRole,
        ) ||
        !matchesShape(
          'axg_scope_select',
          permissive: true,
          cmd: 'r',
          requiredRole: defaultAppRole,
        ) ||
        !matchesShape(
          'axg_scope_insert',
          permissive: true,
          cmd: 'a',
          requiredRole: defaultAppRole,
        ) ||
        !matchesShape(
          'axg_scope_update',
          permissive: true,
          cmd: 'w',
          requiredRole: defaultAppRole,
        ) ||
        !matchesShape(
          'axg_scope_delete',
          permissive: true,
          cmd: 'd',
          requiredRole: defaultAppRole,
        ) ||
        !matchesShape(
          'axg_guard_tenant',
          permissive: false,
          cmd: '*',
          requiredRole: defaultGuardRole,
        ) ||
        !matchesShape(
          'axg_guard_scope',
          permissive: true,
          cmd: '*',
          requiredRole: defaultGuardRole,
        )) {
      return false;
    }

    bool isAlwaysFalse(String? expr) =>
        expr != null && expr.trim().toLowerCase() == 'false';
    bool hasAll(String? expr, List<String> tokens) {
      if (isAlwaysFalse(expr)) return true;
      if (expr == null) return false;
      return tokens.every(expr.contains);
    }

    final tenantUsing = byName['axg_tenant']!.readNullable<String>(
      'using_expr',
    );
    final tenantCheck = byName['axg_tenant']!.readNullable<String>(
      'check_expr',
    );
    if (tenantUsing == null ||
        !tenantUsing.contains('current_org_id()') ||
        tenantCheck == null ||
        !tenantCheck.contains('current_org_id()')) {
      return false;
    }

    final selUsing = byName['axg_scope_select']!.readNullable<String>(
      'using_expr',
    );
    final insCheck = byName['axg_scope_insert']!.readNullable<String>(
      'check_expr',
    );
    final updUsing = byName['axg_scope_update']!.readNullable<String>(
      'using_expr',
    );
    final updCheck = byName['axg_scope_update']!.readNullable<String>(
      'check_expr',
    );
    final delUsing = byName['axg_scope_delete']!.readNullable<String>(
      'using_expr',
    );

    if (sensitiveColumn != null) {
      final tokens = [sensitiveColumn, 'can_read_sensitive()'];
      if (!hasAll(selUsing, tokens) ||
          !hasAll(insCheck, tokens) ||
          !hasAll(updUsing, tokens) ||
          !hasAll(updCheck, tokens)) {
        return false;
      }
    }
    if (directionColumn != null) {
      final tokens = [directionColumn, 'visible_direction_ids()'];
      if (!hasAll(selUsing, tokens) ||
          !hasAll(insCheck, tokens) ||
          !hasAll(updUsing, tokens) ||
          !hasAll(updCheck, tokens) ||
          !hasAll(delUsing, tokens)) {
        return false;
      }
    }
    if (!isSandboxAllowedTable(table)) {
      const tokens = ['is_sandbox()'];
      if (!hasAll(insCheck, tokens) ||
          !hasAll(updUsing, tokens) ||
          !hasAll(updCheck, tokens) ||
          !hasAll(delUsing, tokens)) {
        return false;
      }
    }
    if (isTemporal && !isAlwaysFalse(delUsing)) {
      return false;
    }
    return true;
  }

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
    String? directionColumn;
    String? sensitiveColumn;
    var isTemporal = false;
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
      isTemporal = resolvedTable != null
          ? resolvedTable.temporalKey.isNotEmpty
          : cols.contains('superseded_by_id') && cols.contains('superseded_at');
      if (cols.contains('direction_id')) {
        directionColumn = 'direction_id';
      }
      if (cols.contains('is_sensitive_entry')) {
        sensitiveColumn = 'is_sensitive_entry';
      } else if (cols.contains('is_sensitive')) {
        sensitiveColumn = 'is_sensitive';
      }
    }
    final keepExisting = mixed
        ? (await db
                  .customSelect(
                    r'SELECT 1 FROM pg_policy WHERE polrelid = $1::regclass '
                    "AND polname LIKE 'axg_scope_%' LIMIT 1",
                    variables: [Variable<String>(table)],
                  )
                  .get())
              .isNotEmpty
        : await _hasValidPairedRls(
            table,
            directionColumn: directionColumn,
            sensitiveColumn: sensitiveColumn,
            isTemporal: isTemporal,
          );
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
      scopes: keepExisting ? const {} : const {'ALL': 'TRUE'},
      directionColumn: directionColumn,
      sensitiveColumn: sensitiveColumn,
      allowDelete: !isTemporal,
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
