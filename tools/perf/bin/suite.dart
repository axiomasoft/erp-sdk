import 'dart:convert';
import 'dart:io';

/// Each measured run is a fresh process; generation is outside the timings.
Future<void> main(List<String> args) async {
  final reportDir = args.isEmpty
      ? '../../spikes/sp17_semantic_perf/reports'
      : args.single;
  Future<void> run(String script, List<String> options) async {
    final p = await Process.start(Platform.resolvedExecutable, [
      'run',
      'bin/$script.dart',
      ...options,
    ]);
    await Future.wait([stdout.addStream(p.stdout), stderr.addStream(p.stderr)]);
    final code = await p.exitCode;
    if (code != 0) throw StateError('$script exited $code');
  }

  Future<void> measure(
    String db,
    String name, {
    String scenario = 'warm',
    int n = 1000,
    String dialect = 'sqlite',
    int id = 1,
  }) => run('runner', [
    '--db',
    db,
    '--json',
    '$reportDir/$name.json',
    '--scenario',
    scenario,
    '--iterations',
    '$n',
    '--dialect',
    dialect,
    '--run-id',
    '$id',
  ]);
  // Existing datasets are accepted only by runner; generator never overwrites.
  final temp = await Directory.systemTemp.createTemp('sp17-suite-');
  stdout.writeln('Datasets retained at ${temp.path}');
  for (final seed in [42, 43]) {
    final db = '${temp.path}/j100k-$seed.db';
    await run('generator', ['--out', db, '--seed', '$seed']);
    for (var r = 1; r <= (seed == 42 ? 5 : 1); r++) {
      await measure(db, 'sqlite-100k-s$seed-warm-r$r', id: r);
    }
    if (seed == 42) {
      await measure(db, 'sqlite-100k-s42-cold', scenario: 'cold', n: 50);
      await measure(db, 'sqlite-100k-s42-writer', scenario: 'writer');
      await measure(db, 'sqlite-100k-s42-rollup', scenario: 'rollup');
    }
  }
  final big = '${temp.path}/j1m.db';
  await run('generator', ['--out', big, '--rows', '1000000']);
  await measure(big, 'sqlite-1m-s42-warm');
  await measure(big, 'sqlite-1m-s42-cold', scenario: 'cold', n: 50);
  await run('runner', [
    '--db',
    big,
    '--scenario',
    'rollup',
    '--queries',
    'q5',
    '--json',
    '$reportDir/sqlite-1m-s42-rollup.json',
  ]);
  await measure('unused', 'pg-100k-s42-warm', dialect: 'pg');
  await measure(
    'unused',
    'pg-100k-s42-rollup',
    dialect: 'pg',
    scenario: 'rollup',
  );
  final warm = <int>[];
  for (var i = 1; i <= 5; i++) {
    final r =
        jsonDecode(
              await File(
                '$reportDir/sqlite-100k-s42-warm-r$i.json',
              ).readAsString(),
            )
            as Map;
    warm.add(r['results']['q3_year']['p95_us'] as int);
  }
  warm.sort();
  stdout.writeln(
    jsonEncode({
      'q3_p95_median_us': warm[2],
      'min_us': warm.first,
      'max_us': warm.last,
    }),
  );
}
