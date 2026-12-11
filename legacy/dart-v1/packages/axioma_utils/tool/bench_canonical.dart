import 'dart:io';

import 'package:axioma_utils/axioma_utils.dart';

/// Wall-time of the shipped [CanonicalJson.canonicalize] on one fixed payload.
void main() {
  final payload = <String, Object?>{
    for (var i = 0; i < 400; i++)
      'k${i.toString().padLeft(4, '0')}ю': <String, Object?>{
        'n': i,
        'ok': i.isEven,
        'name': 'строка $i',
        'nested': <Object?>[i, i + 1, 'v$i'],
      },
  };
  // One untimed call so the first measured iteration is not a cold compile.
  final warm = CanonicalJson.canonicalize(payload);
  var checksum = warm.length;
  final watch = Stopwatch()..start();
  const iterations = 40;
  for (var i = 0; i < iterations; i++) {
    checksum += CanonicalJson.canonicalize(payload).length;
  }
  watch.stop();
  // checksum keeps the call live; the length is stable for this payload.
  stdout.writeln(
    'elapsed_us=${watch.elapsedMicroseconds} iterations=$iterations '
    'checksum=$checksum',
  );
}
