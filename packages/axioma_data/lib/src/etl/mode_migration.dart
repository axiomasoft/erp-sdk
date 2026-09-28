part of '../db/axioma_database.dart';

/// Host-installed durable migration control. Business tables keep their owners.
final class ModeMigrationSchemaModule extends SchemaModule {
  /// Declares the host-managed durable ETL control table.
  const ModeMigrationSchemaModule({this.installAt});

  /// Host forward-install position for a pre-migration-control database.
  final int? installAt;
  @override
  List<SchemaMigration> get migrations => installAt == null
      ? const []
      : [
          SchemaMigration(
            schemaVersion: installAt!,
            moduleVersion: 1,
            changes: tables.map(CreateTable.new),
          ),
        ];
  @override
  String get key => 'mode';
  @override
  List<String> get dependencies => ['core'];
  @override
  Set<String> get prefixes => {'mode_'};
  @override
  List<SchemaTable> get tables => [
    SchemaTable(
      name: 'mode_migration_run',
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('source_installation', StorageType.text),
        SchemaColumn('snapshot_digest', StorageType.text),
        SchemaColumn('snapshot', StorageType.text),
        SchemaColumn('state', StorageType.text),
        SchemaColumn('checkpoint', StorageType.text),
      ],
      primaryKey: ['id'],
    ),
  ];
}

/// Detached portable snapshot. Serialized data must pass identity/schema/hash
/// admission before target writes; the host provisions keys/attachments
/// separately.
final class MigrationSnapshot {
  MigrationSnapshot._(this._json);

  /// Validates detached transport identity and count/hash coverage.
  factory MigrationSnapshot.fromJson(Map<String, Object?> json) {
    final copy = CanonicalJson.canonicalize(json);
    final parsed = (jsonDecode(copy) as Map).cast<String, Object?>();
    if (parsed['format'] != 'mode-migration/1' ||
        parsed['tables'] is! Map ||
        parsed['manifest'] is! Map ||
        parsed['migration_id'] is! String ||
        parsed['org_id'] is! String ||
        parsed['schema'] is! String ||
        parsed['sdk'] is! String ||
        parsed['source_installation'] is! String ||
        parsed['cutoff'] is! int) {
      throw const FormatException('Invalid migration snapshot');
    }
    final tables = (parsed['tables']! as Map).cast<String, Object?>();
    final manifests = (parsed['manifest']! as Map).cast<String, Object?>();
    if (tables.length != manifests.length ||
        !tables.keys.toSet().containsAll(manifests.keys)) {
      throw const FormatException('Migration manifest coverage');
    }
    for (final e in tables.entries) {
      final rows = e.value! as List;
      final m = manifests[e.key]! as Map;
      if (m['count'] != rows.length ||
          m['sha256'] !=
              sha256Hex(utf8.encode(CanonicalJson.canonicalize(rows)))) {
        throw const FormatException('Migration count/hash mismatch');
      }
    }
    return MigrationSnapshot._(copy);
  }
  final String _json;
  late final Map<String, Object?> _data = (jsonDecode(_json) as Map)
      .cast<String, Object?>();
  late final String _digest = sha256Hex(utf8.encode(_json));

  /// Detached portable values; caller mutation cannot alter the snapshot.
  Map<String, Object?> toJson() =>
      (jsonDecode(_json) as Map).cast<String, Object?>();

  /// SHA-256 of the complete canonical snapshot envelope.
  String get digest => _digest;

  /// Durable idempotency identity of this migration.
  String get migrationId => _data['migration_id']! as String;

  /// Only tenant admitted to target staging.
  String get orgId => _data['org_id']! as String;
}

/// Durable target outcome bound to one verified snapshot.
final class MigrationReceipt {
  /// Reports the durable target state bound to the snapshot digest.
  MigrationReceipt(this.migrationId, this.digest, this.state);

  /// Durable migration identity.
  final String migrationId;

  /// Complete snapshot digest checked at each stage.
  final String digest;

  /// copied/verified/ready. Only ready allows target writes.
  final String state;
}

/// Dedicated deployment ETL; unavailable through end-user OrgDataAccess.
/// Source and target writers are fenced in persistent SQL triggers. Each copy
/// is one transaction so committed entry children and historical FK cycles are
/// never split. A restart reuses the saved snapshot and completed-copy marker.
final class ModeMigration {
  ModeMigration._(this.database);

  /// Database with a dedicated deployment connection.
  final AxiomaDatabase database;
  StorageDatabase get _db => database._db;
  static const _disposable = {
    'lic_state',
    'sync_authority',
    'sys_projection_state',
    'fin_balance_projection',
    'tax_payer_state',
    'rpt_rollup',
    'rpt_rollup_snapshot',
    'rpt_rollup_state',
    'sys_telemetry',
  };
  List<_SchemaTable> get _tables =>
      _db._catalog.values
          .where(
            (t) =>
                !t.actualTableName.startsWith('mode_') &&
                !_disposable.contains(t.actualTableName) &&
                !t.actualTableName.startsWith('telemetry_'),
          )
          .toList()
        ..sort((a, b) => a.actualTableName.compareTo(b.actualTableName));
  void _host() {
    if (!_db.manageSchema ||
        _db.runtimeRole != null ||
        !_db._catalog.containsKey('mode_migration_run')) {
      throw StateError(
        'Migration requires dedicated deployment connection and mode schema',
      );
    }
  }

  String get _schema => sha256Hex(
    utf8.encode(
      CanonicalJson.canonicalize({
        'version': _db.schemaVersion,
        'tables': [
          for (final t in _tables)
            {
              'name': t.actualTableName,
              'tenant': t.definition.tenant,
              'columns': [
                for (final c in t.definition.columns)
                  {
                    'name': c.name,
                    'type': c.type.name,
                    'nullable': c.nullable,
                    'default': c.defaultValue,
                  },
              ],
              'pk': t.definition.primaryKey,
              'temporal': t.definition.temporalKey,
              'finance': t.definition.financePolicy?.name,
              'refs': [
                for (final r in t.definition.references)
                  {
                    'table': r.table,
                    'columns': r.columns,
                    'target': r.targetColumns,
                  },
              ],
            },
        ],
      }),
    ),
  );
  Future<List<Map<String, Object?>>> _runs() =>
      _db.select(_db._table('mode_migration_run')).get();
  Future<Map<String, Object?>?> _run(String id) async {
    final rows = (await _runs()).where((r) => r['id'] == id).toList();
    return rows.isEmpty ? null : rows.single;
  }

  Future<void> _control(
    MigrationSnapshot snapshot,
    String state, {
    String checkpoint = '[]',
  }) async {
    final table = _db._table('mode_migration_run');
    final data = snapshot._data;
    final values = {
      'id': snapshot.migrationId,
      'created_at': data['cutoff'],
      'org_id': snapshot.orgId,
      'source_installation': data['source_installation'],
      'snapshot_digest': snapshot.digest,
      'snapshot': snapshot._json,
      'state': state,
      'checkpoint': checkpoint,
    };
    if (await _run(snapshot.migrationId) == null) {
      await _db._dialectAdapter.insert(table, values);
    } else {
      await (_db.update(table)
            ..where((t) => t.columnsByName['id']!.equals(snapshot.migrationId)))
          .write(_db._dialectAdapter._row(table, values));
    }
  }

  Future<void> _lockTables() async {
    if (_db.executor.dialect == SqlDialect.postgres) {
      await _db.customStatement(
        'LOCK TABLE '
        '${_tables.map((t) => '"${t.actualTableName}"').join(',')} '
        'IN ACCESS EXCLUSIVE MODE',
      );
    } else {
      await _db.customStatement(
        'UPDATE mode_migration_run SET state=state WHERE 0=1',
      );
    }
  }

  Future<List<Map<String, Object?>>> _rows(
    _SchemaTable table,
    String org,
  ) async {
    final query = _db.select(table);
    if (table.columnsByName.containsKey('org_id')) {
      query.where(
        (t) =>
            t.columnsByName['org_id']!.equals(org) |
            t.columnsByName['org_id']!.isNull(),
      );
    } else if (table.actualTableName == 'core_organization') {
      query.where((t) => t.columnsByName['id']!.equals(org));
    }
    final rows =
        (await query.get())
            .map(
              (r) => {
                for (final c in table.definition.columns)
                  c.name: c.type == StorageType.blob && r[c.name] != null
                      ? {'base64': base64Encode(r[c.name]! as List<int>)}
                      : r[c.name],
              },
            )
            .toList()
          ..sort(
            (a, b) => CanonicalJson.canonicalize(
              a,
            ).compareTo(CanonicalJson.canonicalize(b)),
          );
    return rows;
  }

  /// Drain writers, persist a whole-installation fence, export one tenant and
  /// shared references. No other tenant's authoritative rows enter the
  /// snapshot.
  Future<MigrationSnapshot> export({
    required String migrationId,
    required OrgId orgId,
    required String sourceInstallation,
    required String sdkVersion,
    required Clock clock,
  }) async {
    _host();
    if (migrationId.isEmpty ||
        sourceInstallation.isEmpty ||
        sdkVersion.isEmpty) {
      throw ArgumentError('Migration identity required');
    }
    return _db.transaction(() async {
      await _lockTables();
      final existing = await _run(migrationId);
      if (existing != null) {
        if (existing['org_id'] != orgId.value.toString() ||
            existing['source_installation'] != sourceInstallation ||
            existing['state'] != 'source-frozen') {
          throw StateError('Migration identity collision');
        }
        return MigrationSnapshot.fromJson(
          (jsonDecode(existing['snapshot']! as String) as Map)
              .cast<String, Object?>(),
        );
      }
      if ((await _runs()).any((r) => r['state'] != 'ready')) {
        throw StateError('Installation already has a migration');
      }
      final tables = <String, Object?>{};
      for (final table in _tables) {
        tables[table.actualTableName] = await _rows(
          table,
          orgId.value.toString(),
        );
      }
      // Users are global identities, but only tenant-referenced users belong
      // in this export. Password credentials are provisioned independently.
      final userIds = <Object?>{};
      for (final table in _tables) {
        for (final ref in table.definition.references.where(
          (r) => r.table == 'core_user',
        )) {
          for (final row in tables[table.actualTableName]! as List) {
            userIds.add((row as Map)[ref.columns.single]);
          }
        }
      }
      if (tables.containsKey('core_user')) {
        tables['core_user'] = (tables['core_user']! as List)
            .where((row) => userIds.contains((row as Map)['id']))
            .map(
              (row) => {
                ...(row as Map).cast<String, Object?>(),
                'password_hash': null,
              },
            )
            .toList();
      }
      if ((tables['core_organization']! as List).length != 1) {
        throw StateError('Unknown migration organization');
      }
      final snapshot = MigrationSnapshot.fromJson({
        'format': 'mode-migration/1',
        'migration_id': migrationId,
        'org_id': orgId.value.toString(),
        'source_installation': sourceInstallation,
        'schema': _schema,
        'sdk': sdkVersion,
        'cutoff': clock.nowUtc().microsecondsSinceEpoch,
        'tables': tables,
        'manifest': {
          for (final e in tables.entries)
            e.key: {
              'count': (e.value! as List).length,
              'sha256': sha256Hex(
                utf8.encode(CanonicalJson.canonicalize(e.value)),
              ),
            },
        },
      });
      await _control(snapshot, 'source-frozen');
      return snapshot;
    });
  }

  /// Admit staging with explicit trusted target tenant and exact SDK/schema.
  Future<MigrationReceipt> stage(
    MigrationSnapshot snapshot, {
    required OrgId orgId,
    required String sdkVersion,
  }) async {
    _host();
    final data = snapshot._data;
    if (snapshot.orgId != orgId.value.toString() ||
        data['schema'] != _schema ||
        data['sdk'] != sdkVersion) {
      throw StateError('Migration tenant/schema/SDK admission failed');
    }
    final payload = (data['tables']! as Map).cast<String, Object?>();
    if (payload.length != _tables.length ||
        !payload.keys.toSet().containsAll(
          _tables.map((t) => t.actualTableName),
        )) {
      throw StateError('Migration table coverage mismatch');
    }
    for (final table in _tables) {
      for (final row
          in (payload[table.actualTableName]! as List)
              .cast<Map<String, Object?>>()) {
        if (!row.keys.toSet().containsAll(
              table.definition.columns.map((c) => c.name),
            ) ||
            row.length != table.definition.columns.length ||
            (row['org_id'] != null && row['org_id'] != snapshot.orgId) ||
            (table.actualTableName == 'core_organization' &&
                row['id'] != snapshot.orgId)) {
          throw StateError('Foreign or malformed snapshot row');
        }
      }
    }
    return _db.transaction(() async {
      await _lockTables();
      final existing = await _run(snapshot.migrationId);
      if (existing != null) {
        if (existing['snapshot_digest'] != snapshot.digest ||
            existing['state'] == 'source-frozen') {
          throw StateError('Resume snapshot mismatch');
        }
        return MigrationReceipt(
          snapshot.migrationId,
          snapshot.digest,
          existing['state']! as String,
        );
      }
      if ((await _runs()).isNotEmpty) {
        throw StateError('Other staging migration exists');
      }
      // Fresh host bootstrap references are allowed only as exact subsets.
      for (final table in _tables) {
        final all = await _db.select(table).get();
        final wanted = (payload[table.actualTableName]! as List)
            .map(CanonicalJson.canonicalize)
            .toSet();
        if (table.definition.tenant && all.isNotEmpty) {
          throw StateError('Target has tenant business rows');
        }
        if (all.any(
          (row) => !wanted.contains(
            CanonicalJson.canonicalize({
              for (final c in table.definition.columns)
                c.name: c.type == StorageType.blob && row[c.name] != null
                    ? {'base64': base64Encode(row[c.name]! as List<int>)}
                    : row[c.name],
            }),
          ),
        )) {
          throw StateError('Target is not compatible empty staging');
        }
      }
      await _control(snapshot, 'staging');
      return MigrationReceipt(snapshot.migrationId, snapshot.digest, 'staging');
    });
  }

  /// Copy original identities/timestamps/sequences directly through data. No
  /// Ledger.post, fresh temporal metadata, duplicate audit or external effects.
  Future<MigrationReceipt> copy(
    MigrationSnapshot snapshot, {
    Future<void> Function(String table)? progress,
  }) async {
    _host();
    return _db.transaction(() async {
      await _lockTables();
      final run = await _run(snapshot.migrationId);
      if (run == null || run['snapshot_digest'] != snapshot.digest) {
        throw StateError('Staging snapshot not admitted');
      }
      if ({'copied', 'verified', 'ready'}.contains(run['state'])) {
        return MigrationReceipt(
          snapshot.migrationId,
          snapshot.digest,
          run['state']! as String,
        );
      }
      if (run['state'] != 'staging') throw StateError('Target not staging');
      await _guards(_db, enabled: false);
      // FK cycles, superseded-version forward references and financial children
      // must be checked only after the complete logical snapshot is present.
      if (_db.executor.dialect == SqlDialect.sqlite) {
        await _db.customStatement('PRAGMA defer_foreign_keys = ON');
      } else {
        for (final t in _tables) {
          if (t.definition.temporalKey.isNotEmpty) {
            await _db.customStatement(
              'ALTER TABLE "${t.actualTableName}" ALTER '
              'CONSTRAINT "${t.actualTableName}_temporal_fk" DEFERRABLE',
            );
          }
          for (final (i, _) in t.definition.references.indexed) {
            await _db.customStatement(
              'ALTER TABLE "${t.actualTableName}" ALTER '
              'CONSTRAINT "${t.actualTableName}_fk_$i" DEFERRABLE',
            );
          }
        }
        await _db.customStatement('SET CONSTRAINTS ALL DEFERRED');
      }
      final payload = (snapshot._data['tables']! as Map)
          .cast<String, Object?>();
      // Entry children remain in the same PG transaction as their parents.
      final order = _tables.toList()
        ..sort(
          (a, b) =>
              (a.definition.financePolicy == FinanceTablePolicy.entry
                      ? -1
                      : a.definition.financePolicy == FinanceTablePolicy.line ||
                            a.definition.financePolicy ==
                                FinanceTablePolicy.group
                      ? 1
                      : 0)
                  .compareTo(
                    b.definition.financePolicy == FinanceTablePolicy.entry
                        ? -1
                        : b.definition.financePolicy ==
                                  FinanceTablePolicy.line ||
                              b.definition.financePolicy ==
                                  FinanceTablePolicy.group
                        ? 1
                        : 0,
                  ),
        );
      final done = <String>[];
      for (final t in order) {
        final existing = (await _db.select(t).get())
            .map(
              (r) => CanonicalJson.canonicalize({
                for (final c in t.definition.columns)
                  c.name: c.type == StorageType.blob && r[c.name] != null
                      ? {'base64': base64Encode(r[c.name]! as List<int>)}
                      : r[c.name],
              }),
            )
            .toSet();
        for (final item in payload[t.actualTableName]! as List) {
          final row = (item as Map).cast<String, Object?>();
          if (existing.contains(CanonicalJson.canonicalize(row))) continue;
          final decoded = {
            for (final c in t.definition.columns)
              c.name: c.type == StorageType.blob && row[c.name] != null
                  ? base64Decode((row[c.name]! as Map)['base64']! as String)
                  : row[c.name],
          };
          await _db._dialectAdapter.insert(t, decoded);
        }
        done.add(t.actualTableName);
        await _control(snapshot, 'staging', checkpoint: jsonEncode(done));
        await progress?.call(t.actualTableName);
      }
      if (_db.executor.dialect == SqlDialect.postgres) {
        await _db.customStatement('SET CONSTRAINTS ALL IMMEDIATE');
        for (final t in _tables) {
          if (t.definition.temporalKey.isNotEmpty) {
            await _db.customStatement(
              'ALTER TABLE "${t.actualTableName}" ALTER '
              'CONSTRAINT "${t.actualTableName}_temporal_fk" NOT DEFERRABLE',
            );
          }
          for (final (i, _) in t.definition.references.indexed) {
            await _db.customStatement(
              'ALTER TABLE "${t.actualTableName}" ALTER '
              'CONSTRAINT "${t.actualTableName}_fk_$i" NOT DEFERRABLE',
            );
          }
        }
      } else if ((await _db.customSelect('PRAGMA foreign_key_check').get())
          .isNotEmpty) {
        throw StateError('Copied snapshot violates references');
      }
      await _control(snapshot, 'copied', checkpoint: jsonEncode(done));
      await _guards(_db, enabled: true);
      return MigrationReceipt(snapshot.migrationId, snapshot.digest, 'copied');
    });
  }

  /// Compare authoritative rows, financial totals/prefixes and rebuild
  /// disposable
  /// projections under the fence. A failed callback/verification never cuts
  /// over.
  Future<MigrationReceipt> verify(
    MigrationSnapshot snapshot, {
    required Future<void> Function(AxiomaDatabase target) rebuild,
  }) async {
    _host();
    return _db.transaction(() async {
      await _lockTables();
      final run = await _run(snapshot.migrationId);
      if (run == null ||
          run['snapshot_digest'] != snapshot.digest ||
          !{'copied', 'verified'}.contains(run['state'])) {
        throw StateError('Complete copied snapshot required');
      }
      await _compare(snapshot);
      await _guards(_db, enabled: false);
      // Only disposable tables can change during projection rebuilding.
      await rebuild(database);
      await _compare(snapshot);
      await _guards(_db, enabled: true);
      await _control(
        snapshot,
        'verified',
        checkpoint: run['checkpoint']! as String,
      );
      return MigrationReceipt(
        snapshot.migrationId,
        snapshot.digest,
        'verified',
      );
    });
  }

  Future<void> _compare(MigrationSnapshot snapshot) async {
    final manifest = snapshot._data['manifest']! as Map;
    for (final t in _tables) {
      final all = await _db.select(t).get();
      if (all.any(
        (r) =>
            (r['org_id'] != null && r['org_id'] != snapshot.orgId) ||
            (t.actualTableName == 'core_organization' &&
                r['id'] != snapshot.orgId),
      )) {
        throw StateError('Foreign tenant appeared in staging');
      }
      final rows = await _rows(t, snapshot.orgId);
      final m = manifest[t.actualTableName]! as Map;
      if (m['count'] != rows.length ||
          m['sha256'] !=
              sha256Hex(utf8.encode(CanonicalJson.canonicalize(rows)))) {
        throw StateError('Target verification mismatch: ${t.actualTableName}');
      }
    }
    if (_db._catalog.containsKey('fin_journal_entry')) {
      final lines = await _rows(_db._table('fin_journal_line'), snapshot.orgId);
      final entries = await _rows(
        _db._table('fin_journal_entry'),
        snapshot.orgId,
      );
      final groups = await _rows(
        _db._table('fin_posting_group'),
        snapshot.orgId,
      );
      for (final e in entries) {
        final legs = lines.where((l) => l['entry_id'] == e['id']).toList();
        BigInt total(String side) => legs
            .where((l) => l['side'] == side)
            .fold(
              BigInt.zero,
              (n, l) => n + BigInt.from(l['base_amount_minor']! as int),
            );
        final gs = groups.where((g) => g['entry_id'] == e['id']).toList();
        if (legs.length < 2 ||
            total('debit') != total('credit') ||
            gs.length != e['group_count']) {
          throw StateError('Unbalanced/incomplete migrated entry');
        }
      }
      final seq = groups.map((g) => g['sequence']! as int).toList()..sort();
      if (seq.isNotEmpty && seq.first != 1) {
        throw StateError('Journal prefix does not start at one');
      }
      for (var i = 1; i < seq.length; i++) {
        if (seq[i] != seq[i - 1] + 1) throw StateError('Broken journal prefix');
      }
    }
  }

  /// Atomic SDK ready marker. The source remains fenced; routing clients and
  /// reconciling copied external intents are product responsibilities.
  Future<MigrationReceipt> cutover(
    MigrationSnapshot snapshot, {
    required Future<void> Function() authorize,
  }) async {
    _host();
    return _db.transaction(() async {
      await _lockTables();
      final run = await _run(snapshot.migrationId);
      if (run == null || run['snapshot_digest'] != snapshot.digest) {
        throw StateError('Unknown migration');
      }
      if (run['state'] == 'ready') {
        return MigrationReceipt(snapshot.migrationId, snapshot.digest, 'ready');
      }
      if (run['state'] != 'verified') {
        throw StateError('Cutover verification required');
      }
      await authorize();
      await _compare(snapshot);
      await _control(
        snapshot,
        'ready',
        checkpoint: run['checkpoint']! as String,
      );
      return MigrationReceipt(snapshot.migrationId, snapshot.digest, 'ready');
    });
  }

  static Future<void> _protect(StorageDatabase db) async {
    if (!db._catalog.containsKey('mode_migration_run')) return;
    await _guards(db, enabled: true);
    if (db.executor.dialect == SqlDialect.postgres && db.runtimeRole != null) {
      await db.customStatement(
        'REVOKE INSERT, UPDATE, DELETE ON mode_migration_run FROM '
        '"${db.runtimeRole}"',
      );
    }
  }

  static Future<void> _guards(
    StorageDatabase db, {
    required bool enabled,
  }) async {
    if (db.executor.dialect == SqlDialect.postgres && enabled) {
      await db.customStatement(
        r"""
CREATE OR REPLACE FUNCTION axioma_mode_fence() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN IF EXISTS(SELECT 1 FROM mode_migration_run WHERE state <> 'ready') THEN
RAISE EXCEPTION 'Installation is migration fenced'; END IF; IF TG_OP = 'DELETE' THEN RETURN OLD; END IF; RETURN NEW; END $$""",
      );
    }
    for (final table in db._catalog.values.where(
      (t) => !t.actualTableName.startsWith('mode_'),
    )) {
      final name = table.actualTableName;
      for (final op in ['INSERT', 'UPDATE', 'DELETE']) {
        final trigger = '${name}_mode_${op.toLowerCase()}';
        if (db.executor.dialect == SqlDialect.sqlite) {
          if (enabled) {
            await db.customStatement(
              'CREATE TRIGGER IF NOT EXISTS "$trigger" BEFORE $op ON "$name" '
              'WHEN EXISTS(SELECT 1 FROM mode_migration_run WHERE '
              "state <> 'ready') "
              "BEGIN SELECT RAISE(ABORT, 'Installation is "
              "migration fenced'); END",
            );
          } else {
            await db.customStatement('DROP TRIGGER IF EXISTS "$trigger"');
          }
        } else {
          await db.customStatement(
            'DROP TRIGGER IF EXISTS "$trigger" ON "$name"',
          );
          if (enabled) {
            await db.customStatement(
              'CREATE TRIGGER "$trigger" BEFORE $op ON "$name" '
              'FOR EACH ROW EXECUTE FUNCTION axioma_mode_fence()',
            );
          }
        }
      }
    }
  }
}
