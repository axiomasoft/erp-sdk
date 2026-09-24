import 'dart:io';
import 'package:postgres/postgres.dart';
import 'package:sp12_rls/catalog_diff.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('Usage: SP12_PG_URL=... dart run bin/ci_diff.dart database');
    exitCode = 64;
    return;
  }
  final uri = Uri.parse(
    Platform.environment['SP12_PG_URL'] ??
        'postgresql://postgres@127.0.0.1:55436/postgres',
  );
  final auth = uri.userInfo.split(':');
  final db = await Connection.open(
    Endpoint(
      host: uri.host,
      port: uri.hasPort ? uri.port : 5432,
      database: args.single,
      username: auth.first,
      password: auth.length > 1 ? Uri.decodeComponent(auth[1]) : null,
    ),
    settings: const ConnectionSettings(sslMode: SslMode.disable),
  );
  try {
    final same = await matchesCatalog(db, 'expected', 'actual');
    stdout.writeln(same ? 'RLS catalog: MATCH' : 'RLS catalog: DRIFT');
    exitCode = same ? 0 : 1;
  } finally {
    await db.close();
  }
}
