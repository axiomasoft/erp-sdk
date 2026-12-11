import 'model.dart';

String identifier(String value) {
  if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(value)) {
    throw ArgumentError('Unsafe identifier');
  }
  return '"$value"';
}

String literal(String value) => "'${value.replaceAll("'", "''")}'";

class TableSpec {
  const TableSpec(this.name, this.type);
  final String name, type;
}

const tables = [
  TableSpec('doc_document', 'doc.document'),
  TableSpec('party_party', 'party.party'),
  TableSpec('fin_entry', 'fin.entry'),
];
const commands = {
  'read': 'SELECT',
  'create': 'INSERT',
  'update': 'UPDATE',
  'delete': 'DELETE',
};
// None means not exactly translatable. Widen an entire unsupported OR/NOT,
// never negate a widened predicate: NOT(TRUE) would incorrectly reject rows.
String? exactSql(AxfExpr e) => switch (e) {
  Attr(:final path) => switch (path) {
    'resource.created_by' => 'created_by',
    'resource.cost_center' => 'cost_center',
    'resource.state' => 'state',
    'subject.id' => "NULLIF(current_setting('axioma.user_id', true), '')",
    'subject.cost_center' =>
      "NULLIF(current_setting('axioma.cost_center', true), '')",
    _ => null,
  },
  Lit(:final value) when value is String => literal(value),
  Lit(:final value) when value is bool => value ? 'TRUE' : 'FALSE',
  Binary(:final op, :final left, :final right)
      when {'eq', 'ne', 'and', 'or'}.contains(op) =>
    _binary(op, left, right),
  Not(:final child) =>
    exactSql(child) == null ? null : '(NOT ${exactSql(child)})',
  _ => null,
};
String? _binary(String op, AxfExpr a, AxfExpr b) {
  final left = exactSql(a), right = exactSql(b);
  if (left == null || right == null) return null;
  return '($left ${{'eq': '=', 'ne': '<>', 'and': 'AND', 'or': 'OR'}[op]} $right)';
}

String widen(AxfExpr e) {
  if (e is Binary && e.op == 'and') {
    return '(${widen(e.left)} AND ${widen(e.right)})';
  }
  return exactSql(e) ?? 'TRUE';
}

/// Each subject's sources are bound to trusted session identity; changing
/// subject roles never becomes a SQL string supplied by the app connection.
List<String> compileRls(
  String schema,
  Map<String, Map<String, List<CompiledSource>>> subjects,
) {
  final statements = <String>[];
  final users = subjects.keys.toList()..sort();
  for (final table in tables) {
    final target = '${identifier(schema)}.${identifier(table.name)}';
    const tenant =
        "org_id = NULLIF(current_setting('axioma.org_id', true), '')";
    statements.addAll([
      'ALTER TABLE $target ENABLE ROW LEVEL SECURITY',
      'ALTER TABLE $target FORCE ROW LEVEL SECURITY',
      'CREATE POLICY axg_tenant ON $target AS RESTRICTIVE FOR ALL USING ($tenant) WITH CHECK ($tenant)',
    ]);
    for (final entry in commands.entries) {
      final scopes = <String>[];
      for (final user in users) {
        final sources = subjects[user]!['${table.type}.${entry.key}'] ?? [];
        final alternatives = [
          for (final s in sources)
            s.conditions.isEmpty
                ? 'TRUE'
                : s.conditions.map((c) => widen(c.$2)).join(' AND '),
        ];
        if (alternatives.isNotEmpty) {
          scopes.add(
            "(current_setting('axioma.user_id', true) = ${literal(user.split('/').last)} AND current_setting('axioma.org_id', true) = ${literal(user.split('/').first)} AND (${alternatives.map((v) => '($v)').join(' OR ')}))",
          );
        }
      }
      final scope = scopes.isEmpty ? 'FALSE' : scopes.join(' OR ');
      final using = entry.value == 'INSERT' ? '' : ' USING ($scope)';
      final check = {'INSERT', 'UPDATE'}.contains(entry.value)
          ? ' WITH CHECK ($scope)'
          : '';
      statements.add(
        'CREATE POLICY axg_${entry.key} ON $target AS PERMISSIVE FOR ${entry.value}$using$check',
      );
    }
  }
  return statements;
}
