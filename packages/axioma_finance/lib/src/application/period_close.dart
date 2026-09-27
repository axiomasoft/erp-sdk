import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_finance/src/application/context.dart';

/// An immutable close/reopen event, whose historic field names remain stable.
final class PeriodCloseRecord {
  /// Freezes the stored event primitives.
  PeriodCloseRecord(Map<String, Object?> row) : row = Map.unmodifiable(row);

  /// Original on-disk names; reopened_by_id points from reopen to close.
  final Map<String, Object?> row;

  /// Event identity.
  String get id => row['id']! as String;
}

/// A close command; kind is a neutral period policy, never a tax identity.
final class CloseRequest {
  /// Declares a soft/hard boundary and justification.
  const CloseRequest({
    required this.periodEnd,
    required this.kind,
    required this.reason,
  });

  /// Last blocked business date, inclusive.
  final BusinessDate periodEnd;

  /// soft or hard.
  final String kind;

  /// Required durable close justification.
  final String reason;
}

/// Explicit reopen command, rather than an override flag.
final class ReopenRequest {
  /// Identifies an own currently active close event.
  const ReopenRequest({required this.closeId, required this.reason});

  /// Original close event identity.
  final String closeId;

  /// Required durable justification.
  final String reason;
}

/// Pure close-journal fold validates link targets before applying reopen.
List<Map<String, Object?>> activePeriods(List<Map<String, Object?>> history) {
  final closes = {
    for (final row in history)
      if (row['reopened_by_id'] == null) row['id']! as String: row,
  };
  final reopened = <String>{};
  for (final row in history.where((r) => r['reopened_by_id'] != null)) {
    final target = row['reopened_by_id']! as String;
    if (!closes.containsKey(target) ||
        !reopened.add(target) ||
        closes[target]!['kind'] != row['kind'] ||
        closes[target]!['period_end'] != row['period_end']) {
      throw StateError('Invalid period reopen relation');
    }
  }
  return closes.entries
      .where((e) => !reopened.contains(e.key))
      .map((e) => e.value)
      .toList();
}

/// Atomically checks close state under the already-acquired organization lock.
Future<void> checkPeriod(
  FinanceContext context,
  BusinessDate date,
  String? reason,
) async {
  final active = activePeriods(await context.access.finance.periods());
  final blocking = active
      .where((r) => date.toString().compareTo(r['period_end']! as String) <= 0)
      .toList();
  if (blocking.isEmpty) return;
  if (blocking.any((r) => r['kind'] == 'hard') ||
      reason == null ||
      reason.trim().isEmpty) {
    throw FinanceRefusal(
      PeriodClosedFailure(
        message: 'Accounting period is closed',
        period: date.toString(),
      ),
    );
  }
  context.authorize(
    'fin.period.post_locked',
    attrs: {'occurred_on': date.toString()},
    reason: reason,
  );
}

/// Append-only financial close/reopen service sharing Ledger's org lock.
final class PeriodCloseService {
  /// Installs the same host principal/PDP and storage as Ledger.
  const PeriodCloseService(this.context);

  /// Trusted action and tenant context.
  final FinanceContext context;

  /// Appends a new close and durable audit atomically.
  Future<Result<PeriodCloseRecord>> close(CloseRequest request) =>
      financeResult(
        () => context.access.finance.transaction(() async {
          if (!const {'soft', 'hard'}.contains(request.kind) ||
              request.reason.trim().isEmpty) {
            throw ArgumentError('Close kind/reason required');
          }
          final d = context.authorize(
            'fin.period.close',
            attrs: {
              'kind': request.kind,
              'period_end': request.periodEnd.toString(),
            },
            reason: request.reason,
          );
          final row = _row(request.periodEnd.toString(), request.kind, null);
          final active = [
            ...activePeriods(await context.access.finance.periods()),
            row,
          ];
          await context.access.finance.appendPeriod(row, _soft(active));
          await context.audit(
            'fin.period.close',
            row['id']! as String,
            payload: {...row, 'decision': d.trace.hash()},
            reason: request.reason,
          );
          return PeriodCloseRecord(row);
        }),
      );

  /// Appends a reopen relation; a repeated authorized request is a no-op.
  Future<Result<PeriodCloseRecord>> reopen(ReopenRequest request) =>
      financeResult(
        () => context.access.finance.transaction(() async {
          if (request.reason.trim().isEmpty) {
            throw ArgumentError('Reopen reason required');
          }
          final d = context.authorize(
            'fin.period.reopen',
            id: request.closeId,
            reason: request.reason,
          );
          final history = await context.access.finance.periods();
          final close = history
              .where(
                (r) =>
                    r['id'] == request.closeId && r['reopened_by_id'] == null,
              )
              .singleOrNull;
          if (close == null) {
            throw FinanceRefusal(
              NotFoundFailure(
                entityType: 'fin.period_close',
                entityId: request.closeId,
              ),
            );
          }
          final previous = history
              .where((r) => r['reopened_by_id'] == request.closeId)
              .singleOrNull;
          if (previous != null) return PeriodCloseRecord(previous);
          final row = _row(
            close['period_end']! as String,
            close['kind']! as String,
            request.closeId,
          );
          await context.access.finance.appendPeriod(
            row,
            _soft(activePeriods([...history, row])),
          );
          await context.audit(
            'fin.period.reopen',
            row['id']! as String,
            payload: {...row, 'decision': d.trace.hash()},
            reason: request.reason,
          );
          return PeriodCloseRecord(row);
        }),
      );
  Map<String, Object?> _row(String date, String kind, String? target) => {
    'id': context.ids.next().toString(),
    'created_at': context.clock.nowUtc().microsecondsSinceEpoch,
    'period_end': date,
    'kind': kind,
    'closed_by': context.subject.id,
    'closed_at': context.clock.nowUtc().microsecondsSinceEpoch,
    'reopened_by_id': target,
  };
  String? _soft(List<Map<String, Object?>> rows) {
    final ends =
        rows
            .where((r) => r['kind'] == 'soft')
            .map((r) => r['period_end']! as String)
            .toList()
          ..sort();
    return ends.lastOrNull;
  }
}
