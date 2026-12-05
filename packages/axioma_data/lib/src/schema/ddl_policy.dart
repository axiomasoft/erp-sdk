import 'package:axioma_data/src/schema/schema_module.dart';
import 'package:axioma_data/src/temporal/temporal_columns.dart'
    show temporalColumns;

/// Fail-closed schema and namespace policy applied before opening any database.
final class DdlPolicy {
  /// Creates the fail-closed declarative DDL policy.
  const DdlPolicy();

  /// Rejects unsafe SQL identifiers before any interpolation.
  void identifier(String value) {
    if (value.length > 63 || !RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(value)) {
      throw ArgumentError.value(value, 'identifier', 'Unsafe SQL identifier');
    }
  }

  String _quote(String id) {
    identifier(id);
    return '"$id"';
  }

  /// Checks namespace ownership, primitives, keys and reference shape.
  void validateTable(SchemaTable table, Set<String> prefixes) {
    identifier(table.name);
    if (table.financePolicy != null &&
        (!table.tenant ||
            table.name !=
                switch (table.financePolicy!) {
                  FinanceTablePolicy.entry => 'fin_journal_entry',
                  FinanceTablePolicy.line => 'fin_journal_line',
                  FinanceTablePolicy.group => 'fin_posting_group',
                  FinanceTablePolicy.period => 'fin_period_close',
                })) {
      throw StateError('Invalid finance enforcement target');
    }
    final financePolicy = const {
      'fin_journal_entry': FinanceTablePolicy.entry,
      'fin_journal_line': FinanceTablePolicy.line,
      'fin_posting_group': FinanceTablePolicy.group,
      'fin_period_close': FinanceTablePolicy.period,
    }[table.name];
    if (financePolicy != null && financePolicy != table.financePolicy) {
      throw StateError('Financial append policy is required');
    }
    if (financePolicy != null) {
      final required = switch (financePolicy) {
        FinanceTablePolicy.entry => {
          'sequence': StorageType.int64,
          'group_count': StorageType.int64,
          'classification_version': StorageType.int64,
          'functional_currency': StorageType.text,
        },
        FinanceTablePolicy.line => {
          'side': StorageType.text,
          'amount_minor': StorageType.int64,
          'base_amount_minor': StorageType.int64,
          'entry_id': StorageType.text,
        },
        FinanceTablePolicy.group => {
          'entry_id': StorageType.text,
          'sequence': StorageType.int64,
          'effective_date': StorageType.text,
          'payload': StorageType.text,
        },
        FinanceTablePolicy.period => {
          'kind': StorageType.text,
          'period_end': StorageType.text,
        },
      };
      for (final field in required.entries) {
        if (!table.columns.any(
          (c) => c.name == field.key && c.type == field.value && !c.nullable,
        )) {
          throw StateError('Invalid financial enforcement field ${field.key}');
        }
      }
    }
    if (financePolicy == FinanceTablePolicy.line) {
      const forbiddenLineColumns = {
        'pr_amount_minor',
        'vr_amount_minor',
        'summa_pr',
        'summa_vr',
      };
      for (final col in table.columns) {
        if (forbiddenLineColumns.contains(col.name)) {
          throw StateError(
            'Forbidden PBU18 physical difference column on fin_journal_line: '
            '${col.name}',
          );
        }
      }
    }
    if (!prefixes.any(table.name.startsWith)) {
      throw StateError('Foreign table ${table.name}');
    }
    final names = <String>{};
    for (final column in table.columns) {
      identifier(column.name);
      if (!names.add(column.name)) throw StateError('Duplicate column');
      if (column.isUlid && column.type != StorageType.text) {
        throw StateError('ULID constraint requires text column ${column.name}');
      }
      final value = column.defaultValue;
      if (value != null &&
          !switch (column.type) {
            StorageType.text => value is String,
            StorageType.int64 => value is int,
            StorageType.boolean => value is bool,
            StorageType.blob => false,
          }) {
        throw StateError('Invalid column default');
      }
    }
    if (table.primaryKey.isEmpty || !names.containsAll(table.primaryKey)) {
      throw StateError('Missing primary key');
    }
    if (table.tenant &&
        !table.columns.any(
          (c) =>
              c.name == 'org_id' && c.type == StorageType.text && !c.nullable,
        )) {
      throw StateError('Tenant table requires non-null org_id');
    }
    if (table.tenant &&
        !table.references.any(
          (r) =>
              r.table == 'core_organization' &&
              r.columns.length == 1 &&
              r.columns.single == 'org_id' &&
              r.targetColumns.length == 1 &&
              r.targetColumns.single == 'id',
        )) {
      throw StateError('Tenant table requires organization foreign key');
    }
    if (table.temporalKey.isNotEmpty) {
      if (table.temporalKey.toSet().length != table.temporalKey.length ||
          !names.containsAll(table.temporalKey) ||
          (table.tenant && table.temporalKey.first != 'org_id') ||
          table.primaryKey.length != 1 ||
          table.primaryKey.single != 'id') {
        throw StateError('Invalid temporal key');
      }
      for (final expected in temporalColumns) {
        final actual = table.columns.where((c) => c.name == expected.name);
        if (actual.length != 1 ||
            actual.single.type != expected.type ||
            actual.single.nullable != expected.nullable ||
            actual.single.defaultValue != null) {
          throw StateError('Invalid temporal column ${expected.name}');
        }
      }
      for (final key in table.temporalKey) {
        final c = table.columns.firstWhere((c) => c.name == key);
        if (c.nullable ||
            ![StorageType.text, StorageType.int64].contains(c.type) ||
            temporalColumns.any((c) => c.name == key)) {
          throw StateError('Invalid temporal business key');
        }
      }
      for (final suffix in [
        '_key_valid',
        '_current',
        '_no_overlap',
        '_temporal_fk',
      ]) {
        identifier('${table.name}$suffix');
      }
      identifier('trg_${table.name}_no_overlap');
      identifier('trg_${table.name}_supersede_only');
      if (names.contains('validity')) {
        throw StateError('Reserved temporal column');
      }
    }
    for (final index in table.extIndexes) {
      if (index.entity != table.name ||
          !names.contains('ext') ||
          names.contains(index.columnName)) {
        throw StateError('Invalid extension index');
      }
      identifier(index.indexName);
    }
    for (final index in table.indexes) {
      identifier(index.name);
      if (index.columns.isEmpty || !names.containsAll(index.columns)) {
        throw StateError('Invalid index');
      }
      if (index.whereIsNull != null && index.whereClause != null) {
        throw StateError(
          'Index cannot declare both whereIsNull and whereClause',
        );
      }
      if (index.whereIsNull case final whereCol?) {
        identifier(whereCol);
        if (!names.contains(whereCol)) {
          throw StateError('Invalid index filter column $whereCol');
        }
      }
      if (index.whereClause case final predicate?) {
        _validateIndexPredicate(predicate);
      }
    }
    for (final ref in table.references) {
      identifier(ref.table);
      ref.targetColumns.forEach(identifier);
      if (ref.columns.isEmpty ||
          ref.columns.length != ref.targetColumns.length ||
          !names.containsAll(ref.columns)) {
        throw StateError('Invalid foreign key');
      }
    }
    if (table.exclusiveReferences.isNotEmpty &&
        (table.exclusiveReferences.length != 2 ||
            !names.containsAll(table.exclusiveReferences))) {
      throw StateError('Invalid exclusive references');
    }
  }

  /// Renders sentinel-free bitemporal table constraints shared by PG & SQLite.
  List<String> temporalConstraints(
    SchemaTable table, {
    required bool postgres,
  }) {
    if (table.temporalKey.isEmpty) return const [];
    final org = table.name == 'ext_field_def'
        ? '"scope_key", '
        : table.tenant
        ? '"org_id", '
        : '';
    final validFromCol = table.columns.firstWhere(
      (c) => c.name == 'valid_from',
    );
    final isTextDate = validFromCol.type == StorageType.text;
    final fkConstraint =
        'CONSTRAINT ${_quote('${table.name}_temporal_fk')} '
        'FOREIGN KEY ($org"superseded_by_id") REFERENCES '
        '${_quote(table.name)} ($org"id") DEFERRABLE INITIALLY DEFERRED';
    final sentinelCheck = isTextDate
        ? "CHECK (valid_from <> '9999-12-31' "
              "AND (valid_to IS NULL OR valid_to <> '9999-12-31'))"
        : 'CHECK (valid_from < 9223372036854775807 '
              'AND (valid_to IS NULL OR valid_to < 9223372036854775807))';
    const sqliteValidFromCheck =
        'CHECK (length(valid_from) = 10 '
        "AND valid_from >= '1900-01-01' "
        "AND valid_from <= '2999-12-31' "
        "AND date(valid_from, '+0 days') IS valid_from)";
    const sqliteValidToCheck =
        'CHECK (valid_to IS NULL OR '
        '(length(valid_to) = 10 '
        "AND valid_to >= '1900-01-01' "
        "AND valid_to <= '2999-12-31' "
        "AND date(valid_to, '+0 days') IS valid_to))";
    return [
      fkConstraint,
      'CHECK (valid_to IS NULL OR valid_from < valid_to)',
      'CHECK ((superseded_by_id IS NULL) = (superseded_at IS NULL))',
      sentinelCheck,
      if (isTextDate && !postgres) sqliteValidFromCheck,
      if (isTextDate && !postgres) sqliteValidToCheck,
    ];
  }

  /// Renders idempotent PostgreSQL `IMMUTABLE STRICT` ISO date helpers and
  /// `axioma.fn_enforce_temporal_supersede_only()`.
  List<String> postgresTemporalHelperStatements() {
    const isValidDateSql =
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
    const parseDateSql =
        'CREATE OR REPLACE FUNCTION axioma.parse_iso_date(p_val TEXT) '
        r'RETURNS DATE LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$ '
        'SELECT make_date( '
        'substring(p_val, 1, 4)::INTEGER, '
        'substring(p_val, 6, 2)::INTEGER, '
        r'substring(p_val, 9, 2)::INTEGER); $$';
    const supersedeFnSql =
        'CREATE OR REPLACE FUNCTION '
        'axioma.fn_enforce_temporal_supersede_only() '
        r'RETURNS TRIGGER LANGUAGE plpgsql AS $$ '
        'DECLARE '
        "v_old JSONB := (to_jsonb(OLD) - 'superseded_by_id') "
        "- 'superseded_at'; "
        "v_new JSONB := (to_jsonb(NEW) - 'superseded_by_id') "
        "- 'superseded_at'; "
        'BEGIN '
        'IF OLD.superseded_by_id IS NOT NULL '
        'OR NEW.superseded_by_id IS NULL '
        'OR NEW.superseded_at IS NULL '
        'OR v_old <> v_new THEN '
        "RAISE EXCEPTION 'ERR_TEMPORAL_UPDATE_FORBIDDEN: "
        'only superseded_by_id + superseded_at (NULL -> value) may change '
        "on %.%', TG_TABLE_SCHEMA, TG_TABLE_NAME USING ERRCODE = '55000'; "
        'END IF; '
        'RETURN NEW; '
        r'END; $$';
    return const [
      'CREATE SCHEMA IF NOT EXISTS axioma',
      'GRANT USAGE ON SCHEMA axioma TO PUBLIC',
      isValidDateSql,
      parseDateSql,
      supersedeFnSql,
    ];
  }

  /// Renders the sentinel-free PostgreSQL GiST exclusion constraint DDL for a
  /// bitemporal [table].
  String postgresTemporalExcludeSql(SchemaTable table) {
    final name = _quote(table.name);
    final equality = table.temporalKey
        .map((key) => '${_quote(key)} WITH =')
        .join(', ');
    final validFromCol = table.columns.firstWhere(
      (c) => c.name == 'valid_from',
    );
    final rangeExpr = validFromCol.type == StorageType.text
        ? 'daterange(axioma.parse_iso_date("valid_from"), '
              'axioma.parse_iso_date("valid_to"), \'[)\')'
        : 'int8range("valid_from", "valid_to", \'[)\')';
    return 'ALTER TABLE $name ADD CONSTRAINT '
        '${_quote('${table.name}_no_overlap')} EXCLUDE USING gist '
        '($equality, $rangeExpr WITH &&) '
        'WHERE (superseded_by_id IS NULL) DEFERRABLE INITIALLY IMMEDIATE';
  }

  /// Renders the PostgreSQL `BEFORE UPDATE` supersede-only trigger DDL.
  String postgresTemporalSupersedeTriggerSql(SchemaTable table) =>
      'CREATE TRIGGER ${_quote('trg_${table.name}_supersede_only')} '
      'BEFORE UPDATE ON ${_quote(table.name)} '
      'FOR EACH ROW EXECUTE FUNCTION '
      'axioma.fn_enforce_temporal_supersede_only()';

  /// Renders the SQLite sentinel-free half-open non-overlap trigger DDL.
  String sqliteTemporalNoOverlapTriggerSql(SchemaTable table) {
    final name = _quote(table.name);
    final keyMatches = table.temporalKey
        .map((k) => 'existing.${_quote(k)} = NEW.${_quote(k)}')
        .join(' AND ');
    return 'CREATE TRIGGER IF NOT EXISTS '
        '${_quote('trg_${table.name}_no_overlap')} '
        'BEFORE INSERT ON $name '
        'FOR EACH ROW '
        'WHEN NEW."superseded_by_id" IS NULL '
        'BEGIN '
        'SELECT CASE WHEN EXISTS ( '
        'SELECT 1 FROM $name existing '
        'WHERE $keyMatches '
        'AND existing."superseded_by_id" IS NULL '
        'AND (existing."valid_to" IS NULL '
        'OR NEW."valid_from" < existing."valid_to") '
        'AND (NEW."valid_to" IS NULL '
        'OR existing."valid_from" < NEW."valid_to") '
        ") THEN RAISE(ABORT, 'ERR_TEMPORAL_OVERLAP: 23P01') END; "
        'END';
  }

  /// Renders the SQLite full-column null-safe `IS NOT` supersede-only trigger.
  String sqliteTemporalSupersedeOnlyTriggerSql(SchemaTable table) {
    final name = _quote(table.name);
    final conditions = <String>[
      'OLD."superseded_by_id" IS NOT NULL',
      'NEW."superseded_by_id" IS NULL',
      'NEW."superseded_at" IS NULL',
      for (final col in table.columns)
        if (col.name != 'superseded_by_id' && col.name != 'superseded_at')
          'NEW.${_quote(col.name)} IS NOT OLD.${_quote(col.name)}',
    ];
    return 'CREATE TRIGGER IF NOT EXISTS '
        '${_quote('trg_${table.name}_supersede_only')} '
        'BEFORE UPDATE ON $name '
        'FOR EACH ROW '
        'WHEN ${conditions.join(' OR ')} '
        "BEGIN SELECT RAISE(ABORT, 'ERR_TEMPORAL_UPDATE_FORBIDDEN'); END";
  }

  /// Validates the complete composed catalog before opening storage.
  void validateComposition(Iterable<SchemaModule> modules) {
    final tables = <String, SchemaTable>{};

    final indexes = <String>{};
    for (final module in modules) {
      identifier(module.key);
      for (final prefix in module.prefixes) {
        identifier(prefix);
        if (prefix.startsWith('plg_') && prefix != 'plg_module_epoch') {
          throw StateError('Plugins use independent migrations');
        }
      }
      for (final table in module.tables) {
        validateTable(table, module.prefixes);
        if (tables.containsKey(table.name)) {
          throw StateError('Duplicate table ${table.name}');
        }
        tables[table.name] = table;
        for (final index in [
          ...table.indexes.map((i) => i.name),
          ...table.extIndexes.map((i) => i.indexName),
        ]) {
          if (!indexes.add(index)) {
            throw StateError('Duplicate index $index');
          }
        }
      }
    }
    for (final module in modules) {
      for (final seed in module.seeds) {
        if (tables[seed.table]?.temporalKey.isNotEmpty ?? false) {
          throw StateError('Temporal content must use supersede');
        }
      }
      for (final step in module.migrations) {
        for (final change in step.changes) {
          final target = switch (change) {
            CreateTable(:final table) => table.name,
            CreateExtIndex(:final index) => index.entity,
            UpgradeExtRegistry() => 'ext_field_def',
            UpgradeTaxReferences() => 'ref_jurisdiction',
            AddColumn(:final table) || CreateIndex(:final table) => table,
          };
          identifier(target);
          if (!module.prefixes.any(target.startsWith)) {
            throw StateError('Migration targets another module namespace');
          }
          switch (change) {
            case UpgradeTaxReferences():
              if (!UpgradeTaxReferences.tables.every(tables.containsKey) ||
                  tables['ref_jurisdiction']!.temporalKey.isEmpty) {
                throw StateError('Missing tax reference declarations');
              }
            case UpgradeExtRegistry():
              if (tables['ext_field_def']?.temporalKey.isEmpty ?? true) {
                throw StateError('Missing versioned registry declaration');
              }
            case CreateExtIndex(:final index):
              identifier(index.indexName);
              identifier(index.columnName);
              if (!(tables[index.entity]?.extIndexes.any(
                    (i) =>
                        i.indexName == index.indexName && i.type == index.type,
                  ) ??
                  false)) {
                throw StateError('Ext index missing from complete schema');
              }
            case CreateTable(:final table):
              validateTable(table, module.prefixes);
              validateReferences(table, tables);
            case AddColumn(:final column):
              identifier(column.name);
              if (column.isUlid && column.type != StorageType.text) {
                throw StateError(
                  'ULID constraint requires text column ${column.name}',
                );
              }
              final value = column.defaultValue;
              if (value != null &&
                  !switch (column.type) {
                    StorageType.text => value is String,
                    StorageType.int64 => value is int,
                    StorageType.boolean => value is bool,
                    StorageType.blob => false,
                  }) {
                throw StateError('Invalid column default');
              }
              if (target == 'fin_journal_line' &&
                  const {
                    'pr_amount_minor',
                    'vr_amount_minor',
                    'summa_pr',
                    'summa_vr',
                  }.contains(column.name)) {
                throw StateError(
                  'Forbidden PBU18 physical difference column on '
                  'fin_journal_line: ${column.name}',
                );
              }
            case CreateIndex(:final index):
              identifier(index.name);
              if (index.columns.isEmpty ||
                  !(tables[target]?.columns
                          .map((c) => c.name)
                          .toSet()
                          .containsAll(index.columns) ??
                      false)) {
                throw StateError('Invalid migration index');
              }
              if (index.whereIsNull != null && index.whereClause != null) {
                throw StateError(
                  'Migration index cannot declare both whereIsNull and '
                  'whereClause',
                );
              }
              if (index.whereIsNull case final whereCol?) {
                identifier(whereCol);
                if (!(tables[target]?.columns
                        .map((c) => c.name)
                        .toSet()
                        .contains(whereCol) ??
                    false)) {
                  throw StateError('Invalid migration index filter column');
                }
              }
              if (index.whereClause case final predicate?) {
                _validateIndexPredicate(predicate);
              }
          }
        }
      }
    }
    for (final table in tables.values) {
      validateReferences(table, tables);
    }
  }

  /// Applies the same tenant-reference rule to core and runtime plugin schemas.
  void validateReferences(SchemaTable table, Map<String, SchemaTable> tables) {
    for (final ref in table.references) {
      final target = tables[ref.table];
      if (target == null) {
        throw StateError('Missing referenced table ${ref.table}');
      }
      final sourceOrg = table.name == 'core_organization' ? 'id' : 'org_id';
      if (target.tenant &&
          ((!table.tenant && table.name != 'core_organization') ||
              !ref.columns.contains(sourceOrg) ||
              !ref.targetColumns.contains('org_id') ||
              ref.columns.indexOf(sourceOrg) !=
                  ref.targetColumns.indexOf('org_id'))) {
        throw StateError('Cross-org foreign key on ${table.name}');
      }
      if (!target.columns
          .map((c) => c.name)
          .toSet()
          .containsAll(ref.targetColumns)) {
        throw StateError('Missing reference columns');
      }
    }
  }

  /// Rejects core DDL and ambiguous or foreign plugin namespaces.
  void pluginChange(
    String pluginKey,
    SchemaChange change, {
    Iterable<String> knownPluginKeys = const [],
  }) {
    identifier(pluginKey);
    if (!RegExp(r'^plg_[a-z][a-z0-9_]*$').hasMatch(pluginKey)) {
      throw StateError('Invalid plugin namespace');
    }

    final table = switch (change) {
      CreateTable(:final table) => table.name,
      CreateExtIndex(:final index) => index.entity,
      UpgradeExtRegistry() => 'ext_field_def',
      UpgradeTaxReferences() => 'ref_jurisdiction',

      AddColumn(:final table) || CreateIndex(:final table) => table,
    };
    final owners =
        knownPluginKeys.where((key) => table.startsWith('${key}_')).toList()
          ..sort((a, b) => b.length.compareTo(a.length));
    if (owners.isNotEmpty && owners.first != pluginKey) {
      throw StateError('DDL targets another plugin owner');
    }
    if (!table.startsWith('${pluginKey}_')) {
      throw StateError('Runtime DDL on core forbidden');
    }
    switch (change) {
      case CreateExtIndex() || UpgradeExtRegistry() || UpgradeTaxReferences():
        throw StateError('Ext indexes belong to host deployments');
      case CreateTable(:final table):
        if (!table.tenant) {
          throw StateError('Plugin entity tables must be tenant scoped');
        }
        validateTable(table, {'${pluginKey}_'});
      case AddColumn(:final column):
        identifier(column.name);
      case CreateIndex(:final index):
        identifier(index.name);
        if (!index.name.startsWith('${pluginKey}_')) {
          throw StateError('Foreign index namespace');
        }
        index.columns.forEach(identifier);
        if (index.whereIsNull case final whereCol?) {
          identifier(whereCol);
        }
        if (index.whereClause case final predicate?) {
          _validateIndexPredicate(predicate);
        }
    }
  }

  static final RegExp _safeIndexPredicate = RegExp(
    r"^[a-zA-Z0-9_'\s=<>!(),.]+$",
  );
  static final RegExp _forbiddenPredicateTokens = RegExp(
    r'\b(select|insert|update|delete|drop|alter|create|attach|pragma|exec|union)\b',
    caseSensitive: false,
  );

  void _validateIndexPredicate(String predicate) {
    final trimmed = predicate.trim();
    if (trimmed.isEmpty ||
        trimmed.length > 256 ||
        trimmed.contains('--') ||
        trimmed.contains('/*') ||
        !_safeIndexPredicate.hasMatch(trimmed) ||
        _forbiddenPredicateTokens.hasMatch(trimmed)) {
      throw StateError('Unsafe index predicate');
    }
  }
}
