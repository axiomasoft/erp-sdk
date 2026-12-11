import 'dart:convert';

import 'package:axioma_regcontent/axioma_regcontent.dart';
import 'package:test/test.dart';

void main() {
  test('TUF rejects malformed UTF-16 in signed values and keys', () {
    for (final malformed in ['\ud800', '\udc00', '\ud800x', '\udc00\ud800']) {
      expect(() => tufCanonical({'value': malformed}), throwsFormatException);
      expect(() => tufCanonical({malformed: 1}), throwsFormatException);
    }
  });

  test('TUF preserves replacement characters and valid surrogate pairs', () {
    for (final value in ['\ufffd', '\ud83d\ude00', 'я', r'"\']) {
      final input = {value: value};
      final encoded = utf8.encode(tufCanonical(input));
      expect(jsonDecode(utf8.decode(encoded)), input);
    }
  });
}
