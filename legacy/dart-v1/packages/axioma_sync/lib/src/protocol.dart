import 'dart:convert';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Authenticated host transport batch. Protocol version is checked first.
final class SyncEnvelope {
  /// Owns detached items; batches are bounded to 100 items and 4 MiB.
  SyncEnvelope({
    required this.syncProtocolVersion,
    required this.batchId,
    required this.correlationId,
    required this.orgId,
    required this.originNodeId,
    required Iterable<SyncInboundItem> items,
  }) : items = List.unmodifiable(items) {
    Ulid.parse(batchId);
    Ulid.parse(orgId);
    Ulid.parse(originNodeId);
    CorrelationId.parse(correlationId);
    if (syncProtocolVersion < 1 ||
        this.items.isEmpty ||
        this.items.length > 100 ||
        this.items.any((i) => i.orgId != orgId) ||
        this.items.map((i) => i.idempotencyKey).toSet().length !=
            this.items.length ||
        utf8.encode(encode()).length > 4194304) {
      throw ArgumentError('Invalid sync envelope');
    }
  }

  /// Independent transport lane.
  final int syncProtocolVersion;

  /// Sending attempt identity; never used for deduplication.
  final String batchId;

  /// Trace for this transfer; individual items retain their original traces.
  final String correlationId;

  /// One organization per batch.
  final String orgId;

  /// Enrolled sending node (may relay trusted origins).
  final String originNodeId;

  /// Immutable domain snapshots.
  final List<SyncInboundItem> items;

  /// Canonical H9 JSON.
  String encode() => CanonicalJson.canonicalize({
    'syncProtocolVersion': syncProtocolVersion,
    'batchId': batchId,
    'correlationId': correlationId,
    'orgId': orgId,
    'originNodeId': originNodeId,
    'items': items.map((i) => i.toJson()).toList(),
  });

  /// Checks the lane before decoding item payloads.
  static SyncEnvelope decode(String wire, {required int currentVersion}) {
    if (utf8.encode(wire).length > 4194304) {
      throw const FormatException('Sync batch exceeds byte budget');
    }
    final json = jsonDecode(wire);
    if (json is! Map<String, dynamic> || json['syncProtocolVersion'] is! int) {
      throw const FormatException('Invalid sync protocol header');
    }
    checkVersion(json['syncProtocolVersion']! as int, currentVersion);
    const fields = {
      'syncProtocolVersion',
      'batchId',
      'correlationId',
      'orgId',
      'originNodeId',
      'items',
    };
    if (json.keys.toSet().difference(fields).isNotEmpty ||
        !json.keys.toSet().containsAll(fields) ||
        json['items'] is! List ||
        (json['items']! as List).length > 100) {
      throw const FormatException('Invalid sync envelope fields');
    }
    try {
      return SyncEnvelope(
        syncProtocolVersion: json['syncProtocolVersion']! as int,
        batchId: json['batchId']! as String,
        correlationId: json['correlationId']! as String,
        orgId: json['orgId']! as String,
        originNodeId: json['originNodeId']! as String,
        items: (json['items']! as List).map(
          (i) => SyncInboundItem.fromJson(Map<String, Object?>.from(i! as Map)),
        ),
      );
    } on SyncProtocolRejected {
      rethrow;
    } on Object {
      throw const FormatException('Invalid sync envelope values');
    }
  }

  /// N/N-1 acceptance; future headers are never parked or applied.
  static void checkVersion(int version, int current) {
    if (current < 1) throw ArgumentError('Invalid current sync lane');
    if (version < current - 1 || version < 1) {
      throw const SyncProtocolRejected('protocol_too_old', retriable: false);
    }
    if (version > current) {
      throw const SyncProtocolRejected('protocol_too_new', retriable: true);
    }
  }
}

/// Whole-batch rejection before item interpretation.
final class SyncProtocolRejected implements Exception {
  /// Stable machine code; not a drop or acknowledgment.
  const SyncProtocolRejected(this.code, {required this.retriable});

  /// Compatibility error.
  final String code;

  /// Whether upgrading the receiver can resolve the error.
  final bool retriable;
}

/// Per-item acknowledgment of storage, application, or explicit denial.
sealed class SyncItemAck {
  const SyncItemAck();
}

/// Applied or identical accepted repeat.
final class Accepted extends SyncItemAck {
  /// Durable applied fact or identical accepted repeat.
  const Accepted();
}

/// Durably retained at the peer pending an adapter or payload upgrade.
final class AcceptedParked extends SyncItemAck {
  /// Explicit parking reason.
  const AcceptedParked(this.reason);

  /// `unknown_plugin` or `schema_ahead`.
  final String reason;
}

/// Item remains at the sender or is durably dead-lettered.
final class Rejected extends SyncItemAck {
  /// Machine code and explicit retry classification.
  const Rejected(this.code, {required this.retriable});

  /// Safe machine code, never a raw exception message.
  final String code;

  /// Known transient failure.
  final bool retriable;
}

/// No entry for a key means retry, never implicit acceptance.
final class SyncAck {
  /// Detaches acknowledgment membership.
  SyncAck(Map<String, SyncItemAck> items) : items = Map.unmodifiable(items);

  /// Each item has independent delivery evidence.
  final Map<String, SyncItemAck> items;
}

/// Transport owns TLS/authentication; network is outside domain transactions.
abstract class SyncTransport {
  /// Connectivity alone is insufficient; probe verified peer reachability.
  Future<bool> probe();

  /// Sends a bounded batch through the product's authenticated transport.
  Future<SyncAck> sendBatch(SyncEnvelope envelope);
}
