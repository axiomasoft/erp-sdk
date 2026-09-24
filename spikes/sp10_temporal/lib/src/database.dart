import 'package:drift/drift.dart';

part 'database.g.dart';

class Temporal {
  const Temporal();
}

mixin TemporalColumns on Table {
  TextColumn get id => text()();
  TextColumn get validFrom => text()();
  TextColumn get validTo => text().nullable()();
  IntColumn get recordedAt => integer()();
  TextColumn get supersededById => text().nullable()();
  IntColumn get supersededAt => integer().nullable()();
  @override
  Set<Column> get primaryKey => {id};
}

@Temporal()
class SpTemporalRules extends Table with TemporalColumns {
  TextColumn get ruleKey => text()();
  TextColumn get jurisdictionId => text()();
  TextColumn get payload => text()();
  TextColumn get ext => text().withDefault(const Constant('{}'))();
  @override
  String get tableName => 'sp_temporal_rule';
  @override
  List<String> get customConstraints => [
    'FOREIGN KEY (superseded_by_id) REFERENCES sp_temporal_rule(id)',
    'CHECK (valid_to IS NULL OR valid_from < valid_to)',
    'CHECK ((superseded_by_id IS NULL) = (superseded_at IS NULL))',
  ];
}

/// Schema and migration/query surface stay internal to the isolated PoC.
@DriftDatabase(tables: [SpTemporalRules])
class TemporalDatabase extends _$TemporalDatabase {
  TemporalDatabase(super.e);

  bool get isPostgres => executor.dialect == SqlDialect.postgres;
  @override
  int get schemaVersion => 1;
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {},
    beforeOpen: (_) async {
      if (!isPostgres) {
        await customStatement('PRAGMA foreign_keys = ON');
        await customStatement('PRAGMA busy_timeout = 5000');
        await customStatement('PRAGMA journal_mode = WAL');
      }
    },
  );

  String param(int n) => isPostgres ? '\$$n' : '?$n';

  Future<List<Map<String, dynamic>>> query(
    String sql, [
    List<Variable> variables = const [],
  ]) async => (await customSelect(
    sql,
    variables: variables,
  ).get()).map((row) => row.data).toList();

  Future<void> install() async {
    await createMigrator().createAll();
    await customStatement(
      'CREATE INDEX sp_key_valid ON sp_temporal_rule '
      '(rule_key, jurisdiction_id, valid_from)',
    );
    await customStatement(
      'CREATE INDEX sp_current ON sp_temporal_rule '
      '(rule_key, jurisdiction_id, valid_from) WHERE superseded_by_id IS NULL',
    );
    if (isPostgres) {
      // text::date is STABLE (DateStyle-dependent), not IMMUTABLE. Fixed ISO
      // components + make_date retain the common TEXT storage without lying
      // about function volatility. NULL propagates to an unbounded range end.
      String date(String column) =>
          'make_date('
          'substring($column, 1, 4)::int, '
          'substring($column, 6, 2)::int, '
          'substring($column, 9, 2)::int)';
      await customStatement(
        'ALTER TABLE sp_temporal_rule ADD COLUMN validity '
        'daterange GENERATED ALWAYS AS '
        "(daterange(${date('valid_from')}, ${date('valid_to')}, '[)')) STORED",
      );
      await customStatement('CREATE EXTENSION IF NOT EXISTS btree_gist');
      await customStatement(
        'ALTER TABLE sp_temporal_rule '
        'ADD CONSTRAINT sp_no_overlap EXCLUDE USING gist '
        '(rule_key WITH =, jurisdiction_id WITH =, validity WITH &&) '
        'WHERE (superseded_by_id IS NULL) DEFERRABLE INITIALLY IMMEDIATE',
      );
      await customStatement(
        'CREATE INDEX sp_ext ON sp_temporal_rule '
        "((ext::jsonb #>> '{plg_x,field}'))",
      );
    } else {
      await customStatement(
        'ALTER TABLE sp_temporal_rule ADD COLUMN ext_f '
        "TEXT GENERATED ALWAYS AS (json_extract(ext, '\$.plg_x.field')) VIRTUAL",
      );
      await customStatement('CREATE INDEX sp_ext ON sp_temporal_rule (ext_f)');
    }
  }

  String get extExpression =>
      isPostgres ? "(ext::jsonb #>> '{plg_x,field}')" : 'ext_f';
}
