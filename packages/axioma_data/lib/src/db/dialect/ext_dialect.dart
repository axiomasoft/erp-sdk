part of '../axioma_database.dart';

final class _ExtDialect {
  _ExtDialect(this.db);
  final StorageDatabase db;
  _DataDialect get sql => db._dialectAdapter;
  String expression(ExtIndex index) {
    final numeric = [ExtValueType.int, ExtValueType.money].contains(index.type);
    if (db.executor.dialect == SqlDialect.sqlite) {
      final extracted =
          "json_extract(\"ext\", '\$.${index.owner}.${index.fieldKey}')";
      return numeric || index.type == ExtValueType.bool
          ? 'CAST($extracted AS INTEGER)'
          : 'CAST($extracted AS TEXT)';
    }
    final extracted =
        "(\"ext\"::jsonb #>> '{${index.owner},${index.fieldKey}}')";
    if (index.type == ExtValueType.bool) {
      return "CASE $extracted WHEN 'true' THEN 1 "
          "WHEN 'false' THEN 0 ELSE NULL END";
    }
    return numeric ? 'CAST($extracted AS BIGINT)' : extracted;
  }

  List<GeneratedColumn<Object>> columns(_SchemaTable table) {
    return [
      for (final i in table.definition.extIndexes)
        if ([
          ExtValueType.int,
          ExtValueType.money,
          ExtValueType.bool,
        ].contains(i.type))
          GeneratedColumn<int>(
            i.columnName,
            table.aliasedName,
            true,
            type: DriftSqlType.int,
            generatedAs: GeneratedAs(
              CustomExpression<int>(expression(i)),
              true,
            ),
          )
        else
          GeneratedColumn<String>(
            i.columnName,
            table.aliasedName,
            true,
            type: DriftSqlType.string,
            generatedAs: GeneratedAs(
              CustomExpression<String>(expression(i)),
              true,
            ),
          ),
    ];
  }

  Future<void> createIndex(ExtIndex i) => db.customStatement(
    'CREATE INDEX IF NOT EXISTS ${sql.quote(i.indexName)} '
    'ON ${sql.quote(i.entity)} '
    '(${sql.quote(i.columnName)})',
  );
  Future<void> migrate(ExtIndex i) async {
    final table = db._table(i.entity);
    if (db.executor.dialect == SqlDialect.sqlite) {
      // STORED columns require a full migration rebuild, never runtime ALTER.
      await Migrator(db).alterTable(TableMigration(table));
      // Migrator restores existing indexes/triggers; install only missing indexes.
      for (final index in table.definition.extIndexes) {
        await createIndex(index);
      }
    } else {
      final numeric = [
        ExtValueType.int,
        ExtValueType.money,
        ExtValueType.bool,
      ].contains(i.type);
      await db.customStatement(
        'ALTER TABLE ${sql.quote(i.entity)} ADD COLUMN '
        '${sql.quote(i.columnName)} ${numeric ? 'BIGINT' : 'TEXT'} '
        'GENERATED ALWAYS AS (${expression(i)}) STORED',
      );
      await createIndex(i);
    }
  }

  Future<List<Map<String, Object?>>> matching(
    ExtIndex i,
    OrgId org,
    Object value,
    Pagination pagination,
  ) async {
    final rhs = value is bool ? (value ? 1 : 0) : value;
    final column = sql.quote(i.columnName);
    final isInt = rhs is int;
    final bindings = <Variable<Object>>[
      Variable<String>(org.value.toString()),
      if (isInt) Variable<int>(rhs) else Variable<String>(rhs as String),
      Variable<int>(pagination.limit),
      Variable<int>(pagination.offset),
    ];
    final placeholders = db.executor.dialect == SqlDialect.sqlite
        ? ['?', '?', '?', '?']
        : [r'$1', r'$2', r'$3', r'$4'];
    final query =
        'SELECT * FROM ${sql.quote(i.entity)} '
        'WHERE "org_id" = ${placeholders[0]} '
        'AND $column = ${placeholders[1]} ORDER BY "id" '
        'LIMIT ${placeholders[2]} OFFSET ${placeholders[3]}';
    return (await db.customSelect(query, variables: bindings).get())
        .map((r) => r.data)
        .toList();
  }
}
