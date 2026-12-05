import 'dart:async';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/src/jobs/work_persistence.dart';
import 'package:axioma_data/src/schema/schema_module.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Internal composition factory, deliberately excluded from the public barrel.
DurableJobStorage createDurableJobStorage(
  WorkPersistence storage,
  DurableQueueKind kind,
  UlidGenerator ids,
) => DurableJobStorage._(storage, kind, ids);

/// Authoritative external epoch/effect anchor fetched outside the database
/// (control plane or OS keystore seal) to prevent PITR split-brain (`ADR-015`).
final class ExternalAuthorityAnchor {
  /// Creates an immutable external anchor snapshot for one organization.
  const ExternalAuthorityAnchor({
    required this.orgId,
    required this.expectedWriterEpoch,
    required this.highWaterEffectSeq,
    this.placementEpoch = 1,
    this.activeLineageId,
  });

  /// Target organization identifier.
  final String orgId;

  /// Minimum writer epoch required before external effects are permitted.
  final int expectedWriterEpoch;

  /// External high-water sequence of already-emitted effects.
  final int highWaterEffectSeq;

  /// Expected placement epoch for the organization.
  final int placementEpoch;

  /// Optional expected active writer lineage identifier.
  final String? activeLineageId;
}

/// Out-of-band anchor port consulted by [RuntimeAuthority] before enabling
/// external-effect workers (`INV-AUTH-FENCE-BEFORE-EFFECT`, `ADR-015`).
// Single-method external port contract prescribed by P0.2.
// ignore: one_member_abstracts
abstract interface class ExternalAuthorityAnchorPort {
  /// Reads the authoritative external epoch/high-water anchor for [orgId].
  Future<ExternalAuthorityAnchor> fetchAnchor(String orgId);
}

/// Finite persistence owners sharing scheduling/CAS mechanics, not domain FSMs.
enum DurableQueueKind {
  /// Serialized fiscal intent and append-only driver evidence.
  fiscal,

  /// Independent non-fiscal printer jobs.
  receipt,

  /// Deferred assistant proposals requiring fresh confirmation.
  assistant,
}

String _jobTable(DurableQueueKind kind) => switch (kind) {
  DurableQueueKind.fiscal => 'fiscal_job',
  DurableQueueKind.receipt => 'receipt_print_job',
  DurableQueueKind.assistant => 'ai_pending_action',
};
String _journalTable(DurableQueueKind kind) => switch (kind) {
  DurableQueueKind.fiscal => 'fiscal_journal',
  DurableQueueKind.receipt => 'receipt_print_journal',
  DurableQueueKind.assistant => 'ai_pending_action_journal',
};

/// Portable queue schema reused by the three concrete owning modules.
List<SchemaTable> durableQueueTables(DurableQueueKind kind) {
  SchemaColumn text(String name) => SchemaColumn(name, StorageType.text);
  SchemaColumn integer(String name, {int? defaultValue}) =>
      SchemaColumn(name, StorageType.int64, defaultValue: defaultValue);
  final job = _jobTable(kind);
  final journal = _journalTable(kind);
  final orgReference = SchemaReference(
    table: 'core_organization',
    columns: ['org_id'],
    targetColumns: ['id'],
  );
  return [
    SchemaTable(
      name: job,
      tenant: true,
      columns: [
        text('id'),
        text('org_id'),
        text('device_id'),
        text('idempotency_key'),
        text('correlation_id'),
        text('actor_id'),
        text('intent'),
        text('state'),
        text('result'),
        integer('revision'),
        integer('attempt_count', defaultValue: 0),
        integer('created_at'),
        integer('updated_at'),
        integer('next_attempt_at'),
      ],
      references: [orgReference],
      indexes: [
        SchemaIndex('${job}_key', [
          'org_id',
          'device_id',
          'idempotency_key',
        ], unique: true),
        SchemaIndex('${job}_state', ['org_id', 'state', 'next_attempt_at']),
        SchemaIndex('${job}_org_id', ['org_id', 'id'], unique: true),
      ],
    ),
    SchemaTable(
      name: journal,
      tenant: true,
      columns: [
        text('id'),
        text('org_id'),
        text('job_id'),
        integer('sequence'),
        text('state'),
        text('payload'),
        text('correlation_id'),
        integer('recorded_at'),
      ],
      references: [
        orgReference,
        SchemaReference(
          table: job,
          columns: ['org_id', 'job_id'],
          targetColumns: ['org_id', 'id'],
        ),
      ],
      indexes: [
        SchemaIndex('${journal}_sequence', [
          'org_id',
          'job_id',
          'sequence',
        ], unique: true),
      ],
    ),
  ];
}

/// Immutable intent plus independently evolving state/result.
final class DurableJob {
  DurableJob._(Map<String, Object?> row)
    : id = row['id']! as String,
      orgId = row['org_id']! as String,
      deviceId = row['device_id']! as String,
      idempotencyKey = row['idempotency_key']! as String,
      actorId = row['actor_id']! as String,
      correlationId = row['correlation_id']! as String,
      state = row['state']! as String,
      revision = row['revision']! as int,
      attemptCount = (row['attempt_count'] as int?) ?? 0,
      intent = row['intent']! as String,
      result = row['result']! as String,
      nextAttemptAt = row['next_attempt_at']! as int;

  /// Persisted job identity.
  final String id;

  /// Fixed tenant.
  final String orgId;

  /// Fixed driver/endpoint binding.
  final String deviceId;

  /// Business dedup key, independent of attempts.
  final String idempotencyKey;

  /// Authenticated human initiator.
  final String actorId;

  /// Original command trace.
  final String correlationId;

  /// Domain-owned FSM state.
  final String state;

  /// Compare-and-set revision.
  final int revision;

  /// Number of dispatch attempts (preserved unchanged when parked by kill
  /// switch).
  final int attemptCount;

  /// Canonical immutable input snapshot, detached when decoded by the owner.
  final String intent;

  /// Canonical state evidence, independent of intent.
  final String result;

  /// UTC retry schedule in milliseconds.
  final int nextAttemptAt;
}

/// SQL-owned durable jobs with immutable intents and transactional journal/CAS.
final class DurableJobStorage {
  DurableJobStorage._(this._storage, this.kind, this._ids);

  /// Job state parked by a kill switch without consuming retry attempts.
  static const String parkedByKillSwitch = 'PARKED_BY_KILL_SWITCH';

  final UlidGenerator _ids;
  final WorkPersistence _storage;

  /// Finite owning namespace; callers cannot name arbitrary tables.
  final DurableQueueKind kind;

  /// Immutable host tenant.
  String get orgId => _storage.orgId;
  String get _table => _jobTable(kind);

  /// Atomic domain intent creation, CAS updates and append-only journal writes.
  Future<T> transaction<T>(Future<T> Function() body) =>
      _storage.transaction(body);

  /// Acquires transaction-scoped locks on deduplicated, sorted [keys] (T08).
  Future<void> lockOrderedKeys(Iterable<String> keys) =>
      _storage.lockOrderedKeys(keys);

  /// Creates or returns an exactly identical business intent.
  Future<DurableJob> create({
    required String id,
    required String deviceId,
    required String key,
    required String actorId,
    required String correlationId,
    required Map<String, Object?> intent,
    required String state,
    required DateTime now,
  }) {
    Ulid.parse(id);
    Ulid.parse(deviceId);
    Ulid.parse(actorId);
    CorrelationId.parse(correlationId);
    final wire = CanonicalJson.canonicalize(intent);
    if (wire.length > 262144 ||
        key.isEmpty ||
        key.length > 256 ||
        state.isEmpty ||
        state.length > 64 ||
        !now.isUtc) {
      throw ArgumentError('Invalid durable intent');
    }
    return transaction(() async {
      final old = (await _storage.rows(
        _table,
        field: 'idempotency_key',
        value: key,
      )).where((r) => r['device_id'] == deviceId).singleOrNull;
      if (old != null) {
        if (old['intent'] != wire ||
            old['actor_id'] != actorId ||
            old['correlation_id'] != correlationId) {
          throw StateError('Durable intent idempotency collision');
        }
        return DurableJob._(old);
      }
      final row = <String, Object?>{
        'id': id,
        'org_id': orgId,
        'device_id': deviceId,
        'idempotency_key': key,
        'actor_id': actorId,
        'correlation_id': correlationId,
        'intent': wire,
        'state': state,
        'result': '{}',
        'revision': 0,
        'attempt_count': 0,
        'created_at': now.millisecondsSinceEpoch,
        'updated_at': now.millisecondsSinceEpoch,
        'next_attempt_at': 0,
      };
      await _storage.insert(_table, row);
      await _append(DurableJob._(row), state, '{}', now, sequence: 0);
      return DurableJob._(row);
    });
  }

  /// Reads an existing immutable business intent before repeated preparation.
  Future<DurableJob?> byKey(String deviceId, String key) =>
      transaction(() async {
        final rows = await _storage.rows(
          _table,
          field: 'idempotency_key',
          value: key,
        );
        final row = rows.where((r) => r['device_id'] == deviceId).singleOrNull;
        return row == null ? null : DurableJob._(row);
      });

  /// Reads only the bound organization's job.
  Future<DurableJob?> get(String id) => transaction(() async {
    final rows = await _storage.rows(_table, field: 'id', value: id);
    return rows.isEmpty ? null : DurableJob._(rows.single);
  });

  /// Bounded worker scan; callers select their own finite FSM states.
  Future<List<DurableJob>> pending(
    Set<String> states,
    DateTime now, {
    int limit = 100,
    String? deviceId,
  }) => transaction(() async {
    if (limit < 1 || limit > 100) throw RangeError.range(limit, 1, 100);
    final rows = await _storage.pending(
      _table,
      states,
      now,
      limit: limit,
      deviceId: deviceId,
    );
    return rows.map(DurableJob._).toList();
  });

  /// Compare-and-set state and journal in one transaction; intent cannot
  /// change. Parking in [parkedByKillSwitch] never increments `attempt_count`.
  Future<DurableJob> transition(
    DurableJob expected,
    String state, {
    required Map<String, Object?> result,
    required DateTime now,
    DateTime? nextAttempt,
    bool incrementAttempt = true,
  }) {
    final wire = CanonicalJson.canonicalize(result);
    if (expected.orgId != orgId ||
        state.isEmpty ||
        state.length > 64 ||
        wire.length > 262144 ||
        !now.isUtc) {
      throw ArgumentError('Invalid job transition');
    }
    final isKillSwitchPark = state == parkedByKillSwitch;
    return transaction(() async {
      final current = await get(expected.id);
      if (current == null ||
          current.revision != expected.revision ||
          current.state != expected.state) {
        throw StateError('Stale job revision');
      }
      final nextAttemptCount = (isKillSwitchPark || !incrementAttempt)
          ? current.attemptCount
          : current.attemptCount + 1;
      await _storage.update(_table, current.id, {
        'state': state,
        'revision': current.revision + 1,
        'attempt_count': nextAttemptCount,
        'result': wire,
        'updated_at': now.millisecondsSinceEpoch,
        'next_attempt_at': nextAttempt?.millisecondsSinceEpoch ?? 0,
      });
      await _append(current, state, wire, now, sequence: current.revision + 1);
      return (await get(current.id))!;
    });
  }

  /// Parks a job in [parkedByKillSwitch] without incrementing `attempt_count`.
  Future<DurableJob> parkByKillSwitch(
    DurableJob expected, {
    required Map<String, Object?> reason,
    required DateTime now,
    DateTime? nextAttempt,
  }) => transition(
    expected,
    parkedByKillSwitch,
    result: reason,
    now: now,
    nextAttempt: nextAttempt,
    incrementAttempt: false,
  );

  Future<void> _append(
    DurableJob job,
    String state,
    String wire,
    DateTime now, {
    required int sequence,
  }) => _storage.insert(_journalTable(kind), {
    'id': _ids.next().toString(),
    'org_id': orgId,
    'job_id': job.id,
    'sequence': sequence,
    'state': state,
    'payload': wire,
    'correlation_id': job.correlationId,
    'recorded_at': now.millisecondsSinceEpoch,
  });

  /// Append-only driver/recovery evidence, scoped to the job and tenant.
  Future<List<Map<String, Object?>>> journal(String id) => transaction(
    () async =>
        (await _storage.rows(
          _journalTable(kind),
          field: 'job_id',
          value: id,
        )).map(Map<String, Object?>.unmodifiable).toList()..sort(
          (a, b) => (a['sequence']! as int).compareTo(b['sequence']! as int),
        ),
  );
}

/// Durable fencing registry. Partitions never elect a replacement authority.
final class RuntimeAuthoritySchemaModule extends SchemaModule {
  /// Declares `sync_authority` and `sys_runtime_lineage`, with an optional
  /// [upgradeAt] migration step for pre-existing (`BASE_SHA`) databases.
  RuntimeAuthoritySchemaModule({this.upgradeAt});

  /// Optional host schema version upgrading a pre-P0.2 database with
  /// `sys_runtime_lineage` and `sync_authority` epoch columns.
  final int? upgradeAt;

  @override
  String get key => 'runtime_authority';
  @override
  List<String> get dependencies => ['core'];
  @override
  Set<String> get prefixes => {'sync_', 'sys_runtime_'};
  @override
  List<SchemaMigration> get migrations => upgradeAt == null
      ? const []
      : [
          SchemaMigration(
            schemaVersion: upgradeAt!,
            moduleVersion: 2,
            changes: [
              CreateTable(tables.last),
              const AddColumn(
                'sync_authority',
                SchemaColumn(
                  'writer_epoch',
                  StorageType.int64,
                  defaultValue: 1,
                ),
              ),
              const AddColumn(
                'sync_authority',
                SchemaColumn(
                  'high_water_effect_seq',
                  StorageType.int64,
                  defaultValue: 0,
                ),
              ),
            ],
          ),
        ];
  @override
  List<SchemaTable> get tables => [
    SchemaTable(
      name: 'sync_authority',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('resource', StorageType.text),
        SchemaColumn('node_id', StorageType.text),
        SchemaColumn('token', StorageType.text),
        SchemaColumn('writer_epoch', StorageType.int64, defaultValue: 1),
        SchemaColumn(
          'high_water_effect_seq',
          StorageType.int64,
          defaultValue: 0,
        ),
      ],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('sync_authority_resource', [
          'org_id',
          'resource',
        ], unique: true),
      ],
    ),
    SchemaTable(
      name: 'sys_runtime_lineage',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('lineage_id', StorageType.text),
        SchemaColumn('db_writer_epoch', StorageType.int64, defaultValue: 1),
        SchemaColumn(
          'last_external_effect_seq',
          StorageType.int64,
          defaultValue: 0,
        ),
        SchemaColumn('high_water_hlc', StorageType.text),
        SchemaColumn(
          'fenced_read_only',
          StorageType.boolean,
          defaultValue: false,
        ),
        SchemaColumn('updated_at', StorageType.int64),
      ],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('sys_runtime_lineage_org_idx', ['org_id'], unique: true),
      ],
    ),
  ];
}

/// Private-constructor fencing capability issued by the trusted storage host.
final class RuntimeAuthority {
  RuntimeAuthority._(
    this._storage,
    this.resource,
    this.nodeId,
    this._token,
    this._anchorPort,
    Clock? clock,
  ) : _clock = clock ?? const SystemClock();
  final WorkPersistence _storage;
  final String _token;
  ExternalAuthorityAnchorPort? _anchorPort;
  Clock _clock;
  final _tails = <String, Future<void>>{};
  var _active = 0;
  var _releasing = false;
  var _fencedReadOnly = false;
  var _anchorVerified = false;

  /// Fixed tenant.
  String get orgId => _storage.orgId;

  /// Venue or device binding selected by trusted product composition.
  final String resource;

  /// Enrolled authority node.
  final String nodeId;

  /// Whether external anchor verification has fenced this instance read-only.
  bool get isFencedReadOnly => _fencedReadOnly;

  /// Attaches an out-of-band [ExternalAuthorityAnchorPort] that [verify] and
  /// [runExclusive] consult automatically before permitting any effect.
  void attachAnchor(ExternalAuthorityAnchorPort anchorPort, {Clock? clock}) {
    _anchorPort = anchorPort;
    if (clock != null) _clock = clock;
    _anchorVerified = false;
  }

  /// Opens a tenant writer transaction on this authority's storage boundary.
  Future<T> transaction<T>(Future<T> Function() body) =>
      _storage.transaction(body);

  /// Acquires deadlock-free transaction locks on deduplicated, sorted [keys].
  ///
  /// Must be called inside an active [transaction] or [runWithOrderedKeys]
  /// so transaction-scoped advisory locks remain held across protected work.
  Future<void> lockOrderedKeys(Iterable<String> keys) =>
      _storage.lockOrderedKeys(keys);

  /// Runs [body] inside a single transaction while holding canonical,
  /// deadlock-free locks on deduplicated, sorted [keys] (T08).
  Future<T> runWithOrderedKeys<T>(
    Iterable<String> keys,
    Future<T> Function() body,
  ) => _storage.transaction(() async {
    await _storage.lockOrderedKeys(keys);
    return body();
  });

  /// Records or updates the local database lineage row (`sys_runtime_lineage`).
  Future<void> recordLineage({
    required String id,
    required String lineageId,
    required int dbWriterEpoch,
    required int lastExternalEffectSeq,
    required String highWaterHlc,
    required DateTime now,
    bool fencedReadOnly = false,
  }) => _storage.transaction(() async {
    final existing = await _storage.rows('sys_runtime_lineage');
    if (existing.isEmpty) {
      await _storage.insert('sys_runtime_lineage', {
        'id': id,
        'org_id': orgId,
        'lineage_id': lineageId,
        'db_writer_epoch': dbWriterEpoch,
        'last_external_effect_seq': lastExternalEffectSeq,
        'high_water_hlc': highWaterHlc,
        'fenced_read_only': fencedReadOnly,
        'updated_at': now.millisecondsSinceEpoch,
      });
    } else {
      await _storage.update(
        'sys_runtime_lineage',
        existing.single['id']! as String,
        {
          'lineage_id': lineageId,
          'db_writer_epoch': dbWriterEpoch,
          'last_external_effect_seq': lastExternalEffectSeq,
          'high_water_hlc': highWaterHlc,
          'fenced_read_only': fencedReadOnly,
          'updated_at': now.millisecondsSinceEpoch,
        },
      );
    }
    _fencedReadOnly = fencedReadOnly;
    _anchorVerified = false;
  });

  /// Reads the persisted `sys_runtime_lineage` row for this organization.
  Future<Map<String, Object?>?> readLineage() => _storage.transaction(() async {
    final rows = await _storage.rows('sys_runtime_lineage');
    if (rows.isEmpty) return null;
    return Map<String, Object?>.unmodifiable(rows.single);
  });

  /// Verifies the local database lineage against [anchorPort] (`ADR-015`).
  ///
  /// When `db_writer_epoch < anchor.expectedWriterEpoch` or
  /// `last_external_effect_seq < anchor.highWaterEffectSeq`, persists
  /// `fenced_read_only = true` in `sys_runtime_lineage` and returns `false`.
  Future<bool> verifyWithAnchor(
    ExternalAuthorityAnchorPort anchorPort, {
    required DateTime now,
  }) async {
    final anchor = await anchorPort.fetchAnchor(orgId);
    if (anchor.orgId != orgId) {
      throw StateError('External authority anchor organization mismatch');
    }
    return _storage.transaction(() async {
      final lineageRows = await _storage.rows('sys_runtime_lineage');
      if (lineageRows.length != 1) {
        _fencedReadOnly = true;
        _anchorVerified = false;
        return false;
      }
      final lineage = lineageRows.single;
      final dbEpoch = lineage['db_writer_epoch']! as int;
      final lastSeq = lineage['last_external_effect_seq']! as int;
      final alreadyFenced = lineage['fenced_read_only']! as bool;
      final lineageMismatch =
          anchor.activeLineageId != null &&
          lineage['lineage_id'] != anchor.activeLineageId;
      final stale =
          dbEpoch < anchor.expectedWriterEpoch ||
          lastSeq < anchor.highWaterEffectSeq ||
          lineageMismatch;
      if (stale || alreadyFenced) {
        if (!alreadyFenced) {
          await _storage.update(
            'sys_runtime_lineage',
            lineage['id']! as String,
            {
              'fenced_read_only': true,
              'updated_at': now.millisecondsSinceEpoch,
            },
          );
        }
        _fencedReadOnly = true;
        _anchorVerified = false;
        return false;
      }
      final authRows = await _storage.rows(
        'sync_authority',
        field: 'resource',
        value: resource,
      );
      if (authRows.length != 1 ||
          authRows.single['token'] != _token ||
          authRows.single['node_id'] != nodeId) {
        _fencedReadOnly = true;
        _anchorVerified = false;
        return false;
      }
      _fencedReadOnly = false;
      _anchorVerified = true;
      return true;
    });
  }

  /// Serializes device/worker bindings without blocking unrelated endpoints.
  Future<T> runExclusive<T>(String binding, Future<T> Function() body) async {
    if (_fencedReadOnly ||
        _releasing ||
        (_tails.length >= 128 && !_tails.containsKey(binding))) {
      throw StateError('Authority unavailable');
    }
    final previous = _tails[binding] ?? Future<void>.value();
    final done = Completer<void>();
    _tails[binding] = done.future;
    _active++;
    try {
      await previous;
      await verify();
      return await body();
    } finally {
      _active--;
      done.complete();
      if (identical(_tails[binding], done.future)) {
        unawaited(_tails.remove(binding));
      }
    }
  }

  /// Checks persistent fencing and external anchor verification before each
  /// mutation/device boundary (`INV-AUTH-FENCE-BEFORE-EFFECT`). Fails closed
  /// whenever external anchor verification has not succeeded or
  /// `sys_runtime_lineage` is absent/fenced.
  Future<void> verify() async {
    if (_fencedReadOnly) {
      throw StateError('Authority fenced read-only');
    }
    final anchorPort = _anchorPort;
    if (anchorPort != null) {
      final ok = await verifyWithAnchor(anchorPort, now: _clock.nowUtc());
      if (!ok) {
        throw StateError('Authority fenced read-only by external anchor');
      }
      return;
    }
    if (!_anchorVerified) {
      throw StateError(
        'Authority requires external anchor verification before effects',
      );
    }
    await _storage.transaction(() async {
      if (_fencedReadOnly) {
        throw StateError('Authority fenced read-only');
      }
      final lineageRows = await _storage.rows('sys_runtime_lineage');
      if (lineageRows.length != 1) {
        _fencedReadOnly = true;
        _anchorVerified = false;
        throw StateError(
          'Authority requires persisted lineage and external anchor '
          'verification',
        );
      }
      if (lineageRows.single['fenced_read_only'] == true) {
        _fencedReadOnly = true;
        _anchorVerified = false;
        throw StateError('Authority fenced read-only');
      }
      final rows = await _storage.rows(
        'sync_authority',
        field: 'resource',
        value: resource,
      );
      if (rows.length != 1 ||
          rows.single['token'] != _token ||
          rows.single['node_id'] != nodeId) {
        throw StateError('Authority fenced');
      }
    });
  }

  /// Explicit host shutdown; no automatic timeout/heartbeat takeover exists.
  Future<void> release() async {
    if (_active != 0 || _releasing) {
      throw StateError('Authority has active operations');
    }
    _releasing = true;
    await _storage.transaction(() async {
      final rows = await _storage.rows(
        'sync_authority',
        field: 'resource',
        value: resource,
      );
      if (rows.length != 1 ||
          rows.single['token'] != _token ||
          rows.single['node_id'] != nodeId) {
        throw StateError('Authority fenced');
      }
      await _storage.releaseAuthority(resource, _token);
    });
  }
}

/// Internal factory: host supplies a storage capability, never a transport.
Future<RuntimeAuthority> createRuntimeAuthority(
  WorkPersistence storage,
  String resource,
  String node,
  UlidGenerator ids, {
  ExternalAuthorityAnchorPort? anchorPort,
  Clock? clock,
}) {
  Ulid.parse(node);
  if (!RegExp(r'^[a-z][a-z0-9_.:-]{0,127}$').hasMatch(resource)) {
    throw ArgumentError('Invalid authority resource');
  }
  return storage.transaction(() async {
    if ((await storage.rows(
      'sync_authority',
      field: 'resource',
      value: resource,
    )).isNotEmpty) {
      throw StateError('Authority already claimed; split-brain denied');
    }
    final token = ids.next().toString();
    await storage.insert(
      'sync_authority',
      {
        'id': ids.next().toString(),
        'org_id': storage.orgId,
        'resource': resource,
        'node_id': node,
        'token': token,
        'writer_epoch': 1,
        'high_water_effect_seq': 0,
      },
    );
    return RuntimeAuthority._(
      storage,
      resource,
      node,
      token,
      anchorPort,
      clock,
    );
  });
}
