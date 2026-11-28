part of '../db/axioma_database.dart';

final class _DriftDeploymentPersistence implements DeploymentPersistence {
  _DriftDeploymentPersistence(this._db);
  final StorageDatabase _db;
  @override
  Map<String, SchemaTable> get tables => Map.unmodifiable({
    for (final entry in _db._catalog.entries) entry.key: entry.value.definition,
  });
  @override
  int get schemaVersion => _db.schemaVersion;
  @override
  void assertModeHost() {
    if (!_db.manageSchema ||
        _db.runtimeRole != null ||
        !_db._catalog.containsKey('mode_migration_run')) {
      throw StateError(
        'Migration requires dedicated deployment connection and mode schema',
      );
    }
  }

  @override
  Future<T> transaction<T>(Future<T> Function() body) => _db.transaction(body);
  @override
  Future<void> lockTables(Iterable<String> tables) async {
    final names = tables
        .map((name) => _db._table(name).actualTableName)
        .toList();
    if (_db.executor.dialect == SqlDialect.postgres) {
      await _db.customStatement(
        'LOCK TABLE '
        '${names.map(_db._dialectAdapter.quote).join(',')} '
        'IN ACCESS EXCLUSIVE MODE',
      );
    } else {
      await _db.customStatement(
        'UPDATE mode_migration_run SET state=state WHERE 0=1',
      );
    }
  }

  @override
  Future<List<Map<String, Object?>>> rows(String table) =>
      _db.select(_db._table(table)).get();
  @override
  Future<List<Map<String, Object?>>> exportRows(String name, String org) {
    final table = _db._table(name);
    final query = _db.select(table);
    if (table.columnsByName.containsKey('org_id')) {
      query.where(
        (t) =>
            t.columnsByName['org_id']!.equals(org) |
            t.columnsByName['org_id']!.isNull(),
      );
    } else if (name == 'core_organization') {
      query.where((t) => t.columnsByName['id']!.equals(org));
    }
    return query.get();
  }

  @override
  Future<void> insert(String table, Map<String, Object?> row) =>
      _db._dialectAdapter.insert(_db._table(table), row);
  @override
  Future<void> writeControl(
    Map<String, Object?> row, {
    required bool exists,
  }) async {
    final table = _db._table('mode_migration_run');
    if (!exists) {
      await _db._dialectAdapter.insert(table, row);
    } else {
      await (_db.update(table)
            ..where((t) => t.columnsByName['id']!.equals(row['id']!)))
          .write(_db._dialectAdapter._row(table, row));
    }
  }

  @override
  Future<void> copyConstraints(
    Iterable<SchemaTable> tables, {
    required bool deferred,
  }) async {
    if (_db.executor.dialect == SqlDialect.sqlite) {
      if (deferred) {
        await _db.customStatement('PRAGMA defer_foreign_keys = ON');
      } else if ((await _db.customSelect('PRAGMA foreign_key_check').get())
          .isNotEmpty) {
        throw StateError('Copied snapshot violates references');
      }
      return;
    }
    if (!deferred) await _db.customStatement('SET CONSTRAINTS ALL IMMEDIATE');
    for (final t in tables) {
      final name = _db._table(t.name).actualTableName;
      final mode = deferred ? 'DEFERRABLE' : 'NOT DEFERRABLE';
      if (t.temporalKey.isNotEmpty) {
        await _db.customStatement(
          'ALTER TABLE "$name" ALTER '
          'CONSTRAINT "${name}_temporal_fk" $mode',
        );
      }
      for (final (i, _) in t.references.indexed) {
        await _db.customStatement(
          'ALTER TABLE "$name" ALTER CONSTRAINT "${name}_fk_$i" $mode',
        );
      }
    }
    if (deferred) await _db.customStatement('SET CONSTRAINTS ALL DEFERRED');
  }

  @override
  Future<void> fences({required bool enabled}) =>
      _ModeFence.guards(_db, enabled: enabled);
  @override
  Future<void> lockPlugin(String key) => _db._dialectAdapter.lockPlugin(key);
  @override
  Future<List<Map<String, Object?>>> pluginVersions(String key) =>
      (_db.select(_db._table('ext_plugin_schema_version'))
            ..where((t) => t.columnsByName['plugin_key']!.equals(key))
            ..orderBy([
              (t) =>
                  OrderingTerm(expression: t.columnsByName['schema_version']!),
            ]))
          .get();
  @override
  Future<void> change(SchemaChange change) =>
      _db._dialectAdapter.change(change);
}
