// Executable end-to-end benchmark, deliberately outside *_test discovery.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';
import '../support/harness.dart' as h;
import '../temporal/support.dart' show TestClock, TestIds;
import 'support.dart';

Future<void> main(List<String> args) async {
  int option(String name, int fallback) => int.parse(
    args.where((a) => a.startsWith('--$name=')).firstOrNull?.split('=').last ??
        '$fallback',
  );
  final count = option('rows', 100000);
  final seed = option('seed', 42);
  final warmup = option('warmup', 10);
  final iterations = option('iterations', 1000);
  if (count < 2 || count.isOdd || warmup < 1 || iterations < 1) {
    throw ArgumentError('Invalid benchmark dimensions');
  }
  final fixture = await h.Fixture.sqlite();
  try {
    final facts = FactSchema(rows: count ~/ 2, seed: seed);
    final db = await fixture.open(
      schema: h.modules(extra: [facts, RptSchemaModule()]),
    );
    await db.metrics.register(bundle());
    await fixture.raw('PRAGMA analysis_limit=1000', null);
    await fixture.raw('ANALYZE', null);
    final query = db.reporting(
      authz: pdp(),
      clock: TestClock(),
      ids: TestIds(),
    );
    final r = request(metrics: ['total', 'count'], group: ['category']);
    final who = actor();
    String? checksum;
    final samples = <int>[];
    for (var i = 0; i < warmup + iterations; i++) {
      final watch = Stopwatch()..start();
      final result = await query.run(r, who);
      watch.stop();
      if (result is! SemanticResult) {
        throw StateError('Benchmark query rejected: ${result.toJson()}');
      }
      final digest = sha256Hex(CanonicalJson.canonicalBytes(result.toJson()));
      checksum ??= digest;
      if (checksum != digest) {
        throw StateError('Nondeterministic benchmark result');
      }
      if (i >= warmup) samples.add(watch.elapsedMicroseconds);
    }
    samples.sort();
    final queryRow = (await fixture.raw(
      'SELECT compiled_sql FROM rpt_run LIMIT 1',
      h.orgA,
    )).single;
    final statement =
        jsonDecode(queryRow['compiled_sql']! as String) as Map<String, Object?>;
    // EXPLAIN uses the exact compiled query and safely quoted diagnostic
    // values.
    // Substitution is only for a trusted synthetic SQLite fixture, never
    // runtime.
    final binds = (statement['bindings']! as List).cast<Object>();
    final sql = (statement['sql']! as String).replaceAllMapped(
      RegExp(r'\?(\d+)'),
      (m) {
        final v = binds[int.parse(m[1]!) - 1];
        return v is String
            ? "'${v.replaceAll("'", "''")}'"
            : v is bool
            ? (v ? '1' : '0')
            : '$v';
      },
    );
    final explain = await fixture.raw('EXPLAIN QUERY PLAN $sql', null);
    if (explain.any(
      (e) => RegExp('SCAN t0(?!.*USING)').hasMatch(e['detail']! as String),
    )) {
      throw StateError('Fact full scan: $explain');
    }
    final cpu = File('/proc/cpuinfo').readAsLinesSync().firstWhere(
      (l) => l.startsWith('model name'),
      orElse: () => 'unknown',
    );
    final governorFile = File(
      '/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor',
    );
    final path = (fixture.connection as SqliteFileConnection).path;
    final disk = await Process.run('stat', ['-f', '-c', '%T', path]);
    final amounts = facts.facts.fold<int>(
      0,
      (s, f) => s + (f['amount']! as int),
    );
    final report = {
      'suite': 'reporting',
      'path': 'SemanticQuery.run (PDP + SQL + snapshot persistence)',
      'dataset': {
        'seed': seed,
        'rows': count,
        'orgs': 2,
        'checksum_amount': amounts,
      },
      'method': {
        'warmup': warmup,
        'iterations': iterations,
        'percentile': 'nearest-rank',
        'scenario': 'warm',
      },
      'environment': {
        'dart': Platform.version,
        'os': Platform.operatingSystemVersion,
        'cpu': cpu,
        'governor': governorFile.existsSync()
            ? governorFile.readAsStringSync().trim()
            : 'unknown',
        'filesystem': disk.stdout.toString().trim(),
        'database': await db.reportingEnvironment(),
      },
      'p50_us': samples[(samples.length * .50).ceil() - 1],
      'p95_us': samples[(samples.length * .95).ceil() - 1],
      'p99_us':
          samples[min(samples.length - 1, (samples.length * .99).ceil() - 1)],
      'result_sha256': checksum,
      'explain': explain,
      'threshold_p95_us': 200000,
    };
    stdout.writeln(jsonEncode(report));
  } finally {
    await fixture.close();
  }
}
