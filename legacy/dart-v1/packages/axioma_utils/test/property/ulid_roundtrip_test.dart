@TestOn('vm')
@Tags(['property'])
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import '../../../../tool/test/property_seed.dart';

void main() {
  test('U1–U2: byte/string roundtrip and lowercase (2000 cases)', () {
    final random = Random(propertyTestSeed(20260719));
    for (var i = 0; i < 2000; i++) {
      final bytes = Uint8List.fromList(
        List.generate(16, (_) => random.nextInt(256)),
      );
      final id = Ulid.fromBytes(bytes);
      expect(id.toBytes(), bytes);
      expect(Ulid.parse(id.toString()), id);
      expect(Ulid.parse(id.toString().toLowerCase()), id);
      expect(id.toString(), id.toString().toUpperCase());
      expect(id.toString().length, 26);
      expect(id.hashCode, Ulid.parse(id.toString()).hashCode);
      final copy = id.toBytes()..[0] ^= 255;
      expect(id.toBytes(), bytes);
      expect(copy, isNot(bytes));
    }
  });

  test('U3: string and byte order equals timestamp order (1000 cases)', () {
    final clock = FixedClock(DateTime.utc(2026));
    final generator = UuidV7UlidGenerator(clock);
    var previous = generator.next();
    for (var i = 0; i < 1000; i++) {
      clock.advance(const Duration(milliseconds: 1));
      final id = generator.next();
      expect(previous.compareTo(id), lessThan(0));
      expect(_compareBytes(previous.toBytes(), id.toBytes()), lessThan(0));
      expect(id.timestamp, clock.nowUtc());
      final bytes = id.toBytes();
      expect(bytes[6] >> 4, 7);
      expect(bytes[8] >> 6, 2);
      previous = id;
    }
  });

  test('U4: rejects invalid forms and non-128-bit byte lengths', () {
    for (final text in [
      '',
      '0' * 25,
      '0' * 27,
      '8${'0' * 25}',
      'I${'0' * 25}',
      '0${'L' * 25}',
      '0${'O' * 25}',
      '0${'U' * 25}',
      '0${'!' * 25}',
      '０${'0' * 25}',
      '0ſ${'0' * 24}',
    ]) {
      expect(() => Ulid.parse(text), throwsFormatException);
    }
    for (final size in [0, 15, 17]) {
      expect(() => Ulid.fromBytes(Uint8List(size)), throwsArgumentError);
    }
    expect(Ulid.parse('7${'Z' * 25}').toBytes(), List.filled(16, 255));
  });

  test('fixed generator copies input and fails on exhaustion', () {
    final ids = [Ulid.fromBytes(Uint8List(16))];
    final generator = FixedUlidGenerator(ids);
    final expected = ids.single;
    ids.clear();
    expect(generator.next(), expected);
    expect(generator.next, throwsStateError);
  });

  test('generation rejects out-of-range time', () {
    for (final ms in [-1, 1 << 48]) {
      final generator = UuidV7UlidGenerator(
        FixedClock(DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true)),
      );
      expect(generator.next, throwsRangeError);
    }
  });
}

int _compareBytes(List<int> a, List<int> b) {
  for (var i = 0; i < a.length; i++) {
    final result = a[i].compareTo(b[i]);
    if (result != 0) return result;
  }
  return 0;
}
