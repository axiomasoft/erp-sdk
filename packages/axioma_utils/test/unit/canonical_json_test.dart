import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:axioma_utils/axioma_utils.dart';
import 'package:decimal/decimal.dart';
import 'package:test/test.dart';

void main() {
  test('C1: recursive map insertion permutations (1000 cases)', () {
    final random = Random(20260720);
    for (var i = 0; i < 1000; i++) {
      final value = _json(random, 4);
      expect(
        CanonicalJson.canonicalBytes(_shuffle(value, random)),
        CanonicalJson.canonicalBytes(value),
      );
    }
  });

  test('C2: noninteger numbers are rejected at any nesting depth', () {
    for (final n in [
      1.0,
      0.5,
      -0.0,
      double.nan,
      double.infinity,
      double.negativeInfinity,
    ]) {
      for (final value in <Object>[
        n,
        [n],
        {
          'a': [
            {'b': n},
          ],
        },
      ]) {
        expect(
          () => CanonicalJson.canonicalize(value),
          throwsA(isA<CanonicalJsonError>()),
        );
      }
    }
  });

  test('C3: nested structures, array order and minimal escaping', () {
    expect(
      CanonicalJson.canonicalize({
        'z': [
          true,
          null,
          {
            'b': [2, 1],
          },
        ],
        'a': '\b\f\n\r\t\u0000\u001f"\\Привет',
      }),
      r'{"a":"\b\f\n\r\t\u0000\u001f\"\\Привет","z":[true,null,{"b":[2,1]}]}',
    );
    expect(CanonicalJson.canonicalize([2, 1]), '[2,1]');
    expect(CanonicalJson.canonicalize(-0), '0');
    expect(
      CanonicalJson.canonicalize(9223372036854775807),
      '9223372036854775807',
    );
    expect(
      CanonicalJson.canonicalize(-9223372036854775808),
      '-9223372036854775808',
    );
  });

  test('C4: UTF-8 byte order differs from UTF-16 key order', () {
    expect(
      CanonicalJson.canonicalize({'\u{10000}': 3, '\uFFFD': 2, 'z': 1}),
      '{"z":1,"�":2,"𐀀":3}',
    );
    expect(
      CanonicalJson.canonicalize({'\u{10000}': 3, '\uE000': 2, 'z': 1}),
      '{"z":1,"\uE000":2,"𐀀":3}',
    );
  });

  test('C5: unpaired surrogates in values and keys are rejected', () {
    for (final text in ['\uD800', '\uDC00', 'a\uD800b', '\uDC00\uD800']) {
      expect(
        () => CanonicalJson.canonicalize(text),
        throwsA(isA<CanonicalJsonError>()),
      );
      expect(
        () => CanonicalJson.canonicalize({text: 1}),
        throwsA(isA<CanonicalJsonError>()),
      );
    }
    expect(CanonicalJson.canonicalize('😀�'), '"😀�"');
  });

  test('C6: unsupported objects and nonstring keys are rejected', () {
    for (final value in <Object>[
      {1: 'x'},
      DateTime.utc(2026),
      Uint8List(1),
      Int32List(1),
      const Money(1, 'RUB'),
      Decimal.one,
    ]) {
      expect(
        () => CanonicalJson.canonicalize(value),
        throwsA(isA<CanonicalJsonError>()),
      );
    }
  });

  test('C7: independent golden trace bytes and SHA-256', () {
    final value = {
      'z': [true, null, -3],
      'amountMinor': 12345,
      'currency': 'RUB',
      'name': 'Привет',
    };
    const canonical =
        '{"amountMinor":12345,"currency":"RUB",'
        '"name":"Привет","z":[true,null,-3]}';
    final bytes = CanonicalJson.canonicalBytes(value);
    expect(bytes, utf8.encode(canonical));
    expect(
      sha256Hex(bytes),
      '01add22b71b824f8d779eed8b30e2b66fc80b55f9d5faa16cdabcd4e2c7b24c2',
    );
    expect(sha256Bytes(bytes).length, 32);
    expect(
      sha256Bytes(bytes).map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
      sha256Hex(bytes),
    );
  });

  test('constantTimeEquals compares every equal-length input position', () {
    expect(constantTimeEquals([], []), isTrue);
    expect(constantTimeEquals([1, 2, 3], [1, 2, 3]), isTrue);
    for (var i = 0; i < 3; i++) {
      final different = [1, 2, 3]..[i] ^= 1;
      expect(constantTimeEquals([1, 2, 3], different), isFalse);
    }
    expect(constantTimeEquals([1], [1, 0]), isFalse);
  });
}

Object? _json(Random random, int depth) {
  switch (random.nextInt(depth == 0 ? 4 : 6)) {
    case 0:
      return random.nextInt(1000000) - 500000;
    case 1:
      return ['a', 'Привет', '😀', '\u0000\n', '\uE000', '𐀀'][random.nextInt(
        6,
      )];
    case 2:
      return random.nextBool();
    case 3:
      return null;
    case 4:
      return List.generate(random.nextInt(6), (_) => _json(random, depth - 1));
    default:
      return {
        for (var i = 0; i < random.nextInt(6); i++)
          'ключ$i': _json(random, depth - 1),
      };
  }
}

Object? _shuffle(Object? value, Random random) {
  if (value is List<Object?>) {
    return value.map((v) => _shuffle(v, random)).toList();
  }
  if (value is Map<String, Object?>) {
    final keys = value.keys.toList()..shuffle(random);
    return {for (final key in keys) key: _shuffle(value[key], random)};
  }
  return value;
}
