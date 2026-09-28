import 'dart:async';

import 'package:axioma_contracts/axioma_contracts.dart';

import 'package:axioma_core/src/commands/middleware/command_middleware.dart';

/// Persisted command result used to answer retries without re-execution.
final class StoredResult {
  const StoredResult._(this._result);

  /// Captures either branch of a typed command result.
  static StoredResult of<T>(Result<T> result) => StoredResult._(result);

  final Result<dynamic> _result;

  /// Reconstitutes the result expected by the registered command.
  Result<R> asResult<R>() => switch (_result) {
    Ok(:final value) => Result.ok(value as R),
    Err(:final failure) => Result.failure(failure),
  };
}

/// Storage port implemented by the data layer.
abstract interface class IdempotencyStore {
  /// Finds a result in the command/org namespace.
  Future<StoredResult?> find(String key, String commandKey, OrgId orgId);

  /// Persists a successful result in the command/org namespace.
  Future<void> put(
    String key,
    String commandKey,
    OrgId orgId,
    StoredResult result,
  );
}

/// Returns stored successes for retries and stores only new successes.
final class IdempotencyMiddleware extends CommandMiddleware {
  /// Creates an idempotency stage.
  const IdempotencyMiddleware(this._store);

  final IdempotencyStore _store;
  // Buses sharing a store also share the per-key lock. Durable cross-process
  // serialization remains the responsibility of the host storage transaction.
  static final _tails = Expando<Map<(OrgId, String, String), Future<void>>>();

  @override
  Future<Result<R>> invoke<R>(
    CommandContext context,
    CommandNext<R> next,
  ) async {
    final envelope = context.envelope;
    final key = envelope.idempotencyKey;
    if (key == null) return next();
    final identity = (envelope.orgId, context.spec.key, key);
    final tails = _tails[_store] ??= {};
    final previous = tails[identity];
    final finished = Completer<void>();
    tails[identity] = finished.future;
    try {
      if (previous != null) await previous;
      final hit = await _store.find(key, context.spec.key, envelope.orgId);
      if (hit != null) return hit.asResult<R>();
      final result = await next();
      if (result.isOk) {
        await _store.put(
          key,
          context.spec.key,
          envelope.orgId,
          StoredResult.of(result),
        );
      }
      return result;
    } finally {
      finished.complete();
      if (identical(tails[identity], finished.future)) {
        unawaited(tails.remove(identity));
      }
    }
  }
}
