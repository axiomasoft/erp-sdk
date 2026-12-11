part of '../axioma_database.dart';

/// Temporal serialization and database guard mapping, private to storage.
abstract interface class TemporalDialectHooks {
  /// Serializes the key before reading active versions.
  Future<void> acquireKeyLock(String tableName, List<String> keyParts);

  /// Maps only this temporal table’s exclusion constraint.
  TemporalWriteError? mapGuardError(Object dbError, String tableName);
}

final class _TemporalDialect implements TemporalDialectHooks {
  _TemporalDialect(this.db);
  final StorageDatabase db;
  static const _policy = DdlPolicy();
  List<String>? _lockedKeyParts;
  bool get _postgres => db.executor.dialect == SqlDialect.postgres;
  String _quote(String name) => db._dialectAdapter.quote(name);

  @override
  Future<void> acquireKeyLock(String tableName, List<String> keyParts) async {
    if (!_postgres) {
      // Mirror PG's DEFERRABLE INITIALLY IMMEDIATE -> DEFERRED while
      // DriftTemporalRepository inserts the replacement before marking the
      // superseded rows inside one SQLite savepoint; rollback restores the
      // trigger automatically.
      _lockedKeyParts = keyParts;
      await db.customStatement(
        'DROP TRIGGER IF EXISTS ${_quote('trg_${tableName}_no_overlap')}',
      );
      return;
    }
    await db
        .customSelect(
          r'SELECT pg_advisory_xact_lock($1::int4, $2::int4)',
          variables: [
            Variable<int>(fnv1a32(tableName)),
            Variable<int>(fnv1a32(keyParts.join('\x1f'))),
          ],
        )
        .get();
    await db.customStatement(
      'SET CONSTRAINTS ${_quote('${tableName}_no_overlap')} DEFERRED',
    );
  }

  Future<void> checkGuard(String tableName) async {
    if (_postgres) {
      await db.customStatement(
        'SET CONSTRAINTS ${_quote('${tableName}_no_overlap')} IMMEDIATE',
      );
      return;
    }
    final table = db._table(tableName).definition;
    if (table.temporalKey.isEmpty) return;
    final name = _quote(table.name);
    final keyParts = _lockedKeyParts;
    _lockedKeyParts = null;
    final keyMatches = table.temporalKey
        .map((k) => 'a.${_quote(k)} = b.${_quote(k)}')
        .join(' AND ');
    final keyFilters = <String>[];
    final vars = <Variable<Object>>[];
    if (keyParts != null && keyParts.length == table.temporalKey.length) {
      for (var i = 0; i < table.temporalKey.length; i++) {
        final colName = table.temporalKey[i];
        final col = table.columns.firstWhere((c) => c.name == colName);
        keyFilters.add('a.${_quote(colName)} = ?');
        vars.add(
          col.type == StorageType.int64
              ? Variable<int>(int.parse(keyParts[i]))
              : Variable<String>(keyParts[i]),
        );
      }
    }
    final filterSql = keyFilters.isEmpty
        ? ''
        : '${keyFilters.join(' AND ')} AND ';
    final overlaps = await db
        .customSelect(
          'SELECT 1 FROM $name a JOIN $name b '
          'ON $keyMatches AND a."id" < b."id" '
          'WHERE $filterSql'
          'a."superseded_by_id" IS NULL '
          'AND b."superseded_by_id" IS NULL '
          'AND (a."valid_to" IS NULL OR b."valid_from" < a."valid_to") '
          'AND (b."valid_to" IS NULL OR a."valid_from" < b."valid_to") '
          'LIMIT 1',
          variables: vars,
        )
        .get();
    await db.customStatement(_policy.sqliteTemporalNoOverlapTriggerSql(table));
    if (overlaps.isNotEmpty) {
      throw OverlapViolation(
        'Database rejected overlapping versions in $tableName',
      );
    }
  }

  @override
  TemporalWriteError? mapGuardError(Object dbError, String tableName) {
    if (dbError is pg.ServerException &&
        dbError.code == '23P01' &&
        dbError.constraintName == '${tableName}_no_overlap') {
      return OverlapViolation(
        'Database rejected overlapping versions in $tableName',
        cause: dbError,
      );
    }
    if (dbError is sqlite.SqliteException &&
        dbError.message.contains('ERR_TEMPORAL_OVERLAP')) {
      return OverlapViolation(
        'Database rejected overlapping versions in $tableName',
        cause: dbError,
      );
    }
    return null;
  }

  Iterable<String> constraints(SchemaTable table) =>
      _policy.temporalConstraints(table, postgres: _postgres);

  Future<void> install(SchemaTable table) async {
    if (table.temporalKey.isEmpty) return;
    final name = _quote(table.name);
    final keys = db._dialectAdapter.names(table.temporalKey);
    for (final suffix in ['key_valid', 'current']) {
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS ${_quote('${table.name}_$suffix')} '
        'ON $name ($keys, "valid_from")'
        '${suffix == 'current' ? ' WHERE superseded_by_id IS NULL' : ''}',
      );
    }
    if (!_postgres) {
      await db.customStatement(
        _policy.sqliteTemporalNoOverlapTriggerSql(table),
      );
      await db.customStatement(
        _policy.sqliteTemporalSupersedeOnlyTriggerSql(table),
      );
      return;
    }
    await db.customStatement('CREATE EXTENSION IF NOT EXISTS btree_gist');
    for (final sql in _policy.postgresTemporalHelperStatements()) {
      await db.customStatement(sql);
    }

    // Ensure self-referencing temporal FK exists AND is DEFERRABLE INITIALLY
    // DEFERRED (upgrading legacy BASE_SHA non-deferrable FKs in place).
    final fkName = '${table.name}_temporal_fk';
    final fkRows = await db
        .customSelect(
          'SELECT condeferrable, condeferred FROM pg_constraint '
          r'WHERE conrelid = $1::regclass AND conname = $2 '
          "AND contype = 'f'",
          variables: [
            Variable<String>(table.name),
            Variable<String>(fkName),
          ],
        )
        .get();
    if (fkRows.isEmpty) {
      final org = table.name == 'ext_field_def'
          ? '"scope_key", '
          : table.tenant
          ? '"org_id", '
          : '';
      await db.customStatement(
        'ALTER TABLE $name ADD CONSTRAINT ${_quote(fkName)} '
        'FOREIGN KEY ($org"superseded_by_id") REFERENCES $name ($org"id") '
        'DEFERRABLE INITIALLY DEFERRED',
      );
    } else if (!fkRows.single.read<bool>('condeferrable') ||
        !fkRows.single.read<bool>('condeferred')) {
      await db.customStatement(
        'ALTER TABLE $name ALTER CONSTRAINT ${_quote(fkName)} '
        'DEFERRABLE INITIALLY DEFERRED',
      );
    }

    final validFromCol = table.columns.firstWhere(
      (c) => c.name == 'valid_from',
    );
    final isTextDate = validFromCol.type == StorageType.text;
    if (isTextDate) {
      final fromIso = '${table.name}_valid_from_iso';
      final hasFromIso = await db
          .customSelect(
            'SELECT 1 FROM pg_constraint '
            r'WHERE conrelid = $1::regclass AND conname = $2',
            variables: [
              Variable<String>(table.name),
              Variable<String>(fromIso),
            ],
          )
          .get();
      if (hasFromIso.isEmpty) {
        await db.customStatement(
          'ALTER TABLE $name ADD CONSTRAINT ${_quote(fromIso)} '
          'CHECK (axioma.is_valid_iso_date("valid_from"))',
        );
      }
      final toIso = '${table.name}_valid_to_iso';
      final hasToIso = await db
          .customSelect(
            'SELECT 1 FROM pg_constraint '
            r'WHERE conrelid = $1::regclass AND conname = $2',
            variables: [
              Variable<String>(table.name),
              Variable<String>(toIso),
            ],
          )
          .get();
      if (hasToIso.isEmpty) {
        await db.customStatement(
          'ALTER TABLE $name ADD CONSTRAINT ${_quote(toIso)} '
          'CHECK ("valid_to" IS NULL OR axioma.is_valid_iso_date("valid_to"))',
        );
      }
    }

    // Ensure sentinel-free CHECK constraint exists (upgrading BASE_SHA tables
    // created before the 9999-12-31 / INT64_MAX sentinel ban).
    final sentinelToken = isTextDate ? '9999-12-31' : '9223372036854775807';
    final existingChecks = await db
        .customSelect(
          'SELECT pg_get_constraintdef(oid) AS def FROM pg_constraint '
          r"WHERE conrelid = $1::regclass AND contype = 'c'",
          variables: [Variable<String>(table.name)],
        )
        .get();
    final hasSentinelCheck = existingChecks.any(
      (r) => (r.readNullable<String>('def') ?? '').contains(sentinelToken),
    );
    if (!hasSentinelCheck) {
      final sentinelExpr = isTextDate
          ? "valid_from <> '9999-12-31' "
                "AND (valid_to IS NULL OR valid_to <> '9999-12-31')"
          : 'valid_from < 9223372036854775807 '
                'AND (valid_to IS NULL OR valid_to < 9223372036854775807)';
      await db.customStatement(
        'ALTER TABLE $name ADD CONSTRAINT '
        '${_quote('${table.name}_no_sentinel')} CHECK ($sentinelExpr)',
      );
    }

    // Drop legacy BASE_SHA generated `validity` column if present so the
    // exclusion constraint uses the canonical `axioma.parse_iso_date` range.
    final hasLegacyValidity = await db
        .customSelect(
          'SELECT 1 FROM information_schema.columns '
          'WHERE table_schema = current_schema() '
          r"AND table_name = $1 AND column_name = 'validity'",
          variables: [Variable<String>(table.name)],
        )
        .get();
    if (hasLegacyValidity.isNotEmpty) {
      await db.customStatement(
        'ALTER TABLE $name DROP CONSTRAINT IF EXISTS '
        '${_quote('${table.name}_no_overlap')}',
      );
      await db.customStatement('ALTER TABLE $name DROP COLUMN "validity"');
    }

    final excludeRows = await db
        .customSelect(
          'SELECT 1 FROM pg_constraint '
          r'WHERE conrelid = $1::regclass AND conname = $2 '
          "AND contype = 'x' AND condeferrable AND NOT condeferred",
          variables: [
            Variable<String>(table.name),
            Variable<String>('${table.name}_no_overlap'),
          ],
        )
        .get();
    if (excludeRows.isEmpty) {
      await db.customStatement(
        'ALTER TABLE $name DROP CONSTRAINT IF EXISTS '
        '${_quote('${table.name}_no_overlap')}',
      );
      await db.customStatement(_policy.postgresTemporalExcludeSql(table));
    }

    final triggerRows = await db
        .customSelect(
          'SELECT 1 FROM pg_trigger '
          r'WHERE tgrelid = $1::regclass AND tgname = $2 '
          "AND tgenabled IN ('O', 'A')",
          variables: [
            Variable<String>(table.name),
            Variable<String>('trg_${table.name}_supersede_only'),
          ],
        )
        .get();
    if (triggerRows.isEmpty) {
      await db.customStatement(
        'DROP TRIGGER IF EXISTS ${_quote('trg_${table.name}_supersede_only')} '
        'ON $name',
      );
      await db.customStatement(
        _policy.postgresTemporalSupersedeTriggerSql(table),
      );
    }
  }

  Future<void> protect(SchemaTable table, String? role) async {
    if (!_postgres || table.temporalKey.isEmpty) return;
    final name = _quote(table.name);
    final columns = db._dialectAdapter.names(table.columns.map((c) => c.name));
    final rolesToProtect = <String>{
      ?role,
      if (table.tenant) defaultAppRole,
    };
    if (rolesToProtect.isEmpty) return;
    await db.customStatement('REVOKE UPDATE, DELETE ON $name FROM PUBLIC');
    await db.customStatement('REVOKE UPDATE ($columns) ON $name FROM PUBLIC');
    for (final targetRole in rolesToProtect) {
      final app = _quote(targetRole);
      await db.customStatement('REVOKE UPDATE, DELETE ON $name FROM $app');
      await db.customStatement('REVOKE UPDATE ($columns) ON $name FROM $app');
      await db.customStatement(
        'GRANT UPDATE (superseded_by_id, superseded_at) '
        'ON $name TO $app',
      );
    }
    if (table.tenant) {
      final guard = _quote(defaultGuardRole);
      await db.customStatement('REVOKE DELETE ON $name FROM $guard');
    }
  }

  Future<void> verify(SchemaTable table) async {
    if (!_postgres || table.temporalKey.isEmpty) return;
    final fkRows = await db
        .customSelect(
          r'SELECT 1 FROM pg_constraint WHERE conrelid = $1::regclass '
          r"AND conname = $2 AND contype = 'f' "
          'AND condeferrable AND condeferred',
          variables: [
            Variable<String>(table.name),
            Variable<String>('${table.name}_temporal_fk'),
          ],
        )
        .get();
    if (fkRows.length != 1) {
      throw StateError('Missing deferrable temporal foreign key');
    }
    final rows = await db
        .customSelect(
          r'SELECT 1 FROM pg_constraint WHERE conrelid = $1::regclass '
          r"AND conname = $2 AND contype = 'x' "
          'AND condeferrable AND NOT condeferred',
          variables: [
            Variable<String>(table.name),
            Variable<String>('${table.name}_no_overlap'),
          ],
        )
        .get();
    if (rows.length != 1) throw StateError('Missing temporal exclusion guard');
    final triggerRows = await db
        .customSelect(
          'SELECT 1 FROM pg_trigger '
          r'WHERE tgrelid = $1::regclass AND tgname = $2 '
          "AND tgenabled IN ('O', 'A')",
          variables: [
            Variable<String>(table.name),
            Variable<String>('trg_${table.name}_supersede_only'),
          ],
        )
        .get();
    if (triggerRows.length != 1) {
      throw StateError('Missing temporal supersede-only trigger');
    }
  }
}
