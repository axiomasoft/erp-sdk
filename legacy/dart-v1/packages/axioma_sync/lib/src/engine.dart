import 'dart:async';
import 'dart:math';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_sync/src/protocol.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Host-verified peer attributes, refreshed at every receiver boundary.
final class SyncPeer {
  /// Only the host authentication adapter constructs peer capabilities.
  SyncPeer({
    required this.orgId,
    required this.nodeId,
    required Iterable<String> allowedOrigins,
    required this.isActive,
  }) : allowedOrigins = Set.unmodifiable(allowedOrigins);

  /// Organization from verified credentials.
  final String orgId;

  /// Enrolled peer transport identity.
  final String nodeId;

  /// Enrolled original sources this peer is authorized to relay.
  final Set<String> allowedOrigins;

  /// Revocation/expiry decision at call time.
  final bool isActive;
}

/// Policy for scheduling without selecting a vendor connectivity plugin.
abstract class SyncStrategy {
  /// Background scheduling hint for the host scheduler.
  Duration get batchInterval => const Duration(seconds: 30);

  /// Bounded transaction/batch size.
  int get batchSize => 100;

  /// Reachability is still probed after this local availability decision.
  bool shouldSyncNow();
}

/// Custom resolution returns a winner; evidence and notification remain
/// mandatory.
abstract class ConflictResolver {
  /// Stable resolver identity recorded with the conflict.
  String get name;

  /// Does not mutate records or call I/O.
  bool keepRemote(SyncInboundItem local, SyncInboundItem remote);
}

/// One drain pass. Parked acceptance counts as delivered, never as applied.
final class SyncDrainReport {
  /// Immutable counters; offline passes do not touch the transport.
  const SyncDrainReport({
    required this.accepted,
    required this.retried,
    required this.dead,
    this.offline = false,
  });

  /// Accepted at the peer.
  final int accepted;

  /// Scheduled for a later attempt.
  final int retried;

  /// Retained for explicit intervention.
  final int dead;

  /// No network operation was attempted.
  final bool offline;
}

/// Tenant aggregate health, safe for host banners and operational telemetry.
final class SyncHealth {
  /// Contains no entity payload, principal or raw financial value.
  const SyncHealth({
    required this.online,
    required this.pending,
    required this.sending,
    required this.dead,
    required this.parked,
  });

  /// Explicit local availability decision, not a guarantee of reachability.
  final bool online;

  /// Awaiting peer acceptance.
  final int pending;

  /// Claimed operations requiring delivery/recovery.
  final int sending;

  /// Retained permanent failures requiring intervention.
  final int dead;

  /// Unknown plugin/schema payloads durably retained at this receiver.
  final int parked;
}

/// SDK orchestrator; domain adapters and network authentication are host-owned.
final class SyncEngine {
  /// Uses actual tenant storage and injected clock/identities.
  SyncEngine({
    required this.storage,
    required this.authority,
    required this.context,
    required this.clock,
    required this.ids,
    required this.nodeId,
    required this.transport,
    required this.strategy,
    required this.authenticatePeer,
    required this.notifyConflict,
    this.protocolVersion = 1,
    this.networkTimeout = const Duration(seconds: 10),
    Random? jitter,
    this.observability,
  }) : _jitter = jitter ?? Random.secure() {
    Ulid.parse(nodeId);
    if (protocolVersion < 1 ||
        strategy.batchSize < 1 ||
        strategy.batchSize > 100 ||
        networkTimeout <= Duration.zero) {
      throw ArgumentError('Invalid sync configuration');
    }
    _checkContext();
  }

  /// Trusted tenant storage capability.
  final SyncStorage storage;

  /// Private-constructor capability issued to the exclusive host authority.
  final RuntimeAuthority authority;

  /// Host context, refreshed on receive; wire data cannot manufacture it.
  final AxiomaContext Function() context;

  /// Injected UTC clock.
  final Clock clock;

  /// Host identity generator.
  final UlidGenerator ids;

  /// Enrolled sender identity.
  final String nodeId;

  /// Authenticated transport implementation.
  final SyncTransport transport;

  /// Product scheduling/availability policy.
  final SyncStrategy strategy;

  /// Host authentication of this exact peer request, including revocation.
  final SyncPeer Function() authenticatePeer;

  /// Emits conflict events using durable conflict ID as a dedup identity.
  final Future<void> Function(Map<String, Object?> conflict) notifyConflict;

  /// Current independent wire version lane.
  final int protocolVersion;

  /// A stalled peer cannot hold a drain indefinitely.
  final Duration networkTimeout;

  /// Optional host opt-in disposable sink; audit remains independent.
  final ObservabilitySink? observability;
  final _health = StreamController<SyncHealth>.broadcast();

  /// Updates after receiver and sender boundaries; no domain contents exposed.
  Stream<SyncHealth> get health => _health.stream;

  /// Stops only this engine's operational stream, not durable host authority.
  Future<void> close() => _health.close();

  /// Refreshes health without interfering with a committed business operation.
  Future<void> refreshHealth({SyncInboundItem? cause}) async {
    try {
      final counts = await storage.healthCounts();
      if (!_health.isClosed) {
        _health.add(
          SyncHealth(
            online: strategy.shouldSyncNow(),
            pending: counts['pending']!,
            sending: counts['sending']!,
            dead: counts['dead']!,
            parked: counts['parked']!,
          ),
        );
      }
      observability?.record(
        TelemetryEvent(
          signal: TelemetrySignal.metric,
          level: counts['dead']! > 0
              ? TelemetryLevel.error
              : TelemetryLevel.info,
          code: 'sync.health',
          context: TelemetryContext(
            correlationId: cause == null
                ? ids.next()
                : CorrelationId.parse(cause.correlationId).toUlid(),
            causationId: cause?.causationId == null
                ? null
                : Ulid.parse(cause!.causationId!),
          ),
          occurredAt: clock.nowUtc(),
          fields: {
            'pending': counts['pending']!,
            'sending': counts['sending']!,
            'dead': counts['dead']!,
            'parked': counts['parked']!,
            'online': strategy.shouldSyncNow(),
          },
        ),
      );
    } on Object {
      // Disposable observability cannot undo or mask a durable domain commit.
    }
  }

  final Random _jitter;
  final _adapters = <String, SyncableEntity>{};
  final _resolvers = <String, ConflictResolver>{};
  bool _draining = false;

  AxiomaContext _checkContext() {
    final ctx = context();
    if (authority.orgId != storage.orgId ||
        authority.nodeId != nodeId ||
        !ctx.session.isAuthenticated ||
        ctx.session.orgId?.value.toString() != storage.orgId ||
        !storage.owns(ctx.data)) {
      throw StateError('Invalid sync host context');
    }
    return ctx;
  }

  /// Registration occurs at the domain owner; duplicate types are rejected.
  void registerAdapter(SyncableEntity adapter, {ConflictResolver? resolver}) {
    if (_adapters.containsKey(adapter.itemType) ||
        adapter.schemaVersion < 1 ||
        !RegExp(
          r'^[a-z][a-z0-9_]*\.[a-z][a-z0-9_.]*$',
        ).hasMatch(adapter.itemType) ||
        (adapter.conflictPolicy == ConflictPolicy.custom && resolver == null)) {
      throw ArgumentError('Invalid or duplicate sync adapter');
    }
    _adapters[adapter.itemType] = adapter;
    if (resolver != null) _resolvers[adapter.itemType] = resolver;
  }

  /// Disabled domains retain their incoming payloads for future replay.
  void unregisterAdapter(String type) {
    _adapters.remove(type);
    _resolvers.remove(type);
  }

  /// Enqueues an already frozen domain snapshot in the active write
  /// transaction.
  Future<void> enqueue(SyncInboundItem item) {
    _checkContext();
    final adapter = _adapters[item.itemType];
    if (adapter == null || item.schemaVersion != adapter.schemaVersion) {
      throw StateError('Unregistered outbound schema');
    }
    return storage.enqueue(item, adapter.conflictPolicy);
  }

  /// A sender crash leaves claimed data durable; exclusive host restarts
  /// recover it.
  Future<void> recover() =>
      authority.runExclusive('sync:$nodeId', storage.recoverSending);

  /// Executes network I/O outside all storage transactions.
  Future<SyncDrainReport> drainOnce() =>
      authority.runExclusive('sync:$nodeId', _drain);

  Future<SyncDrainReport> _drain() async {
    if (_draining) throw StateError('Sync drain already running');
    _draining = true;
    try {
      _checkContext();
      if (!strategy.shouldSyncNow()) {
        return const SyncDrainReport(
          accepted: 0,
          retried: 0,
          dead: 0,
          offline: true,
        );
      }
      bool reachable;
      try {
        reachable = await transport.probe().timeout(networkTimeout);
      } on Object {
        reachable = false;
      }
      if (!reachable) {
        return const SyncDrainReport(accepted: 0, retried: 0, dead: 0);
      }
      final batch = await storage.claim(strategy.batchSize, clock.nowUtc());
      if (batch.isEmpty) {
        return const SyncDrainReport(accepted: 0, retried: 0, dead: 0);
      }
      SyncAck ack;
      try {
        ack = await transport
            .sendBatch(
              SyncEnvelope(
                syncProtocolVersion: protocolVersion,
                batchId: ids.next().toString(),
                correlationId: batch.first.item.correlationId,
                orgId: storage.orgId,
                originNodeId: nodeId,
                items: batch.map((r) => r.item),
              ),
            )
            .timeout(networkTimeout);
      } on SyncProtocolRejected catch (e) {
        ack = SyncAck({
          for (final row in batch)
            row.item.idempotencyKey: Rejected(e.code, retriable: e.retriable),
        });
      } on Object {
        ack = SyncAck({});
      }
      var accepted = 0;
      var retried = 0;
      var dead = 0;
      for (final row in batch) {
        final result = ack.items[row.item.idempotencyKey];
        if (result is Accepted || result is AcceptedParked) {
          await storage.accepted(row.item.id);
          accepted++;
          continue;
        }
        final permanent = result is Rejected && !result.retriable;
        final exhausted =
            row.policy != ConflictPolicy.appendOnly && row.attempts >= 9;
        final isDead = permanent || exhausted;
        final power = min(row.attempts + 1, 8);
        final seconds = min(5 * (1 << power), 900);
        final delay = (seconds * (0.8 + _jitter.nextDouble() * 0.4)).round();
        await storage.retry(
          row.item.id,
          next: clock.nowUtc().add(Duration(seconds: delay)),
          code: result is Rejected ? result.code : 'ack_missing',
          dead: isDead,
        );
        if (isDead) {
          dead++;
        } else {
          retried++;
        }
      }
      return SyncDrainReport(accepted: accepted, retried: retried, dead: dead);
    } finally {
      _draining = false;
      await refreshHealth();
    }
  }

  void _peer(SyncEnvelope envelope, SyncInboundItem item) {
    final peer = authenticatePeer();
    if (!peer.isActive ||
        peer.orgId != storage.orgId ||
        envelope.orgId != peer.orgId ||
        envelope.originNodeId != peer.nodeId ||
        item.orgId != peer.orgId ||
        !peer.allowedOrigins.contains(item.originNodeId)) {
      throw const _PeerDenied();
    }
    _checkContext();
  }

  /// Decodes version first, verifies host principal, then atomically applies
  /// each item.
  Future<SyncAck> receive(String wire) async {
    await authority.verify();
    final envelope = SyncEnvelope.decode(wire, currentVersion: protocolVersion);
    final results = <String, SyncItemAck>{};
    for (final item in envelope.items) {
      try {
        _peer(envelope, item);
        results[item.idempotencyKey] = await storage.transaction(() async {
          _peer(envelope, item);
          await authority.verify();
          final old = await storage.inbox(item.idempotencyKey);
          if (old != null) {
            if (CanonicalJson.canonicalize(old.item.toJson()) !=
                CanonicalJson.canonicalize(item.toJson())) {
              return const Rejected('idempotency_collision', retriable: false);
            }
            return _ack(old.status);
          }
          await storage.insertInbox(item, clock.nowUtc());
          final result = await _apply(item);
          await authority.verify();
          _peer(envelope, item);
          return result;
        });
      } on _PeerDenied {
        results[item.idempotencyKey] = const Rejected(
          'peer_denied',
          retriable: false,
        );
      } on Object {
        results[item.idempotencyKey] = const Rejected(
          'apply_denied_or_failed',
          retriable: true,
        );
      }
    }
    await deliverConflictEvents();
    await refreshHealth(cause: envelope.items.first);
    return SyncAck(results);
  }

  SyncItemAck _ack(String state) => switch (state) {
    'applied' => const Accepted(),
    'parked_unknown_plugin' => const AcceptedParked('unknown_plugin'),
    'parked_schema' => const AcceptedParked('schema_ahead'),
    'dead' => const Rejected('append_only_conflict', retriable: false),
    _ => const Rejected('inbox_incomplete', retriable: true),
  };

  Future<SyncItemAck> _apply(SyncInboundItem item) async {
    final adapter = _adapters[item.itemType];
    if (adapter == null) {
      await storage.finishInbox(item.id, 'parked_unknown_plugin');
      return const AcceptedParked('unknown_plugin');
    }
    if (item.schemaVersion > adapter.schemaVersion) {
      await storage.finishInbox(item.id, 'parked_schema');
      return const AcceptedParked('schema_ahead');
    }
    if (item.schemaVersion < adapter.schemaVersion - 1) {
      throw StateError('Unsupported domain schema');
    }
    final ctx = _checkContext();
    final local = await adapter.current(ctx, item.aggregateId);
    _checkContext();
    if (!identical(_adapters[item.itemType], adapter)) {
      throw StateError('Adapter changed during application');
    }
    var keepRemote = true;
    if (local != null) {
      if (local.orgId != item.orgId ||
          local.itemType != item.itemType ||
          local.aggregateId != item.aggregateId) {
        throw StateError('Foreign domain head');
      }
      final identicalPayload =
          CanonicalJson.canonicalize(local.payload) ==
              CanonicalJson.canonicalize(item.payload) &&
          local.tombstone == item.tombstone;
      if (adapter.conflictPolicy == ConflictPolicy.appendOnly) {
        if (!identicalPayload) {
          await storage.conflict(
            id: ids.next().toString(),
            local: local,
            remote: item,
            keepRemote: false,
            resolver: 'append_only_violation',
            now: clock.nowUtc(),
          );
          await storage.finishInbox(
            item.id,
            'dead',
            reason: 'append_only_conflict',
          );
          return const Rejected('append_only_conflict', retriable: false);
        }
        keepRemote = false;
      } else {
        final resolver = _resolvers[item.itemType];
        final version = item.logicalVersion.compareTo(local.logicalVersion);
        final time = item.entityUpdatedAt.compareTo(local.entityUpdatedAt);
        final node = item.originNodeId.compareTo(local.originNodeId);
        keepRemote = adapter.conflictPolicy == ConflictPolicy.custom
            ? resolver!.keepRemote(local, item)
            : (version != 0
                      ? version
                      : time != 0
                      ? time
                      : node) >
                  0;
        if (version == 0 && time == 0 && node == 0 && !identicalPayload) {
          throw StateError('Conflicting payload for one logical version');
        }
        if (!identicalPayload || version != 0 || time != 0 || node != 0) {
          await storage.conflict(
            id: ids.next().toString(),
            local: local,
            remote: item,
            keepRemote: keepRemote,
            resolver: resolver?.name ?? 'lww',
            now: clock.nowUtc(),
          );
        }
      }
    }
    if (keepRemote) await adapter.applyRemote(ctx, item);
    _checkContext();
    if (!identical(_adapters[item.itemType], adapter)) {
      throw StateError('Adapter disabled during application');
    }
    await storage.finishInbox(item.id, 'applied');
    return const Accepted();
  }

  /// Replay retains original identity/correlation and uses the same
  /// transaction.
  Future<void> replayParked(String type) async {
    _checkContext();
    for (final row in await storage.parked(type)) {
      await storage.transaction(() async {
        _checkContext();
        final current = await storage.inbox(row.item.idempotencyKey);
        if (current != null && current.status.startsWith('parked_')) {
          await _apply(current.item);
        }
      });
    }
    await deliverConflictEvents();
  }

  /// At-least-once event delivery survives a crash after domain commit.
  Future<void> deliverConflictEvents() async {
    for (final conflict in await storage.pendingConflicts()) {
      try {
        await notifyConflict(conflict);
        await storage.conflictNotified(conflict['id']! as String);
      } on Object {
        return;
      }
    }
  }
}

final class _PeerDenied implements Exception {
  const _PeerDenied();
}
