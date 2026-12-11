part of '../db/axioma_database.dart';

final class _PairedRlsAudit {
  const _PairedRlsAudit({
    required this.preservePolicies,
    required this.customScopeUsing,
    required this.customScopeChecks,
  });

  final Set<String> preservePolicies;
  final Map<String, String> customScopeUsing;
  final Map<String, String> customScopeChecks;
}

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

  Future<List<QueryRow>> _loadPolicies(String table) => db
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

  void _rejectUnknownPolicies(
    String table,
    List<QueryRow> rows, {
    required String legacyTenantName,
  }) {
    final allowedLegacy = {legacyTenantName, 'bootstrap_scope_all'};
    for (final row in rows) {
      final polName = row.read<String>('polname');
      if (!knownPairedRlsPolicies.contains(polName) &&
          !allowedLegacy.contains(polName)) {
        throw StateError(
          'Refusing to open table "$table" with unknown RLS policy "$polName"',
        );
      }
    }
  }

  _PairedRlsAudit _auditPairedRls(
    String table,
    List<QueryRow> rows, {
    required String? directionColumn,
    required String? sensitiveColumn,
    required bool isTemporal,
  }) {
    if (rows.isEmpty) {
      return const _PairedRlsAudit(
        preservePolicies: {},
        customScopeUsing: {},
        customScopeChecks: {},
      );
    }
    final byName = <String, QueryRow>{
      for (final row in rows) row.read<String>('polname'): row,
    };
    final hasExistingPairedPolicies = byName.keys.any(
      knownPairedRlsPolicies.contains,
    );
    if (!hasExistingPairedPolicies) {
      // Only legacy bootstrap policies (`tenant_scope` / `bootstrap_scope_all`)
      // exist; install full paired FORCE RLS fresh.
      return const _PairedRlsAudit(
        preservePolicies: {},
        customScopeUsing: {},
        customScopeChecks: {},
      );
    }

    // Fail closed if any `axg_scope_*` policy is missing on a table that
    // already carries paired/authz RLS policies. In PostgreSQL, an omitted
    // permissive policy defaults to DENY; synthesizing a bootstrap default
    // (such as `USING (TRUE)`) would silently widen access.
    for (final requiredScope in const [
      'axg_scope_select',
      'axg_scope_insert',
      'axg_scope_update',
      'axg_scope_delete',
    ]) {
      if (!byName.containsKey(requiredScope)) {
        throw StateError(
          'Refusing to open table "$table" with partial paired RLS policies: '
          'missing "$requiredScope"',
        );
      }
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
      return roles.length == 1 && roles.single == requiredRole;
    }

    bool isAlwaysFalse(String? expr) =>
        expr != null && expr.trim().toLowerCase() == 'false';
    bool isAlwaysTrue(String? expr) =>
        expr != null && expr.trim().toLowerCase() == 'true';
    bool hasAll(String? expr, List<String> tokens) {
      if (isAlwaysFalse(expr)) return true;
      if (expr == null) return false;
      return tokens.every(expr.contains);
    }

    final sensTokens = sensitiveColumn == null
        ? null
        : [sensitiveColumn, 'can_read_sensitive()'];
    final dirTokens = directionColumn == null
        ? null
        : [directionColumn, 'visible_direction_ids()'];
    final requireSandbox = !isSandboxAllowedTable(table);
    const sandboxTokens = ['is_sandbox()'];

    final preserve = <String>{};

    final tenantRow = byName['axg_tenant'];
    final tenantUsing = tenantRow?.readNullable<String>('using_expr');
    final tenantCheck = tenantRow?.readNullable<String>('check_expr');
    if (matchesShape(
          'axg_tenant',
          permissive: false,
          cmd: '*',
          requiredRole: defaultAppRole,
        ) &&
        tenantUsing != null &&
        tenantUsing.contains('current_org_id()') &&
        tenantCheck != null &&
        tenantCheck.contains('current_org_id()')) {
      preserve.add('axg_tenant');
    }

    final selRow = byName['axg_scope_select'];
    final selUsing = selRow?.readNullable<String>('using_expr');
    if (matchesShape(
          'axg_scope_select',
          permissive: true,
          cmd: 'r',
          requiredRole: defaultAppRole,
        ) &&
        selUsing != null &&
        (sensTokens == null || hasAll(selUsing, sensTokens)) &&
        (dirTokens == null || hasAll(selUsing, dirTokens))) {
      preserve.add('axg_scope_select');
    }

    final insRow = byName['axg_scope_insert'];
    final insCheck = insRow?.readNullable<String>('check_expr');
    if (matchesShape(
          'axg_scope_insert',
          permissive: true,
          cmd: 'a',
          requiredRole: defaultAppRole,
        ) &&
        insCheck != null &&
        (sensTokens == null || hasAll(insCheck, sensTokens)) &&
        (dirTokens == null || hasAll(insCheck, dirTokens)) &&
        (!requireSandbox || hasAll(insCheck, sandboxTokens))) {
      preserve.add('axg_scope_insert');
    }

    final updRow = byName['axg_scope_update'];
    final updUsing = updRow?.readNullable<String>('using_expr');
    final updCheck = updRow?.readNullable<String>('check_expr');
    if (matchesShape(
          'axg_scope_update',
          permissive: true,
          cmd: 'w',
          requiredRole: defaultAppRole,
        ) &&
        updUsing != null &&
        updCheck != null &&
        (sensTokens == null ||
            (hasAll(updUsing, sensTokens) && hasAll(updCheck, sensTokens))) &&
        (dirTokens == null ||
            (hasAll(updUsing, dirTokens) && hasAll(updCheck, dirTokens))) &&
        (!requireSandbox ||
            (hasAll(updUsing, sandboxTokens) &&
                hasAll(updCheck, sandboxTokens)))) {
      preserve.add('axg_scope_update');
    }

    final delRow = byName['axg_scope_delete'];
    final delUsing = delRow?.readNullable<String>('using_expr');
    if (matchesShape(
          'axg_scope_delete',
          permissive: true,
          cmd: 'd',
          requiredRole: defaultAppRole,
        ) &&
        (isTemporal
            ? isAlwaysFalse(delUsing)
            : (delUsing != null &&
                  (dirTokens == null || hasAll(delUsing, dirTokens)) &&
                  (!requireSandbox || hasAll(delUsing, sandboxTokens))))) {
      preserve.add('axg_scope_delete');
    }

    final guardTenantRow = byName['axg_guard_tenant'];
    final guardTenantUsing = guardTenantRow?.readNullable<String>('using_expr');
    final guardTenantCheck = guardTenantRow?.readNullable<String>('check_expr');
    if (matchesShape(
          'axg_guard_tenant',
          permissive: false,
          cmd: '*',
          requiredRole: defaultGuardRole,
        ) &&
        guardTenantUsing != null &&
        guardTenantUsing.contains('current_org_id()') &&
        guardTenantCheck != null &&
        guardTenantCheck.contains('current_org_id()')) {
      preserve.add('axg_guard_tenant');
    }

    final guardScopeRow = byName['axg_guard_scope'];
    final guardScopeUsing = guardScopeRow?.readNullable<String>('using_expr');
    final guardScopeCheck = guardScopeRow?.readNullable<String>('check_expr');
    if (matchesShape(
          'axg_guard_scope',
          permissive: true,
          cmd: '*',
          requiredRole: defaultGuardRole,
        ) &&
        guardScopeUsing != null &&
        guardScopeUsing.contains('current_org_id()') &&
        guardScopeCheck != null &&
        guardScopeCheck.contains('current_org_id()')) {
      preserve.add('axg_guard_scope');
    }

    // If an existing authz scope policy needs repair (e.g. role upgrade or
    // newly required barrier), tighten its predicate via AND instead of
    // discarding existing ABAC restrictions.
    final customUsing = <String, String>{};
    final customChecks = <String, String>{};
    final dirPred = directionColumn == null
        ? null
        : directionScopePredicate(directionColumn);
    final sensPred = sensitiveColumn == null
        ? null
        : sensitiveScopePredicate(sensitiveColumn);
    final sandboxPred = requireSandbox
        ? sandboxWritePredicate(allowInSandbox: false)
        : null;
    const orgPred = '"org_id" = (SELECT axioma.current_org_id())';

    String tighten(
      String existingExpr, {
      required bool includeSandbox,
      required bool includeSensitive,
      bool includeOrg = false,
    }) {
      if (isAlwaysFalse(existingExpr)) return 'FALSE';
      final extras = <String>[
        if (includeOrg && !hasAll(existingExpr, ['current_org_id()'])) orgPred,
        if (includeSandbox &&
            sandboxPred != null &&
            !hasAll(existingExpr, sandboxTokens))
          sandboxPred,
        if (dirPred != null && !hasAll(existingExpr, dirTokens!)) dirPred,
        if (includeSensitive &&
            sensPred != null &&
            !hasAll(existingExpr, sensTokens!))
          sensPred,
      ];
      if (isAlwaysTrue(existingExpr)) {
        return extras.isEmpty ? 'TRUE' : extras.join(' AND ');
      }
      if (extras.isEmpty) return existingExpr;
      return '($existingExpr) AND ${extras.join(' AND ')}';
    }

    bool hasUpgradeableAppRole(QueryRow row) {
      final roles = parseRoles(row);
      return roles.length == 1 &&
          (roles.single == defaultAppRole || roles.single == 'public');
    }

    if (!preserve.contains('axg_scope_select')) {
      final row = selRow!;
      if (!row.read<bool>('polpermissive') ||
          row.read<String>('polcmd') != 'r' ||
          !hasUpgradeableAppRole(row) ||
          selUsing == null) {
        throw StateError(
          'Refusing to open table "$table" with malformed or non-app '
          'axg_scope_select policy',
        );
      }
      customUsing['SELECT'] = tighten(
        selUsing,
        includeSandbox: false,
        includeSensitive: true,
      );
    }

    if (!preserve.contains('axg_scope_insert')) {
      final row = insRow!;
      if (!row.read<bool>('polpermissive') ||
          row.read<String>('polcmd') != 'a' ||
          !hasUpgradeableAppRole(row) ||
          insCheck == null) {
        throw StateError(
          'Refusing to open table "$table" with malformed or non-app '
          'axg_scope_insert policy',
        );
      }
      customChecks['INSERT'] = tighten(
        insCheck,
        includeSandbox: true,
        includeSensitive: true,
      );
    }

    if (!preserve.contains('axg_scope_update')) {
      final row = updRow!;
      if (!row.read<bool>('polpermissive') ||
          row.read<String>('polcmd') != 'w' ||
          !hasUpgradeableAppRole(row) ||
          updUsing == null) {
        throw StateError(
          'Refusing to open table "$table" with malformed or non-app '
          'axg_scope_update policy',
        );
      }
      customUsing['UPDATE'] = tighten(
        updUsing,
        includeSandbox: true,
        includeSensitive: true,
      );
      customChecks['UPDATE'] = tighten(
        updCheck ?? updUsing,
        includeSandbox: true,
        includeSensitive: true,
        includeOrg: true,
      );
    }

    if (!isTemporal && !preserve.contains('axg_scope_delete')) {
      final row = delRow!;
      if (!row.read<bool>('polpermissive') ||
          row.read<String>('polcmd') != 'd' ||
          !hasUpgradeableAppRole(row) ||
          delUsing == null) {
        throw StateError(
          'Refusing to open table "$table" with malformed or non-app '
          'axg_scope_delete policy',
        );
      }
      customUsing['DELETE'] = tighten(
        delUsing,
        includeSandbox: true,
        includeSensitive: false,
      );
    }

    return _PairedRlsAudit(
      preservePolicies: preserve,
      customScopeUsing: customUsing,
      customScopeChecks: customChecks,
    );
  }

  Future<void> _install(
    String table,
    String name, {
    bool mixed = false,
    SchemaTable? schemaTable,
  }) async {
    final existingRows = await _loadPolicies(table);
    _rejectUnknownPolicies(table, existingRows, legacyTenantName: name);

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
    final audit = mixed
        ? null
        : _auditPairedRls(
            table,
            existingRows,
            directionColumn: directionColumn,
            sensitiveColumn: sensitiveColumn,
            isTemporal: isTemporal,
          );
    final target = db._dialectAdapter.quote(table);
    await db.customStatement('DROP POLICY IF EXISTS $name ON $target');
    await db.customStatement(
      'DROP POLICY IF EXISTS bootstrap_scope_all ON $target',
    );
    final keepExisting = mixed
        ? existingRows.any(
            (row) => row.read<String>('polname').startsWith('axg_scope_'),
          )
        : knownPairedRlsPolicies.every(audit!.preservePolicies.contains);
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
      preservePolicies: audit?.preservePolicies,
      customScopeUsing: audit?.customScopeUsing,
      customScopeChecks: audit?.customScopeChecks,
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
