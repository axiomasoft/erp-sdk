part of 'reporting.dart';

final class _ReportingSql {
  _ReportingSql(this.sql, this.params);
  final String sql;
  final List<Object> params;
}

final class _ReportingCompiler {
  _ReportingCompiler(this._store);
  final ReportingPersistence _store;
  bool get postgres => _store.postgres;
  String quote(String name) {
    const DdlPolicy().identifier(name);
    return '"$name"';
  }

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
          for (final c in _store.schema(_string(e.value, 'relation')).columns)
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
}
