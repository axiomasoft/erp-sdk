@Tags(['property'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:axioma_utils/axioma_utils.dart';
import 'package:drift/drift.dart';
import 'package:test/test.dart';

import '../../../../tool/test/property_seed.dart';
import 'property_model.dart';
import 'support.dart';
import 'temporal_test.dart' show goldens;

void main() {
  final seed = propertyTestSeed(260953);
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  test(
    'S10 identical canonical state and SHA-256 on SQLite and PostgreSQL',
    () async {
      final hashes = <String>[];
      final dumps = <String>[];
      for (final postgres in [false, true]) {
        final f = await Fixture.open(postgres: postgres);
        try {
          final random = Random(seed);
          final parts = <String>[];
          for (var trial = 0; trial < 3; trial++) {
            await f.baseFixture.raw('DELETE FROM test_temporal', null);
            parts.add(
              await modelRun(
                f,
                List.generate(120, (_) => random.nextInt(2147483647)),
              ),
            );
          }
          await f.baseFixture.raw('DELETE FROM test_temporal', null);
          await goldens(f);
          parts.add(dump(await f.rows()));
          final canonical = json(parts);
          dumps.add(canonical);
          hashes.add(sha256Hex(Uint8List.fromList(utf8.encode(canonical))));
        } finally {
          await f.close();
        }
      }
      expect(dumps[0], dumps[1]);
      expect(hashes[0], hashes[1]);
      stdout.writeln(
        'temporal parity seed=$seed sha256=${hashes[0]} '
        'chars=${dumps[0].length}',
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
