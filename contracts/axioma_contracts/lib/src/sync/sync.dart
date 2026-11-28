import 'dart:convert';

import 'package:axioma_contracts/src/context/axioma_context.dart';
import 'package:axioma_contracts/src/events/correlation.dart';
import 'package:axioma_contracts/src/values/ulid.dart';

/// Explicit domain conflict semantics. Financial records are append-only.
enum ConflictPolicy {
  /// Immutable source: identical repeat is a no-op, divergence is denied.
  appendOnly,

  /// Explicitly permitted mutable records use the deterministic H9 tuple.
  lastWriteWins,

  /// Domain owner supplies a reviewed deterministic resolver.
  custom,
}

/// Portable H9 item; retries never replace its identity or business snapshot.
final class SyncInboundItem {
  /// Validates and freezes data before it crosses an asynchronous boundary.
  SyncInboundItem({
    required this.id,
    required this.orgId,
    required this.idempotencyKey,
    required this.itemType,
    required this.aggregateId,
    required this.schemaVersion,
    required Map<String, Object?> payload,
    required this.originNodeId,
    required this.originDeviceId,
    required this.originSessionId,
    required this.logicalVersion,
    required this.entityUpdatedAt,
    required this.tombstone,
    required this.correlationId,
    required this.createdAt,
    this.causationId,
  }) : payload = _freeze(payload, 0)! as Map<String, Object?> {
    for (final value in [
      id,
      orgId,
      aggregateId,
      originNodeId,
      originDeviceId,
      originSessionId,
    ]) {
      Ulid.parse(value);
    }
    CorrelationId.parse(correlationId);
    if (causationId != null) Ulid.parse(causationId!);
    if (idempotencyKey.isEmpty ||
        idempotencyKey.length > 256 ||
        !RegExp(r'^[a-z][a-z0-9_]*\.[a-z][a-z0-9_.]*$').hasMatch(itemType) ||
        itemType.length > 128 ||
        schemaVersion < 1 ||
        logicalVersion < 1 ||
        !entityUpdatedAt.isUtc ||
        !createdAt.isUtc ||
        utf8.encode(jsonEncode(this.payload)).length > 262144) {
      throw ArgumentError('Invalid H9 item');
    }
  }

  /// Strict H9 decode; unknown members and wrong primitive types are rejected.
  factory SyncInboundItem.fromJson(Map<String, Object?> json) {
    const fields = {
      'id',
      'orgId',
      'idempotencyKey',
      'itemType',
      'aggregateId',
      'schemaVersion',
      'payload',
      'originNodeId',
      'originDeviceId',
      'originSessionId',
      'logicalVersion',
      'entityUpdatedAt',
      'tombstone',
      'correlationId',
      'createdAt',
      'causationId',
    };
    if (json.keys.any((k) => !fields.contains(k)) ||
        !json.keys.toSet().containsAll(fields.difference({'causationId'}))) {
      throw const FormatException('Invalid H9 item fields');
    }
    try {
      return SyncInboundItem(
        id: json['id']! as String,
        orgId: json['orgId']! as String,
        idempotencyKey: json['idempotencyKey']! as String,
        itemType: json['itemType']! as String,
        aggregateId: json['aggregateId']! as String,
        schemaVersion: json['schemaVersion']! as int,
        payload: Map<String, Object?>.from(json['payload']! as Map),
        originNodeId: json['originNodeId']! as String,
        originDeviceId: json['originDeviceId']! as String,
        originSessionId: json['originSessionId']! as String,
        logicalVersion: json['logicalVersion']! as int,
        entityUpdatedAt: DateTime.parse(json['entityUpdatedAt']! as String),
        tombstone: json['tombstone']! as bool,
        correlationId: json['correlationId']! as String,
        createdAt: DateTime.parse(json['createdAt']! as String),
        causationId: json['causationId'] as String?,
      );
    } on Object {
      throw const FormatException('Invalid H9 item values');
    }
  }

  /// Immutable transmission identity (ULID).
  final String id;

  /// Authenticated organization required both here and in the batch.
  final String orgId;

  /// Stable domain write identity.
  final String idempotencyKey;

  /// Registered namespaced domain type.
  final String itemType;

  /// Domain record identity.
  final String aggregateId;

  /// Independent version of the domain payload.
  final int schemaVersion;

  /// Detached JSON data; fixed-point/decimal values use integers or strings.
  final Map<String, Object?> payload;

  /// Enrolled origin node identity.
  final String originNodeId;

  /// Enrolled origin device identity.
  final String originDeviceId;

  /// Original authenticated session identity.
  final String originSessionId;

  /// Entity version, independent of device clocks.
  final int logicalVersion;

  /// Entity modification time used by LWW, never enqueue time.
  final DateTime entityUpdatedAt;

  /// Durable deletion marker.
  final bool tombstone;

  /// Original 32-hex trace identity.
  final String correlationId;

  /// UTC enqueue instant.
  final DateTime createdAt;

  /// Optional original command identity.
  final String? causationId;

  /// Complete stable wire representation; queue scheduling is not wire data.
  Map<String, Object?> toJson() => {
    'id': id,
    'orgId': orgId,
    'idempotencyKey': idempotencyKey,
    'itemType': itemType,
    'aggregateId': aggregateId,
    'schemaVersion': schemaVersion,
    'payload': payload,
    'originNodeId': originNodeId,
    'originDeviceId': originDeviceId,
    'originSessionId': originSessionId,
    'logicalVersion': logicalVersion,
    'entityUpdatedAt': entityUpdatedAt.toIso8601String(),
    'tombstone': tombstone,
    'correlationId': correlationId,
    'createdAt': createdAt.toIso8601String(),
    'causationId': causationId,
  };
}

Object? _freeze(Object? value, int depth) {
  if (depth > 16) throw ArgumentError('Sync payload exceeds depth budget');
  if (value == null || value is String || value is bool || value is int) {
    return value;
  }
  if (value is List && value.length <= 4096) {
    return List<Object?>.unmodifiable(value.map((v) => _freeze(v, depth + 1)));
  }
  if (value is Map &&
      value.length <= 4096 &&
      value.keys.every((k) => k is String)) {
    return Map<String, Object?>.unmodifiable({
      for (final entry in value.entries)
        entry.key as String: _freeze(entry.value, depth + 1),
    });
  }
  throw ArgumentError('Sync payload must contain bounded fixed-point JSON');
}

/// Owner implements domain application through the current transaction.
/// The trusted host supplies the context; wire data cannot select a principal.
abstract class SyncableEntity {
  /// Stable namespaced type.
  String get itemType;

  /// Latest supported payload version.
  int get schemaVersion;

  /// Declared mutable or immutable semantics.
  ConflictPolicy get conflictPolicy;

  /// Serializes a local domain snapshot before commit.
  Map<String, Object?> toSyncPayload(Object entity);

  /// Reads the actual domain head, including local writes not yet replicated.
  Future<SyncInboundItem?> current(AxiomaContext ctx, String aggregateId);

  /// Applies within the same transaction as the receiver inbox insertion.
  Future<void> applyRemote(AxiomaContext ctx, SyncInboundItem item);
}
