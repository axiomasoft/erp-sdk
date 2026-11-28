// Keep scenario setup and actions individually visible.
// ignore_for_file: cascade_invocations

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_events/axioma_events.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'fixtures.dart';

void main() {
  group('EventTypeRegistry', () {
    test('duplicate type registration fails closed', () {
      final registry = EventTypeRegistry()..register(spec('invoice.paid'));
      expect(() => registry.register(spec('invoice.paid')), throwsStateError);
      expect(registry.all.length, 1);
    });
    test('invalid concrete type rejected', () {
      expect(
        () => EventTypeRegistry().register(spec('invoice.*')),
        throwsArgumentError,
      );
    });
    test('webhook catalog contains only exposed types', () {
      final registry = EventTypeRegistry()
        ..register(spec('invoice.paid', webhook: true))
        ..register(spec('doc.posted'));
      expect(registry.webhookCatalog().map((s) => s.type.value), [
        'invoice.paid',
      ]);
      expect(
        registry.spec(const EventType('doc.posted'))?.ownerPackage,
        'axioma_finance',
      );
      expect(registry.spec(const EventType('absent')), isNull);
      final snapshot = registry.all;
      registry.register(spec('doc.deleted'));
      expect(snapshot.length, 2);
    });
    test(
      'unknown pattern returns ValidationFailure EVT_UNKNOWN_SUBSCRIPTION',
      () {
        final registry = EventTypeRegistry()..register(spec('invoice.paid'));
        final result = registry.validateSubscriptions([
          'invoice.*',
          'doc.*',
          'invoice.*.paid',
        ]);
        final failure = result.failureOrNull!;
        expect(failure, isA<ValidationFailure>());
        expect(failure.code, 'EVT_UNKNOWN_SUBSCRIPTION');
        expect(failure.details, {
          'patterns': ['doc.*', 'invoice.*.paid'],
        });
        expect(
          registry.validateSubscriptions(['invoice.paid', 'invoice.*']).isOk,
          isTrue,
        );
        expect(registry.validateSubscriptions([]).isOk, isTrue);
      },
    );
    test('AsyncAPI YAML shares catalog payload and escapes summary', () {
      final registry = EventTypeRegistry()
        ..register(spec('invoice.paid'))
        ..register(spec('doc.posted'));
      final yaml = loadYaml(registry.asyncApiFragment()) as YamlMap;
      final channels = yaml['channels'] as YamlMap;
      expect(channels.keys.toList(), ['doc.posted', 'invoice.paid']);
      final channel = channels['invoice.paid'] as YamlMap;
      final messages = channel['messages'] as YamlMap;
      final message = messages['event'] as YamlMap;
      expect(
        message['payload'],
        registry.spec(const EventType('invoice.paid'))!.payloadJsonSchema,
      );
      expect(message['summary'], spec('invoice.paid').summary);
      final reverse = EventTypeRegistry()
        ..register(spec('doc.posted'))
        ..register(spec('invoice.paid'));
      expect(reverse.asyncApiFragment(), registry.asyncApiFragment());
      expect(
        (loadYaml(EventTypeRegistry().asyncApiFragment())
            as YamlMap)['channels'],
        isEmpty,
      );
    });
  });
  test(
    'RecordingEventBus records without delivery; journal no-op accepts events',
    () async {
      final bus = RecordingEventBus();
      var delivered = false;
      final token = bus.subscribe('invoice.*', (_) async {
        delivered = true;
      }, owner: 1);
      final e = event();
      await bus.publish(e);
      expect(bus.published, [e]);
      expect(delivered, isFalse);
      token.cancel();
      token.cancel();
      bus.unsubscribeAll(1);
      await NoopEventJournal().append(e);
      expect(
        () => bus.subscribe('invoice.*.bad', (_) async {}, owner: 1),
        throwsArgumentError,
      );
    },
  );
}
