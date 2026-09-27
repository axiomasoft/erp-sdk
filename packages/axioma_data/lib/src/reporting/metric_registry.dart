part of '../db/axioma_database.dart';

/// Host-owned content registry. Modules contribute JSON, never SQL callbacks.
final class MetricRegistry {
  MetricRegistry._(this._database);
  final AxiomaDatabase _database;

  /// Atomically appends reviewed definitions and supersedes previous versions.
  /// Unknown fields, cycles, unsafe identifiers and invalid joins fail closed.
  Future<void> register(Map<String, Object?> bundle) {
    final frozen =
        jsonDecode(CanonicalJson.canonicalize(bundle)) as Map<String, Object?>;
    return _register(frozen);
  }

  Future<void> _register(Map<String, Object?> bundle) => _database.transaction(
    () async {
      _fields(bundle, {'models', 'dimensions', 'metrics'});
      await _database._db._dialectAdapter.lockPlugin('reporting:registry');
      final before = await _load();
      final models = _objects(bundle['models']);
      final dimensions = _objects(bundle['dimensions']);
      final metrics = _objects(bundle['metrics']);
      _Catalog(
        [...before.models.values, ...models],
        [...before.dimensions.values, ...dimensions],
        [...before.metrics.values, ...metrics],
      ).validate(_database._db);
      for (final (table, items, keyColumn) in [
        ('rpt_semantic_model', models, 'model_key'),
        ('rpt_dimension', dimensions, 'dim_key'),
        ('rpt_metric', metrics, 'metric_key'),
      ]) {
        for (final content in items) {
          final priorRows = await _database._db
              .select(_database._db._table(table))
              .get();
          final prior = priorRows
              .where(
                (r) =>
                    r[keyColumn] == content['key'] &&
                    r['superseded_by_id'] == null,
              )
              .firstOrNull;
          if (prior != null &&
              (content['version']! as int) != (prior['version']! as int) + 1) {
            throw ArgumentError('Definition versions must advance by one');
          }
          if (prior != null && prior['owner'] != content['owner']) {
            throw ArgumentError('Definition owner cannot change');
          }
          final values = <String, Object?>{
            'id': content['id'],
            keyColumn: content['key'],
            'owner': content['owner'],
            'version': content['version'],
            'superseded_by_id': null,
            'content': CanonicalJson.canonicalize(content),
            if (table == 'rpt_semantic_model') ...{
              'base_relation': content['relation'],
              'primary_time_dim': content['timeColumn'] ?? '',
              'default_grouping': CanonicalJson.canonicalize(
                content['defaultGrouping'] ?? [],
              ),
            },
            if (table == 'rpt_dimension') ...{
              'model_id': content['modelId'],
              'expr': content['column'],
              'kind': content['kind'],
              'data_type': content['dataType'],
            },
            if (table == 'rpt_metric') ...{
              'model_id': content['modelId'],
              'type': content['type'],
              'expression': CanonicalJson.canonicalize(content['expression']),
              'filter_expr': content['filter'] == null
                  ? null
                  : CanonicalJson.canonicalize(content['filter']),
              'grain': content['grain'],
              'currency_role': content['currencyRole'],
              'statutory_safe': content['statutorySafe'],
              'scope_semantics': content['scopeSemantics'],
              'row_scoped_allowed': content['rowScopedAllowed'],
              'numerator_metric_id': content['numerator'],
              'denominator_metric_id': content['denominator'],
              'window_spec': content['window'] == null
                  ? null
                  : CanonicalJson.canonicalize(content['window']),
              'format_role': content['formatRole'],
            },
          };
          await _database._db._dialectAdapter.insert(
            _database._db._table(table),
            values,
          );
          if (prior != null) {
            final t = _database._db._table(table);
            await (_database._db.update(
              t,
            )..where((t) => t.columnsByName['id']!.equals(prior['id']!))).write(
              _database._db._dialectAdapter._row(t, {
                'superseded_by_id': content['id'],
              }),
            );
          }
        }
      }
      for (final metric in metrics) {
        for (final dependency in _dependencies(metric).toSet()) {
          await _database._db._dialectAdapter.insert(
            _database._db._table('rpt_metric_dependency'),
            {
              'id': '${metric['id']}:$dependency',
              'metric_id': metric['id'],
              'depends_on_metric_id': dependency,
            },
          );
        }
      }
    },
  );

  Future<_Catalog> _load() async {
    Future<List<Map<String, Object?>>> read(String table) async => [
      for (final row
          in await _database._db.select(_database._db._table(table)).get())
        jsonDecode(row['content']! as String) as Map<String, Object?>,
    ];
    return _Catalog(
      await read('rpt_semantic_model'),
      await read('rpt_dimension'),
      await read('rpt_metric'),
    );
  }
}

void _fields(Map<String, Object?> value, Set<String> allowed) {
  if (value.keys.any((key) => !allowed.contains(key))) {
    throw ArgumentError('Unknown content fields');
  }
}

List<Map<String, Object?>> _objects(Object? value) =>
    (value == null ? <Object?>[] : value as List<Object?>)
        .map((v) => v! as Map<String, Object?>)
        .toList();
String _string(Map<String, Object?> m, String key) {
  final value = m[key];
  if (value is! String || value.isEmpty) throw ArgumentError('Missing $key');
  return value;
}

Map<String, Object?> _object(Object? v) => v! as Map<String, Object?>;
Iterable<String> _dependencies(Map<String, Object?> metric) sync* {
  if (metric['type'] == 'ratio') {
    yield _string(metric, 'numerator');
    yield _string(metric, 'denominator');
  }
  if (metric['type'] == 'derived') {
    final expr = _object(metric['expression']);
    yield _string(expr, 'left');
    yield _string(expr, 'right');
  }
}

final class _Catalog {
  _Catalog(
    Iterable<Map<String, Object?>> m,
    Iterable<Map<String, Object?>> d,
    Iterable<Map<String, Object?>> v,
  ) : models = _index(m),
      dimensions = _index(d),
      metrics = _index(v);
  final Map<String, Map<String, Object?>> models;
  final Map<String, Map<String, Object?>> dimensions;
  final Map<String, Map<String, Object?>> metrics;
  static Map<String, Map<String, Object?>> _index(
    Iterable<Map<String, Object?>> list,
  ) {
    final result = <String, Map<String, Object?>>{};
    for (final content in list) {
      final id = _string(content, 'id');
      if (result.containsKey(id)) {
        throw ArgumentError('Duplicate definition id');
      }
      result[id] =
          jsonDecode(CanonicalJson.canonicalize(content))
              as Map<String, Object?>;
    }
    return result;
  }

  Map<String, Object?> metric(String key, Map<String, String> versions) {
    final pinned = versions[key];
    final found =
        metrics.values
            .where(
              (m) => m['key'] == key && (pinned == null || m['id'] == pinned),
            )
            .toList()
          ..sort(
            (a, b) => (b['version']! as int).compareTo(a['version']! as int),
          );
    if (found.isEmpty) throw ArgumentError('Unknown metric');
    return found.first;
  }

  List<Map<String, Object?>> closure(Iterable<Map<String, Object?>> selected) {
    final output = <String, Map<String, Object?>>{};
    final active = <String>{};
    void visit(Map<String, Object?> m, int depth) {
      final id = _string(m, 'id');
      if (depth > 32 || active.contains(id)) {
        throw ArgumentError('Metric dependency cycle/depth');
      }
      if (output.containsKey(id)) return;
      active.add(id);
      for (final dep in _dependencies(m)) {
        final child = metrics[dep];
        if (child == null ||
            child['modelId'] != m['modelId'] ||
            child['currencyRole'] != m['currencyRole'] ||
            child['grain'] != m['grain']) {
          throw ArgumentError('Incompatible metric dependency');
        }
        visit(child, depth + 1);
      }
      active.remove(id);
      output[id] = m;
    }

    for (final m in selected) {
      visit(m, 0);
    }
    return output.values.toList();
  }

  void validate(StorageDatabase db) {
    const common = {'id', 'key', 'owner', 'version'};
    for (final group in [models, dimensions, metrics]) {
      final unique = <String>{};
      for (final value in group.values) {
        Ulid.parse(_string(value, 'id'));
        _string(value, 'owner');
        const DdlPolicy().identifier(_string(value, 'key'));
        if (value['version'] is! int ||
            (value['version']! as int) < 1 ||
            !unique.add('${value['key']}:${value['version']}')) {
          throw ArgumentError('Invalid definition version');
        }
      }
    }
    for (final m in models.values) {
      _fields(m, {
        ...common,
        'relation',
        'resourceType',
        'readAbility',
        'timeColumn',
        'knowledgeColumn',
        'attributes',
        'joins',
        'defaultGrouping',
        'sensitive',
        'statutorySource',
        'sequenceColumn',
      });
      for (final flag in ['sensitive', 'statutorySource']) {
        if (m[flag] != null && m[flag] is! bool) {
          throw ArgumentError('Invalid model governance');
        }
      }
      final table = db._table(_string(m, 'relation')).definition;
      if (!table.tenant) {
        throw ArgumentError('Reporting requires tenant relations');
      }
      _string(m, 'resourceType');
      _string(m, 'readAbility');
      final cols = {for (final c in table.columns) c.name: c};
      for (final key in ['timeColumn', 'knowledgeColumn', 'sequenceColumn']) {
        if (m[key] != null && cols[m[key]]?.type != StorageType.int64) {
          throw ArgumentError('Expected integer time/sequence column');
        }
      }
      for (final e in _object(m['attributes']).entries) {
        if (!e.key.startsWith('resource.') || cols[e.value] == null) {
          throw ArgumentError('Invalid resource attribute mapping');
        }
      }
      for (final j in _objects(m['joins'])) {
        _fields(j, {'targetModel', 'localColumn', 'targetColumn'});
        final target = models[j['targetModel']];
        if (target == null) throw ArgumentError('Unknown join model');
        final t = db._table(_string(target, 'relation')).definition;
        final uniqueKeys = [
          t.primaryKey,
          ['org_id', 'id'],
          for (final i in t.indexes.where((i) => i.unique)) i.columns,
        ];
        if (!uniqueKeys.any(
          (k) =>
              k.length == 1 && k.single == j['targetColumn'] ||
              k.length == 2 &&
                  k.contains('org_id') &&
                  k.contains(j['targetColumn']),
        )) {
          throw ArgumentError('Join must target a unique entity key');
        }
        final remote = t.columns
            .where((c) => c.name == j['targetColumn'])
            .firstOrNull;
        if (remote == null || cols[j['localColumn']]?.type != remote.type) {
          throw ArgumentError('Join column mismatch');
        }
      }
    }
    for (final d in dimensions.values) {
      _fields(d, {
        ...common,
        'modelId',
        'column',
        'kind',
        'dataType',
        'valueAbility',
      });
      if (d['valueAbility'] != null) _string(d, 'valueAbility');
      final m = models[d['modelId']];
      if (m == null || !{'time', 'categorical'}.contains(d['kind'])) {
        throw ArgumentError('Invalid dimension');
      }
      final column = db
          ._table(_string(m, 'relation'))
          .definition
          .columns
          .where((c) => c.name == d['column'])
          .firstOrNull;
      if (column == null || column.type.name != d['dataType']) {
        throw ArgumentError('Dimension type mismatch');
      }
    }
    for (final m in metrics.values) {
      _fields(m, {
        ...common,
        'modelId',
        'type',
        'expression',
        'filter',
        'grain',
        'currencyRole',
        'statutorySafe',
        'scopeSemantics',
        'rowScopedAllowed',
        'numerator',
        'denominator',
        'window',
        'formatRole',
        'valueAbility',
      });
      final model = models[m['modelId']];
      if (model == null ||
          !{'simple', 'cumulative', 'ratio', 'derived'}.contains(m['type']) ||
          !{'functional', 'transaction'}.contains(m['currencyRole']) ||
          !{'org_wide', 'row_scoped'}.contains(m['scopeSemantics']) ||
          m['statutorySafe'] is! bool ||
          m['rowScopedAllowed'] is! bool) {
        throw ArgumentError('Invalid metric governance');
      }
      _string(m, 'grain');
      _string(m, 'formatRole');
      if (m['statutorySafe'] == true &&
          (model['statutorySource'] != true ||
              m['currencyRole'] != 'functional')) {
        throw ArgumentError('Uncertified statutory source');
      }
      final expr = _object(m['expression']);
      if (m['type'] == 'simple' || m['type'] == 'cumulative') {
        _fields(expr, {'op', 'column'});
        if (!{'sum', 'count', 'min', 'max'}.contains(expr['op'])) {
          throw ArgumentError('Invalid measure');
        }
        if (expr['op'] != 'count') {
          final col = db
              ._table(_string(model, 'relation'))
              .definition
              .columns
              .where((c) => c.name == expr['column'])
              .firstOrNull;
          if (col?.type != StorageType.int64) {
            throw ArgumentError('Measure must be integer');
          }
        }
      } else if (m['type'] == 'derived') {
        _fields(expr, {'op', 'left', 'right'});
        if (!{'add', 'subtract', 'multiply'}.contains(expr['op'])) {
          throw ArgumentError('Invalid derived expression');
        }
      } else if (expr.isNotEmpty) {
        throw ArgumentError('Ratio uses metric references');
      }
      if (m['filter'] != null) {
        AxfExpr.fromJson(
          _object(m['filter']),
        ).validate(_object(model['attributes']).keys.toSet());
      }
      if (m['valueAbility'] != null) _string(m, 'valueAbility');
      if (m['statutorySafe'] == true &&
          _dependencies(m).any((id) => metrics[id]?['statutorySafe'] != true)) {
        throw ArgumentError('Unsafe statutory dependency');
      }
      if (m['type'] == 'cumulative') {
        if (!{'sum', 'count'}.contains(expr['op'])) {
          throw ArgumentError('Non-additive cumulative measure');
        }
        final window = _object(m['window']);
        _fields(window, {'dimension', 'preceding'});
        if (window['preceding'] != null &&
            (window['preceding'] is! int ||
                (window['preceding']! as int) < 0)) {
          throw ArgumentError('Invalid window');
        }
        if (!dimensions.values.any(
          (d) => d['key'] == window['dimension'] && d['kind'] == 'time',
        )) {
          throw ArgumentError('Missing time window dimension');
        }
      }
    }
    closure(metrics.values);
  }
}
