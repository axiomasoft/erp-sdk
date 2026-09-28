import 'dart:async';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  group('command middleware chain', () {
    test(
      'order is correlation → authz → idempotency → audit → handler',
      () async {
        final trace = <String>[];
        final bus = _bus(
          chain: [
            for (final name in const [
              'correlation',
              'authz',
              'idempotency',
              'audit',
            ])
              _ProbeMiddleware(name, trace),
          ],
          handler: (_, _) async {
            trace.add('handler');
            return const Result.ok(7);
          },
        );

        final result = await bus.dispatch<Object?, int>(
          envelope(correlationId: CorrelationId.fromUlid(id(4))),
        );

        expect(result.valueOrNull, 7);
        expect(trace, [
          'correlation',
          'authz',
          'idempotency',
          'audit',
          'handler',
        ]);
      },
    );

    test(
      'envelope without correlation returns OBS_CORRELATION_MISSING '
      'and skips handler',
      () async {
        var calls = 0;
        final bus = _bus(
          chain: const [CorrelationMiddleware()],
          handler: (_, _) async {
            calls++;
            return const Result.ok(1);
          },
        );

        final result = await bus.dispatch<Object?, int>(envelope());

        expect(result.failureOrNull, isA<ValidationFailure>());
        expect(result.failureOrNull?.code, 'OBS_CORRELATION_MISSING');
        expect(calls, 0);
      },
    );

    test('authz deny records correlation and skips handler', () async {
      var calls = 0;
      final denySink = RecordingDenySink();
      final authz = FakeAuthz(
        decision: testDecision(allowed: false),
      );
      final bus = _bus(
        authz: authz,
        chain: [const CorrelationMiddleware(), testAuthzMiddleware(denySink)],
        handler: (_, _) async {
          calls++;
          return const Result.ok(1);
        },
      );

      final result = await bus.dispatch<Object?, int>(
        envelope(correlationId: CorrelationId.fromUlid(id(4))),
      );

      expect(result.failureOrNull, isA<PermissionFailure>());
      expect(result.failureOrNull?.details['trace_ref'], 'trace-1');
      expect(denySink.records, hasLength(1));
      expect(
        denySink.records.single.envelope.correlationId,
        CorrelationId.fromUlid(id(4)),
      );
      expect(calls, 0);
    });

    test('idempotency retry invokes handler and audit exactly once', () async {
      var calls = 0;
      final store = MemoryIdempotencyStore();
      final audit = RecordingAuditSink();
      final authz = FakeAuthz();
      final bus = _bus(
        authz: authz,
        chain: [
          const CorrelationMiddleware(),
          testAuthzMiddleware(RecordingDenySink()),
          IdempotencyMiddleware(store),
          AuditMiddleware(audit, FixedClock(DateTime.utc(2026, 9, 26))),
        ],
        handler: (_, _) async {
          calls++;
          return const Result.ok(11);
        },
      );
      final command = envelope(
        correlationId: CorrelationId.fromUlid(id(4)),
        idempotencyKey: 'retry-1',
      );

      final first = await bus.dispatch<Object?, int>(command);
      final retry = await bus.dispatch<Object?, int>(command);

      expect([first.valueOrNull, retry.valueOrNull], [11, 11]);
      expect(calls, 1);
      expect(audit.records, hasLength(1));
      expect(audit.records.single.correlationId, command.correlationId);
    });

    test('concurrent retries across buses execute and audit once', () async {
      var calls = 0;
      final store = MemoryIdempotencyStore();
      final audit = RecordingAuditSink();
      CommandBusImpl bus() => _bus(
        chain: [
          const CorrelationMiddleware(),
          testAuthzMiddleware(RecordingDenySink()),
          IdempotencyMiddleware(store),
          AuditMiddleware(audit, FixedClock(DateTime.utc(2026, 9, 26))),
        ],
        handler: (_, _) async {
          calls++;
          return const Result.ok(11);
        },
      );
      final command = envelope(
        correlationId: CorrelationId.fromUlid(id(4)),
        idempotencyKey: 'concurrent-retry',
      );

      final results = await Future.wait([
        bus().dispatch<Object?, int>(command),
        bus().dispatch<Object?, int>(command),
      ]);

      expect(results.map((r) => r.valueOrNull), [11, 11]);
      expect(calls, 1);
      expect(audit.records, hasLength(1));
    });

    test('failed idempotent commands remain retryable', () async {
      var calls = 0;
      final bus = _bus(
        chain: [IdempotencyMiddleware(MemoryIdempotencyStore())],
        handler: (_, _) async {
          calls++;
          return calls == 1
              ? Result.failure(
                  InfraFailure(message: 'temporary', retryable: true),
                )
              : const Result.ok(11);
        },
      );
      final command = envelope(idempotencyKey: 'failed-retry');

      final results = await Future.wait([
        bus.dispatch<Object?, int>(command),
        bus.dispatch<Object?, int>(command),
      ]);
      expect(results.first.isErr, isTrue);
      expect(results.last.valueOrNull, 11);
      expect(calls, 2);
      expect((await bus.dispatch<Object?, int>(command)).valueOrNull, 11);
      expect(calls, 2);
    });

    test('throwing idempotent handler releases queued retry', () async {
      var calls = 0;
      final bus = _bus(
        chain: [IdempotencyMiddleware(MemoryIdempotencyStore())],
        handler: (_, _) async {
          if (++calls == 1) throw StateError('handler defect');
          return const Result.ok(11);
        },
      );
      final command = envelope(idempotencyKey: 'throwing-retry');
      final first = expectLater(
        bus.dispatch<Object?, int>(command),
        throwsStateError,
      );
      final retry = bus.dispatch<Object?, int>(command);
      await first;
      expect((await retry).valueOrNull, 11);
      expect(calls, 2);
    });

    test('same retry key in another tenant progresses independently', () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      final bus = _bus(
        chain: [IdempotencyMiddleware(MemoryIdempotencyStore())],
        handler: (context, _) async {
          if (context.envelope.orgId == tenant) {
            entered.complete();
            await release.future;
            return const Result.ok(1);
          }
          return const Result.ok(2);
        },
      );
      final first = bus.dispatch<Object?, int>(
        envelope(idempotencyKey: 'shared-key'),
      );
      await entered.future;
      final second = CommandEnvelope<Object?>(
        commandId: id(5),
        commandKey: 'test.run',
        payload: null,
        orgId: OrgId(id(7)),
        initiator: actor,
        idempotencyKey: 'shared-key',
      );
      try {
        expect(
          (await bus
                  .dispatch<Object?, int>(second)
                  .timeout(
                    const Duration(seconds: 2),
                  ))
              .valueOrNull,
          2,
        );
      } finally {
        release.complete();
      }
      expect((await first).valueOrNull, 1);
    });

    test('property: no executed command lacks correlation_id', () async {
      var calls = 0;
      final audit = RecordingAuditSink();
      final bus = _bus(
        authz: FakeAuthz(),
        chain: [
          const CorrelationMiddleware(),
          testAuthzMiddleware(RecordingDenySink()),
          IdempotencyMiddleware(MemoryIdempotencyStore()),
          AuditMiddleware(audit, FixedClock(DateTime.utc(2026, 9, 26))),
        ],
        handler: (_, _) async {
          calls++;
          return const Result.ok(1);
        },
      );

      for (var sample = 0; sample < 100; sample++) {
        await bus.dispatch<Object?, int>(
          envelope(
            correlationId: sample.isEven
                ? CorrelationId.fromUlid(id((sample % 250) + 1))
                : null,
          ),
        );
      }

      expect(calls, 50);
      expect(audit.records, hasLength(50));
      expect(
        audit.records.every(
          (record) => record.correlationId.toOtlpTraceId().length == 32,
        ),
        isTrue,
      );
    });

    test(
      'obligations and durable recorder fail closed before handler',
      () async {
        for (final failRecorder in [false, true]) {
          for (final obligation in const <Obligation>[
            ConfirmObligation(),
            ReasonRequiredObligation(),
            DualControlObligation(),
            AuditReadObligation(),
          ]) {
            var calls = 0;
            final middleware = AuthzMiddleware(
              RecordingDenySink(),
              resolve: (ctx) async => CommandAuthorization(
                Subject(
                  actor.userId.toString(),
                  tenant.value.toString(),
                  const [],
                ),
                ResourceRef('test', null, tenant.value.toString()),
                AuthzContext(),
              ),
              recordDecision: (_, _) async {
                if (failRecorder) throw Exception('audit down');
              },
              executeObligation: (_, _, _) async => false,
            );
            final bus = _bus(
              authz: FakeAuthz(
                decision: testDecision(obligations: [obligation]),
              ),
              chain: [middleware],
              handler: (_, _) async {
                calls++;
                return const Result.ok(1);
              },
            );
            final result = await bus.dispatch<Object?, int>(
              envelope(correlationId: CorrelationId.fromUlid(id(4))),
            );
            expect(result.failureOrNull, isA<PermissionFailure>());
            expect(calls, 0);
          }
        }
      },
    );

    test('dispatch before ready throws StateError', () {
      final registry = CommandRegistry()
        ..register<Object?, int>(
          CommandSpec(
            key: 'test.run',
            handler: (_, _) async => const Result.ok(1),
            requiredAbility: 'test.run',
            payloadJsonSchema: const {},
          ),
        );
      final bus = CommandBusImpl(
        registry: registry,
        chain: const [],
        context: () => testContext(authz: FakeAuthz()),
        readiness: KernelReadiness(),
      );

      expect(
        () => bus.dispatch<Object?, int>(
          envelope(correlationId: CorrelationId.fromUlid(id(4))),
        ),
        throwsStateError,
      );
    });
  });
}

CommandBusImpl _bus({
  required List<CommandMiddleware> chain,
  required CommandHandler<Object?, int> handler,
  Authz? authz,
}) {
  final registry = CommandRegistry()
    ..register<Object?, int>(
      CommandSpec(
        key: 'test.run',
        handler: handler,
        requiredAbility: 'test.run',
        payloadJsonSchema: const {},
      ),
    );
  final readiness = KernelReadiness()..markReady();
  return CommandBusImpl(
    registry: registry,
    chain: chain,
    context: () => testContext(authz: authz ?? FakeAuthz()),
    readiness: readiness,
  );
}

final class _ProbeMiddleware extends CommandMiddleware {
  const _ProbeMiddleware(this.name, this.trace);

  final String name;
  final List<String> trace;

  @override
  Future<Result<R>> invoke<R>(
    CommandContext context,
    CommandNext<R> next,
  ) {
    trace.add(name);
    return next();
  }
}
