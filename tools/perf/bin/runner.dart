import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:args/args.dart';
import 'package:drift/drift.dart';
import 'package:semantic_perf/perf.dart';
import 'package:sqlite3/sqlite3.dart';

Future<void> writer((String, SendPort) input) async {
  final (path, parent) = input;
  final control = ReceivePort();
  var stopping = false;
  control.listen((_) {
    stopping = true;
  });
  final db = PerfDb.sqlite(path);
  var batches = 0;
  try {
    await db.configure();
    parent.send(control.sendPort);
    while (!stopping) {
      await generate(
        db,
        GenConfig(rows: 100, seed: 1042 + batches, orgs: 1),
        append: true,
        checksum: false,
      );
      batches++;
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    parent.send({'batches': batches, 'appended_lines': batches * 100});
  } catch (e, st) {
    parent.send({'error': '$e', 'stack': '$st'});
  } finally {
    await db.close();
    control.close();
  }
}

Future<void> main(List<String> args) async {
  // Connection-cold iterations intentionally use distinct executors.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final parser = ArgParser()
    ..addOption('db', mandatory: true)
    ..addOption('json', mandatory: true)
    ..addOption('dialect', allowed: ['sqlite', 'pg'], defaultsTo: 'sqlite')
    ..addOption(
      'scenario',
      allowed: ['warm', 'cold', 'writer', 'rollup'],
      defaultsTo: 'warm',
    )
    ..addOption('iterations', defaultsTo: '1000')
    ..addMultiOption(
      'queries',
      allowed: ['q3', 'q4', 'q5', 'raw'],
      defaultsTo: ['q3', 'q4', 'q5', 'raw'],
    )
    ..addOption('warmup', defaultsTo: '10')
    ..addOption('run-id', defaultsTo: '1');
  final a = parser.parse(args),
      path = a['db'] as String,
      scenario = a['scenario'] as String;
  final pg = a['dialect'] == 'pg',
      n = int.parse(a['iterations'] as String),
      w = int.parse(a['warmup'] as String);
  if (pg && scenario == 'writer')
    throw ArgumentError('writer scenario is SQLite-only');
  PerfDb open() => pg
      ? PerfDb.postgres(Platform.environment['PERF_PG_URL']!)
      : PerfDb.sqlite(path);
  final db = open();
  ReceivePort? writerPort;
  StreamIterator<dynamic>? messages;
  SendPort? stopWriter;
  final report = <String, Object?>{};
  int walSize() =>
      File('$path-wal').existsSync() ? File('$path-wal').lengthSync() : 0;
  try {
    await db.configure();
    await db.analyze();
    report['dataset'] = jsonDecode(
      (await db.rows(
            "SELECT value FROM perf_meta WHERE key='config'",
          )).single['value']
          as String,
    );
    report['lines_before'] = await db.scalar(
      'SELECT COUNT(*) FROM fin_journal_line',
    );
    report['selected_lines'] = await db.scalar(
      '''SELECT COUNT(*) FROM fin_journal_line l JOIN fin_journal_entry e ON e.id=l.entry_id
      WHERE e.org_id=1 AND e.branch_id IN (1,2) AND e.occurred_on>='2025-01-01' AND e.occurred_on<'2026-01-01' ''',
    );
    report['env'] = {
      'dart': Platform.version,
      'os': Platform.operatingSystemVersion,
      'processors': Platform.numberOfProcessors,
      'cpu': File('/proc/cpuinfo').readAsLinesSync().firstWhere(
        (x) => x.startsWith('model name'),
        orElse: () => 'unknown',
      ),
      'governor':
          File(
            '/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor',
          ).existsSync()
          ? File(
              '/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor',
            ).readAsStringSync().trim()
          : 'unknown',
      'disk': (await Process.run('df', [
        '-T',
        pg ? '.' : path,
      ])).stdout.toString().trim(),
      'background_load':
          'shared development host; other containers running; no host tuning',
    };
    report['engine'] = await db.rows(
      pg ? 'SELECT version()' : 'SELECT sqlite_version()',
    );
    if (!pg) {
      report['compile_options'] = await db.rows('PRAGMA compile_options');
      report['pragmas'] = {
        for (final key in [
          'journal_mode',
          'synchronous',
          'cache_size',
          'temp_store',
          'foreign_keys',
          'mmap_size',
        ])
          key: await db.rows('PRAGMA $key'),
      };
    }
    await db.refresh();
    if (jsonEncode(await db.metric()) !=
        jsonEncode(await db.metric(rollup: true)))
      throw StateError('Rollup mismatch');
    report['rollup_parity'] = true;
    final plans = <String, Object>{};
    for (final month in [false, true]) {
      final plan = await db.explain(month: month);
      assertIndexedPlan(plan, pg: pg);
      plans[month ? 'month' : 'year'] = plan;
    }
    // The rollup may legitimately sequential-scan on PG when most of it is
    // selected; this does not waive the required live-query index gate above.
    plans['rollup'] = await db.explain(rollup: true);
    report['plans'] = plans;
    if (scenario == 'writer') {
      await db.customStatement('PRAGMA wal_checkpoint(TRUNCATE)');
      report['wal_bytes_before'] = walSize();
      writerPort = ReceivePort();
      messages = StreamIterator(writerPort);
      await Isolate.spawn(writer, (path, writerPort.sendPort));
      await messages.moveNext();
      if (messages.current is! SendPort)
        throw StateError('${messages.current}');
      stopWriter = messages.current as SendPort;
    }
    final results = <String, Object>{};
    if (scenario == 'rollup') {
      await generate(
        db,
        const GenConfig(rows: 10000, seed: 1042, orgs: 1),
        append: true,
      );
      final sw = Stopwatch()..start();
      final delta = await db.refresh();
      sw.stop();
      results['refresh'] = {
        'delta_lines': delta,
        'elapsed_us': sw.elapsedMicroseconds,
      };
      if (jsonEncode(await db.metric()) !=
          jsonEncode(await db.metric(rollup: true)))
        throw StateError('Delta mismatch');
    }
    for (final month in [false, true]) {
      if (!(a['queries'] as List<String>).contains(month ? 'q4' : 'q3'))
        continue;
      results[month ? 'q4_month' : 'q3_year'] = await bench(
        () async {
          if (scenario == 'cold') {
            final connection = open();
            try {
              await connection.configure();
              await connection.metric(month: month);
            } finally {
              await connection.close();
            }
          } else {
            await db.metric(month: month);
          }
        },
        warmup: scenario == 'cold' ? 0 : w,
        iterations: n,
      );
    }
    if (scenario != 'writer' && (a['queries'] as List<String>).contains('q5'))
      results['q5_rollup'] = await bench(
        () async {
          await db.metric(rollup: true);
        },
        warmup: w,
        iterations: n,
      );
    if (!pg &&
        scenario == 'warm' &&
        (a['queries'] as List<String>).contains('raw')) {
      final raw = sqlite3.open(path);
      try {
        raw.execute('PRAGMA cache_size=-64000');
        raw.execute('PRAGMA temp_store=MEMORY');
        results['q3_raw_sqlite'] = await bench(
          () {
            raw.select(db.metricSql(), db.metricArgs());
          },
          warmup: w,
          iterations: n,
        );
      } finally {
        raw.close();
      }
    }
    if (stopWriter != null) {
      stopWriter.send('stop');
      stopWriter = null;
      await messages!.moveNext();
      report['writer'] = messages.current;
      if ((messages.current as Map).containsKey('error'))
        throw StateError('${messages.current}');
      report['wal_bytes_after'] = walSize();
      await db.customStatement('PRAGMA wal_checkpoint(TRUNCATE)');
    }
    report.addAll({
      'scenario': scenario,
      'dialect': pg ? 'pg' : 'sqlite',
      'run_id': a['run-id'],
      'cold_definition':
          'connection reopened including setup; OS/PG shared cache NOT evicted',
      'results': results,
      'lines_after': await db.scalar('SELECT COUNT(*) FROM fin_journal_line'),
    });
    final out = File(a['json'] as String);
    await out.parent.create(recursive: true);
    await out.writeAsString(
      '${const JsonEncoder.withIndent('  ').convert(report)}\n',
    );
    stdout.writeln(
      jsonEncode({
        'report': out.path,
        'p95_us': {
          for (final e in results.entries) e.key: (e.value as Map)['p95_us'],
        },
      }),
    );
  } finally {
    stopWriter?.send('stop');
    await messages?.cancel();
    writerPort?.close();
    await db.close();
  }
}
