import 'dart:io';
import 'package:drift/native.dart';
import 'package:drift_postgres/drift_postgres.dart';
import 'package:postgres/postgres.dart' as pg;
import 'package:sp10_temporal/src/database.dart';

/// Every fixture owns a fresh database/file and two independent connections.
/// The database named in PARITY_PG_URL is never migrated or cleared.
class Fixture {
  Fixture(this.db, this.peer, this._dispose, {this.owner});
  final TemporalDatabase db, peer;
  final TemporalDatabase? owner;
  final Future<void> Function() _dispose;

  Future<void> close() async {
    await db.close();
    await peer.close();
    await owner?.close();
    await _dispose();
  }

  static Future<Fixture> open(bool postgres) async {
    if (!postgres) {
      final dir = await Directory.systemTemp.createTemp('erp_sp10_');
      final file = File('${dir.path}/temporal.sqlite');
      final db = TemporalDatabase(NativeDatabase.createInBackground(file));
      await db.install();
      final peer = TemporalDatabase(NativeDatabase.createInBackground(file));
      await peer.query('SELECT 1'); // initialize before contending
      return Fixture(db, peer, () => dir.delete(recursive: true));
    }
    final url = Platform.environment['PARITY_PG_URL'];
    if (url == null)
      throw StateError('PARITY_PG_URL is required; PG cannot skip');
    final uri = Uri.parse(url);
    final auth = uri.userInfo.split(':');
    final name = 'sp10_${pid}_${DateTime.now().microsecondsSinceEpoch}';
    final role = '${name}_app';
    const password = 'sp10_disposable_role';
    pg.Endpoint endpoint(String database, {bool app = false}) => pg.Endpoint(
      host: uri.host,
      port: uri.hasPort ? uri.port : 5432,
      database: database,
      username: app ? role : Uri.decodeComponent(auth[0]),
      password: app ? password : Uri.decodeComponent(auth[1]),
    );
    const settings = pg.ConnectionSettings(sslMode: pg.SslMode.disable);
    final admin = await pg.Connection.open(
      endpoint(uri.path.substring(1)),
      settings: settings,
    );
    await admin.execute('CREATE DATABASE "$name"');
    final owner = TemporalDatabase(
      PgDatabase(
        endpoint: endpoint(name),
        settings: settings,
        enableMigrations: false,
      ),
    );
    try {
      await admin.execute(
        'CREATE ROLE "$role" LOGIN NOSUPERUSER NOBYPASSRLS '
        "PASSWORD '$password'",
      );
      await owner.install();
      await owner.customStatement('GRANT USAGE ON SCHEMA public TO "$role"');
      await owner.customStatement(
        'GRANT SELECT, INSERT ON sp_temporal_rule TO "$role"',
      );
      await owner.customStatement(
        'GRANT UPDATE '
        '(valid_to, superseded_by_id, superseded_at) '
        'ON sp_temporal_rule TO "$role"',
      );
    } catch (_) {
      await owner.close();
      await admin.execute('DROP DATABASE "$name"');
      await admin.execute('DROP ROLE IF EXISTS "$role"');
      await admin.close();
      rethrow;
    }
    TemporalDatabase connect() => TemporalDatabase(
      PgDatabase(
        endpoint: endpoint(name, app: true),
        settings: settings,
        enableMigrations: false,
      ),
    );
    final db = connect(), peer = connect();
    await db.query('SELECT 1');
    await peer.query('SELECT 1');
    return Fixture(db, peer, () async {
      try {
        await admin.execute('DROP DATABASE "$name"');
        await admin.execute('DROP ROLE "$role"');
      } finally {
        await admin.close();
      }
    }, owner: owner);
  }
}
