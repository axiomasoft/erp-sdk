import 'dart:async';
import 'dart:convert';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';
import 'package:axioma_data/src/commands/command_persistence.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Internal composition factory; only the safe host capability is exported.
CommandStore createCommandStore(
  CommandPersistence persistence,
  Clock clock,
  UlidGenerator ids,
) => CommandStore._(persistence, clock, ids);

/// Durable completion on SQLite/PostgreSQL. Bind this same object to both
/// idempotencyStoreProvider and auditSinkProvider. Handlers in atomic mode must
/// use this database; own-transaction/network handlers select another mode.
final class CommandStore implements IdempotencyStore, AuditSink {
  CommandStore._(this._persistence, this._clock, this._ids);
  final CommandPersistence _persistence;
  final Clock _clock;
  final UlidGenerator _ids;
  final Object _auditScope = Object();

  @override
  Future<void> record(AuditRecord record) async {
    final attempt = Zone.current[_auditScope];
    if (attempt is! _Attempt ||
        attempt.audit != null ||
        attempt.context.envelope.orgId != record.orgId ||
        attempt.context.envelope.commandId != record.commandId ||
        attempt.context.spec.key != record.commandKey) {
      throw StateError('Audit must belong to exactly one active command');
    }
    attempt.audit = record;
  }

  @override
  Future<Result<R>> execute<R>(
    CommandContext context,
    String fingerprint,
    CommandNext<R> next,
  ) async {
    if (_persistence.inTransaction) {
      throw StateError('Command completion requires an outer boundary');
    }
    final org = context.envelope.orgId;
    final key = context.envelope.idempotencyKey;
    final attempt = _Attempt(context);
    Future<Result<R>> invoke() =>
        runZoned(next, zoneValues: {_auditScope: attempt});
    Future<Map<String, Object?>?> lookup() async =>
        key == null ? null : _persistence.receipt(org, context.spec.key, key);
    try {
      if (context.spec.completion == CommandCompletion.atomic) {
        return await _persistence.transaction(org, () async {
          String? reservationId;
          if (key != null) {
            final candidateId = _ids.next().toString();
            final saved = await _persistence.upsertReceipt(
              _receipt(context, fingerprint, candidateId),
            );
            final isFresh =
                saved['id'] == candidateId && saved['state'] == 'pending';
            if (!isFresh) return _replay<R>(context, fingerprint, saved);
            reservationId = candidateId;
          }
          final result = await invoke();
          if (result case Err(:final failure)) throw _Rejected(failure);
          final wire = _encode(context, result.valueOrNull);
          final decoded = context.spec.resultFromJson(jsonDecode(wire)) as R;
          final auditId = reservationId ?? _ids.next().toString();
          await _writeAudit(attempt, auditId);
          if (reservationId != null) {
            await _persistence.complete(org, reservationId, wire);
          }
          return Result.ok(decoded);
        });
      }
      if (key == null) throw StateError('Non-atomic completion requires a key');
      final reservation = await _persistence.transaction(org, () async {
        final candidateId = _ids.next().toString();
        final saved = await _persistence.upsertReceipt(
          _receipt(context, fingerprint, candidateId),
        );
        final isFresh =
            saved['id'] == candidateId && saved['state'] == 'pending';
        if (!isFresh) {
          _checkFingerprint(fingerprint, saved);
          return (row: saved, fresh: false);
        }
        return (row: saved, fresh: true);
      });
      if (reservation.row['state'] == 'completed') {
        return _replay(context, fingerprint, reservation.row);
      }
      if (!reservation.fresh &&
          context.spec.completion == CommandCompletion.external) {
        if (!context.spec.hasRecovery) throw _Rejected(_recoveryRequired());
        context.isRecovery = true;
      }
      final result = await invoke();
      if (result.isErr) return result; // Pending is intentional, even on Err.
      final wire = _encode(context, result.valueOrNull);
      final decoded = context.spec.resultFromJson(jsonDecode(wire)) as R;
      return await _persistence.transaction(org, () async {
        final row = (await lookup())!;
        _checkFingerprint(fingerprint, row);
        if (row['state'] == 'completed') {
          return _replay(context, fingerprint, row);
        }
        await _writeAudit(attempt, row['id']! as String);
        await _persistence.complete(org, row['id']! as String, wire);
        return Result.ok(decoded);
      });
    } on _Rejected catch (error) {
      return Result.failure(error.failure);
    }
  }

  Map<String, Object?> _receipt(
    CommandContext context,
    String fingerprint,
    String id, {
    String state = 'pending',
    String? result,
  }) => {
    'id': id,
    'org_id': context.envelope.orgId.value.toString(),
    'created_at': _clock.nowUtc().microsecondsSinceEpoch,
    'command_key': context.spec.key,
    'idempotency_key': context.envelope.idempotencyKey,
    'fingerprint': fingerprint,
    'receipt_version': context.spec.receiptVersion,
    'state': state,
    'result': result,
  };

  String _encode(CommandContext context, Object? value) =>
      CanonicalJson.canonicalize(context.spec.resultJson(value));

  void _checkFingerprint(String expected, Map<String, Object?> row) {
    if (row['fingerprint'] != expected) {
      throw _Rejected(
        ConflictFailure(message: 'Idempotency key payload/principal mismatch'),
      );
    }
  }

  Result<R> _replay<R>(
    CommandContext context,
    String fingerprint,
    Map<String, Object?> row,
  ) {
    _checkFingerprint(fingerprint, row);
    if (row['state'] != 'completed') throw _Rejected(_recoveryRequired());
    if (row['receipt_version'] != context.spec.receiptVersion) {
      throw _Rejected(
        ConflictFailure(message: 'Unsupported command receipt version'),
      );
    }
    return Result.ok(
      context.spec.resultFromJson(jsonDecode(row['result']! as String)) as R,
    );
  }

  Future<void> _writeAudit(_Attempt attempt, String id) async {
    final audit = attempt.audit;
    if (audit == null) {
      throw StateError('Bind CommandStore as the command AuditSink');
    }
    await _persistence.audit(audit, id);
  }

  InfraFailure _recoveryRequired() => InfraFailure(
    message: 'Pending external command requires reconciliation',
    retryable: false,
    details: const {'recovery_required': true},
  );
}

final class _Attempt {
  _Attempt(this.context);
  final CommandContext context;
  AuditRecord? audit;
}

final class _Rejected implements Exception {
  _Rejected(this.failure);
  final Failure failure;
}
