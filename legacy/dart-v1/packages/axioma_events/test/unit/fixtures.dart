import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_events/axioma_events.dart';
import 'package:axioma_utils/axioma_utils.dart';

Ulid id(int n) => Ulid.parse(n.toString().padLeft(26, '0'));
final instant = DateTime.utc(2026, 9, 26);
final tenant = OrgId(id(1));
const actor = Initiator(actorKind: ActorKind.system);
EventTypeSpec spec(String name, {bool webhook = false}) => EventTypeSpec(
  type: EventType(name),
  ownerPackage: 'axioma_finance',
  summary: 'Event "$name"\nreceived',
  webhookExposed: webhook,
  payloadJsonSchema: const {
    'type': 'object',
    'properties': {
      'amount': {'type': 'integer'},
    },
  },
);
EventEnvelope event({String type = 'invoice.paid', int root = 2}) =>
    EnvelopeFactory(
      ids: FixedUlidGenerator([id(3), id(root)]),
      clock: FixedClock(instant),
    ).event(
      type: EventType(type),
      payload: const {},
      orgId: tenant,
      initiator: actor,
    );

final class TestSink extends ObservabilitySink {
  final List<TelemetryEvent> events = [];
  @override
  void record(TelemetryEvent event) => events.add(event);
}
