import 'dart:convert';
import 'dart:typed_data';

import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

void main() {
  group('Rfc8785Jcs', () {
    test(
      'sorts mixed ASCII, Cyrillic, astral U+1F600 before BMP U+E000',
      () {
        final input = <String, Object?>{
          '\uE000': 'upper_bmp',
          'я': 'cyr_ya',
          'a': 'ascii_a',
          '\u{1F600}': 'emoji',
          'А': 'cyr_A',
        };
        expect(
          Rfc8785Jcs.encode(input),
          '{"a":"ascii_a","А":"cyr_A","я":"cyr_ya",'
          '"\u{1F600}":"emoji","\uE000":"upper_bmp"}',
        );
        expect(
          Rfc8785Jcs.encodeUtf8(input),
          utf8.encode(Rfc8785Jcs.encode(input)),
        );
      },
    );

    test('RFC 8785 §3.2.3 key sorting vector matches UTF-16 code units', () {
      final input = <String, Object?>{
        '\u20ac': 'Euro Sign',
        '\r': 'Carriage Return',
        '\ufb33': 'Hebrew Letter Dalet With Dagesh',
        '1': 'One',
        '\u0080': 'Control',
        '\u00f6': 'Latin Small Letter O With Diaeresis',
        '\u{1f600}': 'Smiley',
      };
      expect(
        Rfc8785Jcs.encode(input),
        [
          '{"\\r":"Carriage Return","1":"One","\u0080":"Control",',
          '"\u00f6":"Latin Small Letter O With Diaeresis",',
          '"\u20ac":"Euro Sign","\u{1f600}":"Smiley",',
          '"\ufb33":"Hebrew Letter Dalet With Dagesh"}',
        ].join(),
      );
    });

    test('ECMA-262 number formatting and safe int53 boundaries', () {
      expect(Rfc8785Jcs.encode(-0.0), '0');
      expect(Rfc8785Jcs.encode(0.0), '0');
      expect(Rfc8785Jcs.encode(-0), '0');
      expect(Rfc8785Jcs.encode(1.0), '1');
      expect(Rfc8785Jcs.encode(-1.0), '-1');
      expect(Rfc8785Jcs.encode(1.5), '1.5');
      expect(Rfc8785Jcs.encode(1e20), '100000000000000000000');
      expect(Rfc8785Jcs.encode(1e21), '1e+21');
      expect(Rfc8785Jcs.encode(1e-6), '0.000001');
      expect(Rfc8785Jcs.encode(1e-7), '1e-7');
      expect(Rfc8785Jcs.encode(5e-324), '5e-324');
      expect(Rfc8785Jcs.encode(9007199254740991), '9007199254740991');
      expect(Rfc8785Jcs.encode(-9007199254740991), '-9007199254740991');
    });

    test('escapes minimal control characters without escaping slash', () {
      expect(
        Rfc8785Jcs.encode('\b\f\n\r\t\u0000\u001f"\\/'),
        r'"\b\f\n\r\t\u0000\u001f\"\\/"',
      );
    });

    test(
      'rejects integers outside ±(2^53 - 1) with JcsUnsafeIntegerException',
      () {
        for (final unsafe in [9007199254740992, -9007199254740992]) {
          expect(
            () => Rfc8785Jcs.encode(unsafe),
            throwsA(
              allOf(
                isA<JcsUnsafeIntegerException>(),
                isA<CanonicalJsonError>(),
              ),
            ),
          );
          expect(
            () => Rfc8785Jcs.encode({'id': unsafe}),
            throwsA(isA<JcsUnsafeIntegerException>()),
          );
        }
      },
    );

    test(
      'rejects non-finite doubles and typed data with CanonicalJsonError',
      () {
        for (final bad in <Object>[
          double.nan,
          double.infinity,
          double.negativeInfinity,
          Uint8List(1),
        ]) {
          expect(
            () => Rfc8785Jcs.encode(bad),
            throwsA(isA<CanonicalJsonError>()),
          );
        }
      },
    );

    test('rejects lone surrogates with JcsLoneSurrogateException', () {
      final loneHigh = String.fromCharCode(0xD800);
      final loneLow = String.fromCharCode(0xDEAD);
      for (final bad in [loneHigh, loneLow, 'ok${loneHigh}tail']) {
        expect(
          () => Rfc8785Jcs.encode(bad),
          throwsA(
            allOf(
              isA<JcsLoneSurrogateException>(),
              isA<CanonicalJsonError>(),
            ),
          ),
        );
        expect(
          () => Rfc8785Jcs.encode({bad: 1}),
          throwsA(
            allOf(
              isA<JcsLoneSurrogateException>(),
              isA<CanonicalJsonError>(),
            ),
          ),
        );
      }
    });
  });

  group('CanonicalJsonUtf8V1 historical codec preservation', () {
    test('retains UTF-8 byte order and stable facts_hash', () {
      expect(CanonicalJsonUtf8V1.algorithmId, 'axioma-utf8-v1');
      final orderCheck = <String, Object?>{'\u{1F600}': 1, '\uE000': 2};
      expect(
        CanonicalJsonUtf8V1.canonicalize(orderCheck),
        '{"\uE000":2,"\u{1F600}":1}',
      );
      expect(
        Rfc8785Jcs.encode(orderCheck),
        '{"\u{1F600}":1,"\uE000":2}',
      );

      final facts = <String, Object?>{
        'z': [true, null, -3],
        'amountMinor': 12345,
        'currency': 'RUB',
        'name': 'Привет',
      };
      final bytes = CanonicalJsonUtf8V1.canonicalBytes(facts);
      expect(
        sha256Hex(bytes),
        '01add22b71b824f8d779eed8b30e2b66fc80b55f9d5faa16cdabcd4e2c7b24c2',
      );
      expect(CanonicalJson.canonicalBytes(facts), bytes);
    });
  });
}
