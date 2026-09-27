part of '../db/axioma_database.dart';

/// Tenant-scoped durable H9 queues. SQL never escapes this capability.
final class SyncStorage {
  SyncStorage._(this._access);
  final OrgDataAccess _access;
  StorageDatabase get _db => _access.database._db;

  /// Organization authenticated by the host, never selected by wire data.
  String get orgId => _access.orgId.value.toString();

  /// Rejects domain contexts that would apply through a different transaction.
  bool owns(DataAccess data) => identical(data, _access);

  /// Whether enqueue participates in a caller-owned domain transaction.
  bool get inTransaction {
    // Drift supplies transaction identity through this engine.
    // ignore: invalid_use_of_internal_member
    return !identical(_db.resolvedEngine, _db);
  }

  /// Acquires the database writer before reading an inbox key.
  Future<T> transaction<T>(Future<T> Function() body) =>
      _access.transaction(() async {
        if (_db.executor.dialect == SqlDialect.sqlite) {
          await _db.customStatement(
            'UPDATE core_organization SET period_locked_until = '
            'period_locked_until WHERE id=?',
            [orgId],
          );
        } else {
          await _db._dialectAdapter.lockPlugin('sync:$orgId');
        }
        return body();
      });

  Future<List<Map<String, Object?>>> _rows(
    String name, {
    String? field,
    Object? value,
  }) async {
    final query = _db.select(_db._table(name))
      ..where(
        (t) =>
            t.columnsByName['org_id']!.equals(orgId) &
            (field == null
                ? const Constant(true)
                : t.columnsByName[field]!.equals(value!)),
      )
      ..orderBy([(t) => OrderingTerm(expression: t.columnsByName['id']!)]);
    return query.get();
  }

  Future<void> _update(
    String name,
    String id,
    Map<String, Object?> values,
  ) async {
    final table = _db._table(name);
    await (_db.update(table)..where(
          (t) =>
              t.columnsByName['org_id']!.equals(orgId) &
              t.columnsByName['id']!.equals(id),
        ))
        .write(
          RawValuesInsertable({
            for (final e in values.entries) e.key: Variable<Object>(e.value),
          }),
        );
  }

  void _check(SyncInboundItem item) {
    if (item.orgId != orgId) throw ArgumentError('Foreign sync organization');
  }

  /// Domain commit and immutable outbox insertion share the outer transaction.
  Future<void> enqueue(SyncInboundItem item, ConflictPolicy policy) async {
    _check(item);
    if (!inTransaction) throw StateError('Enqueue requires domain transaction');
    final existing = await _rows(
      'sync_outbox',
      field: 'idempotency_key',
      value: item.idempotencyKey,
    );
    final wire = CanonicalJson.canonicalize(item.toJson());
    if (existing.isNotEmpty) {
      if (existing.single['payload'] != wire ||
          existing.single['policy'] != policy.name) {
        throw StateError('Outbox idempotency collision');
      }
      return;
    }
    await _db._dialectAdapter.insert(_db._table('sync_outbox'), {
      'id': item.id,
      'org_id': orgId,
      'idempotency_key': item.idempotencyKey,
      'item_type': item.itemType,
      'aggregate_id': item.aggregateId,
      'logical_version': item.logicalVersion,
      'payload': wire,
      'policy': policy.name,
      'status': 'pending',
      'attempt_count': 0,
      'next_attempt_at': null,
      'last_error': null,
      'created_at': item.createdAt.millisecondsSinceEpoch,
    });
  }

  /// Claims at most one head per aggregate, preserving ordering under failure.
  Future<List<StoredSyncItem>> claim(int limit, DateTime now) =>
      transaction(() async {
        if (limit < 1 || limit > 100) throw RangeError.range(limit, 1, 100);
        final pg = _db.executor.dialect == SqlDialect.postgres;
        final orgBind = pg ? r'$1' : '?';
        final timeBind = pg ? r'$2' : '?';
        final limitBind = pg ? r'$3' : '?';
        // The anti-join considers every unsynced predecessor, including dead,
        // sending and not-yet-due heads. A poison item cannot be overtaken.
        final rows = await _db
            .customSelect(
              'SELECT o.* FROM sync_outbox o WHERE o.org_id=$orgBind '
              "AND o.status='pending' "
              'AND (o.next_attempt_at IS NULL OR o.next_attempt_at<=$timeBind) '
              'AND NOT EXISTS (SELECT 1 FROM sync_outbox p '
              'WHERE p.org_id=o.org_id AND p.item_type=o.item_type '
              "AND p.aggregate_id=o.aggregate_id AND p.status<>'synced' "
              'AND (p.logical_version<o.logical_version OR '
              '(p.logical_version=o.logical_version AND p.id<o.id))) '
              'ORDER BY o.logical_version,o.id LIMIT $limitBind',
              variables: [
                Variable<String>(orgId),
                Variable<int>(now.millisecondsSinceEpoch),
                Variable<int>(limit),
              ],
            )
            .get();
        final chosen = <StoredSyncItem>[];
        for (final result in rows) {
          final row = result.data;
          await _update('sync_outbox', row['id']! as String, {
            'status': 'sending',
          });
          chosen.add(StoredSyncItem._(row));
        }
        return chosen;
      });

  /// Startup recovery; caller must hold exclusive authority for this sender.
  Future<void> recoverSending() => transaction(() async {
    for (final row in await _rows(
      'sync_outbox',
      field: 'status',
      value: 'sending',
    )) {
      await _update('sync_outbox', row['id']! as String, {'status': 'pending'});
    }
  });

  /// Accepted storage at the peer is the sole automatic delivery transition.
  Future<void> accepted(String id) => transaction(() async {
    final rows = await _rows('sync_outbox', field: 'id', value: id);
    if (rows.isEmpty || rows.single['status'] != 'sending') {
      throw StateError('Unclaimed sync acknowledgement');
    }
    await _update('sync_outbox', id, {'status': 'synced', 'last_error': null});
  });

  /// Keeps failed items durably, including infinite append-only transient
  /// retry.
  Future<void> retry(
    String id, {
    required DateTime next,
    required String code,
    required bool dead,
  }) => transaction(() async {
    final rows = await _rows('sync_outbox', field: 'id', value: id);
    if (rows.isEmpty || rows.single['status'] != 'sending') {
      throw StateError('Unclaimed sync retry');
    }
    await _update('sync_outbox', id, {
      'status': dead ? 'dead' : 'pending',
      'attempt_count': (rows.single['attempt_count']! as int) + 1,
      'next_attempt_at': next.millisecondsSinceEpoch,
      'last_error': code,
    });
  });

  /// Bounded aggregate-only operational counters; payloads never leave storage.
  Future<Map<String, int>> healthCounts() => transaction(() async {
    final bind = _db.executor.dialect == SqlDialect.postgres ? r'$1' : '?';
    final counts = <String, int>{
      'pending': 0,
      'sending': 0,
      'dead': 0,
      'parked': 0,
    };
    final out = await _db
        .customSelect(
          'SELECT status,COUNT(*) AS depth FROM sync_outbox '
          'WHERE org_id=$bind GROUP BY status',
          variables: [Variable<String>(orgId)],
        )
        .get();
    for (final row in out) {
      final status = row.data['status']! as String;
      if (counts.containsKey(status)) {
        counts[status] = row.data['depth']! as int;
      }
    }
    final inbox = await _db
        .customSelect(
          'SELECT COUNT(*) AS depth FROM sync_inbox WHERE org_id=$bind '
          "AND status IN ('parked_unknown_plugin','parked_schema')",
          variables: [Variable<String>(orgId)],
        )
        .get();
    counts['parked'] = inbox.single.data['depth']! as int;
    return Map.unmodifiable(counts);
  });

  /// Immutable snapshots for diagnostics and replay, without raw SQL.
  Future<List<StoredSyncItem>> outbox() => transaction(
    () async => (await _rows('sync_outbox')).map(StoredSyncItem._).toList(),
  );

  /// Reads a retained peer key inside the receiver transaction.
  Future<StoredSyncInbox?> inbox(String key) async {
    if (!inTransaction) throw StateError('Inbox requires receiver transaction');
    final rows = await _rows(
      'sync_inbox',
      field: 'idempotency_key',
      value: key,
    );
    return rows.isEmpty ? null : StoredSyncInbox._(rows.single);
  }

  /// Inserts receipt before domain application; an application throw rolls
  /// back.
  Future<void> insertInbox(SyncInboundItem item, DateTime now) async {
    _check(item);
    if (!inTransaction) throw StateError('Inbox requires receiver transaction');
    await _db._dialectAdapter.insert(_db._table('sync_inbox'), {
      'id': item.id,
      'org_id': orgId,
      'idempotency_key': item.idempotencyKey,
      'item_type': item.itemType,
      'payload': CanonicalJson.canonicalize(item.toJson()),
      'received_at': now.millisecondsSinceEpoch,
      'status': 'pending',
      'reason': null,
    });
  }

  /// Completes an inbox record in the domain transaction.
  Future<void> finishInbox(String id, String status, {String? reason}) async {
    if (!inTransaction ||
        !const {
          'applied',
          'parked_unknown_plugin',
          'parked_schema',
          'dead',
        }.contains(status)) {
      throw StateError('Invalid inbox transition');
    }
    await _update('sync_inbox', id, {'status': status, 'reason': reason});
  }

  /// Parked data is never automatically pruned; replay follows stable ULID
  /// order.
  Future<List<StoredSyncInbox>> parked(String itemType) => transaction(
    () async => (await _rows('sync_inbox', field: 'item_type', value: itemType))
        .where((r) => (r['status']! as String).startsWith('parked_'))
        .map(StoredSyncInbox._)
        .toList(),
  );

  /// Appends the conflict and notification intent atomically with domain apply.
  Future<void> conflict({
    required String id,
    required SyncInboundItem local,
    required SyncInboundItem remote,
    required bool keepRemote,
    required String resolver,
    required DateTime now,
  }) async {
    _check(local);
    _check(remote);
    if (!inTransaction) {
      throw StateError('Conflict requires receiver transaction');
    }
    await _db._dialectAdapter.insert(_db._table('sync_conflict_log'), {
      'id': id,
      'org_id': orgId,
      'item_type': remote.itemType,
      'aggregate_id': remote.aggregateId,
      'local_payload': CanonicalJson.canonicalize(local.toJson()),
      'remote_payload': CanonicalJson.canonicalize(remote.toJson()),
      'resolution': keepRemote ? 'kept_remote' : 'kept_local',
      'resolver': resolver,
      'correlation_id': remote.correlationId,
      'created_at': now.millisecondsSinceEpoch,
    });
  }

  /// Durable notification outbox; consumers acknowledge after event delivery.
  Future<List<Map<String, Object?>>> pendingConflicts() =>
      transaction(() async {
        final delivered = (await _rows(
          'sync_conflict_delivery',
        )).map((r) => r['conflict_id']).toSet();
        return (await _rows('sync_conflict_log'))
            .where((r) => !delivered.contains(r['id']))
            .map(Map<String, Object?>.unmodifiable)
            .toList();
      });

  /// Acknowledges event delivery without modifying conflict evidence.
  Future<void> conflictNotified(String id) => transaction(() async {
    if ((await _rows('sync_conflict_log', field: 'id', value: id)).isEmpty) {
      throw StateError('Unknown conflict notification');
    }
    if ((await _rows(
      'sync_conflict_delivery',
      field: 'conflict_id',
      value: id,
    )).isNotEmpty) {
      return;
    }
    await _db._dialectAdapter.insert(_db._table('sync_conflict_delivery'), {
      'id': id,
      'org_id': orgId,
      'conflict_id': id,
    });
  });
}

/// Outbox head and internal scheduling metadata, detached from database rows.
final class StoredSyncItem {
  StoredSyncItem._(Map<String, Object?> row)
    : item = SyncInboundItem.fromJson(
        Map<String, Object?>.from(jsonDecode(row['payload']! as String) as Map),
      ),
      policy = ConflictPolicy.values.byName(row['policy']! as String),
      status = row['status']! as String,
      attempts = row['attempt_count']! as int;

  /// Stable business snapshot.
  final SyncInboundItem item;

  /// Domain conflict policy, independent of retry count.
  final ConflictPolicy policy;

  /// Persisted queue state.
  final String status;

  /// Previous failed attempts.
  final int attempts;
}

/// Retained receiver receipt; parking is acceptance of storage, not
/// application.
final class StoredSyncInbox {
  StoredSyncInbox._(Map<String, Object?> row)
    : item = SyncInboundItem.fromJson(
        Map<String, Object?>.from(jsonDecode(row['payload']! as String) as Map),
      ),
      status = row['status']! as String;

  /// Original immutable peer item.
  final SyncInboundItem item;

  /// Applied, parked or invariant-rejected status.
  final String status;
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
  SchemaColumn integer(String name) => SchemaColumn(name, StorageType.int64);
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

  /// Canonical immutable input snapshot, detached when decoded by the owner.
  final String intent;

  /// Canonical state evidence, independent of intent.
  final String result;

  /// UTC retry schedule in milliseconds.
  final int nextAttemptAt;
}

/// SQL-owned durable jobs with immutable intents and transactional journal/CAS.
final class DurableJobStorage {
  DurableJobStorage._(this._access, this.kind, this._ids);
  final UlidGenerator _ids;
  final OrgDataAccess _access;

  /// Finite owning namespace; callers cannot name arbitrary tables.
  final DurableQueueKind kind;

  /// Immutable host tenant.
  String get orgId => _access.orgId.value.toString();
  SyncStorage get _sync => SyncStorage._(_access);
  StorageDatabase get _db => _access.database._db;
  String get _table => _jobTable(kind);

  /// Atomic domain intent creation, CAS updates and append-only journal writes.
  Future<T> transaction<T>(Future<T> Function() body) =>
      _sync.transaction(body);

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
      final old = (await _sync._rows(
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
        'created_at': now.millisecondsSinceEpoch,
        'updated_at': now.millisecondsSinceEpoch,
        'next_attempt_at': 0,
      };
      await _db._dialectAdapter.insert(_db._table(_table), row);
      await _append(DurableJob._(row), state, '{}', now, sequence: 0);
      return DurableJob._(row);
    });
  }

  /// Reads an existing immutable business intent before repeated preparation.
  Future<DurableJob?> byKey(String deviceId, String key) =>
      transaction(() async {
        final rows = await _sync._rows(
          _table,
          field: 'idempotency_key',
          value: key,
        );
        final row = rows.where((r) => r['device_id'] == deviceId).singleOrNull;
        return row == null ? null : DurableJob._(row);
      });

  /// Reads only the bound organization's job.
  Future<DurableJob?> get(String id) => transaction(() async {
    final rows = await _sync._rows(_table, field: 'id', value: id);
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
    final q = _db.select(_db._table(_table))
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
      ..limit(limit);
    return (await q.get()).map(DurableJob._).toList();
  });

  /// Compare-and-set state and journal in one transaction; intent cannot
  /// change.
  Future<DurableJob> transition(
    DurableJob expected,
    String state, {
    required Map<String, Object?> result,
    required DateTime now,
    DateTime? nextAttempt,
  }) {
    final wire = CanonicalJson.canonicalize(result);
    if (expected.orgId != orgId ||
        state.isEmpty ||
        state.length > 64 ||
        wire.length > 262144 ||
        !now.isUtc) {
      throw ArgumentError('Invalid job transition');
    }
    return transaction(() async {
      final current = await get(expected.id);
      if (current == null ||
          current.revision != expected.revision ||
          current.state != expected.state) {
        throw StateError('Stale job revision');
      }
      await _sync._update(_table, current.id, {
        'state': state,
        'revision': current.revision + 1,
        'result': wire,
        'updated_at': now.millisecondsSinceEpoch,
        'next_attempt_at': nextAttempt?.millisecondsSinceEpoch ?? 0,
      });
      await _append(current, state, wire, now, sequence: current.revision + 1);
      return (await get(current.id))!;
    });
  }

  Future<void> _append(
    DurableJob job,
    String state,
    String wire,
    DateTime now, {
    required int sequence,
  }) => _db._dialectAdapter.insert(_db._table(_journalTable(kind)), {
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
        (await _sync._rows(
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
  @override
  String get key => 'runtime_authority';
  @override
  List<String> get dependencies => ['core'];
  @override
  Set<String> get prefixes => {'sync_'};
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
  ];
}

/// Private-constructor fencing capability issued by the trusted storage host.
final class RuntimeAuthority {
  RuntimeAuthority._(this._access, this.resource, this.nodeId, this._token);
  final OrgDataAccess _access;
  final String _token;
  final _tails = <String, Future<void>>{};
  var _active = 0;
  var _releasing = false;

  /// Fixed tenant.
  String get orgId => _access.orgId.value.toString();

  /// Venue or device binding selected by trusted product composition.
  final String resource;

  /// Enrolled authority node.
  final String nodeId;

  /// Serializes device/worker bindings without blocking unrelated endpoints.
  Future<T> runExclusive<T>(String binding, Future<T> Function() body) async {
    if (_releasing || (_tails.length >= 128 && !_tails.containsKey(binding))) {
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

  /// Checks persistent fencing before each mutation/device boundary.
  Future<void> verify() => SyncStorage._(_access).transaction(() async {
    final rows = await SyncStorage._(
      _access,
    )._rows('sync_authority', field: 'resource', value: resource);
    if (rows.length != 1 ||
        rows.single['token'] != _token ||
        rows.single['node_id'] != nodeId) {
      throw StateError('Authority fenced');
    }
  });

  /// Explicit host shutdown; no automatic timeout/heartbeat takeover exists.
  Future<void> release() async {
    if (_active != 0 || _releasing) {
      throw StateError('Authority has active operations');
    }
    _releasing = true;
    await SyncStorage._(_access).transaction(() async {
      await verify();
      final table = _access.database._db._table('sync_authority');
      await (_access.database._db.delete(table)..where(
            (t) =>
                t.columnsByName['org_id']!.equals(orgId) &
                t.columnsByName['resource']!.equals(resource) &
                t.columnsByName['token']!.equals(_token),
          ))
          .go();
    });
  }
}

Future<RuntimeAuthority> _claimAuthority(
  OrgDataAccess access,
  String resource,
  String node,
  UlidGenerator ids,
) {
  Ulid.parse(node);
  if (!RegExp(r'^[a-z][a-z0-9_.:-]{0,127}$').hasMatch(resource)) {
    throw ArgumentError('Invalid authority resource');
  }
  final storage = SyncStorage._(access);
  return storage.transaction(() async {
    if ((await storage._rows(
      'sync_authority',
      field: 'resource',
      value: resource,
    )).isNotEmpty) {
      throw StateError('Authority already claimed; split-brain denied');
    }
    final token = ids.next().toString();
    await access.database._db._dialectAdapter.insert(
      access.database._db._table('sync_authority'),
      {
        'id': ids.next().toString(),
        'org_id': storage.orgId,
        'resource': resource,
        'node_id': node,
        'token': token,
      },
    );
    return RuntimeAuthority._(access, resource, node, token);
  });
}
