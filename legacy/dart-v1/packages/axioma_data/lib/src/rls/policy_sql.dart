/// Default application database role governed by paired FORCE RLS.
const String defaultAppRole = 'axioma_app';

/// Default invariant-guard database role (`NOLOGIN NOSUPERUSER NOBYPASSRLS`).
const String defaultGuardRole = 'axioma_ledger_guard';

/// Exact set of managed paired `FORCE RLS` policy names on a tenant table.
const Set<String> knownPairedRlsPolicies = {
  'axg_tenant',
  'axg_scope_select',
  'axg_scope_insert',
  'axg_scope_update',
  'axg_scope_delete',
  'axg_guard_tenant',
  'axg_guard_scope',
};

/// Quotes a validated database identifier used by generated RLS.
String rlsIdentifier(String value) {
  if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(value)) {
    throw ArgumentError('Unsafe RLS identifier');
  }
  return '"$value"';
}

/// Builds the PostgreSQL InitPlan array predicate for direction scoping.
String directionScopePredicate(String directionColumn) {
  final col = rlsIdentifier(directionColumn);
  return '($col IS NULL OR (SELECT axioma.scope_all_directions()) '
      'OR $col = ANY ((SELECT axioma.visible_direction_ids())::TEXT[]))';
}

/// Builds the symmetric sensitivity predicate applied to SELECT/INSERT/UPDATE.
String sensitiveScopePredicate(String sensitiveColumn) {
  final col = rlsIdentifier(sensitiveColumn);
  return '(NOT $col OR (SELECT axioma.can_read_sensitive()))';
}

/// Builds the sandbox write barrier (`TRUE` when sandbox writes are allowed).
String sandboxWritePredicate({required bool allowInSandbox}) =>
    allowInSandbox ? 'TRUE' : 'NOT (SELECT axioma.is_sandbox())';

/// Returns whether [table] permits writes during sandbox sessions
/// (`axioma.sandbox = 'true'`). Production business tables return `false`.
bool isSandboxAllowedTable(String table) =>
    table.startsWith('studio_') ||
    table == 'cst_records' ||
    table == 'cst_lines' ||
    table == 'cst_reg_movements' ||
    table == 'cst_ref_edges';

/// The only renderer for tenant and resource policies, including bootstrap.
/// Predicates are compiler output, never request text.
List<String> renderRls({
  required String table,
  required Map<String, String> scopes,
  String? schema,
  String? role,
  String tenantName = 'axg_tenant',
  String tenantUsing = 'org_id = (SELECT axioma.current_org_id())',
  String? tenantCheck,
  String scopePrefix = 'axg_scope_',
  Map<String, String>? scopeChecks,
  String? guardRole,
  String orgColumn = 'org_id',
  String? directionColumn,
  String? sensitiveColumn,
  bool allowDelete = true,
  Set<String>? preservePolicies,
  Map<String, String>? customScopeUsing,
  Map<String, String>? customScopeChecks,
}) {
  final target =
      '${schema == null ? '' : '${rlsIdentifier(schema)}.'}'
      '${rlsIdentifier(table)}';
  final to = role == null ? 'PUBLIC' : rlsIdentifier(role);
  rlsIdentifier(tenantName);
  rlsIdentifier(scopePrefix);
  final orgCol = rlsIdentifier(orgColumn);

  // Pure tenant tables composed via AxiomaDatabase.compose receive full paired
  // RESTRICTIVE + PERMISSIVE FORCE RLS (`axg_tenant`, `axg_scope_*` with
  // direction scoping, symmetric sensitivity, and sandbox write barrier for
  // `axioma_app`, plus `axioma_ledger_guard` pair) instead of `TO PUBLIC` or
  // unrestricted `bootstrap_scope_all USING (TRUE)`.
  final isPureBootstrapTenant =
      scopePrefix == 'bootstrap_scope_' &&
      tenantName == 'tenant_scope' &&
      tenantCheck == null;
  if (isPureBootstrapTenant) {
    final preserved = preservePolicies ?? const <String>{};
    if (scopes.isEmpty || knownPairedRlsPolicies.every(preserved.contains)) {
      return [
        'ALTER TABLE $target ENABLE ROW LEVEL SECURITY',
        'ALTER TABLE $target FORCE ROW LEVEL SECURITY',
      ];
    }
    final isPartialRepair =
        preserved.isNotEmpty ||
        (customScopeUsing != null && customScopeUsing.isNotEmpty) ||
        (customScopeChecks != null && customScopeChecks.isNotEmpty);
    if (isPartialRepair) {
      if (!preserved.contains('axg_scope_select') &&
          customScopeUsing?['SELECT'] == null) {
        throw StateError(
          'Refusing to synthesize default axg_scope_select on "$table" '
          'during partial RLS repair without an explicit predicate',
        );
      }
      if (!preserved.contains('axg_scope_insert') &&
          customScopeChecks?['INSERT'] == null) {
        throw StateError(
          'Refusing to synthesize default axg_scope_insert on "$table" '
          'during partial RLS repair without an explicit predicate',
        );
      }
      if (!preserved.contains('axg_scope_update') &&
          (customScopeUsing?['UPDATE'] == null ||
              customScopeChecks?['UPDATE'] == null)) {
        throw StateError(
          'Refusing to synthesize default axg_scope_update on "$table" '
          'during partial RLS repair without an explicit predicate',
        );
      }
      if (allowDelete &&
          !preserved.contains('axg_scope_delete') &&
          customScopeUsing?['DELETE'] == null) {
        throw StateError(
          'Refusing to synthesize default axg_scope_delete on "$table" '
          'during partial RLS repair without an explicit predicate',
        );
      }
    }
    final resolvedApp = role ?? defaultAppRole;
    final app = rlsIdentifier(resolvedApp);
    final resolvedGuard = guardRole ?? defaultGuardRole;
    final guard = rlsIdentifier(resolvedGuard);
    final sandboxOk = sandboxWritePredicate(
      allowInSandbox: isSandboxAllowedTable(table),
    );
    final dirPred = directionColumn == null
        ? null
        : directionScopePredicate(directionColumn);
    final sensPred = sensitiveColumn == null
        ? null
        : sensitiveScopePredicate(sensitiveColumn);
    final selectParts = <String>[?dirPred, ?sensPred];
    final defaultSelectUsing = selectParts.isEmpty
        ? 'TRUE'
        : selectParts.join(' AND ');
    final writeParts = <String>[sandboxOk, ?dirPred, ?sensPred];
    final writePred = writeParts.join(' AND ');
    final guardOrgExpr = '$orgCol = (SELECT axioma.current_org_id())';
    final selectUsing = customScopeUsing?['SELECT'] ?? defaultSelectUsing;
    final insertCheck = customScopeChecks?['INSERT'] ?? writePred;
    final updateUsing = customScopeUsing?['UPDATE'] ?? writePred;
    final updateCheck =
        customScopeChecks?['UPDATE'] ?? '$guardOrgExpr AND $writePred';
    final deleteUsing = allowDelete
        ? (customScopeUsing?['DELETE'] ?? writePred)
        : 'FALSE';
    final appTenantSql =
        'CREATE POLICY axg_tenant ON $target AS RESTRICTIVE FOR ALL TO $app '
        'USING ($guardOrgExpr) WITH CHECK ($guardOrgExpr)';
    final appSelectSql =
        'CREATE POLICY axg_scope_select ON $target AS PERMISSIVE FOR SELECT '
        'TO $app USING ($selectUsing)';
    final appInsertSql =
        'CREATE POLICY axg_scope_insert ON $target AS PERMISSIVE FOR INSERT '
        'TO $app WITH CHECK ($insertCheck)';
    final appUpdateSql =
        'CREATE POLICY axg_scope_update ON $target AS PERMISSIVE FOR UPDATE '
        'TO $app USING ($updateUsing) '
        'WITH CHECK ($updateCheck)';
    final appDeleteSql =
        'CREATE POLICY axg_scope_delete ON $target AS PERMISSIVE FOR DELETE '
        'TO $app USING ($deleteUsing)';
    final guardTenantSql =
        'CREATE POLICY axg_guard_tenant ON $target AS RESTRICTIVE FOR ALL '
        'TO $guard USING ($guardOrgExpr) WITH CHECK ($guardOrgExpr)';
    final guardScopeSql =
        'CREATE POLICY axg_guard_scope ON $target AS PERMISSIVE FOR ALL '
        'TO $guard USING ((SELECT axioma.current_org_id()) IS NOT NULL) '
        'WITH CHECK ($guardOrgExpr)';
    final grantAllSql =
        'GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE $target TO $app, $guard';
    final grantSupersedeSql =
        'GRANT UPDATE (superseded_by_id, superseded_at) '
        'ON TABLE $target TO $app, $guard';
    final tableGrants = allowDelete
        ? [grantAllSql]
        : [
            'REVOKE UPDATE, DELETE ON TABLE $target FROM PUBLIC, $app, $guard',
            'GRANT SELECT, INSERT ON TABLE $target TO $app, $guard',
            grantSupersedeSql,
          ];
    final policyDefinitions = <(String, String)>[
      ('axg_tenant', appTenantSql),
      ('axg_scope_select', appSelectSql),
      ('axg_scope_insert', appInsertSql),
      ('axg_scope_update', appUpdateSql),
      ('axg_scope_delete', appDeleteSql),
      ('axg_guard_tenant', guardTenantSql),
      ('axg_guard_scope', guardScopeSql),
    ];
    final toReplace = policyDefinitions
        .where((p) => !preserved.contains(p.$1))
        .toList(growable: false);
    return [
      ...renderPairedForceRlsHelpers(
        appRole: resolvedApp,
        guardRole: resolvedGuard,
      ),
      'GRANT USAGE ON SCHEMA public TO $app, $guard',
      ...tableGrants,
      'ALTER TABLE $target ENABLE ROW LEVEL SECURITY',
      'ALTER TABLE $target FORCE ROW LEVEL SECURITY',
      'DROP POLICY IF EXISTS bootstrap_scope_all ON $target',
      'DROP POLICY IF EXISTS tenant_scope ON $target',
      for (final (polName, _) in toReplace)
        'DROP POLICY IF EXISTS $polName ON $target',
      for (final (_, createSql) in toReplace) createSql,
    ];
  }

  if (scopePrefix != 'bootstrap_scope_' && scopes.isEmpty) {
    throw ArgumentError(
      'Premortem K4: RESTRICTIVE policy requires paired PERMISSIVE scopes',
    );
  }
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
    final checkExpr = scopeChecks?[entry.key] ?? entry.value;
    final using = entry.key == 'INSERT' ? '' : ' USING (${entry.value})';
    final check = const {'INSERT', 'UPDATE', 'ALL'}.contains(entry.key)
        ? ' WITH CHECK ($checkExpr)'
        : '';
    result.add(
      'CREATE POLICY $scopePrefix${entry.key.toLowerCase()} ON $target '
      'AS PERMISSIVE FOR ${entry.key} TO $to$using$check',
    );
  }
  if (guardRole != null) {
    final guard = rlsIdentifier(guardRole);
    final guardOrgExpr = '$orgCol = (SELECT axioma.current_org_id())';
    final guardTenantSql =
        'CREATE POLICY axg_guard_tenant ON $target AS RESTRICTIVE FOR ALL '
        'TO $guard USING ($guardOrgExpr) WITH CHECK ($guardOrgExpr)';
    final guardScopeSql =
        'CREATE POLICY axg_guard_scope ON $target AS PERMISSIVE FOR ALL '
        'TO $guard USING ((SELECT axioma.current_org_id()) IS NOT NULL) '
        'WITH CHECK ($guardOrgExpr)';
    result.addAll([
      'DROP POLICY IF EXISTS axg_guard_tenant ON $target',
      'DROP POLICY IF EXISTS axg_guard_scope ON $target',
      guardTenantSql,
      guardScopeSql,
    ]);
  }
  return result;
}

/// Renders paired `axioma_app` + `axioma_ledger_guard` FORCE RLS policies for
/// one tenant table with direction InitPlan, symmetric sensitivity, and sandbox
/// write barrier predicates.
List<String> renderPairedTableRls({
  required String table,
  String schema = 'public',
  String appRole = defaultAppRole,
  String guardRole = defaultGuardRole,
  String orgColumn = 'org_id',
  String? directionColumn,
  String? sensitiveColumn,
  bool wormAppendOnly = false,
  bool allowDelete = false,
  bool allowInSandbox = false,
}) {
  final orgCol = rlsIdentifier(orgColumn);
  final dirPred = directionColumn == null
      ? 'TRUE'
      : directionScopePredicate(directionColumn);
  final sensPred = sensitiveColumn == null
      ? 'TRUE'
      : sensitiveScopePredicate(sensitiveColumn);
  final sandboxOk = sandboxWritePredicate(allowInSandbox: allowInSandbox);

  final selectUsing =
      '(SELECT axioma.current_actor_id()) IS NOT NULL '
      'AND $dirPred AND $sensPred';
  final insertCheck =
      '(SELECT axioma.current_actor_id()) IS NOT NULL '
      'AND $sandboxOk AND $dirPred AND $sensPred';
  final updateUsing = wormAppendOnly
      ? 'FALSE'
      : '(SELECT axioma.current_actor_id()) IS NOT NULL '
            'AND $sandboxOk AND $dirPred AND $sensPred';
  final updateCheck = wormAppendOnly
      ? 'FALSE'
      : '$orgCol = (SELECT axioma.current_org_id()) '
            'AND $sandboxOk AND $dirPred AND $sensPred';
  final deleteUsing = wormAppendOnly || !allowDelete ? 'FALSE' : updateUsing;

  return renderRls(
    table: table,
    schema: schema,
    role: appRole,
    orgColumn: orgColumn,
    tenantUsing: '$orgCol = (SELECT axioma.current_org_id())',
    scopes: {
      'SELECT': selectUsing,
      'INSERT': insertCheck,
      'UPDATE': updateUsing,
      'DELETE': deleteUsing,
    },
    scopeChecks: {
      'UPDATE': updateCheck,
    },
    guardRole: guardRole,
  );
}

String _roleCreateSql(String quotedRole) =>
    r'DO $$ BEGIN '
    'CREATE ROLE $quotedRole NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE '
    'NOREPLICATION NOBYPASSRLS; '
    r'EXCEPTION WHEN duplicate_object OR unique_violation THEN NULL; END $$';

String _gucTextFn(String fnName, String guc) =>
    'CREATE OR REPLACE FUNCTION axioma.$fnName() '
    r'RETURNS TEXT LANGUAGE sql STABLE PARALLEL SAFE AS $$ '
    "SELECT NULLIF(current_setting('$guc', true), '') COLLATE \"C\"; "
    r'$$';

String _gucBoolFn(String fnName, String guc) =>
    'CREATE OR REPLACE FUNCTION axioma.$fnName() '
    r'RETURNS BOOLEAN LANGUAGE sql STABLE PARALLEL SAFE AS $$ '
    "SELECT COALESCE(NULLIF(btrim(current_setting('$guc', true)), ''), "
    r"'false') = 'true'; $$";

String _aliasFn(String pubName, String sig, String retType, String call) =>
    'CREATE OR REPLACE FUNCTION public.$pubName($sig) '
    'RETURNS $retType LANGUAGE sql STABLE PARALLEL SAFE AS '
    '\$\$ SELECT axioma.$call; \$\$';

/// Emits idempotent PostgreSQL statements defining the `axioma` schema,
/// `axioma_ledger_guard` role, 8-GUC InitPlan readers, `IMMUTABLE STRICT` ISO
/// date helpers, `public.app_*` aliases, and `axioma.install_paired_force_rls`.
List<String> renderPairedForceRlsHelpers({
  String appRole = defaultAppRole,
  String guardRole = defaultGuardRole,
}) {
  final app = rlsIdentifier(appRole);
  final guard = rlsIdentifier(guardRole);

  const visibleDirsFn =
      'CREATE OR REPLACE FUNCTION axioma.visible_direction_ids() '
      r'RETURNS TEXT[] LANGUAGE sql STABLE PARALLEL SAFE AS $$ '
      'SELECT COALESCE(ARRAY(SELECT btrim(tok) COLLATE "C" '
      'FROM unnest(string_to_array( '
      "COALESCE(current_setting('axioma.visible_direction_ids', true), ''), "
      "',')) AS tok "
      r"WHERE btrim(tok) <> ''), ARRAY[]::TEXT[]); $$";

  const scopeAllDirsFn =
      'CREATE OR REPLACE FUNCTION axioma.scope_all_directions() '
      r'RETURNS BOOLEAN LANGUAGE sql STABLE PARALLEL SAFE AS $$ '
      "SELECT ('*' COLLATE \"C\") = ANY(axioma.visible_direction_ids()); "
      r'$$';

  const dirAllowedFn =
      'CREATE OR REPLACE FUNCTION axioma.direction_allowed( '
      'p_direction_id TEXT) '
      r'RETURNS BOOLEAN LANGUAGE sql STABLE PARALLEL SAFE AS $$ '
      'SELECT CASE '
      'WHEN p_direction_id IS NULL THEN TRUE '
      'WHEN axioma.scope_all_directions() THEN TRUE '
      'ELSE (p_direction_id COLLATE "C") = ANY(axioma.visible_direction_ids()) '
      r'END; $$';

  const placementEpochFn =
      'CREATE OR REPLACE FUNCTION axioma.current_placement_epoch() '
      r'RETURNS BIGINT LANGUAGE sql STABLE PARALLEL SAFE AS $$ '
      'SELECT CASE '
      "WHEN COALESCE(NULLIF(btrim(current_setting('axioma.placement_epoch', "
      r"true)), ''), '0') ~ '^[0-9]{1,18}$' "
      "THEN COALESCE(NULLIF(btrim(current_setting('axioma.placement_epoch', "
      "true)), ''), '0')::BIGINT "
      r'ELSE 0::BIGINT END; $$';

  const isValidIsoDateFn =
      'CREATE OR REPLACE FUNCTION axioma.is_valid_iso_date(p_val TEXT) '
      r'RETURNS BOOLEAN LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$ '
      'SELECT CASE '
      r"WHEN p_val !~ '^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$' "
      'THEN FALSE '
      'ELSE (WITH parts AS ( '
      'SELECT substring(p_val, 1, 4)::INTEGER AS y, '
      'substring(p_val, 6, 2)::INTEGER AS m, '
      'substring(p_val, 9, 2)::INTEGER AS d) '
      'SELECT CASE '
      'WHEN y < 1900 OR y > 2999 THEN FALSE '
      'WHEN m IN (4, 6, 9, 11) AND d > 30 THEN FALSE '
      'WHEN m = 2 AND d > CASE '
      'WHEN (y % 4 = 0 AND y % 100 <> 0) OR (y % 400 = 0) THEN 29 '
      'ELSE 28 END THEN FALSE '
      r'ELSE TRUE END FROM parts) END; $$';

  const parseIsoDateFn =
      'CREATE OR REPLACE FUNCTION axioma.parse_iso_date(p_val TEXT) '
      r'RETURNS DATE LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$ '
      'SELECT make_date( '
      'substring(p_val, 1, 4)::INTEGER, '
      'substring(p_val, 6, 2)::INTEGER, '
      r'substring(p_val, 9, 2)::INTEGER); $$';

  final installProc =
      '''
CREATE OR REPLACE PROCEDURE axioma.install_paired_force_rls(
  p_schema_name TEXT,
  p_table_name TEXT,
  p_org_column TEXT DEFAULT 'org_id',
  p_direction_column TEXT DEFAULT NULL,
  p_sensitive_column TEXT DEFAULT NULL,
  p_worm_append_only BOOLEAN DEFAULT FALSE,
  p_allow_delete BOOLEAN DEFAULT FALSE,
  p_allow_in_sandbox BOOLEAN DEFAULT FALSE
)
LANGUAGE plpgsql
AS \$\$
DECLARE
  v_fqn TEXT := format('%I.%I', p_schema_name, p_table_name);
  v_org_col TEXT := format('%I', p_org_column);
  v_dir_predicate TEXT := 'TRUE';
  v_sens_predicate TEXT := 'TRUE';
  v_sandbox_write_ok TEXT := 'NOT (SELECT axioma.is_sandbox())';
  v_select_using TEXT;
  v_insert_check TEXT;
  v_update_using TEXT;
  v_update_check TEXT;
  v_delete_using TEXT;
BEGIN
  IF p_direction_column IS NOT NULL THEN
    v_dir_predicate := format(
      '(%I IS NULL OR (SELECT axioma.scope_all_directions()) OR %I = ANY ((SELECT axioma.visible_direction_ids())::TEXT[]))',
      p_direction_column, p_direction_column
    );
  END IF;
  IF p_sensitive_column IS NOT NULL THEN
    v_sens_predicate := format(
      '(NOT %I OR (SELECT axioma.can_read_sensitive()))',
      p_sensitive_column
    );
  END IF;
  IF p_allow_in_sandbox THEN
    v_sandbox_write_ok := 'TRUE';
  END IF;
  EXECUTE format('REVOKE ALL ON TABLE %s FROM PUBLIC, $app, $guard', v_fqn);
  IF p_worm_append_only THEN
    EXECUTE format('GRANT SELECT, INSERT ON TABLE %s TO $app', v_fqn);
    EXECUTE format('GRANT SELECT ON TABLE %s TO $guard', v_fqn);
  ELSE
    EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE %s TO $app', v_fqn);
    EXECUTE format('GRANT SELECT, INSERT, UPDATE ON TABLE %s TO $guard', v_fqn);
  END IF;
  EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY', v_fqn);
  EXECUTE format('ALTER TABLE %s FORCE ROW LEVEL SECURITY', v_fqn);
  EXECUTE format('DROP POLICY IF EXISTS bootstrap_scope_all ON %s', v_fqn);
  EXECUTE format('DROP POLICY IF EXISTS tenant_scope ON %s', v_fqn);
  EXECUTE format('DROP POLICY IF EXISTS axg_tenant ON %s', v_fqn);
  EXECUTE format('DROP POLICY IF EXISTS axg_scope_select ON %s', v_fqn);
  EXECUTE format('DROP POLICY IF EXISTS axg_scope_insert ON %s', v_fqn);
  EXECUTE format('DROP POLICY IF EXISTS axg_scope_update ON %s', v_fqn);
  EXECUTE format('DROP POLICY IF EXISTS axg_scope_delete ON %s', v_fqn);
  EXECUTE format('DROP POLICY IF EXISTS axg_guard_tenant ON %s', v_fqn);
  EXECUTE format('DROP POLICY IF EXISTS axg_guard_scope ON %s', v_fqn);
  EXECUTE format(
    'CREATE POLICY axg_tenant ON %s AS RESTRICTIVE FOR ALL TO $app '
    'USING (%s = (SELECT axioma.current_org_id())) '
    'WITH CHECK (%s = (SELECT axioma.current_org_id()))',
    v_fqn, v_org_col, v_org_col
  );
  v_select_using := format(
    '(SELECT axioma.current_actor_id()) IS NOT NULL AND %s AND %s',
    v_dir_predicate, v_sens_predicate
  );
  v_insert_check := format(
    '(SELECT axioma.current_actor_id()) IS NOT NULL AND %s AND %s AND %s',
    v_sandbox_write_ok, v_dir_predicate, v_sens_predicate
  );
  IF p_worm_append_only THEN
    v_update_using := 'FALSE';
    v_update_check := 'FALSE';
    v_delete_using := 'FALSE';
  ELSE
    v_update_using := format(
      '(SELECT axioma.current_actor_id()) IS NOT NULL AND %s AND %s AND %s',
      v_sandbox_write_ok, v_dir_predicate, v_sens_predicate
    );
    v_update_check := format(
      '%s = (SELECT axioma.current_org_id()) AND %s AND %s AND %s',
      v_org_col, v_sandbox_write_ok, v_dir_predicate, v_sens_predicate
    );
    IF p_allow_delete THEN
      v_delete_using := v_update_using;
    ELSE
      v_delete_using := 'FALSE';
    END IF;
  END IF;
  EXECUTE format('CREATE POLICY axg_scope_select ON %s AS PERMISSIVE FOR SELECT TO $app USING (%s)', v_fqn, v_select_using);
  EXECUTE format('CREATE POLICY axg_scope_insert ON %s AS PERMISSIVE FOR INSERT TO $app WITH CHECK (%s)', v_fqn, v_insert_check);
  EXECUTE format('CREATE POLICY axg_scope_update ON %s AS PERMISSIVE FOR UPDATE TO $app USING (%s) WITH CHECK (%s)', v_fqn, v_update_using, v_update_check);
  EXECUTE format('CREATE POLICY axg_scope_delete ON %s AS PERMISSIVE FOR DELETE TO $app USING (%s)', v_fqn, v_delete_using);
  EXECUTE format(
    'CREATE POLICY axg_guard_tenant ON %s AS RESTRICTIVE FOR ALL TO $guard '
    'USING (%s = (SELECT axioma.current_org_id())) '
    'WITH CHECK (%s = (SELECT axioma.current_org_id()))',
    v_fqn, v_org_col, v_org_col
  );
  EXECUTE format(
    'CREATE POLICY axg_guard_scope ON %s AS PERMISSIVE FOR ALL TO $guard '
    'USING ((SELECT axioma.current_org_id()) IS NOT NULL) '
    'WITH CHECK (%s = (SELECT axioma.current_org_id()))',
    v_fqn, v_org_col
  );
END;
\$\$'''
          .trim();

  return [
    'CREATE SCHEMA IF NOT EXISTS axioma',
    _roleCreateSql(app),
    _roleCreateSql(guard),
    'GRANT USAGE ON SCHEMA axioma TO PUBLIC',
    'GRANT USAGE ON SCHEMA axioma TO $app, $guard',
    _gucTextFn('current_tenant_id', 'axioma.tenant_id'),
    _gucTextFn('current_org_id', 'axioma.org_id'),
    _gucTextFn('current_actor_id', 'axioma.actor_id'),
    _gucTextFn('current_active_persona', 'axioma.active_persona'),
    visibleDirsFn,
    scopeAllDirsFn,
    dirAllowedFn,
    _gucBoolFn('can_read_sensitive', 'axioma.read_sensitive'),
    _gucBoolFn('is_sandbox', 'axioma.sandbox'),
    placementEpochFn,
    isValidIsoDateFn,
    parseIsoDateFn,
    _aliasFn('app_tenant_id', '', 'TEXT', 'current_tenant_id()'),
    _aliasFn('app_org_id', '', 'TEXT', 'current_org_id()'),
    _aliasFn('app_actor_id', '', 'TEXT', 'current_actor_id()'),
    _aliasFn('app_active_persona', '', 'TEXT', 'current_active_persona()'),
    _aliasFn(
      'app_direction_allowed',
      'p_direction_id TEXT',
      'BOOLEAN',
      'direction_allowed(p_direction_id)',
    ),
    _aliasFn('app_can_read_sensitive', '', 'BOOLEAN', 'can_read_sensitive()'),
    _aliasFn('app_is_sandbox', '', 'BOOLEAN', 'is_sandbox()'),
    _aliasFn('app_placement_epoch', '', 'BIGINT', 'current_placement_epoch()'),
    installProc,
  ];
}
