import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';
import 'package:axioma_events/axioma_events.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  group('CommandEnvelopeFactory', () {
    test('mints a root outside a Zone', () {
      final factory = CommandEnvelopeFactory(
        ids: FixedUlidGenerator([id(4)]),
        roots: EnvelopeFactory(
          ids: FixedUlidGenerator([id(5)]),
          clock: FixedClock(DateTime.utc(2026, 9, 26)),
        ),
      );

      final command = factory.command<Map<String, Object?>>(
        commandKey: 'test.run',
        payload: const {'value': 1},
        orgId: tenant,
        initiator: actor,
      );

      expect(command.commandId, id(4));
      expect(command.correlationId, CorrelationId.fromUlid(id(5)));
    });

    test('inherits ambient correlation without minting another root', () async {
      final factory = CommandEnvelopeFactory(
        ids: FixedUlidGenerator([id(4)]),
        roots: EnvelopeFactory(
          ids: FixedUlidGenerator(const []),
          clock: FixedClock(DateTime.utc(2026, 9, 26)),
        ),
      );

      await Observability.runWithContext(
        TelemetryContext(correlationId: id(9)),
        () async {
          final command = factory.command<void>(
            commandKey: 'test.run',
            payload: null,
            orgId: tenant,
            initiator: actor,
          );
          expect(command.correlationId, CorrelationId.fromUlid(id(9)));
        },
      );
    });
  });
}
