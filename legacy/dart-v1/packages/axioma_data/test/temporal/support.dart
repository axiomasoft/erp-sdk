// Test-only data fixture owns direct storage setup/inspection for guard tests.
// ignore_for_file: axioma_lints/axioma_no_raw_sql
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_data/src/db/axioma_database.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift_postgres/drift_postgres.dart';
import 'package:postgres/postgres.dart' as pg;
import '../support/harness.dart' as base;

const tableName = 'test_temporal';
const epoch = 1700000000000000;
DateTime instant(int tick) =>
    DateTime.fromMicrosecondsSinceEpoch(epoch + tick, isUtc: true);
String day(int n) => DateTime.utc(
  2026,
).add(Duration(days: n)).toIso8601String().substring(0, 10);

final class TestClock implements Clock {
  int tick = 100;
  @override
  DateTime nowUtc() => instant(tick);
  @override
  BusinessDate todayInOffset(Duration offset) =>
      BusinessDate.ofUtc(nowUtc().add(offset));
}

final class TestIds implements UlidGenerator {
  int counter = 0;
  @override
  Ulid next() {
    final bytes = Uint8List(16);
    ByteData.sublistView(bytes).setUint64(8, ++counter);
    return Ulid.fromBytes(bytes);
  }
}

final class Row implements TemporalRow {
  const Row({
    this.id = '',
    this.key = 'K',
    this.zone = 'RU',
    this.validFrom = '2026-01-01',
    this.validTo,
    this.recordedAt = 0,
    this.supersededById,
    this.supersededAt,
    this.payload = '{}',
    this.ext = '{}',
  });
  factory Row.fromMap(Map<String, Object?> map) => Row(
    id: map['id']! as String,
    key: map['rule_key']! as String,
    zone: map['jurisdiction_id']! as String,
    validFrom: map['valid_from']! as String,
    validTo: map['valid_to'] as String?,
    recordedAt: map['recorded_at']! as int,
    supersededById: map['superseded_by_id'] as String?,
    supersededAt: map['superseded_at'] as int?,
    payload: map['payload']! as String,
    ext: map['ext']! as String,
  );
  @override
  final String id;
  final String key;
  final String zone;
  final String payload;
  final String ext;
  @override
  final String validFrom;
  @override
  final String? validTo;
  @override
  final int recordedAt;
  @override
  final String? supersededById;
  @override
  final int? supersededAt;
  Map<String, Object?> toMap() => {
    'id': id,
    'rule_key': key,
    'jurisdiction_id': zone,
    'valid_from': validFrom,
    'valid_to': validTo,
    'recorded_at': recordedAt,
    'superseded_by_id': supersededById,
    'superseded_at': supersededAt,
    'payload': payload,
    'ext': ext,
  };
}

final class Codec implements TemporalCodec<Row> {
  const Codec();
  @override
  String get tableName => 'test_temporal';
  @override
  Map<String, Object?> encode(Row row) => {
    'rule_key': row.key,
    'jurisdiction_id': row.zone,
    'payload': row.payload,
    'ext': row.ext,
  };
  @override
  Row decode(Map<String, Object?> values) => Row.fromMap(values);
}

final class TestModule extends SchemaModule {
  @override
  String get key => 'test';
  @override
  Set<String> get prefixes => {'test_'};
  @override
  List<SchemaTable> get tables => [
    SchemaTable(
      name: tableName,
      columns: [
        ...temporalColumns,
        const SchemaColumn('rule_key', StorageType.text),
        const SchemaColumn('jurisdiction_id', StorageType.text),
        const SchemaColumn('payload', StorageType.text),
        const SchemaColumn('ext', StorageType.text),
      ],
      temporalKey: ['rule_key', 'jurisdiction_id'],
    ),
  ];
}

final class Fixture {
  Fixture(this.baseFixture, this.db, this.peer);
  final base.Fixture baseFixture;
  final StorageDatabase db;
  final StorageDatabase peer;
  final clock = TestClock();
  final ids = TestIds();
  DriftTemporalRepository<Row> repo({bool other = false}) =>
      DriftTemporalRepository(
        other ? peer : db,
        const Codec(),
        clock,
        ids,
        null,
      );
  Future<List<Row>> rows() async =>
      (await db.customSelect('SELECT * FROM $tableName').get())
          .map((r) => Row.fromMap(r.data))
          .toList();
  Future<void> close() async {
    await db.close();
    await peer.close();
    await baseFixture.close();
  }

  static Future<Fixture> open({required bool postgres}) async {
    final fixture = await (postgres
        ? base.Fixture.postgres()
        : base.Fixture.sqlite());
    final plan = MigrationPlan([TestModule()], schemaVersion: 1);
    const DdlPolicy().validateComposition(plan.modules);
    QueryExecutor executor({required bool owner}) {
      final connection = fixture.connection;
      if (connection is SqliteFileConnection) {
        return NativeDatabase.createInBackground(
          File(connection.path),
          setup: (raw) {
            raw
              ..execute('PRAGMA journal_mode = WAL')
              ..execute('PRAGMA busy_timeout = 5000')
              ..execute('PRAGMA foreign_keys = ON');
          },
        );
      }
      final pgConnection = connection as PostgresConnection;
      return PgDatabase(
        endpoint: pg.Endpoint(
          host: pgConnection.host,
          port: pgConnection.port,
          database: pgConnection.database,
          username: pgConnection.username,
          password: pgConnection.password,
        ),
        settings: const pg.ConnectionSettings(sslMode: pg.SslMode.disable),
        enableMigrations: owner,
      );
    }

    final db = StorageDatabase(
      executor(owner: true),
      plan,
      fixture.connection.runtimeRole,
      manageSchema: true,
    );
    await db.customSelect('SELECT 1').get();
    final peer = StorageDatabase(
      executor(owner: false),
      plan,
      fixture.connection.runtimeRole,
      manageSchema: false,
    );
    await peer.customSelect('SELECT 1').get();
    return Fixture(fixture, db, peer);
  }
}

String dump(Iterable<Row> input) {
  final rows = input.toList()
    ..sort((a, b) {
      var c = a.key.compareTo(b.key);
      if (c == 0) c = a.zone.compareTo(b.zone);
      if (c == 0) c = a.recordedAt.compareTo(b.recordedAt);
      if (c == 0) c = a.id.compareTo(b.id);
      return c;
    });
  return CanonicalJson.canonicalize(rows.map((r) => r.toMap()).toList());
}

String json(Object? value) => CanonicalJson.canonicalize(value);
Map<String, Object?> object(Object? value) =>
    (value! as Map).cast<String, Object?>();
List<Object?> array(Object? value) => value! as List<Object?>;
Map<String, Object?> parse(String value) => object(jsonDecode(value));
