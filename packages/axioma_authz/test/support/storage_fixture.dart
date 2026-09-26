// Keep independently inspectable setup and mutation steps in security tests.
import 'dart:io';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:postgres/postgres.dart' as pg;
import 'package:sqlite3/sqlite3.dart' as sqlite_native;

final orgA = OrgId(Ulid.parse('01ARZ3NDEKTSV4RRFFQ69G5FAV'));
final orgB = OrgId(Ulid.parse('01ARZ3NDEKTSV4RRFFQ69G5FAW'));
Ulid id(int suffix) =>
    Ulid.parse('01ARZ3NDEKTSV4RRFFQ69G5${suffix.toString().padLeft(3, '0')}');
List<SchemaModule> modules({Iterable<SchemaModule> extra = const []}) => [
  RefSchemaModule(
    seeds: [
      SchemaSeed('ref_jurisdiction', {
        'id': id(1).toString(),
        'created_at': 0,
        'parent_id': null,
        'kind': 'country',
        'code': 'RU',
        'path': 'RU',
        'name_i18n': '{"ru":"Россия"}',
        'valid_from': 0,
        'valid_to': null,
        'recorded_at': 0,
        'superseded_by_id': null,
      }),
      SchemaSeed('ref_currency', {
        'id': id(2).toString(),
        'created_at': 0,
        'code': 'RUB',
        'numeric_code': '643',
        'minor_exponent': 2,
        'rounding_mode_amount': 'halfEven',
        'rounding_mode_price': 'halfEven',
        'override_source': null,
      }),
    ],
  ),
  CoreSchemaModule(
    seeds: [
      for (final org in [orgA, orgB])
        SchemaSeed('core_organization', {
          'id': org.value.toString(),
          'created_at': 0,
          'name': 'Org',
          'country_jurisdiction_id': id(1).toString(),
          'functional_currency': 'RUB',
          'self_party_id': null,
          'settings': '{}',
          'period_locked_until': null,
          'deleted_at': null,
        }),
    ],
  ),
  DocSchemaModule(),
  SysSchemaModule(),
  ExtSchemaModule(
    seeds: [
      SchemaSeed('ext_plugin', {
        'id': id(3).toString(),
        'created_at': 0,
        'plugin_key': 'plg_demo',
        'version': '1.0.0',
        'min_sdk_version': '0.1.0',
        'manifest': '{}',
        'status': 'enabled',
      }),
    ],
  ),
  ImpSchemaModule(),
  ...extra,
];

final class Fixture {
  Fixture(this.connection, this.dispose, this.raw);
  final DataConnection connection;
  final Future<void> Function() dispose;
  final Future<List<Map<String, Object?>>> Function(String sql, OrgId? org) raw;
  AxiomaDatabase? db;
  Future<AxiomaDatabase> open({
    List<SchemaModule>? schema,
    int version = 1,
  }) async {
    await db?.close();
    return db = await AxiomaDatabase.compose(
      connection: connection,
      modules: schema ?? modules(),
      schemaVersion: version,
    );
  }

  Future<void> close() async {
    await db?.close();
    await dispose();
  }

  static Future<Fixture> sqlite() async {
    final dir = await Directory.systemTemp.createTemp('axioma_data_');
    final path = '${dir.path}/fixture.sqlite';
    return Fixture(
      SqliteFileConnection(path),
      () => dir.delete(recursive: true),
      (sql, org) async {
        final native = sqlite_native.sqlite3.open(path)
          ..execute('PRAGMA foreign_keys = ON');
        try {
          return native.select(sql).map(Map<String, Object?>.from).toList();
        } finally {
          native.close();
        }
      },
    );
  }

  static Future<Fixture> postgres() async {
    pg.Endpoint endpoint(String name) => pg.Endpoint(
      host: '127.0.0.1',
      port: 55452,
      database: name,
      username: 'axioma_test',
      password: 'axioma_local_test',
    );
    const settings = pg.ConnectionSettings(sslMode: pg.SslMode.disable);
    final admin = await pg.Connection.open(
      endpoint('axioma_data_test'),
      settings: settings,
    );
    final name =
        'axioma_p52_${pid}_${DateTime.now().microsecondsSinceEpoch}_test';
    if (!RegExp(r'^[a-z0-9_]+_test$').hasMatch(name)) {
      throw StateError('Unsafe test database');
    }
    await admin.execute('CREATE DATABASE "$name"');
    final role = '${name}_role';
    await admin.execute('CREATE ROLE "$role" NOLOGIN');
    final setup = await pg.Connection.open(endpoint(name), settings: settings);
    await setup.execute('GRANT USAGE, CREATE ON SCHEMA public TO "$role"');
    await setup.execute(
      'ALTER DEFAULT PRIVILEGES '
      'GRANT SELECT, INSERT, UPDATE, DELETE, REFERENCES ON TABLES TO "$role"',
    );
    await setup.close();
    return Fixture(
      PostgresConnection(
        host: '127.0.0.1',
        port: 55452,
        database: name,
        username: 'axioma_test',
        password: 'axioma_local_test',
        requireTls: false,
        manageSchema: true,
        runtimeRole: role,
      ),
      () async {
        try {
          await admin.execute('DROP DATABASE "$name"');
          await admin.execute('DROP ROLE "$role"');
        } finally {
          await admin.close();
        }
      },
      (sql, org) async {
        final inspector = await pg.Connection.open(
          endpoint(name),
          settings: settings,
        );
        try {
          if (org == null) {
            return (await inspector.execute(
              sql,
            )).map((r) => r.toColumnMap()).toList();
          }
          await inspector.execute('SET ROLE "$role"');
          return await inspector.runTx((tx) async {
            await tx.execute(
              pg.Sql.named("SELECT set_config('axioma.org_id', @org, true)"),
              parameters: {'org': org.value.toString()},
            );
            return (await tx.execute(sql)).map((r) => r.toColumnMap()).toList();
          });
        } finally {
          await inspector.close();
        }
      },
    );
  }
}
