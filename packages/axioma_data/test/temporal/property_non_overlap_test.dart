import 'dart:io';
import 'package:drift/drift.dart';
import 'package:kiri_check/kiri_check.dart' as kiri;
import 'package:test/test.dart';

import '../../../../tool/test/property_seed.dart';
import 'property_model.dart';
import 'support.dart';

void main() {
  final seed = propertyTestSeed(260953);
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  for (final postgres in [false, true]) {
    group(postgres ? 'pg' : 'sqlite', () {
      late Fixture fixture;
      var sequences = 0;
      setUp(() async {
        fixture = await Fixture.open(postgres: postgres);
      });
      tearDown(() => fixture.close());
      kiri.property(
        'S1-S8 500 sequences seed $seed',
        () {
          kiri.forAll(
            kiri.list(
              kiri.integer(min: 0, max: 2147483647),
              minLength: 50,
              maxLength: 200,
            ),
            (commands) async {
              await fixture.baseFixture.raw('DELETE FROM test_temporal', null);
              await modelRun(fixture, commands);
              sequences++;
              if (sequences % 100 == 0) {
                stdout.writeln(
                  '${postgres ? 'pg' : 'sqlite'} sequences=$sequences '
                  'seed=$seed',
                );
              }
            },
            seed: seed,
            maxExamples: 500,
          );
        },
        timeout: const Timeout(Duration(minutes: 15)),
        tags: ['property', if (postgres) 'pg' else 'sqlite'],
      );
    });
  }
}
