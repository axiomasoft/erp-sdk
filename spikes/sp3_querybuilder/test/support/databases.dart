import 'dart:io';
import 'package:drift/native.dart';
import 'package:drift_postgres/drift_postgres.dart';
import 'package:postgres/postgres.dart' as pg;
import 'package:sp3_querybuilder/src/data/database.dart';

class TestDatabase {
  TestDatabase(this.db, this._dispose);
  final QueryDatabase db;
  final Future<void> Function() _dispose;
  Future<void> close() async {
    await db.close();
    await _dispose();
  }

  static Future<TestDatabase> sqlite() async =>
      TestDatabase(QueryDatabase(NativeDatabase.memory()), () async {});

  static Future<TestDatabase> postgres() async {
    final url = Platform.environment['PARITY_PG_URL'];
    if (url == null)
      throw StateError('PARITY_PG_URL is required for PG validation');
    final uri = Uri.parse(url);
    final auth = uri.userInfo.split(':');
    final name = 'sp3_${pid}_${DateTime.now().microsecondsSinceEpoch}';
    pg.Endpoint endpoint(String database) => pg.Endpoint(
      host: uri.host,
      port: uri.hasPort ? uri.port : 5432,
      database: database,
      username: Uri.decodeComponent(auth[0]),
      password: Uri.decodeComponent(auth[1]),
    );
    const settings = pg.ConnectionSettings(sslMode: pg.SslMode.disable);
    final admin = await pg.Connection.open(
      endpoint(uri.path.substring(1)),
      settings: settings,
    );
    // Fresh fixture only; never modify the URL database's schema.
    await admin.execute('CREATE DATABASE "$name"');
    return TestDatabase(
      QueryDatabase(PgDatabase(endpoint: endpoint(name), settings: settings)),
      () async {
        try {
          await admin.execute('DROP DATABASE "$name"');
        } finally {
          await admin.close();
        }
      },
    );
  }
}
