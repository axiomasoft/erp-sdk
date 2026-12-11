part of '../axioma_database.dart';

/// The only layer branching on SQL dialect or emitting raw SQL.
final class _DataDialect {
  _DataDialect(this.db);
  final StorageDatabase db;
  bool _deferReferences = false;

  static void configureSqlite(sqlite.Database raw) {
    raw
      ..execute('PRAGMA journal_mode = WAL')
      ..execute('PRAGMA busy_timeout = 5000')
      ..execute('PRAGMA foreign_keys = ON')
      ..execute('PRAGMA synchronous = NORMAL');
  }

  String quote(String id) {
    const DdlPolicy().identifier(id);
    return '"$id"';
  }

  String names(Iterable<String> columns) => columns.map(quote).join(', ');

  List<String> constraints(SchemaTable table) => [
    ..._constraints(table),
    ..._ReportingDdl(db).constraints(table),
    ..._TemporalDialect(db).constraints(table),
    ..._FinanceDialect(db).constraints(table),
  ];

  static final String _sqliteUlidGlob = '[0-7]${'[0-9A-HJKMNP-TV-Z]' * 25}';

  Iterable<String> _constraints(SchemaTable table) sync* {
    if (table.tenant) yield 'UNIQUE ("org_id", "id")';
    for (final column in table.columns) {
      if (column.isUlid) {
        final col = quote(column.name);
        final expr = db.executor.dialect == SqlDialect.postgres
            ? "$col ~ '^[0-7][0-9A-HJKMNP-TV-Z]{25}\$'"
            : "(length($col) = 26 AND $col GLOB '$_sqliteUlidGlob')";
        yield column.nullable
            ? 'CHECK ($col IS NULL OR $expr)'
            : 'CHECK ($expr)';
      }
    }
    if (table.name == 'ext_field_def' && table.temporalKey.isNotEmpty) {
      yield 'UNIQUE ("scope_key", "id")';
      yield "CHECK ((org_id IS NULL AND scope_key = 'global' "
          "AND owner <> 'user') "
          "OR (org_id IS NOT NULL AND scope_key = org_id AND owner = 'user'))";
    }
    if (!_deferReferences) {
      for (final (i, ref) in table.references.indexed) {
        final key = quote('${table.name}_fk_$i');
        final deferClause = ref.deferrableInitiallyDeferred
            ? ' DEFERRABLE INITIALLY DEFERRED'
            : '';
        yield 'CONSTRAINT $key FOREIGN KEY (${names(ref.columns)}) '
            'REFERENCES ${quote(ref.table)} (${names(ref.targetColumns)})'
            '$deferClause';
      }
    }
    if (table.exclusiveReferences.isNotEmpty) {
      final a = quote(table.exclusiveReferences[0]);
      final b = quote(table.exclusiveReferences[1]);
      yield 'CHECK (($a IS NOT NULL AND $b IS NULL) OR '
          '($a IS NULL AND $b IS NOT NULL))';
    }
  }

  Future<void> create(MigrationPlan plan) async {
    _deferReferences = db.executor.dialect == SqlDialect.postgres;
    try {
      await db.transaction(() async {
        for (final module in plan.modules) {
          for (final table in module.tables) {
            await Migrator(db).createTable(db._table(table.name));
            await _TemporalDialect(db).install(table);
            for (final i in table.extIndexes) {
              await _ExtDialect(db).createIndex(i);
            }
            for (final index in table.indexes) {
              await change(CreateIndex(table.name, index));
            }
          }
        }
        _deferReferences = false;
        await beforeOpen(db._catalog.values, manageSchema: true);
        for (final module in plan.modules) {
          for (final seed in module.seeds) {
            if (db._table(seed.table).definition.tenant) {
              await bindOrg(
                OrgId(Ulid.parse(seed.values['org_id']! as String)),
              );
            }
            await insert(db._table(seed.table), seed.values);
          }
        }
      });
    } finally {
      _deferReferences = false;
    }
  }

  Future<bool> _columnExists(String tableName, String columnName) async {
    const DdlPolicy().identifier(tableName);
    const DdlPolicy().identifier(columnName);
    if (db.executor.dialect == SqlDialect.postgres) {
      final rows = await db
          .customSelect(
            'SELECT 1 FROM information_schema.columns '
            'WHERE table_schema = current_schema() '
            r'AND table_name = $1 AND column_name = $2',
            variables: [
              Variable<String>(tableName),
              Variable<String>(columnName),
            ],
          )
          .get();
      return rows.isNotEmpty;
    }
    final rows = await db
        .customSelect('PRAGMA table_info(${quote(tableName)})')
        .get();
    return rows.any((r) => r.data['name'] == columnName);
  }

  Future<bool> _tableExists(String tableName) async {
    const DdlPolicy().identifier(tableName);
    final rows = db.executor.dialect == SqlDialect.postgres
        ? await db
              .customSelect(
                'SELECT 1 FROM information_schema.tables '
                r'WHERE table_schema = current_schema() AND table_name = $1',
                variables: [Variable<String>(tableName)],
              )
              .get()
        : await db
              .customSelect(
                "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
                variables: [Variable<String>(tableName)],
              )
              .get();
    return rows.isNotEmpty;
  }

  Future<void> _backfillFinEntryPostingPeriod() async {
    if (!await _columnExists('fin_journal_entry', 'occurred_on')) return;
    if (db.executor.dialect == SqlDialect.postgres) {
      await db.customStatement(r'''
DO $$
DECLARE
  v_has_trg boolean;
  v_force_rls boolean;
BEGIN
  SELECT EXISTS (
    SELECT 1 FROM pg_trigger
    WHERE tgrelid = 'public.fin_journal_entry'::regclass
      AND tgname = 'fin_immutable'
      AND NOT tgisinternal
  ) INTO v_has_trg;
  SELECT relforcerowsecurity
    INTO v_force_rls
    FROM pg_class
    WHERE oid = 'public.fin_journal_entry'::regclass;
  IF v_has_trg THEN
    ALTER TABLE public."fin_journal_entry" DISABLE TRIGGER fin_immutable;
  END IF;
  IF v_force_rls THEN
    ALTER TABLE public."fin_journal_entry" NO FORCE ROW LEVEL SECURITY;
  END IF;
  UPDATE public."fin_journal_entry"
    SET "posting_period" = substr("occurred_on", 1, 7)
    WHERE "posting_period" = '' AND length("occurred_on") >= 7;
  IF v_force_rls THEN
    ALTER TABLE public."fin_journal_entry" FORCE ROW LEVEL SECURITY;
  END IF;
  IF v_has_trg THEN
    ALTER TABLE public."fin_journal_entry" ENABLE TRIGGER fin_immutable;
  END IF;
END $$''');
    } else {
      await db.customStatement(
        'DROP TRIGGER IF EXISTS fin_journal_entry_immutable_update',
      );
      await db.customStatement(
        'UPDATE "fin_journal_entry" '
        'SET "posting_period" = substr("occurred_on", 1, 7) '
        "WHERE \"posting_period\" = '' AND length(\"occurred_on\") >= 7",
      );
    }
  }

  Future<void> _backfillFinEntrySeals() async {
    final hasBookCode = await _columnExists('fin_journal_entry', 'book_code');
    final bookExpr = hasBookCode ? '"book_code"' : "'RSBU'";
    if (db.executor.dialect == SqlDialect.postgres) {
      await db.customStatement('''
DO \$\$
DECLARE
  v_force_rls boolean;
BEGIN
  SELECT relforcerowsecurity
    INTO v_force_rls
    FROM pg_class
    WHERE oid = 'public.fin_journal_entry'::regclass;
  IF v_force_rls THEN
    ALTER TABLE public."fin_journal_entry" NO FORCE ROW LEVEL SECURITY;
  END IF;
  INSERT INTO public."fin_entry_seal"
    ("id", "created_at", "org_id", "entry_id", "book_code", "sealed_at")
  SELECT "id", "created_at", "org_id", "id", $bookExpr, "posted_at"
  FROM public."fin_journal_entry"
  ON CONFLICT ("org_id", "entry_id") DO NOTHING;
  IF v_force_rls THEN
    ALTER TABLE public."fin_journal_entry" FORCE ROW LEVEL SECURITY;
  END IF;
END \$\$''');
    } else {
      await db.customStatement(
        'INSERT OR IGNORE INTO "fin_entry_seal" '
        '("id", "created_at", "org_id", "entry_id", "book_code", "sealed_at") '
        'SELECT "id", "created_at", "org_id", "id", $bookExpr, "posted_at" '
        'FROM "fin_journal_entry"',
      );
    }
  }

  Future<List<SchemaChange>> _missingExtIdentityChanges(
    MigrationPlan plan,
    List<SchemaChange> planned,
  ) async {
    if (!db.manageSchema) return const [];
    final alreadyPlanned = <String>{
      for (final operation in planned)
        if (operation is CreateTable) operation.table.name,
    };
    final additions = <SchemaChange>[];
    for (final module in plan.modules) {
      if (module.key != 'ext') continue;
      for (final table in module.tables) {
        if ((table.name == 'ext_identity_link' ||
                table.name == 'ext_identity_alias') &&
            !alreadyPlanned.contains(table.name) &&
            !await _tableExists(table.name)) {
          additions.add(CreateTable(table));
        }
      }
    }
    return additions;
  }

  Future<void> upgrade(MigrationPlan plan, int from, int to) async {
    if (to <= from) throw StateError('Schema downgrade forbidden');

    final planned = plan.upgrades(from, to);
    final changes = [
      ...planned,
      ...await _missingExtIdentityChanges(plan, planned),
    ];
    if (changes.isEmpty) throw StateError('Missing upgrade from $from to $to');
    final sqliteRebuild =
        db.executor.dialect == SqlDialect.sqlite &&
        changes.any((c) => c is CreateExtIndex || c is UpgradeTaxReferences);
    if (sqliteRebuild) {
      // FK toggles precede the outer transaction; inside it they are no-ops.
      await db.customStatement('PRAGMA foreign_keys = OFF');
    }
    try {
      await db.transaction(() async {
        for (final operation in changes) {
          await change(operation);
        }
        if (changes.any((c) => c is UpgradeTaxReferences)) {
          await beforeOpen(db._catalog.values, manageSchema: true);
        }
        if (sqliteRebuild &&
            (await db.customSelect('PRAGMA foreign_key_check').get())
                .isNotEmpty) {
          throw StateError('Migration violates foreign keys');
        }
      });
    } finally {
      if (sqliteRebuild) {
        await db.customStatement('PRAGMA foreign_keys = ON');
        await db.customStatement('PRAGMA legacy_alter_table = OFF');
      }
    }
  }

  Future<void> change(SchemaChange operation) async {
    switch (operation) {
      case UpgradeTaxReferences():
        await _TaxContentDialect(db).upgradeReferences();
      case UpgradeExtRegistry():
        final existing = await db
            .customSelect('SELECT 1 FROM ext_field_def LIMIT 1')
            .get();
        if (existing.isNotEmpty) {
          throw StateError(
            'Legacy ext declarations need an explicit '
            'temporal data migration',
          );
        }
        await db.customStatement('DROP TABLE "ext_field_def"');
        final table = db._table('ext_field_def');
        await Migrator(db).createTable(table);
        await _TemporalDialect(db).install(table.definition);
        await _TemporalDialect(db).protect(table.definition, db.runtimeRole);
      case CreateExtIndex(:final index):
        await _ExtDialect(db).migrate(index);
      case CreateTable(:final table):
        if (await _tableExists(table.name)) return;
        final mapped = _SchemaTable(db, table);
        await Migrator(db).createTable(mapped);
        await _TemporalDialect(db).install(table);
        for (final i in table.extIndexes) {
          await _ExtDialect(db).createIndex(i);
        }
        for (final index in table.indexes) {
          await change(CreateIndex(table.name, index));
        }
        if (table.name == 'fin_entry_seal' &&
            await _tableExists('fin_journal_entry')) {
          await _backfillFinEntrySeals();
        }
        if (table.tenant && db.executor.dialect == SqlDialect.postgres) {
          await _tenantPolicy(table.name, schemaTable: table);
        }
        await _TemporalDialect(db).protect(table, db.runtimeRole);
      case AddColumn(:final table, :final column):

        /// Creates the fail-closed declarative DDL policy.
        const DdlPolicy().identifier(table);
        if (await _columnExists(table, column.name)) {
          if (table == 'fin_journal_entry' && column.name == 'posting_period') {
            await _backfillFinEntryPostingPeriod();
          }
          return;
        }
        final mapped = _SchemaTable(
          db,

          SchemaTable(
            name: table,
            columns: [column],
            primaryKey: [column.name],
          ),
        );
        await Migrator(db).addColumn(mapped, mapped.$columns.single);
        if (table == 'fin_journal_entry' && column.name == 'posting_period') {
          await _backfillFinEntryPostingPeriod();
        }
      case CreateIndex(:final table, :final index):
        final whereClause = index.whereIsNull != null
            ? ' WHERE ${quote(index.whereIsNull!)} IS NULL'
            : index.whereClause != null
            ? ' WHERE ${index.whereClause}'
            : '';
        await db.customStatement(
          'CREATE ${index.unique ? 'UNIQUE ' : ''}INDEX IF NOT EXISTS '
          '${quote(index.name)} ON ${quote(table)} (${names(index.columns)})'
          '$whereClause',
        );
    }
  }

  Future<void> beforeOpen(
    Iterable<_SchemaTable> tables, {
    required bool manageSchema,
    String? runtimeRole,
  }) async {
    if (db.executor.dialect == SqlDialect.sqlite) {
      await db.customStatement('PRAGMA foreign_keys = ON');
      await _auditProtection(tables);
      await _ReportingDdl(db).protect();
      await _FinanceDialect(db).protect(tables.map((t) => t.definition));
      return;
    }
    if (!manageSchema) {
      await _verifyDeployedSchema(tables);
      if (runtimeRole != null) {
        await db.customStatement('SET ROLE ${quote(runtimeRole)}');
      }
      return;
    }
    await db.transaction(() async {
      final hasFinEntryBook = tables.any(
        (t) =>
            t.actualTableName == 'fin_journal_entry' &&
            t.columnsByName.containsKey('book_code'),
      );
      if (hasFinEntryBook) {
        await db.customStatement(
          'CREATE UNIQUE INDEX IF NOT EXISTS '
          '"fin_journal_entry_org_id_book_uq" '
          'ON public."fin_journal_entry" ("org_id", "id", "book_code")',
        );
      }
      for (final table in tables) {
        final existingFks = await db
            .customSelect(
              'SELECT c.conname, t.relname AS target_table, '
              'array_to_string(ARRAY( '
              '  SELECT a.attname '
              '  FROM unnest(c.conkey) WITH ORDINALITY AS k(attnum, ord) '
              '  JOIN pg_attribute a '
              '    ON a.attrelid = c.conrelid AND a.attnum = k.attnum '
              '  ORDER BY k.ord '
              "), ',') AS src_cols, "
              'array_to_string(ARRAY( '
              '  SELECT a.attname '
              '  FROM unnest(c.confkey) WITH ORDINALITY AS k(attnum, ord) '
              '  JOIN pg_attribute a '
              '    ON a.attrelid = c.confrelid AND a.attnum = k.attnum '
              '  ORDER BY k.ord '
              "), ',') AS tgt_cols, "
              'c.condeferrable, c.condeferred '
              'FROM pg_constraint c '
              'JOIN pg_class t ON t.oid = c.confrelid '
              r'WHERE c.conrelid = $1::regclass AND c.contype = $2',
              variables: [
                Variable<String>(table.actualTableName),
                const Variable<String>('f'),
              ],
            )
            .get();
        final usedNames = <String>{
          for (final row in existingFks) row.read<String>('conname'),
        };
        var refIndex = 0;
        for (final reference in table.definition.references) {
          final expectedSrc = reference.columns.join(',');
          final expectedTgt = reference.targetColumns.join(',');
          final matched = existingFks.any(
            (row) =>
                row.read<String>('target_table') == reference.table &&
                row.read<String>('src_cols') == expectedSrc &&
                row.read<String>('tgt_cols') == expectedTgt &&
                (!reference.deferrableInitiallyDeferred ||
                    (row.read<bool>('condeferrable') &&
                        row.read<bool>('condeferred'))),
          );
          var suffix = refIndex++;
          if (!matched) {
            while (usedNames.contains('${table.actualTableName}_fk_$suffix')) {
              suffix++;
            }
            final constraint = '${table.actualTableName}_fk_$suffix';
            usedNames.add(constraint);
            final deferClause = reference.deferrableInitiallyDeferred
                ? ' DEFERRABLE INITIALLY DEFERRED'
                : '';
            await db.customStatement(
              'ALTER TABLE ${quote(table.actualTableName)} '
              'ADD CONSTRAINT ${quote(constraint)} '
              'FOREIGN KEY (${names(reference.columns)}) REFERENCES '
              '${quote(reference.table)} (${names(reference.targetColumns)})'
              '$deferClause',
            );
          }
        }
      }
      for (final table in tables.where((t) => t.definition.tenant)) {
        await _tenantPolicy(
          table.actualTableName,
          schemaTable: table.definition,
        );
      }
      for (final table in tables.where(
        (t) =>
            !t.definition.tenant &&
            t.actualTableName.startsWith('authz_') &&
            t.columnsByName.containsKey('org_id'),
      )) {
        await _BootstrapRls(db).mixed(table.actualTableName);
      }
      if (tables.any((t) => t.actualTableName == 'ext_field_def')) {
        await _fieldPolicy();
      }
      await _auditProtection(tables);
      await _ReportingDdl(db).protect();
      await _FinanceDialect(db).protect(tables.map((t) => t.definition));
      for (final table in tables) {
        await _TemporalDialect(db).install(table.definition);
        await _TemporalDialect(db).protect(table.definition, runtimeRole);
      }
    });
    if (runtimeRole != null) {
      await db.customStatement('SET ROLE ${quote(runtimeRole)}');
    }
  }

  Future<void> _verifyDeployedSchema(Iterable<_SchemaTable> tables) async {
    final version = await db.customSelect('SELECT version FROM __schema').get();
    if (version.length != 1 ||
        version.single.read<int>('version') != db.schemaVersion) {
      throw StateError(
        'Deploy the expected schema before opening application nodes',
      );
    }
    for (final table in tables) {
      await _TemporalDialect(db).verify(table.definition);
      await db
          .customSelect(
            'SELECT ${names(table.columnsByName.keys)} '
            'FROM ${quote(table.actualTableName)} LIMIT 0',
          )
          .get();
      if (table.definition.tenant ||
          (table.actualTableName.startsWith('authz_') &&
              table.columnsByName.containsKey('org_id'))) {
        final protection = await db
            .customSelect(
              'SELECT c.relrowsecurity AND c.relforcerowsecurity AND '
              'NOT p.polpermissive AS protected '
              'FROM pg_class c JOIN pg_policy p ON p.polrelid = c.oid '
              r'WHERE c.oid = $1::regclass '
              "AND p.polname IN ('tenant_scope', 'axg_tenant')",
              variables: [Variable<String>(table.actualTableName)],
            )
            .get();
        if (protection.length != 1 ||
            !protection.single.read<bool>('protected')) {
          throw StateError('Deployed tenant table lacks forced RLS');
        }
      }
    }
    for (final table in tables) {
      for (final index in table.definition.extIndexes) {
        final found = await db
            .customSelect(
              'SELECT 1 FROM pg_index '
              r'WHERE indexrelid = $1::regclass AND indisvalid',
              variables: [Variable<String>(index.indexName)],
            )
            .get();
        if (found.length != 1) {
          throw StateError('Deployed extension index is invalid');
        }
      }
      if (table.actualTableName == 'ext_field_def') {
        final policies = await db
            .customSelect(
              'SELECT 1 FROM pg_class c JOIN pg_policy p ON p.polrelid = c.oid '
              "WHERE c.oid = 'ext_field_def'::regclass AND c.relrowsecurity "
              "AND c.relforcerowsecurity AND p.polname = 'field_scope'",
            )
            .get();
        if (policies.length != 1) {
          throw StateError('Deployed registry lacks scope protection');
        }
      }
    }
    await _FinanceDialect(db).verify(tables.map((t) => t.definition));
    if (tables.any((t) => t.actualTableName == 'sys_audit_record')) {
      final triggers = await db
          .customSelect(
            'SELECT 1 FROM pg_trigger '
            "WHERE tgrelid = 'sys_audit_record'::regclass "
            "AND tgname = 'audit_immutable' AND tgenabled <> 'D'",
          )
          .get();
      if (triggers.length != 1) {
        throw StateError('Deployed audit table lacks append-only protection');
      }
    }
  }

  Future<void> _auditProtection(Iterable<_SchemaTable> tables) async {
    for (final table in tables.where(
      (t) => const {
        'sys_audit_record',
        'rpt_run',
        'regc_apply_log',
        'authz_read_audit',
        'authz_role_review',
      }.contains(t.actualTableName),
    )) {
      final name = table.actualTableName;
      if (db.executor.dialect == SqlDialect.sqlite) {
        for (final operation in ['UPDATE', 'DELETE']) {
          await db.customStatement(
            'CREATE TRIGGER IF NOT EXISTS '
            '${name}_no_${operation.toLowerCase()} '
            'BEFORE $operation ON ${quote(name)} BEGIN '
            "SELECT RAISE(ABORT, 'Audit records are append-only'); END",
          );
        }
      } else {
        await db.customStatement(
          'CREATE OR REPLACE FUNCTION axioma_audit_immutable() RETURNS trigger '
          "LANGUAGE plpgsql AS 'BEGIN RAISE EXCEPTION "
          "''Audit records are append-only''; END'",
        );
        await db.customStatement(
          'DROP TRIGGER IF EXISTS audit_immutable ON ${quote(name)}',
        );
        await db.customStatement(
          'CREATE TRIGGER audit_immutable BEFORE UPDATE OR DELETE ON '
          '${quote(name)} '
          'FOR EACH ROW EXECUTE FUNCTION axioma_audit_immutable()',
        );
      }
    }
  }

  Future<void> _tenantPolicy(String table, {SchemaTable? schemaTable}) =>
      _BootstrapRls(db).tenant(table, schemaTable: schemaTable);
  Future<void> _fieldPolicy() => _BootstrapRls(db).fields();

  Future<void> lockPlugin(String pluginKey) async {
    if (db.executor.dialect == SqlDialect.postgres) {
      await db
          .customSelect(
            r'SELECT pg_advisory_xact_lock(hashtextextended($1, 0))',
            variables: [Variable<String>(pluginKey)],
          )
          .get();
    }
  }

  Future<void> bindOrg(OrgId orgId) async {
    if (db.executor.dialect == SqlDialect.postgres) {
      await db
          .customSelect(
            r"SELECT set_config('axioma.org_id', $1, true)",
            variables: [Variable<String>(orgId.value.toString())],
          )
          .get();
    }
  }

  Future<void> bindUser(String user) async {
    if (db.executor.dialect == SqlDialect.postgres) {
      await db
          .customSelect(
            r"SELECT set_config('axioma.user_id', $1, true)",
            variables: [Variable<String>(user)],
          )
          .get();
    }
  }

  Future<void> insert(_SchemaTable table, Map<String, Object?> values) =>
      db.into(table).insert(_row(table, values)).then((_) {});

  Future<void> ping() async {
    await db.customSelect('SELECT 1').get();
  }

  Expression<Object> _variable(StorageType type, Object? value) =>
      switch (type) {
        StorageType.text => Variable<String>(value as String?),
        StorageType.int64 => Variable<int>(value as int?),
        StorageType.boolean => Variable<bool>(value as bool?),
        StorageType.blob => Variable<Uint8List>(value as Uint8List?),
      };

  RawValuesInsertable<Map<String, Object?>> _row(
    _SchemaTable table,
    Map<String, Object?> values,
  ) {
    if (!table.columnsByName.keys.toSet().containsAll(values.keys)) {
      throw ArgumentError('Unknown column');
    }
    return RawValuesInsertable({
      for (final entry in values.entries)
        entry.key: _variable(
          table.definition.columns.firstWhere((c) => c.name == entry.key).type,
          entry.value,
        ),
    });
  }
}
