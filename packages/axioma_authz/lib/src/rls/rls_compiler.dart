import 'package:axioma_authz/src/policy/model.dart';
import 'package:axioma_data/axioma_data.dart' show renderRls;

/// Quotes a validated SQL identifier.
String identifier(String value) {
  if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(value)) {
    throw ArgumentError('Unsafe identifier');
  }
  return '"$value"';
}

/// Escapes a text literal emitted by the policy compiler.
String literal(String value) => "'${value.replaceAll("'", "''")}'";

/// Maps a tenant table to its resource type for scope generation.
class TableSpec {
  /// Maps a tenant table to its resource type for scope generation.
  const TableSpec(this.name, this.type);

  /// Database table name.
  final String name;

  /// Resource type governed by this ability or table.
  final String type;
}

/// Default tenant resource tables covered by the deployment manifest.
const tables = [
  TableSpec('doc_document', 'doc.document'),
  TableSpec('party_party', 'party.party'),
  TableSpec('fin_entry', 'fin.entry'),
];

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

/// Compiles org-wide conservative source scopes from the same bound PDP
/// sources.
List<String> compileRls(
  String schema,
  Map<String, Map<String, List<CompiledSource>>> subjects, {
  String appRole = 'axioma_app',
  List<TableSpec> tenantTables = tables,
}) {
  final statements = <String>[];
  final orgs = subjects.keys.map((k) => k.split('/').first).toSet().toList()
    ..sort();
  final ordered = tenantTables.toList()
    ..sort((a, b) => a.name.compareTo(b.name));
  for (final table in ordered) {
    final target = '${identifier(schema)}.${identifier(table.name)}';
    statements.addAll([
      'DROP POLICY IF EXISTS bootstrap_scope_all ON $target',
      'DROP POLICY IF EXISTS tenant_scope ON $target',
    ]);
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
            "(current_setting('axioma.org_id', true) = ${literal(org)} "
            "AND (${sorted.map((s) => '($s)').join(' OR ')}))",
          );
        }
      }
      final scope = scopes.isEmpty ? 'FALSE' : scopes.join(' OR ');
      commandScopes[entry.value] = scope;
    }
    statements.addAll(
      renderRls(
        table: table.name,
        schema: schema,
        role: appRole,
        scopes: commandScopes,
      ),
    );
  }
  return statements;
}
