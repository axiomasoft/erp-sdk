import 'dart:io';
import 'package:axioma_data/axioma_data.dart';
import '../../../../packages/axioma_data/test/temporal/support.dart';

Future<void> main() async {
  final f = await Fixture.open(postgres: true);
  try {
    final name = (f.baseFixture.connection as PostgresConnection).database;
    final result = await Process.run('docker', ['exec',
      'axioma_data_parity-postgres-1', 'psql', '-U', 'axioma_test',
      '-d', name, '-c', r'\d+ test_temporal']);
    stdout.write(result.stdout);
    stderr.write(result.stderr);
    exitCode = result.exitCode;
  } finally { await f.close(); }
}
