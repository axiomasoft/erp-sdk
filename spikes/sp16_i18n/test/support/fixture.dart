import 'dart:io';
import 'package:drift/native.dart';
import 'package:drift_postgres/drift_postgres.dart';
import 'package:postgres/postgres.dart' as pg;
import 'package:sp16_i18n/database.dart';

class Fixture {
  Fixture(this.db, this.dispose);
  final I18nDatabase db;
  final Future<void> Function() dispose;

  static Future<Fixture> sqlite() async =>
      Fixture(I18nDatabase(NativeDatabase.memory()), () async {});

  static Future<Fixture> postgres() async {
    final url = Platform.environment['SP16_PG_URL'];
    if (url == null)
      throw StateError('SP16_PG_URL required; no skipped PG tests');
    final uri = Uri.parse(url), auth = uri.userInfo.split(':');
    final name = 'sp16_${pid}_${DateTime.now().microsecondsSinceEpoch}';
    pg.Endpoint endpoint(String database) => pg.Endpoint(
      host: uri.host,
      port: uri.hasPort ? uri.port : 5432,
      database: database,
      username: Uri.decodeComponent(auth.first),
      password: auth.length > 1 ? Uri.decodeComponent(auth[1]) : null,
    );
    const settings = pg.ConnectionSettings(sslMode: pg.SslMode.disable);
    final admin = await pg.Connection.open(
      endpoint(uri.path.substring(1)),
      settings: settings,
    );
    try {
      await admin.execute('CREATE DATABASE "$name"');
    } catch (_) {
      await admin.close();
      rethrow;
    }
    return Fixture(
      I18nDatabase(PgDatabase(endpoint: endpoint(name), settings: settings)),
      () async {
        try {
          await admin.execute('DROP DATABASE "$name"');
        } finally {
          await admin.close();
        }
      },
    );
  }

  Future<void> close() async {
    try {
      await db.close();
    } finally {
      await dispose();
    }
  }
}
