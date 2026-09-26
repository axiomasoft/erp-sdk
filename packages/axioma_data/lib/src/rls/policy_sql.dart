/// Quotes a validated database identifier used by generated RLS.
String rlsIdentifier(String value) {
  if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(value)) {
    throw ArgumentError('Unsafe RLS identifier');
  }
  return '"$value"';
}

/// The only renderer for tenant and resource policies, including bootstrap.
/// Predicates are compiler output, never request text.
List<String> renderRls({
  required String table,
  required Map<String, String> scopes,
  String? schema,
  String? role,
  String tenantName = 'axg_tenant',
  String tenantUsing = "org_id = current_setting('axioma.org_id', true)",
  String? tenantCheck,
  String scopePrefix = 'axg_scope_',
}) {
  final target =
      '${schema == null ? '' : '${rlsIdentifier(schema)}.'}'
      '${rlsIdentifier(table)}';
  final to = role == null ? 'PUBLIC' : rlsIdentifier(role);
  rlsIdentifier(tenantName);
  rlsIdentifier(scopePrefix);
  final tenantPolicy =
      'CREATE POLICY $tenantName ON $target AS RESTRICTIVE FOR ALL TO $to '
      'USING ($tenantUsing) WITH CHECK (${tenantCheck ?? tenantUsing})';
  final result = <String>[
    'ALTER TABLE $target ENABLE ROW LEVEL SECURITY',
    'ALTER TABLE $target FORCE ROW LEVEL SECURITY',
    tenantPolicy,
  ];
  for (final entry in scopes.entries) {
    if (!const {
      'SELECT',
      'INSERT',
      'UPDATE',
      'DELETE',
      'ALL',
    }.contains(entry.key)) {
      throw ArgumentError('Unsupported RLS command');
    }
    final using = entry.key == 'INSERT' ? '' : ' USING (${entry.value})';
    final check = const {'INSERT', 'UPDATE', 'ALL'}.contains(entry.key)
        ? ' WITH CHECK (${entry.value})'
        : '';
    result.add(
      'CREATE POLICY $scopePrefix${entry.key.toLowerCase()} ON $target '
      'AS PERMISSIVE FOR ${entry.key} TO $to$using$check',
    );
  }
  return result;
}
