part of '../axioma_database.dart';

final class _ReportingSql {
  _ReportingSql(this.sql, this.params);
  final String sql;
  final List<Object> params;
}

final class _ReportingDialect {
  _ReportingDialect(this.db);
  final StorageDatabase db;
  String quote(String name) => db._dialectAdapter.quote(name);
  bool get postgres => db.executor.dialect == SqlDialect.postgres;
  Future<Map<String, Object?>> environment() async {
    if (postgres) {
      return {
        'dialect': 'postgres',
        'version':
            (await db.customSelect('SHOW server_version').getSingle()).data,
      };
    }
    final pragmas = <String, Object?>{};
    for (final name in [
      'journal_mode',
      'synchronous',
      'foreign_keys',
      'cache_size',
      'temp_store',
    ]) {
      pragmas[name] = (await db.customSelect('PRAGMA $name').getSingle())
          .data
          .values
          .single;
    }
    return {
      'dialect': 'sqlite',
      'version':
          (await db
                  .customSelect('SELECT sqlite_version() AS version')
                  .getSingle())
              .data,
      'compile_options': [
        for (final row in await db.customSelect('PRAGMA compile_options').get())
          row.data,
      ],
      'pragmas': pragmas,
    };
  }

  Future<void> snapshot() async {
    if (postgres) {
      await db.customStatement(
        'SET TRANSACTION ISOLATION LEVEL REPEATABLE READ',
      );
    }
  }

  Future<List<Map<String, Object?>>> execute(_ReportingSql statement) async => [
    for (final row
        in await db
            .customSelect(
              statement.sql,
              variables: [
                for (final value in statement.params)
                  switch (value) {
                    String() => Variable<String>(value),
                    int() => Variable<int>(value),
                    bool() => Variable<bool>(value),
                    _ => throw ArgumentError('Unsupported SQL binding'),
                  },
              ],
            )
            .get())
      row.data,
  ];

  _ReportingSql compile(_QueryPlan plan, int knowledge, int limit) {
    final params = <Object>[];
    String bind(Object value) {
      params.add(value);
      final placeholder = postgres ? '\$${params.length}' : '?${params.length}';
      return value is int ? 'CAST($placeholder AS BIGINT)' : placeholder;
    }

    final aliases = {for (final (i, id) in plan.models.keys.indexed) id: 't$i'};
    final root = plan.models.keys.first;
    String column(String model, String col) =>
        '${aliases[model]}.${quote(col)}';
    final columns = {
      for (final e in plan.models.entries)
        e.key: {
          for (final c
              in db._table(_string(e.value, 'relation')).definition.columns)
            c.name: c.type,
        },
    };
    ({String sql, StorageType? type}) expression(AxfExpr e, String model) {
      switch (e) {
        case Lit(:final value):
          return (
            sql: value == null
                ? 'NULL'
                : value is bool
                ? (value ? 'TRUE' : 'FALSE')
                : bind(value),
            type: switch (value) {
              int() => StorageType.int64,
              String() => StorageType.text,
              bool() => StorageType.boolean,
              _ => null,
            },
          );
        case Attr(:final path):
          final attrs = {
            ..._object(plan.models[model]!['attributes']),
            'resource.id': 'id',
            'resource.org_id': 'org_id',
          };
          final name = attrs[path];
          if (name is! String || !columns[model]!.containsKey(name)) {
            throw const _ReportDenied('deny.unmapped_predicate');
          }
          return (sql: column(model, name), type: columns[model]![name]);
        case Binary(:final op, :final left, :final right):
          final mark = params.length;
          final a = expression(left, model);
          final b = expression(right, model);
          if (op == 'and' || op == 'or') {
            if (a.type != null && a.type != StorageType.boolean ||
                b.type != null && b.type != StorageType.boolean) {
              throw const _ReportDenied('deny.predicate_type');
            }
            return (
              sql: '(${a.sql} ${op.toUpperCase()} ${b.sql})',
              type: StorageType.boolean,
            );
          }
          if (a.type == null || b.type == null || a.type != b.type) {
            params.removeRange(mark, params.length);
            return (sql: 'NULL', type: StorageType.boolean);
          }
          if (!{'eq', 'ne'}.contains(op) && a.type != StorageType.int64) {
            params.removeRange(mark, params.length);
            return (sql: 'NULL', type: StorageType.boolean);
          }
          final operator = {
            'eq': '=',
            'ne': '<>',
            'lt': '<',
            'le': '<=',
            'gt': '>',
            'ge': '>=',
          }[op];
          if (operator == null) {
            throw const _ReportDenied('deny.unsupported_predicate');
          }
          return (
            sql: '(${a.sql} $operator ${b.sql})',
            type: StorageType.boolean,
          );
        case Not(:final child):
          final c = expression(child, model);
          if (c.type != null && c.type != StorageType.boolean) {
            throw const _ReportDenied('deny.predicate_type');
          }
          return (sql: '(NOT ${c.sql})', type: StorageType.boolean);
        case Ternary(:final condition, :final yes, :final no):
          final c = expression(condition, model);
          final a = expression(yes, model);
          final b = expression(no, model);
          if (c.type != null && c.type != StorageType.boolean ||
              a.type != null && b.type != null && a.type != b.type) {
            throw const _ReportDenied('deny.predicate_type');
          }
          return (
            sql:
                '(CASE WHEN ${c.sql} THEN ${a.sql} '
                'WHEN NOT ${c.sql} THEN ${b.sql} ELSE NULL END)',
            type: a.type ?? b.type,
          );
      }
    }

    String predicate(AxfExpr e, String model) {
      final x = expression(e, model);
      if (x.type != StorageType.boolean && x.type != null) {
        throw const _ReportDenied('deny.predicate_type');
      }
      return '(${x.sql})';
    }

    final where = <String>[];
    for (final entry in plan.models.entries) {
      final model = entry.value;
      final id = entry.key;
      where.add('${column(id, 'org_id')} = ${bind(plan.permit.subject.orgId)}');
      for (final scope in plan.scopes[id]!) {
        where.add(predicate(AxfExpr.fromJson(scope.predicate), id));
      }
      if (model['knowledgeColumn'] case final String key) {
        where.add('${column(id, key)} <= ${bind(knowledge)}');
      }
    }
    final time = _string(plan.models[root]!, 'timeColumn');
    where
      ..add('${column(root, time)} >= ${bind(plan.request.from)}')
      ..add('${column(root, time)} < ${bind(plan.request.to)}');
    for (final filter in plan.request.filters) {
      final d = plan.dimensions[filter['dimension']]!;
      final model = _string(d, 'modelId');
      final col = _string(d, 'column');
      final value = filter['value']!;
      final type = switch (value) {
        int() => StorageType.int64,
        String() => StorageType.text,
        bool() => StorageType.boolean,
        _ => null,
      };
      if (columns[model]![col] != type) {
        throw const _ReportDenied('invalid.filter_type');
      }
      if (!{'eq', 'ne'}.contains(filter['op']) && type != StorageType.int64) {
        throw const _ReportDenied('invalid.filter_type');
      }
      final op = {
        'eq': '=',
        'ne': '<>',
        'lt': '<',
        'le': '<=',
        'gt': '>',
        'ge': '>=',
      }[filter['op']]!;
      where.add('${column(model, col)} $op ${bind(value)}');
    }
    final groups = [
      for (final key in plan.request.groupBy)
        column(
          _string(plan.dimensions[key]!, 'modelId'),
          _string(plan.dimensions[key]!, 'column'),
        ),
    ];
    final select = <String>[for (final (i, g) in groups.indexed) '$g AS d$i'];
    for (final (i, m) in plan.leaves.indexed) {
      if (plan.masked.contains(m['id'])) {
        select.add('MAX(CAST(NULL AS BIGINT)) AS v$i');
        continue;
      }
      final expr = _object(m['expression']);
      final op = _string(expr, 'op');
      final source = op == 'count'
          ? '1'
          : column(root, _string(expr, 'column'));
      final filter = m['filter'];
      final condition = filter == null
          ? null
          : predicate(AxfExpr.fromJson(_object(filter)), root);
      final value = condition == null
          ? source
          : 'CASE WHEN $condition THEN $source ELSE NULL END';
      final aggregate = op == 'count'
          ? 'COUNT($value)'
          : '${op.toUpperCase()}($value)';
      select.add(
        '${op == 'sum' ? 'COALESCE($aggregate, 0)' : aggregate} AS v$i',
      );
    }
    final from = StringBuffer(
      '${quote(_string(plan.models[root]!, 'relation'))} ${aliases[root]}',
    );
    for (final entry in plan.joins.entries) {
      final j = entry.value;
      final target = entry.key;
      final source = _string(j, 'source');
      from.write(
        ' JOIN ${quote(_string(plan.models[target]!, 'relation'))} '
        '${aliases[target]}'
        ' ON ${column(source, _string(j, 'localColumn'))} '
        '= ${column(target, _string(j, 'targetColumn'))}'
        ' AND ${column(source, 'org_id')} = ${column(target, 'org_id')}',
      );
    }
    return _ReportingSql(
      'SELECT ${select.join(', ')} FROM $from WHERE ${where.join(' AND ')}'
      '${groups.isEmpty ? '' : ' GROUP BY ${groups.join(', ')}'}'
      '${groups.isEmpty ? '' : ' ORDER BY ${groups.join(', ')}'} '
      'LIMIT ${limit + 1}',
      params,
    );
  }

  Iterable<String> constraints(SchemaTable table) sync* {
    if (table.name == 'rpt_metric') {
      yield "CHECK (currency_role IN ('functional','transaction'))";
      yield "CHECK (type IN ('simple','cumulative','ratio','derived'))";
      yield "CHECK (scope_semantics IN ('org_wide','row_scoped'))";
      yield 'CHECK (version > 0)';
    }
  }

  Future<void> protect() async {
    for (final table in db._catalog.values.where(
      (t) => const {
        'rpt_semantic_model',
        'rpt_metric',
        'rpt_dimension',
        'rpt_definition',
        'rpt_metric_dependency',
        'rpt_definition_line',
        'rpt_definition_mapping',
      }.contains(t.actualTableName),
    )) {
      final name = table.actualTableName;
      final target = quote(name);
      final versioned = table.columnsByName.containsKey('superseded_by_id');
      final equality = table.columnsByName.keys
          .where((k) => k != 'superseded_by_id')
          .map(
            (k) => postgres
                ? 'NEW.${quote(k)} IS NOT DISTINCT FROM OLD.${quote(k)}'
                : 'NEW.${quote(k)} IS OLD.${quote(k)}',
          )
          .join(' AND ');
      final update = versioned
          ? 'OLD.superseded_by_id IS NULL '
                'AND NEW.superseded_by_id IS NOT NULL AND $equality'
          : 'FALSE';
      if (postgres) {
        final body =
            "BEGIN IF TG_OP = 'UPDATE' AND ($update) THEN RETURN NEW; "
            "END IF; RAISE EXCEPTION 'Reporting content is immutable'; END";
        await db.customStatement(
          'CREATE OR REPLACE FUNCTION ${name}_immutable() '
          'RETURNS trigger LANGUAGE plpgsql AS '
          "'${body.replaceAll("'", "''")}'",
        );
        await db.customStatement(
          'DROP TRIGGER IF EXISTS rpt_immutable ON $target',
        );
        await db.customStatement(
          'CREATE TRIGGER rpt_immutable BEFORE UPDATE OR DELETE ON $target '
          'FOR EACH ROW EXECUTE FUNCTION ${name}_immutable()',
        );
      } else {
        await db.customStatement(
          'CREATE TRIGGER IF NOT EXISTS ${name}_immutable_update '
          'BEFORE UPDATE ON $target WHEN NOT ($update) BEGIN '
          "SELECT RAISE(ABORT, 'Reporting content is immutable'); END",
        );
        await db.customStatement(
          'CREATE TRIGGER IF NOT EXISTS ${name}_immutable_delete '
          'BEFORE DELETE ON $target BEGIN '
          "SELECT RAISE(ABORT, 'Reporting content is immutable'); END",
        );
      }
    }
  }
}
