// Keep independently inspectable setup and mutation steps in security tests.
import 'dart:io';

import 'package:axioma_authz/axioma_authz.dart';
import 'package:postgres/postgres.dart';

import 'corpus.dart';

class Fixture {
  Fixture._(
    this.admin,
    this.db,
    this.app,
    this.owner,
    this.name,
    this.appRole,
    this.ownerRole,
  );
  final Connection admin;
  final Connection db;
  final Connection app;
  final Connection owner;
  final String name;
  final String appRole;
  final String ownerRole;
  static Future<Fixture> open(Corpus corpus) async {
    final uri = Uri.parse(
      Platform.environment['AXIOMA_AUTHZ_PG_URL'] ??
          'postgresql://axioma_test:axioma_local_test@127.0.0.1:55452/axioma_data_test',
    );
    final auth = uri.userInfo.split(':');
    final name = 'az55_${pid}_${DateTime.now().microsecondsSinceEpoch}';
    final appRole = 'az55_app_${pid}_${DateTime.now().microsecondsSinceEpoch}';
    final ownerRole =
        'az55_owner_${pid}_${DateTime.now().microsecondsSinceEpoch}';
    Future<Connection> connect(String database, String user) => Connection.open(
      Endpoint(
        host: uri.host,
        port: uri.hasPort ? uri.port : 5432,
        database: database,
        username: user,
        password: auth.length > 1 ? Uri.decodeComponent(auth[1]) : null,
      ),
      settings: const ConnectionSettings(sslMode: SslMode.disable),
    );
    final admin = await connect(uri.path.substring(1), auth.first);
    await admin.execute('CREATE DATABASE ${identifier(name)}');
    final db = await connect(name, auth.first);
    await admin.execute(
      'CREATE ROLE ${identifier(appRole)} LOGIN NOSUPERUSER NOBYPASSRLS',
    );
    await admin.execute(
      'CREATE ROLE ${identifier(ownerRole)} LOGIN NOSUPERUSER NOBYPASSRLS',
    );
    await admin.execute(
      'GRANT ${identifier(appRole)} TO ${identifier(ownerRole)}',
    );
    for (final schema in ['expected', 'actual']) {
      await db.execute('CREATE SCHEMA $schema');
      for (final t in tables) {
        await db.execute(
          'CREATE TABLE $schema.${t.name} (id text PRIMARY KEY, '
          'org_id text NOT NULL, created_by text, cost_center text, '
          'state text, amount_minor bigint)',
        );
        if (schema == 'actual') {
          await db.runTx((tx) async {
            for (final row in corpus.rows[t.name]!) {
              await tx.execute(
                Sql.named(
                  'INSERT INTO actual.${t.name} VALUES '
                  '(@id,@org,@owner,@cc,@state,@amount)',
                ),
                parameters: {
                  'id': row.id,
                  'org': row.orgId,
                  'owner': row.attrs['created_by'],
                  'cc': row.attrs['cost_center'],
                  'state': row.attrs['state'],
                  'amount': row.attrs['amount_minor'],
                },
              );
            }
          });
        }
        await db.execute(
          'ALTER TABLE $schema.${t.name} OWNER TO ${identifier(ownerRole)}',
        );
      }
      for (final sql in compileRls(schema, corpus.access, appRole: appRole)) {
        await db.execute(sql);
      }
      await db.execute(
        'GRANT USAGE ON SCHEMA $schema TO ${identifier(appRole)}, '
        '${identifier(ownerRole)}',
      );
      await db.execute(
        'GRANT SELECT,INSERT,UPDATE,DELETE ON ALL TABLES IN SCHEMA '
        '$schema TO ${identifier(appRole)}',
      );
    }
    final app = await connect(name, auth.first);
    final owner = await connect(name, auth.first);
    await app.execute('SET ROLE ${identifier(appRole)}');
    await owner.execute('SET ROLE ${identifier(ownerRole)}');
    return Fixture._(
      admin,
      db,
      app,
      owner,
      name,
      appRole,
      ownerRole,
    );
  }

  Future<T> asSubject<T>(
    Subject s,
    Future<T> Function(TxSession) body, {
    bool asOwner = false,
  }) => (asOwner ? owner : app).runTx((tx) async {
    await tx.execute(
      Sql.named(
        "SELECT set_config('axioma.org_id',@org,true), "
        "set_config('axioma.user_id',@user,true)",
      ),
      parameters: {
        'org': s.orgId,
        'user': s.id,
      },
    );
    return body(tx);
  });
  Future<void> close() async {
    await app.close();
    await owner.close();
    await db.close();
    await admin.execute('DROP DATABASE ${identifier(name)}');
    await admin.execute('DROP ROLE ${identifier(appRole)}');
    await admin.execute('DROP ROLE ${identifier(ownerRole)}');
    await admin.close();
  }
}
