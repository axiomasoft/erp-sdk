import 'dart:async';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';
import 'package:axioma_events/axioma_events.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  group('deploy_profile', () {
    test('capability matrix is data for all three deployment kinds', () {
      expect(DeployProfile.standalone.dialect, DbDialect.sqlite);
      expect(DeployProfile.standalone.hasHttpSurface, isFalse);
      expect(DeployProfile.localServer.schedulerKind, SchedulerKind.shelf);
      expect(DeployProfile.localServer.multiOrg, isFalse);
      expect(DeployProfile.cloud.dialect, DbDialect.postgres);
      expect(DeployProfile.cloud.multiOrg, isTrue);
    });

    test('orgScope is a long-lived child over the process container', () {
      final root = createBootstrapContainer(
        profile: DeployProfile.standalone,
      );
      final child = orgScope(root, tenant, sessionId: 'session-1');
      addTearDown(() {
        child.dispose();
        root.dispose();
      });

      expect(root.read(contextScopeProvider).orgId, isNull);
      expect(child.read(contextScopeProvider).orgId, tenant);
      expect(child.read(contextScopeProvider).sessionId, 'session-1');
      expect(child.read(deployProfileProvider), DeployProfile.standalone);
    });

    test(
      'in-process scheduler mints a fresh correlated root per tick',
      () async {
        final done = Completer<CorrelationId>();
        final scheduler = InProcessScheduler(
          envelopeFactory: EnvelopeFactory(
            ids: FixedUlidGenerator([id(8)]),
            clock: FixedClock(DateTime.utc(2026, 9, 26)),
          ),
          clock: FixedClock(DateTime.utc(2026, 9, 26)),
        );
        await scheduler.register(
          ScheduledTask(
            key: 'test.once',
            at: DateTime.utc(2026, 9, 26),
            run: (context) async {
              expect(
                Observability.currentContext?.correlationId,
                context.correlationId.toUlid(),
              );
              expect(context.tickAt, DateTime.utc(2026, 9, 26));
              done.complete(context.correlationId);
            },
          ),
        );

        await scheduler.start();
        addTearDown(scheduler.stop);

        expect(
          await done.future.timeout(const Duration(seconds: 2)),
          CorrelationId.fromUlid(id(8)),
        );
      },
    );
  });
}
