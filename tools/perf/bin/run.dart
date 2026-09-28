// Reporting uses the SDK workspace's exact locked dependencies and real facade.
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  if (!args.contains('--suite=reporting')) {
    stderr.writeln(
      'Usage: dart run tools/perf/bin/run.dart --suite=reporting '
      '[--runs=5] [--rows=100000] [--seed=42] [--iterations=1000] [--out=DIR]',
    );
    exitCode = 64;
    return;
  }
  final runs = int.parse(
    args.where((a) => a.startsWith('--runs=')).firstOrNull?.split('=').last ??
        '5',
  );
  if (runs < 1) throw ArgumentError('runs must be positive');
  final reports = <Map<String, Object?>>[];
  final output = Directory(
    args.where((a) => a.startsWith('--out=')).firstOrNull?.substring(6) ??
        'build/semantic_reporting_perf',
  )..createSync(recursive: true);
  for (var run = 0; run < runs; run++) {
    final process = await Process.run(Platform.resolvedExecutable, [
      'run',
      'packages/axioma_data/test/reporting/perf_runner.dart',
      ...args.where(
        (a) =>
            !a.startsWith('--suite=') &&
            !a.startsWith('--runs=') &&
            !a.startsWith('--out='),
      ),
    ]);
    if (process.exitCode != 0) {
      stderr.write(process.stderr);
      stderr.write(process.stdout);
      exitCode = process.exitCode;
      return;
    }
    final report =
        jsonDecode(process.stdout.toString().trim().split('\n').last)
            as Map<String, Object?>;
    reports.add(report);
    File('${output.path}/run-${run + 1}.json').writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(report)}\n',
    );
    stdout.writeln(
      'reporting run ${run + 1}/$runs: P95 ${report['p95_us']} us',
    );
  }
  final values = reports.map((r) => r['p95_us']! as int).toList()..sort();
  final summary = {
    'runs': runs,
    'p95_median_us': values[values.length ~/ 2],
    'p95_min_us': values.first,
    'p95_max_us': values.last,
    'threshold_us': 200000,
    'pass': values[values.length ~/ 2] <= 200000,
  };
  File(
    '${output.path}/summary.json',
  ).writeAsStringSync('${jsonEncode(summary)}\n');
  stdout.writeln(jsonEncode(summary));
  if (summary['pass'] != true) exitCode = 1;
}
