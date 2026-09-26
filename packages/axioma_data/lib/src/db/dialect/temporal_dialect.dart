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
  bool get _postgres => db.executor.dialect == SqlDialect.postgres;
  String _quote(String name) => db._dialectAdapter.quote(name);

  @override
  Future<void> acquireKeyLock(String tableName, List<String> keyParts) async {
    if (!_postgres) return;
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
    return null;
  }

  Iterable<String> constraints(SchemaTable table) sync* {
    if (table.temporalKey.isEmpty) return;
    final org = table.name == 'ext_field_def'
        ? '"scope_key", '
        : table.tenant
        ? '"org_id", '
        : '';
    yield 'CONSTRAINT ${_quote('${table.name}_temporal_fk')} '
        'FOREIGN KEY ($org"superseded_by_id") REFERENCES ${_quote(table.name)} '
        '($org"id")';
    yield 'CHECK (valid_to IS NULL OR valid_from < valid_to)';
    yield 'CHECK ((superseded_by_id IS NULL) = (superseded_at IS NULL))';
  }

  Future<void> install(SchemaTable table) async {
    if (table.temporalKey.isEmpty) return;
    final name = _quote(table.name);
    final keys = db._dialectAdapter.names(table.temporalKey);
    for (final suffix in ['key_valid', 'current']) {
      await db.customStatement(
        'CREATE INDEX ${_quote('${table.name}_$suffix')} '
        'ON $name ($keys, "valid_from")'
        '${suffix == 'current' ? ' WHERE superseded_by_id IS NULL' : ''}',
      );
    }
    if (!_postgres) return;
    await db.customStatement('CREATE EXTENSION IF NOT EXISTS btree_gist');
    String date(String column) =>
        'make_date(substring($column, 1, 4)::int, '
        'substring($column, 6, 2)::int, substring($column, 9, 2)::int)';
    await db.customStatement(
      'ALTER TABLE $name ADD COLUMN validity daterange '
      'GENERATED ALWAYS AS '
      "(daterange(${date('valid_from')}, ${date('valid_to')}, '[)')) STORED",
    );
    final equality = table.temporalKey
        .map((key) => '${_quote(key)} WITH =')
        .join(', ');
    await db.customStatement(
      'ALTER TABLE $name ADD CONSTRAINT '
      '${_quote('${table.name}_no_overlap')} EXCLUDE USING gist '
      '($equality, validity WITH &&) '
      'WHERE (superseded_by_id IS NULL) DEFERRABLE INITIALLY IMMEDIATE',
    );
  }

  Future<void> protect(SchemaTable table, String? role) async {
    if (!_postgres || table.temporalKey.isEmpty || role == null) return;
    final name = _quote(table.name);
    final app = _quote(role);
    await db.customStatement('REVOKE UPDATE, DELETE ON $name FROM $app');
    final columns = db._dialectAdapter.names(table.columns.map((c) => c.name));
    await db.customStatement(
      'REVOKE UPDATE ($columns) ON $name FROM $app',
    );
    await db.customStatement(
      'GRANT UPDATE (valid_to, superseded_by_id, superseded_at) '
      'ON $name TO $app',
    );
  }

  Future<void> verify(SchemaTable table) async {
    if (!_postgres || table.temporalKey.isEmpty) return;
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
  }
}
