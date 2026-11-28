import 'dart:io';
import 'package:postgres/postgres.dart' as pg;
import 'perf.dart';

/// Creates/drops only the database it owns on a disposable test PG service.
class PerfFixture {
  PerfFixture(this.db, this.dispose);
  final PerfDb db;
  final Future<void> Function() dispose;
  static Future<PerfFixture> pgFixture() async {
    final url = Platform.environment['PERF_PG_URL'];
    if (url == null)
      throw StateError('PERF_PG_URL required; PostgreSQL is not skipped');
    final uri = Uri.parse(url), auth = uri.userInfo.split(':');
    final admin = await pg.Connection.open(
      pg.Endpoint(
        host: uri.host,
        port: uri.hasPort ? uri.port : 5432,
        database: uri.path.substring(1),
        username: Uri.decodeComponent(auth[0]),
        password: auth.length > 1 ? Uri.decodeComponent(auth[1]) : null,
      ),
      settings: const pg.ConnectionSettings(sslMode: pg.SslMode.disable),
    );
    final name = 'perf_${pid}_${DateTime.now().microsecondsSinceEpoch}';
    try {
      await admin.execute('CREATE DATABASE "$name"');
    } catch (_) {
      await admin.close();
      rethrow;
    }
    return PerfFixture(
      PerfDb.postgres(uri.replace(path: '/$name').toString()),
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
