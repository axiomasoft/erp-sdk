import 'dart:convert';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/src/db/axioma_database.dart' show AxiomaDatabase;
import 'package:axioma_data/src/migrations/deployment_persistence.dart';
import 'package:axioma_data/src/schema/schema_module.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Internal factory for the host's dedicated deployment capability.
ModeMigration createModeMigration(
  DeploymentPersistence store,
  AxiomaDatabase database,
) => ModeMigration._(store, database);

/// Host-installed durable migration control. Business tables keep their owners.
final class ModeMigrationSchemaModule extends SchemaModule {
  /// Declares the host-managed durable ETL control table.
  const ModeMigrationSchemaModule({this.installAt, this.upgradeAt});

  /// Host forward-install position for a pre-migration-control database.
  final int? installAt;

  /// Optional host upgrade position adding `placement_epoch` and
  /// `pii_vault_bundle` to pre-existing `mode_migration_run` tables.
  final int? upgradeAt;
  @override
  List<SchemaMigration> get migrations => [
    if (installAt != null)
      SchemaMigration(
        schemaVersion: installAt!,
        moduleVersion: 1,
        changes: tables.map(CreateTable.new),
      ),
    if (upgradeAt != null)
      SchemaMigration(
        schemaVersion: upgradeAt!,
        moduleVersion: 2,
        changes: const [
          AddColumn(
            'mode_migration_run',
            SchemaColumn('placement_epoch', StorageType.int64, nullable: true),
          ),
          AddColumn(
            'mode_migration_run',
            SchemaColumn('pii_vault_bundle', StorageType.text, nullable: true),
          ),
        ],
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
        SchemaColumn('placement_epoch', StorageType.int64, nullable: true),
        SchemaColumn('pii_vault_bundle', StorageType.text, nullable: true),
      ],
      primaryKey: ['id'],
    ),
  ];
}

/// PostgreSQL idempotent upsert SQL patterns for `cmd_receipt` under FORCE RLS
/// (Trap T14: avoids silent empty result from `ON CONFLICT DO NOTHING`).
abstract final class CmdReceiptUpsertSql {
  /// PG 16–18 conflict clause returning the existing or inserted receipt row.
  static const String pgOnConflictDoUpdateClause =
      'ON CONFLICT ("org_id", "command_key", "idempotency_key") '
      'DO UPDATE SET "receipt_version" = "cmd_receipt"."receipt_version" '
      'RETURNING *';

  /// PG 19 native conflict clause avoiding dead-tuple write amplification.
  static const String pg19OnConflictDoSelectForUpdateClause =
      'ON CONFLICT ("org_id", "command_key", "idempotency_key") '
      'DO SELECT FOR UPDATE RETURNING *';

  /// PG 16–18 compatible idempotent upsert returning the existing or inserted
  /// receipt row in one round-trip.
  static const String pgOnConflictDoUpdateReturning =
      'INSERT INTO "cmd_receipt" '
      '("id", "org_id", "created_at", "command_key", "idempotency_key", '
      '"fingerprint", "receipt_version", "state", "result") '
      r'VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9) '
      '$pgOnConflictDoUpdateClause';

  /// PostgreSQL 19 native `ON CONFLICT DO SELECT FOR UPDATE RETURNING *`
  /// pattern avoiding dead-tuple write amplification on replay hits (`T14`).
  static const String pg19OnConflictDoSelectForUpdateReturning =
      'INSERT INTO "cmd_receipt" '
      '("id", "org_id", "created_at", "command_key", "idempotency_key", '
      '"fingerprint", "receipt_version", "state", "result") '
      r'VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9) '
      '$pg19OnConflictDoSelectForUpdateClause';

  /// Selects the `ON CONFLICT ... RETURNING *` clause for [serverMajorVersion].
  static String conflictClauseForMajorVersion(int serverMajorVersion) =>
      serverMajorVersion >= 19
      ? pg19OnConflictDoSelectForUpdateClause
      : pgOnConflictDoUpdateClause;

  /// Selects the PG 19 native `DO SELECT FOR UPDATE RETURNING *` statement when
  /// [serverMajorVersion] >= 19, falling back to `DO UPDATE ... RETURNING *`.
  static String forServerMajorVersion(int serverMajorVersion) =>
      serverMajorVersion >= 19
      ? pg19OnConflictDoSelectForUpdateReturning
      : pgOnConflictDoUpdateReturning;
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
  ModeMigration._(this._store, this._database);

  final AxiomaDatabase _database;
  final DeploymentPersistence _store;
  static const _disposable = {
    'lic_state',
    'sync_authority',
    'sys_runtime_lineage',
    'sys_projection_state',
    'fin_balance_projection',
    'tax_payer_state',
    'rpt_rollup',
    'rpt_rollup_snapshot',
    'rpt_rollup_state',
    'sys_telemetry',
  };
  List<SchemaTable> get _tables =>
      _store.tables.values
          .where(
            (t) =>
                !t.name.startsWith('mode_') &&
                !_disposable.contains(t.name) &&
                !t.name.startsWith('telemetry_'),
          )
          .toList()
        ..sort((a, b) => a.name.compareTo(b.name));
  void _host() => _store.assertModeHost();

  String get _schema => sha256Hex(
    utf8.encode(
      CanonicalJson.canonicalize({
        'version': _store.schemaVersion,
        'tables': [
          for (final t in _tables)
            {
              'name': t.name,
              'tenant': t.tenant,
              'columns': [
                for (final c in t.columns)
                  {
                    'name': c.name,
                    'type': c.type.name,
                    'nullable': c.nullable,
                    'default': c.defaultValue,
                  },
              ],
              'pk': t.primaryKey,
              'temporal': t.temporalKey,
              'finance': t.financePolicy?.name,
              'refs': [
                for (final r in t.references)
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
      _store.rows('mode_migration_run');
  Future<Map<String, Object?>?> _run(String id) async {
    final rows = (await _runs()).where((r) => r['id'] == id).toList();
    return rows.isEmpty ? null : rows.single;
  }

  Future<void> _control(
    MigrationSnapshot snapshot,
    String state, {
    String checkpoint = '[]',
  }) async {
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
      'placement_epoch': data['placement_epoch'],
      'pii_vault_bundle': data['pii_vault_bundle'],
    };
    await _store.writeControl(
      values,
      exists: await _run(snapshot.migrationId) != null,
    );
  }

  Future<void> _lockTables() => _store.lockTables(_tables.map((t) => t.name));

  Future<List<Map<String, Object?>>> _rows(
    SchemaTable table,
    String org,
  ) async {
    final rows =
        (await _store.exportRows(table.name, org))
            .map(
              (r) => {
                for (final c in table.columns)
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
    return _store.transaction(() async {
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
        tables[table.name] = await _rows(
          table,
          orgId.value.toString(),
        );
      }
      // Users are global identities, but only tenant-referenced users belong
      // in this export. Password credentials are provisioned independently.
      final userIds = <Object?>{};
      for (final table in _tables) {
        for (final ref in table.references.where(
          (r) => r.table == 'core_user',
        )) {
          for (final row in tables[table.name]! as List) {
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
          _tables.map((t) => t.name),
        )) {
      throw StateError('Migration table coverage mismatch');
    }
    for (final table in _tables) {
      for (final row
          in (payload[table.name]! as List).cast<Map<String, Object?>>()) {
        if (!row.keys.toSet().containsAll(
              table.columns.map((c) => c.name),
            ) ||
            row.length != table.columns.length ||
            (row['org_id'] != null && row['org_id'] != snapshot.orgId) ||
            (table.name == 'core_organization' &&
                row['id'] != snapshot.orgId)) {
          throw StateError('Foreign or malformed snapshot row');
        }
      }
    }
    return _store.transaction(() async {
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
        final all = await _store.rows(table.name);
        final wanted = (payload[table.name]! as List)
            .map(CanonicalJson.canonicalize)
            .toSet();
        if (table.tenant && all.isNotEmpty) {
          throw StateError('Target has tenant business rows');
        }
        if (all.any(
          (row) => !wanted.contains(
            CanonicalJson.canonicalize({
              for (final c in table.columns)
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
    return _store.transaction(() async {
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
      await _store.fences(enabled: false);
      // Bind transaction-local tenant GUCs (`axioma.org_id`) so SECURITY
      // DEFINER `axioma_ledger_guard` triggers (`fin_append`, `fin_balance`)
      // see the migrated organization's rows under FORCE RLS.
      await _database
          .forOrganization(OrgId(Ulid.parse(snapshot.orgId)))
          .transaction(() async {});
      // FK cycles, superseded-version forward references and financial children
      // must be checked only after the complete logical snapshot is present.
      await _store.copyConstraints(_tables, deferred: true);
      final payload = (snapshot._data['tables']! as Map)
          .cast<String, Object?>();
      // Entry children remain in the same PG transaction as their parents.
      final order = _tables.toList()
        ..sort(
          (a, b) =>
              (a.financePolicy == FinanceTablePolicy.entry
                      ? -1
                      : a.financePolicy == FinanceTablePolicy.line ||
                            a.financePolicy == FinanceTablePolicy.group
                      ? 1
                      : 0)
                  .compareTo(
                    b.financePolicy == FinanceTablePolicy.entry
                        ? -1
                        : b.financePolicy == FinanceTablePolicy.line ||
                              b.financePolicy == FinanceTablePolicy.group
                        ? 1
                        : 0,
                  ),
        );
      final done = <String>[];
      for (final t in order) {
        final existing = (await _store.rows(t.name))
            .map(
              (r) => CanonicalJson.canonicalize({
                for (final c in t.columns)
                  c.name: c.type == StorageType.blob && r[c.name] != null
                      ? {'base64': base64Encode(r[c.name]! as List<int>)}
                      : r[c.name],
              }),
            )
            .toSet();
        for (final item in payload[t.name]! as List) {
          final row = (item as Map).cast<String, Object?>();
          if (existing.contains(CanonicalJson.canonicalize(row))) continue;
          final decoded = {
            for (final c in t.columns)
              c.name: c.type == StorageType.blob && row[c.name] != null
                  ? base64Decode((row[c.name]! as Map)['base64']! as String)
                  : row[c.name],
          };
          await _store.insert(t.name, decoded);
        }
        done.add(t.name);
        await _control(snapshot, 'staging', checkpoint: jsonEncode(done));
        await progress?.call(t.name);
      }
      await _store.copyConstraints(_tables, deferred: false);
      await _control(snapshot, 'copied', checkpoint: jsonEncode(done));
      await _store.fences(enabled: true);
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
    return _store.transaction(() async {
      await _lockTables();
      final run = await _run(snapshot.migrationId);
      if (run == null ||
          run['snapshot_digest'] != snapshot.digest ||
          !{'copied', 'verified'}.contains(run['state'])) {
        throw StateError('Complete copied snapshot required');
      }
      await _compare(snapshot);
      await _store.fences(enabled: false);
      // Only disposable tables can change during projection rebuilding.
      await rebuild(_database);
      await _compare(snapshot);
      await _store.fences(enabled: true);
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
      final all = await _store.rows(t.name);
      if (all.any(
        (r) =>
            (r['org_id'] != null && r['org_id'] != snapshot.orgId) ||
            (t.name == 'core_organization' && r['id'] != snapshot.orgId),
      )) {
        throw StateError('Foreign tenant appeared in staging');
      }
      final rows = await _rows(t, snapshot.orgId);
      final m = manifest[t.name]! as Map;
      if (m['count'] != rows.length ||
          m['sha256'] !=
              sha256Hex(utf8.encode(CanonicalJson.canonicalize(rows)))) {
        throw StateError('Target verification mismatch: ${t.name}');
      }
    }
    if (_store.tables.containsKey('fin_journal_entry')) {
      final lines = await _rows(
        _store.tables['fin_journal_line']!,
        snapshot.orgId,
      );
      final entries = await _rows(
        _store.tables['fin_journal_entry']!,
        snapshot.orgId,
      );
      final groups = await _rows(
        _store.tables['fin_posting_group']!,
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
    return _store.transaction(() async {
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
}
