import 'dart:io';
import 'package:drift/native.dart';
import 'package:drift_postgres/drift_postgres.dart';
import 'package:postgres/postgres.dart' as pg;
import 'package:sp2_namespace/src/database.dart';
import 'package:sp2_namespace/src/dialect/tenant_dialect.dart';

/// Creates only fresh, locally named databases. Never resets the URL database.
class TestDatabase {
  TestDatabase(this.db, this._dispose);
  final NamespaceDatabase db;
  final Future<void> Function() _dispose;
  Future<void> close() async {
    await db.close();
    await _dispose();
  }

  static Future<TestDatabase> sqlite() async =>
      TestDatabase(NamespaceDatabase(NativeDatabase.memory()), () async {});

  static Future<TestDatabase> postgres() async {
    final url = Platform.environment['PARITY_PG_URL'];
    if (url == null)
      throw StateError('PARITY_PG_URL is required for PG validation');
    final uri = Uri.parse(url);
    final auth = uri.userInfo.split(':');
    final name = 'sp2_${pid}_${DateTime.now().microsecondsSinceEpoch}';
    final role = '${name}_app';
    const password = 'isolated_test_role';
    pg.Endpoint endpoint(String database, String user, String pass) =>
        pg.Endpoint(
          host: uri.host,
          port: uri.hasPort ? uri.port : 5432,
          database: database,
          username: user,
          password: pass,
        );
    const settings = pg.ConnectionSettings(sslMode: pg.SslMode.disable);
    final admin = await pg.Connection.open(
      endpoint(
        uri.path.substring(1),
        Uri.decodeComponent(auth[0]),
        Uri.decodeComponent(auth[1]),
      ),
      settings: settings,
    );
    // Identifiers originate solely from pid/time, never from user input.
    await admin.execute('CREATE DATABASE "$name"');
    try {
      await admin.execute(
        'CREATE ROLE "$role" LOGIN NOSUPERUSER NOBYPASSRLS '
        "PASSWORD '$password'",
      );
      final owner = NamespaceDatabase(
        PgDatabase(
          endpoint: endpoint(
            name,
            Uri.decodeComponent(auth[0]),
            Uri.decodeComponent(auth[1]),
          ),
          settings: settings,
        ),
      );
      try {
        await owner.select(owner.accounts).get(); // createAll, both dialects
        await TenantDialect(owner).installRls();
        await owner.customStatement('GRANT USAGE ON SCHEMA public TO "$role"');
        await owner.customStatement(
          'GRANT SELECT, INSERT, UPDATE, DELETE ON accounts, documents TO "$role"',
        );
      } finally {
        await owner.close();
      }
    } catch (_) {
      await admin.execute('DROP DATABASE "$name"');
      await admin.execute('DROP ROLE IF EXISTS "$role"');
      await admin.close();
      rethrow;
    }
    return TestDatabase(
      NamespaceDatabase(
        PgDatabase(
          endpoint: endpoint(name, role, password),
          settings: settings,
          enableMigrations: false,
        ),
      ),
      () async {
        try {
          await admin.execute('DROP DATABASE "$name"');
          await admin.execute('DROP ROLE "$role"');
        } finally {
          await admin.close();
        }
      },
    );
  }
}
