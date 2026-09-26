import 'dart:typed_data';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('CorrelationId preserves all 128 bits across ULID and OTLP wire', () {
    for (final text in [
      '00000000000000000000000000000001',
      'ABCDEF0123456789ABCDEF0123456789',
      'ffffffffffffffffffffffffffffffff',
    ]) {
      final root = CorrelationId.parse(text);
      expect(root.toOtlpTraceId(), text.toLowerCase());
      expect(CorrelationId.fromUlid(root.toUlid()), root);
      expect(CorrelationId.fromUlid(root.toUlid()).hashCode, root.hashCode);
      final bytes = root.toUlid().toBytes()..[0] = 0;
      expect(bytes, isA<Uint8List>());
      expect(root.toOtlpTraceId(), text.toLowerCase());
    }
    expect(CorrelationId.parse('0' * 32), isNot(CorrelationId.parse('1' * 32)));
    expect(CorrelationId.parse('0' * 32), isNot('0' * 32));
    for (final invalid in ['', '0' * 31, '0' * 33, 'g' * 32, 'é' * 32]) {
      expect(() => CorrelationId.parse(invalid), throwsFormatException);
    }
  });
  test('EventType matches dot boundaries and only a trailing wildcard', () {
    const paid = EventType('invoice.paid');
    expect(paid.matchesPattern('invoice.paid'), isTrue);
    expect(paid.matchesPattern('invoice.*'), isTrue);
    for (final pattern in [
      'invoice',
      'invoicepaid.*',
      'doc.*',
      'invoice.*.paid',
      'invoice.p*',
      '',
      'invoice..paid',
    ]) {
      expect(paid.matchesPattern(pattern), isFalse, reason: pattern);
    }
    expect(const EventType('job').matchesPattern('*'), isTrue);
    expect(
      const EventType('invoice.lines.paid').matchesPattern('invoice.*'),
      isFalse,
    );
    expect(const EventType('invoice.paid').matchesPattern('*.paid'), isFalse);
    expect(EventType.isValidPattern('invoice.*'), isTrue);
  });
  test('Initiator retains authenticated provenance', () {
    final user = Ulid.parse('00000000000000000000000001');
    final actor = Initiator(
      actorKind: ActorKind.user,
      userId: user,
      sessionId: 'session',
      pluginKey: 'plugin',
    );
    expect(actor.userId, user);
    expect(actor.sessionId, 'session');
    expect(actor.pluginKey, 'plugin');
    expect(ActorKind.values.length, 5);
  });
}
