part of '../db/axioma_database.dart';

final class _DriftWorkPersistence implements WorkPersistence {
  _DriftWorkPersistence(this._access);
  final OrgDataAccess _access;
  StorageDatabase get _db => _access._database._db;
  @override
  String get orgId => _access.orgId.value.toString();
  @override
  bool get inTransaction => !identical(
    // Drift's transaction identity is the resolved engine.
    // ignore: invalid_use_of_internal_member
    _db.resolvedEngine,
    _db,
  );
  _SchemaTable _table(String name) {
    if (!const {
      'fiscal_job',
      'fiscal_journal',
      'receipt_print_job',
      'receipt_print_journal',
      'ai_pending_action',
      'ai_pending_action_journal',
      'sync_authority',
      'sys_runtime_lineage',
    }.contains(name)) {
      throw ArgumentError('Not a work table');
    }
    return _db._table(name);
  }

  @override
  Future<T> transaction<T>(Future<T> Function() body) =>
      // Preserve the deployed lock namespace for mixed-version hosts.
      _tenantWrite(_db, _access.orgId, 'sync:$orgId', body);

  @override
  Future<void> lockOrderedKeys(Iterable<String> keys) async {
    if (!inTransaction) {
      throw StateError(
        'lockOrderedKeys requires an active transaction so advisory locks '
        'remain held across the protected operation',
      );
    }
    final ordered = canonicalizeOrderedLockKeys(keys);
    if (ordered.isEmpty) return;
    if (_db.executor.dialect == SqlDialect.postgres) {
      for (final key in ordered) {
        await _db
            .customSelect(
              r'SELECT pg_advisory_xact_lock(hashtextextended($1, 0))',
              variables: [Variable<String>(key)],
            )
            .get();
      }
      return;
    }
    // SQLite relies on single-writer serialization (`BEGIN IMMEDIATE` /
    // `_tenantWrite` write-upgrade on `core_organization`).
    await _db.customStatement(
      'UPDATE core_organization '
      'SET period_locked_until = period_locked_until WHERE id = ?',
      [orgId],
    );
  }

  @override
  Future<List<Map<String, Object?>>> rows(
    String table, {
    String? field,
    Object? value,
  }) =>
      (_db.select(_table(table))
            ..where(
              (t) =>
                  t.columnsByName['org_id']!.equals(orgId) &
                  (field == null
                      ? const Constant(true)
                      : t.columnsByName[field]!.equals(value!)),
            )
            ..orderBy([
              (t) => OrderingTerm(expression: t.columnsByName['id']!),
            ]))
          .get();
  @override
  Future<void> insert(String table, Map<String, Object?> row) {
    if (row['org_id'] != orgId) {
      throw ArgumentError('Foreign work organization');
    }
    return _db._dialectAdapter.insert(_table(table), row);
  }

  @override
  Future<void> update(
    String name,
    String id,
    Map<String, Object?> values,
  ) async {
    final table = _table(name);
    if (values.containsKey('org_id')) {
      throw ArgumentError('Immutable work tenant');
    }
    await (_db.update(table)..where(
          (t) =>
              t.columnsByName['org_id']!.equals(orgId) &
              t.columnsByName['id']!.equals(id),
        ))
        .write(_db._dialectAdapter._row(table, values));
  }

  @override
  Future<List<Map<String, Object?>>> pending(
    String table,
    Set<String> states,
    DateTime now, {
    required int limit,
    String? deviceId,
  }) =>
      (_db.select(_table(table))
            ..where(
              (t) =>
                  t.columnsByName['org_id']!.equals(orgId) &
                  t.columnsByName['state']!.isIn(states) &
                  (deviceId == null
                      ? const Constant(true)
                      : t.columnsByName['device_id']!.equals(deviceId)) &
                  (t.columnsByName['next_attempt_at']! as GeneratedColumn<int>)
                      .isSmallerOrEqualValue(now.millisecondsSinceEpoch),
            )
            ..orderBy([
              (t) => OrderingTerm(expression: t.columnsByName['created_at']!),
              (t) => OrderingTerm(expression: t.columnsByName['id']!),
            ])
            ..limit(limit))
          .get();
  @override
  Future<void> releaseAuthority(String resource, String token) async {
    await (_db.delete(_table('sync_authority'))..where(
          (t) =>
              t.columnsByName['org_id']!.equals(orgId) &
              t.columnsByName['resource']!.equals(resource) &
              t.columnsByName['token']!.equals(token),
        ))
        .go();
  }
}
