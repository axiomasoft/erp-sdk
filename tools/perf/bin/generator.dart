import 'dart:convert';
import 'dart:io';
import 'package:args/args.dart';
import 'package:semantic_perf/perf.dart';

Future<void> main(List<String> args) async {
  final p = ArgParser()
    ..addOption('rows', defaultsTo: '100000')
    ..addOption('seed', defaultsTo: '42')
    ..addOption('orgs', defaultsTo: '2')
    ..addOption('out', mandatory: true)
    ..addOption('dialect', allowed: ['sqlite', 'pg'], defaultsTo: 'sqlite');
  final a = p.parse(args);
  final db = a['dialect'] == 'pg'
      ? PerfDb.postgres(Platform.environment['PERF_PG_URL']!)
      : PerfDb.sqlite(a['out'] as String);
  try {
    stdout.writeln(
      jsonEncode(
        await generate(
          db,
          GenConfig(
            rows: int.parse(a['rows'] as String),
            seed: int.parse(a['seed'] as String),
            orgs: int.parse(a['orgs'] as String),
          ),
        ),
      ),
    );
  } finally {
    await db.close();
  }
}
