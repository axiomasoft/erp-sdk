@Tags(['golden'])
library;

import 'dart:io';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';
import 'support.dart';

void main() {
  final dialect = Platform.environment['DIALECT'] ?? 'both';
  if (!['sqlite', 'postgres', 'both'].contains(dialect)) {
    throw ArgumentError('Unknown DIALECT=$dialect');
  }
  final cases = readJsonLines(
    Platform.environment['AXIOMA_GOLDEN_CASES'] ??
        'test/golden/illustrative.cases.jsonl',
  );
  final results = <String, Map<String, Object?>>{};
  for (final pg in [
    if (dialect != 'postgres') false,
    if (dialect != 'sqlite') true,
  ]) {
    group(pg ? 'postgres' : 'sqlite', () {
      late GoldenHost host;
      setUpAll(() async {
        host = await GoldenHost.open(postgres: pg);
      });
      tearDownAll(() => host.close());
      for (final c in cases) {
        test(c['case_id']! as String, () async {
          final actual = await host.run(c);
          expect(
            actual,
            c['expected'],
            reason: '${c['case_id']} amounts AND trace hash',
          );
          final key = c['case_id']! as String;
          if (results.containsKey(key)) {
            expect(
              CanonicalJson.canonicalize(actual),
              CanonicalJson.canonicalize(results[key]),
            );
          }
          results[key] = actual;
        });
      }
    });
  }
  tearDownAll(() {
    final output = Platform.environment['AXIOMA_GOLDEN_OUTPUT'];
    if (output != null) {
      File(output).writeAsStringSync(CanonicalJson.canonicalize(results));
    }
  });
}
