import 'package:axioma_events/axioma_events.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  group('EnvelopeFactory (D76/RV-9)', () {
    test('outside Zone mints a root with 32 hexadecimal symbols', () {
      final e = event();
      expect(e.eventId, id(3));
      expect(e.correlationId.toUlid(), id(2));
      expect(e.correlationId.toOtlpTraceId(), matches(r'^[0-9a-f]{32}$'));
      expect(e.occurredAt, instant);
      expect(e.orgId, tenant);
      expect(e.initiator, actor);
    });
    test('inside bind inherits ambient root without reminting', () async {
      final factory = EnvelopeFactory(
        ids: FixedUlidGenerator([id(4), id(5)]),
        clock: FixedClock(instant),
      );
      await Observability.runWithContext(
        TelemetryContext(correlationId: id(2)),
        () async {
          final a = factory.event(
            type: const EventType('invoice.paid'),
            payload: const {'amount': 7},
            orgId: tenant,
            initiator: actor,
            causationId: id(9),
          );
          await Future<void>.value();
          final b = factory.event(
            type: const EventType('doc.posted'),
            payload: const {},
            orgId: tenant,
            initiator: actor,
          );
          expect(a.correlationId, CorrelationId.fromUlid(id(2)));
          expect(b.correlationId, a.correlationId);
          expect([a.eventId, b.eventId], [id(4), id(5)]);
          expect(a.causationId, id(9));
          expect(a.payload, {'amount': 7});
        },
      );
      expect(Observability.currentContext, isNull);
    });
    test('explicit mintRoot preserves all identifier bits', () {
      final factory = EnvelopeFactory(
        ids: FixedUlidGenerator([id(8)]),
        clock: FixedClock(instant),
      );
      expect(factory.mintRoot().toUlid(), id(8));
    });
  });
}
