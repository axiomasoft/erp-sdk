import 'dart:convert';
import 'package:axioma_data/src/rls/policy_sql.dart'
    show defaultAppRole, defaultGuardRole, knownPairedRlsPolicies;
import 'package:postgres/postgres.dart';

/// One normalized `pg_class` + `pg_policy` row for catalog verification.
final class CatalogPolicyRow {
  /// Constructs a normalized catalog row.
  const CatalogPolicyRow({
    required this.tableName,
    required this.rlsEnabled,
    required this.rlsForced,
    this.policyName,
    this.command,
    this.permissive,
    this.roles = const [],
    this.usingExpr,
    this.withCheckExpr,
  });

  /// Table relation name (`pg_class.relname`).
  final String tableName;

  /// Whether `ENABLE ROW LEVEL SECURITY` is set (`relrowsecurity`).
  final bool rlsEnabled;

  /// Whether `FORCE ROW LEVEL SECURITY` is set (`relforcerowsecurity`).
  final bool rlsForced;

  /// Policy name (`pg_policy.polname`), or null if no policy exists.
  final String? policyName;

  /// PostgreSQL command code (`'r'`, `'a'`, `'w'`, `'d'`, `'*'`) or name.
  final String? command;

  /// True for `PERMISSIVE`, false for `RESTRICTIVE`.
  final bool? permissive;

  /// Target role names attached to this policy.
  final List<String> roles;

  /// Normalized `USING` expression.
  final String? usingExpr;

  /// Normalized `WITH CHECK` expression.
  final String? withCheckExpr;
}

/// Defect detected while auditing paired `FORCE RLS` catalog invariants.
final class CatalogAuditIssue {
  /// Creates an immutable audit defect record.
  const CatalogAuditIssue({
    required this.tableName,
    required this.code,
    required this.message,
  });

  /// Affected table name.
  final String tableName;

  /// Stable machine-readable defect code.
  final String code;

  /// Diagnostic description of the invariant violation.
  final String message;

  @override
  String toString() => '$code($tableName): $message';
}

/// PostgreSQL normalizes both independently installed schemas. Include RLS
/// flags, roles, USING and WITH CHECK, so weakening enforcement cannot hide in
/// the diff.
Future<String> catalog(Session db, String schema) async {
  final rows = await db.execute(
    Sql.named('''
SELECT c.relname, c.relrowsecurity, c.relforcerowsecurity,
 p.polname, p.polcmd::text, p.polpermissive,
 ARRAY(SELECT CASE WHEN r = 0 THEN 'public' ELSE pg_get_userbyid(r)::text END
       FROM unnest(p.polroles) r ORDER BY 1)::text,
 pg_get_expr(p.polqual,p.polrelid), pg_get_expr(p.polwithcheck,p.polrelid)
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
LEFT JOIN pg_policy p ON p.polrelid=c.oid
WHERE n.nspname=@schema AND c.relkind='r'
ORDER BY c.relname,p.polname
'''),
    parameters: {'schema': schema},
  );
  return jsonEncode(rows.map((r) => r.toList()).toList());
}

/// Compares normalized flags, roles and both policy predicates.
Future<bool> matchesCatalog(Session db, String expected, String actual) async =>
    await catalog(db, expected) == await catalog(db, actual);

List<String> _parsePgTextArray(String? raw) {
  if (raw == null || raw.length < 2 || !raw.startsWith('{')) return const [];
  final inner = raw.substring(1, raw.length - 1).trim();
  if (inner.isEmpty) return const [];
  return inner
      .split(',')
      .map((item) => item.trim().replaceAll('"', ''))
      .where((item) => item.isNotEmpty)
      .toList(growable: false);
}

bool _isCommand(String? actual, String pgChar, String sqlName) =>
    actual == pgChar || actual?.toUpperCase() == sqlName;

/// Audits normalized catalog rows for paired `FORCE RLS` (`Premortem K4`):
/// - `relrowsecurity && relforcerowsecurity` on every tenant table;
/// - `0` policies without the `axg_` prefix;
/// - `axg_tenant` (RESTRICTIVE ALL) + `axg_scope_{select,insert,update,delete}`
///   (PERMISSIVE) for [appRole];
/// - `axg_guard_tenant` (RESTRICTIVE ALL) + `axg_guard_scope`
///   (PERMISSIVE FOR ALL) for [guardRole].
List<CatalogAuditIssue> auditPairedRlsCatalog(
  Iterable<CatalogPolicyRow> rows, {
  String appRole = defaultAppRole,
  String guardRole = defaultGuardRole,
  bool allowPublicAppRole = false,
}) {
  bool coversAppRole(List<String> roles) =>
      roles.contains(appRole) ||
      (allowPublicAppRole && roles.contains('public'));
  final byTable = <String, List<CatalogPolicyRow>>{};
  for (final row in rows) {
    byTable.putIfAbsent(row.tableName, () => []).add(row);
  }
  final issues = <CatalogAuditIssue>[];
  final sortedTables = byTable.keys.toList()..sort();
  for (final table in sortedTables) {
    final tableRows = byTable[table]!;
    final first = tableRows.first;
    if (!first.rlsEnabled) {
      issues.add(
        CatalogAuditIssue(
          tableName: table,
          code: 'RLS_NOT_ENABLED',
          message: 'Table lacks ENABLE ROW LEVEL SECURITY',
        ),
      );
    }
    if (!first.rlsForced) {
      issues.add(
        CatalogAuditIssue(
          tableName: table,
          code: 'RLS_NOT_FORCED',
          message: 'Table lacks FORCE ROW LEVEL SECURITY',
        ),
      );
    }
    final policies = <String, CatalogPolicyRow>{};
    for (final row in tableRows) {
      final pol = row.policyName;
      if (pol == null) continue;
      if (!pol.startsWith('axg_')) {
        issues.add(
          CatalogAuditIssue(
            tableName: table,
            code: 'UNMANAGED_POLICY_PREFIX',
            message: 'Policy "$pol" does not have mandatory axg_ prefix',
          ),
        );
      } else if (!knownPairedRlsPolicies.contains(pol)) {
        issues.add(
          CatalogAuditIssue(
            tableName: table,
            code: 'UNKNOWN_POLICY_NAME',
            message: 'Unknown policy "$pol" is not part of the paired RLS set',
          ),
        );
      }
      policies[pol] = row;
    }

    final appTenant = policies['axg_tenant'];
    if (appTenant == null ||
        appTenant.permissive != false ||
        !_isCommand(appTenant.command, '*', 'ALL') ||
        !coversAppRole(appTenant.roles)) {
      issues.add(
        CatalogAuditIssue(
          tableName: table,
          code: 'MISSING_APP_TENANT_RESTRICTIVE',
          message: 'Missing RESTRICTIVE FOR ALL axg_tenant for "$appRole"',
        ),
      );
    }

    const expectedAppScopes = <(String, String, String)>[
      ('axg_scope_select', 'r', 'SELECT'),
      ('axg_scope_insert', 'a', 'INSERT'),
      ('axg_scope_update', 'w', 'UPDATE'),
      ('axg_scope_delete', 'd', 'DELETE'),
    ];
    for (final (name, pgChar, sqlName) in expectedAppScopes) {
      final policy = policies[name];
      if (policy == null ||
          policy.permissive != true ||
          !_isCommand(policy.command, pgChar, sqlName) ||
          !coversAppRole(policy.roles)) {
        issues.add(
          CatalogAuditIssue(
            tableName: table,
            code: 'PREMORTEM_K4_MISSING_APP_SCOPE',
            message:
                'Premortem K4: missing PERMISSIVE FOR $sqlName $name '
                'for "$appRole"',
          ),
        );
      }
    }

    final guardTenant = policies['axg_guard_tenant'];
    if (guardTenant == null ||
        guardTenant.permissive != false ||
        !_isCommand(guardTenant.command, '*', 'ALL') ||
        !guardTenant.roles.contains(guardRole)) {
      issues.add(
        CatalogAuditIssue(
          tableName: table,
          code: 'MISSING_GUARD_TENANT_RESTRICTIVE',
          message:
              'Missing RESTRICTIVE FOR ALL axg_guard_tenant for "$guardRole"',
        ),
      );
    }

    final guardScope = policies['axg_guard_scope'];
    if (guardScope == null ||
        guardScope.permissive != true ||
        !guardScope.roles.contains(guardRole)) {
      issues.add(
        CatalogAuditIssue(
          tableName: table,
          code: 'PREMORTEM_K4_MISSING_GUARD_SCOPE',
          message:
              'Premortem K4: missing PERMISSIVE FOR ALL axg_guard_scope '
              'for "$guardRole"',
        ),
      );
    } else if (!_isCommand(guardScope.command, '*', 'ALL')) {
      issues.add(
        CatalogAuditIssue(
          tableName: table,
          code: 'GUARD_SCOPE_NOT_FOR_ALL',
          message:
              'axg_guard_scope must be FOR ALL so SELECT ... FOR SHARE and '
              'ON CONFLICT DO UPDATE never fail open',
        ),
      );
    }
  }
  return issues;
}

/// Queries live PostgreSQL system catalogs for [schema] and audits paired
/// `FORCE RLS` invariants across all (or selected [tenantTables]) tables.
Future<List<CatalogAuditIssue>> verifyPairedRlsCatalog(
  Session db,
  String schema, {
  String appRole = defaultAppRole,
  String guardRole = defaultGuardRole,
  Set<String>? tenantTables,
  bool allowPublicAppRole = false,
}) async {
  final rawRows = await db.execute(
    Sql.named('''
SELECT c.relname, c.relrowsecurity, c.relforcerowsecurity,
 p.polname, p.polcmd::text, p.polpermissive,
 ARRAY(SELECT CASE WHEN r = 0 THEN 'public' ELSE pg_get_userbyid(r)::text END
       FROM unnest(p.polroles) r ORDER BY 1)::text,
 pg_get_expr(p.polqual,p.polrelid), pg_get_expr(p.polwithcheck,p.polrelid)
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
LEFT JOIN pg_policy p ON p.polrelid=c.oid
WHERE n.nspname=@schema AND c.relkind='r'
ORDER BY c.relname,p.polname
'''),
    parameters: {'schema': schema},
  );
  final mapped = <CatalogPolicyRow>[];
  for (final r in rawRows) {
    final tableName = r[0]! as String;
    if (tenantTables != null && !tenantTables.contains(tableName)) continue;
    mapped.add(
      CatalogPolicyRow(
        tableName: tableName,
        rlsEnabled: r[1]! as bool,
        rlsForced: r[2]! as bool,
        policyName: r[3] as String?,
        command: r[4] as String?,
        permissive: r[5] as bool?,
        roles: _parsePgTextArray(r[6] as String?),
        usingExpr: r[7] as String?,
        withCheckExpr: r[8] as String?,
      ),
    );
  }
  return auditPairedRlsCatalog(
    mapped,
    appRole: appRole,
    guardRole: guardRole,
    allowPublicAppRole: allowPublicAppRole,
  );
}
