// ILLUSTRATIVE DEV SEED — не является налоговым контентом.
// Explicit maintainer utility; never runs automatically in CI.
import 'dart:convert';
import 'support.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1 || args.single != '--bless') {
    throw ArgumentError('Explicit --bless required');
  }
  final cases = readJsonLines('test/golden/illustrative.cases.jsonl');
  final host = await GoldenHost.open(postgres: false);
  try {
    for (final c in cases) {
      final actual = await host.run(c);
      final expected = c['expected']! as Map;
      // Arithmetic is a manually checked oracle and cannot be blessed away.
      if (expected['total_tax_minor'] != actual['total_tax_minor']) {
        throw StateError(
          'Manual total differs for ${c['case_id']}: $actual vs $expected',
        );
      }
      c['expected'] = actual;
    }
    packageFile('test/golden/illustrative.cases.jsonl').writeAsStringSync(
      '# ILLUSTRATIVE DEV SEED — не является налоговым контентом.\n'
      '${cases.map(jsonEncode).join('\n')}\n',
    );
  } finally {
    await host.close();
  }
}
