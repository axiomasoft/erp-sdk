import 'package:axioma_authz/src/policy/model.dart';
import 'package:axioma_data/axioma_data.dart'
    show
        SchemaModule,
        defaultAppRole,
        defaultGuardRole,
        directionScopePredicate,
        isSandboxAllowedTable,
        renderPairedForceRlsHelpers,
        renderRls,
        sandboxWritePredicate,
        sensitiveScopePredicate;

/// Quotes a validated SQL identifier.
String identifier(String value) {
  if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(value)) {
    throw ArgumentError('Unsafe identifier');
  }
  return '"$value"';
}

/// Escapes a text literal emitted by the policy compiler.
String literal(String value) => "'${value.replaceAll("'", "''")}'";

/// Maps a tenant table to its resource type and paired RLS dimensions.
class TableSpec {
  /// Maps a tenant table to its resource type for scope generation.
  const TableSpec(
    this.name,
    this.type, {
    this.directionColumn,
    this.sensitiveColumn,
    this.allowInSandbox = false,
    this.allowDelete = true,
  });

  /// Database table name.
  final String name;

  /// Resource type governed by this ability or table.
  final String type;

  /// Optional direction/subdivision column guarded via InitPlan `::TEXT[]`.
  final String? directionColumn;

  /// Optional boolean sensitivity column guarded symmetrically on read/write.
  final String? sensitiveColumn;

  /// Whether sandbox sessions (`axioma.sandbox = 'true'`) may mutate rows.
  final bool allowInSandbox;

  /// Whether physical `DELETE` is permitted (`false` for bitemporal tables).
  final bool allowDelete;
}

/// Default tenant resource tables covered by the deployment manifest.
const tables = [
  TableSpec('doc_document', 'doc.document'),
  TableSpec('party_party', 'party.party'),
  TableSpec('fin_entry', 'fin.entry'),
];

/// Derives [TableSpec] entries for every `tenant == true` table declared across
/// [modules], automatically wiring direction scoping, symmetric sensitivity
/// predicates, and sandbox write barriers (`CstSchemaModule`,
/// `FinSchemaModule`, etc.).
List<TableSpec> tableSpecsFromModules(Iterable<SchemaModule> modules) {
  final byName = <String, TableSpec>{};
  for (final module in modules) {
    for (final table in module.tables) {
      if (!table.tenant) continue;
      final cols = {for (final col in table.columns) col.name};
      final sep = table.name.indexOf('_');
      final resourceType = sep <= 0
          ? table.name
          : '${table.name.substring(0, sep)}.${table.name.substring(sep + 1)}';
      final directionColumn = cols.contains('direction_id')
          ? 'direction_id'
          : null;
      final sensitiveColumn = cols.contains('is_sensitive_entry')
          ? 'is_sensitive_entry'
          : cols.contains('is_sensitive')
          ? 'is_sensitive'
          : null;
      byName[table.name] = TableSpec(
        table.name,
        resourceType,
        directionColumn: directionColumn,
        sensitiveColumn: sensitiveColumn,
        allowInSandbox: isSandboxAllowedTable(table.name),
        allowDelete: table.temporalKey.isEmpty,
      );
    }
  }
  final result = byName.values.toList()
    ..sort((a, b) => a.name.compareTo(b.name));
  return result;
}

/// Compiles paired `RESTRICTIVE + PERMISSIVE` RLS statements for every
/// `tenant == true` table across [modules].
List<String> compileRlsForModules(
  String schema,
  Iterable<SchemaModule> modules,
  Map<String, Map<String, List<CompiledSource>>> subjects, {
  String appRole = defaultAppRole,
  String guardRole = defaultGuardRole,
}) => compileRls(
  schema,
  subjects,
  appRole: appRole,
  guardRole: guardRole,
  tenantTables: tableSpecsFromModules(modules),
);

/// Ability suffix to PostgreSQL command mapping.
const commands = {
  'read': 'SELECT',
  'create': 'INSERT',
  'update': 'UPDATE',
  'delete': 'DELETE',
};

// None means not exactly translatable. Widen an entire unsupported OR/NOT,
// never negate a widened predicate: NOT(TRUE) would incorrectly reject rows.
/// Returns exact SQL for supported expressions; null requires widening.
String? exactSql(AxfExpr e, {String? subjectId}) => switch (e) {
  Attr(:final path) => switch (path) {
    'resource.created_by' => 'created_by',
    'resource.cost_center' => 'cost_center',
    'resource.state' => 'state',
    'subject.id' => subjectId == null ? null : literal(subjectId),
    _ => null,
  },
  Lit(:final value) when value is String => literal(value),
  Lit(:final value) when value is bool => value ? 'TRUE' : 'FALSE',
  Binary(:final op, :final left, :final right)
      when {'eq', 'ne', 'and', 'or'}.contains(op) =>
    _binary(op, left, right, subjectId),
  Not(:final child) =>
    exactSql(child, subjectId: subjectId) == null
        ? null
        : '(NOT ${exactSql(child, subjectId: subjectId)})',
  _ => null,
};

String? _binary(String op, AxfExpr a, AxfExpr b, String? subjectId) {
  final left = exactSql(a, subjectId: subjectId);
  final right = exactSql(b, subjectId: subjectId);
  if (left == null || right == null) return null;
  final operator = {'eq': '=', 'ne': '<>', 'and': 'AND', 'or': 'OR'}[op];
  return '($left $operator $right)';
}

/// Conservatively replaces unsupported subexpressions with TRUE.
String widen(AxfExpr e, {String? subjectId}) {
  if (e is Binary && e.op == 'and') {
    return '(${widen(e.left, subjectId: subjectId)} '
        'AND ${widen(e.right, subjectId: subjectId)})';
  }
  return exactSql(e, subjectId: subjectId) ?? 'TRUE';
}

String _combinePredicate(String base, List<String> extras) {
  if (base == 'FALSE' || extras.isEmpty) return base;
  return '($base) AND ${extras.join(' AND ')}';
}

/// Compiles paired `RESTRICTIVE + PERMISSIVE` RLS statements for both the
/// application contour (`axioma_app`) and the invariant guard role
/// (`axioma_ledger_guard`), preceded by idempotent `axioma.*` GUC/date helpers.
List<String> compileRls(
  String schema,
  Map<String, Map<String, List<CompiledSource>>> subjects, {
  String appRole = defaultAppRole,
  String guardRole = defaultGuardRole,
  List<TableSpec> tenantTables = tables,
}) {
  final statements = <String>[
    ...renderPairedForceRlsHelpers(appRole: appRole, guardRole: guardRole),
  ];
  final orgs = subjects.keys.map((k) => k.split('/').first).toSet().toList()
    ..sort();
  final ordered = tenantTables.toList()
    ..sort((a, b) => a.name.compareTo(b.name));
  for (final table in ordered) {
    final target = '${identifier(schema)}.${identifier(table.name)}';
    statements.addAll([
      'DROP POLICY IF EXISTS bootstrap_scope_all ON $target',
      'DROP POLICY IF EXISTS tenant_scope ON $target',
      'DROP POLICY IF EXISTS axg_tenant ON $target',
      'DROP POLICY IF EXISTS axg_scope_select ON $target',
      'DROP POLICY IF EXISTS axg_scope_insert ON $target',
      'DROP POLICY IF EXISTS axg_scope_update ON $target',
      'DROP POLICY IF EXISTS axg_scope_delete ON $target',
    ]);
    final dirPredicate = table.directionColumn == null
        ? null
        : directionScopePredicate(table.directionColumn!);
    final sensPredicate = table.sensitiveColumn == null
        ? null
        : sensitiveScopePredicate(table.sensitiveColumn!);
    final sandboxBarrier = table.allowInSandbox
        ? null
        : sandboxWritePredicate(allowInSandbox: false);
    final commandScopes = <String, String>{};
    for (final entry in commands.entries) {
      final scopes = <String>[];
      for (final org in orgs) {
        final alternatives = <String>{};
        for (final subject in subjects.entries.where(
          (e) => e.key.split('/').first == org,
        )) {
          for (final source
              in subject.value['${table.type}.${entry.key}'] ??
                  const <CompiledSource>[]) {
            final sourceSubject = subject.key.split('/').last;
            alternatives.add(
              source.conditions.isEmpty
                  ? 'TRUE'
                  : source.conditions
                        .map(
                          (c) => '(${widen(c.$2, subjectId: sourceSubject)})',
                        )
                        .join(' AND '),
            );
          }
        }
        final sorted = alternatives.toList()..sort();
        if (sorted.isNotEmpty) {
          scopes.add(
            '((SELECT axioma.current_org_id()) = ${literal(org)} '
            "AND (${sorted.map((s) => '($s)').join(' OR ')}))",
          );
        }
      }
      final command = entry.value;
      if (command == 'DELETE' && !table.allowDelete) {
        commandScopes[command] = 'FALSE';
        continue;
      }
      final baseScope = scopes.isEmpty ? 'FALSE' : scopes.join(' OR ');
      final extras = <String>[
        if (command != 'SELECT' && sandboxBarrier != null) sandboxBarrier,
        ?dirPredicate,
        if (sensPredicate != null &&
            const {'SELECT', 'INSERT', 'UPDATE'}.contains(command))
          sensPredicate,
      ];
      commandScopes[command] = _combinePredicate(baseScope, extras);
    }
    statements.addAll(
      renderRls(
        table: table.name,
        schema: schema,
        role: appRole,
        guardRole: guardRole,
        scopes: commandScopes,
      ),
    );
  }
  return statements;
}
