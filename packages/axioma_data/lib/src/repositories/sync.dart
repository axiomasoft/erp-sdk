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
      _tenantWrite(_db, _access.orgId, 'sync:$orgId', body);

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
