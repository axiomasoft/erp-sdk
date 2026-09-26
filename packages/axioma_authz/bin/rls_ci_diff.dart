import 'dart:convert';
import 'dart:io';

import 'package:axioma_authz/src/rls/manifest.dart';
import 'package:axioma_data/rls_tools.dart';
import 'package:postgres/postgres.dart';

Future<void> main(List<String> args) async {
  final base = File.fromUri(Platform.script).parent.parent.path;
  final compiled = compileRlsManifest(
    jsonDecode(File('$base/policies/sources.json').readAsStringSync())
        as Map<String, Object?>,
  );
  if (compiled != File('$base/policies/generated.sql').readAsStringSync()) {
    stderr.writeln('RLS compiler/golden: DRIFT');
    exitCode = 1;
    return;
  }
  if (args.length > 1) {
    stderr.writeln(
      'Usage: AXIOMA_AUTHZ_PG_URL=... dart run bin/rls_ci_diff.dart database',
    );
    exitCode = 64;
    return;
  }
  final uri = Uri.parse(
    Platform.environment['AXIOMA_AUTHZ_PG_URL'] ??
        'postgresql://axioma_test:axioma_local_test@127.0.0.1:55452/axioma_data_test',
  );
  final auth = uri.userInfo.split(':');
  final db = await Connection.open(
    Endpoint(
      host: uri.host,
      port: uri.hasPort ? uri.port : 5432,
      database: args.isEmpty ? uri.path.substring(1) : args.single,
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
