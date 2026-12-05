import 'dart:convert';
import 'dart:typed_data';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/src/commands/command_registry.dart';
import 'package:axioma_core/src/commands/middleware/command_middleware.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Persisted command result used by in-memory test adapters.
final class StoredResult {
  const StoredResult._(this._result);

  /// Captures either branch of a typed command result.
  static StoredResult of<T>(Result<T> result) => StoredResult._(result);

  final Result<Object?> _result;

  /// Reconstitutes the result expected by the registered command.
  Result<R> asResult<R>() => switch (_result) {
    Ok(:final value) => Result.ok(value as R),
    Err(:final failure) => Result.failure(failure),
  };
}

/// Owns serialization and atomic effect/audit/receipt completion. A find/put
/// pair cannot implement this guarantee. Production hosts use data's
/// CommandStore for BOTH this port and AuditSink (ADR-109).
// ignore: one_member_abstracts
abstract interface class IdempotencyStore {
  /// Atomic handlers roll back on Err/throw; other modes retain a pending
  /// receipt. Scope is org + command + key; mismatched fingerprints conflict.
  /// Implementations must coordinate independent connections/processes.
  Future<Result<R>> execute<R>(
    CommandContext context,
    String fingerprint,
    CommandNext<R> next,
  );
}

/// Binds retry identity to principal, schema revision and canonical payload.
final class IdempotencyMiddleware extends CommandMiddleware {
  /// Creates a completion stage.
  const IdempotencyMiddleware(this._store);

  final IdempotencyStore _store;

  /// Computes the canonical SHA-256 fingerprint for [spec] and [envelope].
  static String fingerprintFor(
    CommandSpec<Object?, Object?> spec,
    CommandEnvelope<Object?> envelope,
  ) => fingerprintFromParts(
    receiptVersion: spec.receiptVersion,
    completionName: spec.completion.name,
    commandKey: spec.key,
    envelope: envelope,
    canonicalPayload: spec.payloadJson(envelope.payload),
  );

  /// Computes the canonical SHA-256 fingerprint from explicit command metadata.
  static String fingerprintFromParts({
    required int receiptVersion,
    required String completionName,
    required String commandKey,
    required CommandEnvelope<Object?> envelope,
    required Object? canonicalPayload,
  }) => sha256Hex(
    Uint8List.fromList(
      utf8.encode(
        CanonicalJson.canonicalize({
          'fingerprint_version': 1,
          'receipt_version': receiptVersion,
          'completion': completionName,
          'command': commandKey,
          'org': envelope.orgId.value.toString(),
          'actor_kind': envelope.initiator.actorKind.name,
          'user': envelope.initiator.userId?.toString(),
          'plugin': envelope.initiator.pluginKey,
          'payload': canonicalPayload,
        }),
      ),
    ),
  );

  @override
  Future<Result<R>> invoke<R>(
    CommandContext context,
    CommandNext<R> next,
  ) async {
    final envelope = context.envelope;
    if (envelope.idempotencyKey?.isEmpty ?? false) {
      return Result.failure(
        ValidationFailure(
          code: 'COMMAND_KEY_EMPTY',
          message: 'Idempotency key cannot be empty',
        ),
      );
    }
    if (envelope.idempotencyKey == null &&
        context.spec.completion != CommandCompletion.atomic) {
      return Result.failure(
        ValidationFailure(
          code: 'COMMAND_KEY_REQUIRED',
          message: 'Non-atomic commands require a durable idempotency key',
        ),
      );
    }
    final String fingerprint;
    try {
      fingerprint = fingerprintFor(context.spec, envelope);
    } on Object {
      return Result.failure(
        ValidationFailure(
          code: 'COMMAND_PAYLOAD_NOT_PORTABLE',
          message: 'Command payload must have a canonical JSON representation',
        ),
      );
    }
    return _store.execute(context, fingerprint, next);
  }
}
