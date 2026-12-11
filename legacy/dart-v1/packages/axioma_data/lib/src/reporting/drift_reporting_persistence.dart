part of '../db/axioma_database.dart';

final class _DriftReportingPersistence implements ReportingPersistence {
  _DriftReportingPersistence(this._database);
  final AxiomaDatabase _database;
  StorageDatabase get _db => _database._db;
  @override
  Object get identity => _database;
  @override
  bool get postgres => _db.executor.dialect == SqlDialect.postgres;
  @override
  SchemaTable schema(String name) => _db._table(name).definition;
  @override
  SchemaTable? schemaOrNull(String name) => _db._catalog[name]?.definition;
  _SchemaTable _owned(String name) {
    if (!const {
      'rpt_semantic_model',
      'rpt_dimension',
      'rpt_metric',
      'rpt_metric_dependency',
      'rpt_rollup',
      'rpt_run',
    }.contains(name)) {
      throw ArgumentError('Not a reporting-owned table');
    }
    return _db._table(name);
  }

  @override
  Future<T> transaction<T>(Future<T> Function() body) =>
      _database.transaction(body);
  @override
  Future<void> snapshot() async {
    if (postgres) {
      await _db.customStatement(
        'SET TRANSACTION ISOLATION LEVEL REPEATABLE READ',
      );
    }
  }

  @override
  Future<void> bind(OrgId org, {String? user}) async {
    await _db._dialectAdapter.bindOrg(org);
    if (user != null) await _db._dialectAdapter.bindUser(user);
  }

  @override
  Future<void> lockRegistry() =>
      _db._dialectAdapter.lockPlugin('reporting:registry');
  @override
  Future<List<Map<String, Object?>>> definitions(String table) =>
      _db.select(_owned(table)).get();
  @override
  Future<void> insert(String table, Map<String, Object?> row) =>
      _db._dialectAdapter.insert(_owned(table), row);
  @override
  Future<void> supersedeDefinition(
    String table,
    String old,
    String replacement,
  ) async {
    final target = _owned(table);
    await (_db.update(
      target,
    )..where((t) => t.columnsByName['id']!.equals(old))).write(
      _db._dialectAdapter._row(target, {'superseded_by_id': replacement}),
    );
  }

  @override
  Future<Map<String, Object?>?> rollup(OrgId org, String key) =>
      (_db.select(_owned('rpt_rollup'))..where(
            (t) =>
                t.columnsByName['org_id']!.equals(org.value.toString()) &
                t.columnsByName['dims_hash']!.equals(key),
          ))
          .getSingleOrNull();
  @override
  Future<void> saveRollup(
    OrgId org,
    Map<String, Object?> row, {
    required bool exists,
  }) async {
    if (row['org_id'] != org.value.toString()) {
      throw ArgumentError('Foreign rollup');
    }
    final table = _owned('rpt_rollup');
    if (!exists) {
      await _db._dialectAdapter.insert(table, row);
    } else {
      await (_db.update(table)..where(
            (t) =>
                t.columnsByName['id']!.equals(row['id']!) &
                t.columnsByName['org_id']!.equals(org.value.toString()),
          ))
          .write(_db._dialectAdapter._row(table, row));
    }
  }

  @override
  Future<List<Map<String, Object?>>> execute(
    String sql,
    List<Object> params,
  ) async => [
    for (final row
        in await _db
            .customSelect(
              sql,
              variables: [
                for (final value in params)
                  switch (value) {
                    String() => Variable<String>(value),
                    int() => Variable<int>(value),
                    bool() => Variable<bool>(value),
                    _ => throw ArgumentError('Unsupported SQL binding'),
                  },
              ],
            )
            .get())
      row.data,
  ];
  @override
  Future<int> projectionWatermark({
    required OrgId org,
    required String key,
    required ProjectionSource source,
    required Clock clock,
    required UlidGenerator ids,
    required bool rebuild,
  }) async {
    final projection = _database.projection(
      orgId: org,
      key: key,
      version: 1,
      source: source,
      initial: () => 0,
      reduce: (state, _) => (state! as int) + 1,
      clock: clock,
      ids: ids,
    );
    return (await (rebuild ? projection.rebuild() : projection.ensureReady()))
        .watermark;
  }

  @override
  Future<Map<String, Object?>> environment() async {
    if (postgres) {
      return {
        'dialect': 'postgres',
        'version':
            (await _db.customSelect('SHOW server_version').getSingle()).data,
      };
    }
    final pragmas = <String, Object?>{};
    for (final name in [
      'journal_mode',
      'synchronous',
      'foreign_keys',
      'cache_size',
      'temp_store',
    ]) {
      pragmas[name] = (await _db.customSelect('PRAGMA $name').getSingle())
          .data
          .values
          .single;
    }
    return {
      'dialect': 'sqlite',
      'version':
          (await _db
                  .customSelect('SELECT sqlite_version() AS version')
                  .getSingle())
              .data,
      'compile_options': [
        for (final row
            in await _db.customSelect('PRAGMA compile_options').get())
          row.data,
      ],
      'pragmas': pragmas,
    };
  }
}
