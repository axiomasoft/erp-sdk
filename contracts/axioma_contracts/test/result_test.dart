import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('Result', () {
    final failure = ValidationFailure();
    final outcomes = <Result<int>>[const Result.ok(7), Result.err(failure)];
    test('sealed branches expose outcomes and fold exhaustively', () {
      final ok = outcomes[0];
      final err = outcomes[1];
      expect(ok.isOk, isTrue);
      expect(ok.isErr, isFalse);
      expect(err.isOk, isFalse);
      expect(err.isErr, isTrue);
      expect(ok.valueOrNull, 7);
      expect(err.valueOrNull, isNull);
      expect(ok.failureOrNull, isNull);
      expect(err.failureOrNull, same(failure));
      expect(ok.fold((v) => v + 1, (_) => 0), 8);
      expect(err.fold((v) => v + 1, (_) => 0), 0);
      expect(ok.getOrThrow(), 7);
      expect(err.getOrThrow, throwsStateError);
      expect(Result<int>.failure(failure).failureOrNull, same(failure));
    });
    test(
      'composition preserves failure without running continuations',
      () async {
        for (final r in outcomes) {
          var calls = 0;
          expect(
            r.map((v) {
              calls++;
              return v + 1;
            }).valueOrNull,
            r.isOk ? 8 : null,
          );
          expect(
            r.andThen((v) {
              calls++;
              return Result.ok(v + 1);
            }).failureOrNull,
            r.failureOrNull,
          );
          expect(
            (await Future.value(r).mapOk((v) {
              calls++;
              return v + 1;
            })).valueOrNull,
            r.isOk ? 8 : null,
          );
          expect(
            (await Future.value(r).andThenAsync((v) async {
              calls++;
              return Result.ok(v + 1);
            })).failureOrNull,
            r.failureOrNull,
          );
          expect(calls, r.isOk ? 4 : 0);
        }
      },
    );
  });
  test('Failure categories keep stable codes and structured diagnostics', () {
    const violation = FieldViolation(
      field: 'amount',
      rule: 'integer',
      message: 'Required',
    );
    final failures = <Failure>[
      ValidationFailure(violations: [violation]),
      NotFoundFailure(entityType: 'invoice', entityId: 'id'),
      PermissionFailure(
        message: 'Denied',
        action: 'write',
        resource: 'invoice',
      ),
      PeriodClosedFailure(message: 'Closed', period: '2026-09'),
      ConflictFailure(
        message: 'Conflict',
        expectedVersion: 1,
        actualVersion: 2,
      ),
      ContentPackRejected(
        message: 'Rejected',
        packId: 'pack',
        reasonCode: 'signature',
      ),
      PluginIncompatible(
        message: 'Incompatible',
        pluginKey: 'plugin',
        requiredHost: '^1',
      ),
      InfraFailure(
        message: 'Offline',
        retryable: true,
        cause: StateError('offline'),
      ),
    ];
    expect(failures.map((f) => f.code), FailureCodes.all);
    expect(violation.field, 'amount');
    expect(violation.rule, 'integer');
    expect(violation.message, 'Required');
    expect((failures[0] as ValidationFailure).violations, [violation]);
    expect((failures[1] as NotFoundFailure).entityType, 'invoice');
    expect((failures[1] as NotFoundFailure).entityId, 'id');
    expect((failures[2] as PermissionFailure).action, 'write');
    expect((failures[2] as PermissionFailure).resource, 'invoice');
    expect((failures[3] as PeriodClosedFailure).period, '2026-09');
    expect((failures[4] as ConflictFailure).expectedVersion, 1);
    expect((failures[4] as ConflictFailure).actualVersion, 2);
    expect((failures[5] as ContentPackRejected).packId, 'pack');
    expect((failures[5] as ContentPackRejected).reasonCode, 'signature');
    expect((failures[6] as PluginIncompatible).pluginKey, 'plugin');
    expect((failures[6] as PluginIncompatible).requiredHost, '^1');
    expect((failures[7] as InfraFailure).retryable, isTrue);
    expect((failures[7] as InfraFailure).cause, isA<StateError>());
    expect(ValidationFailure().toString(), contains(FailureCodes.validation));
    expect(
      ValidationFailure(
        code: 'EVT_UNKNOWN_SUBSCRIPTION',
        details: const {
          'patterns': ['unknown.*'],
        },
      ).details,
      {
        'patterns': ['unknown.*'],
      },
    );
  });
}
