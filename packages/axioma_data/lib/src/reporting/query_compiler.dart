part of '../db/axioma_database.dart';

List<List<Map<String, Object?>>> _paths(
  _Catalog c,
  String root,
  String target,
  int depth, [
  Set<String> visited = const {},
  List<int>? budget,
]) {
  budget ??= [0];
  if (++budget[0] > 4096) throw const _ReportDenied('limit.join_graph');
  if (root == target) return [[]];
  if (depth == 0 || visited.contains(root)) return [];
  return [
    for (final join in _objects(c.models[root]!['joins']))
      for (final tail in _paths(
        c,
        _string(join, 'targetModel'),
        target,
        depth - 1,
        {...visited, root},
        budget,
      ))
        [
          {'source': root, ...join},
          ...tail,
        ],
  ];
}

List<String> _reachableDimensions(
  _Catalog c,
  Map<String, Object?> metric,
  int depth,
) =>
    c.dimensions.values
        .where(
          (d) =>
              _paths(
                c,
                _string(metric, 'modelId'),
                _string(d, 'modelId'),
                depth,
              ).length ==
              1,
        )
        .map((d) => _string(d, 'key'))
        .toSet()
        .toList()
      ..sort();

_QueryPlan _prepare(
  _Catalog catalog,
  SemanticRequest input,
  ActorContext actor,
  QueryAuthz authz,
  ReportingLimits limits,
) {
  var request = input;
  final selected = [
    for (final key in request.metrics) catalog.metric(key, request.versions),
  ];
  final closure = catalog.closure(selected);
  if (closure.map((m) => m['key']).toSet().length != closure.length) {
    throw const _ReportDenied('invalid.conflicting_versions');
  }
  final root = _string(selected.first, 'modelId');
  if (closure.any(
    (m) => m['modelId'] != root || m['currencyRole'] != request.currencyRole,
  )) {
    throw const _ReportDenied('invalid.metric_combination');
  }
  if (!request.toJson().containsKey('groupBy')) {
    request = SemanticRequest.fromJson({
      ...request.toJson(),
      'groupBy': catalog.models[root]!['defaultGrouping'] ?? [],
    });
  }
  if (request.currencyRole == 'transaction' &&
      !request.groupBy.contains('currency')) {
    throw const _ReportDenied('invalid.mixed_currency');
  }
  if (request.dimensionVersions.keys.any(
    (key) => !{
      ...request.groupBy,
      ...request.filters.map((f) => _string(f, 'dimension')),
    }.contains(key),
  )) {
    throw const _ReportDenied('invalid.dimension_pin');
  }
  final dimensions = <String, Map<String, Object?>>{};
  final joins = <String, Map<String, Object?>>{};
  final models = <String, Map<String, Object?>>{root: catalog.models[root]!};
  for (final key in {
    ...request.groupBy,
    ...request.filters.map((f) => _string(f, 'dimension')),
  }) {
    final candidatesByModel = <String, Map<String, Object?>>{};
    for (final d in catalog.dimensions.values.where(
      (d) =>
          d['key'] == key &&
          (request.dimensionVersions[key] == null ||
              d['id'] == request.dimensionVersions[key]) &&
          _paths(
            catalog,
            root,
            _string(d, 'modelId'),
            limits.maxJoinDepth,
          ).isNotEmpty,
    )) {
      final model = _string(d, 'modelId');
      final old = candidatesByModel[model];
      if (old == null || (d['version']! as int) > (old['version']! as int)) {
        candidatesByModel[model] = d;
      }
    }
    final candidates = candidatesByModel.values.toList();
    if (candidates.length != 1) {
      throw const _ReportDenied('invalid.dimension_scope');
    }
    final dim = candidates.single;
    final paths = _paths(
      catalog,
      root,
      _string(dim, 'modelId'),
      limits.maxJoinDepth,
    );
    if (paths.length != 1) throw const _ReportDenied('invalid.ambiguous_join');
    for (final join in paths.single) {
      final target = _string(join, 'targetModel');
      joins[target] = join;
      models[target] = catalog.models[target]!;
    }
    dimensions[key] = dim;
  }
  if (models[root]!['timeColumn'] == null ||
      models[root]!['knowledgeColumn'] == null) {
    throw const _ReportDenied('invalid.report_as_of_source');
  }
  for (final m in closure.where((m) => m['type'] == 'cumulative')) {
    if (!request.groupBy.contains(_object(m['window'])['dimension'])) {
      throw const _ReportDenied('invalid.window_group');
    }
  }
  final scopedTargets = [
    for (final e in models.entries)
      (
        e.key,
        _string(e.value, 'readAbility'),
        ResourceRef(
          _string(e.value, 'resourceType'),
          null,
          actor.subject.orgId,
        ),
      ),
    for (final d in dimensions.values)
      if (d['valueAbility'] case final String ability)
        (
          _string(d, 'modelId'),
          ability,
          ResourceRef(
            _string(models[d['modelId']]!, 'resourceType'),
            null,
            actor.subject.orgId,
          ),
        ),
  ];
  final targets = [
    for (final (_, ability, resource) in scopedTargets) (ability, resource),
  ];
  final authorization = authz.authorizeQuery(
    actor.subject,
    targets,
    actor.context,
  );
  if (authorization is QueryDenied) {
    throw _ReportDenied(authorization.decision.reason);
  }
  final permit = authorization as QueryPermit;
  if (permit.subject.id != actor.subject.id ||
      permit.subject.orgId != actor.subject.orgId ||
      permit.context != actor.context ||
      permit.scopes.length != targets.length ||
      permit.decision.effect != Effect.allow) {
    throw const _ReportDenied('deny.invalid_permit');
  }
  for (var i = 0; i < targets.length; i++) {
    if (permit.scopes[i].action != targets[i].$1 ||
        permit.scopes[i].resource != targets[i].$2) {
      throw const _ReportDenied('deny.invalid_permit');
    }
  }
  final filtered = permit.scopes.any((s) => !s.orgWide);
  if (filtered &&
      closure.any(
        (m) =>
            m['scopeSemantics'] == 'org_wide' && m['rowScopedAllowed'] != true,
      )) {
    throw const _ReportDenied('deny.partial_org_aggregate');
  }
  final masked = <String>{};
  final maskPermits = <QueryPermit>[];
  for (final m in closure) {
    final valueAbility = m['valueAbility'];
    if (valueAbility != null) {
      final a = authz.authorizeQuery(actor.subject, [
        (
          valueAbility as String,
          ResourceRef(
            _string(models[root]!, 'resourceType'),
            null,
            actor.subject.orgId,
          ),
        ),
      ], actor.context);
      if (a is QueryDenied ||
          a is QueryPermit && a.scopes.any((s) => !s.orgWide)) {
        masked.add(_string(m, 'id'));
      } else if (a is QueryPermit) {
        maskPermits.add(a);
      }
    }
    if (_dependencies(m).any(masked.contains)) masked.add(_string(m, 'id'));
  }
  return _QueryPlan(
    request,
    catalog,
    selected,
    closure,
    models,
    joins,
    dimensions,
    permit,
    masked,
    maskPermits,
    {
      for (final id in models.keys)
        id: [
          for (final (i, t) in scopedTargets.indexed)
            if (t.$1 == id) permit.scopes[i],
        ],
    },
    filtered: filtered,
  );
}

final class _QueryPlan {
  _QueryPlan(
    this.request,
    this.catalog,
    this.selected,
    this.metrics,
    this.models,
    this.joins,
    this.dimensions,
    this.permit,
    this.masked,
    this.maskPermits,
    this.scopes, {
    required this.filtered,
  });
  final SemanticRequest request;
  final _Catalog catalog;
  final List<Map<String, Object?>> selected;
  final List<Map<String, Object?>> metrics;
  final Map<String, Map<String, Object?>> models;
  final Map<String, Map<String, Object?>> joins;
  final Map<String, Map<String, Object?>> dimensions;
  final QueryPermit permit;
  final bool filtered;
  final Set<String> masked;
  final List<QueryPermit> maskPermits;
  final Map<String, List<QueryScope>> scopes;
  Map<String, String> get versions => {
    for (final m in metrics) _string(m, 'key'): _string(m, 'id'),
  };
  List<Map<String, Object?>> get leaves => metrics
      .where((m) => m['type'] == 'simple' || m['type'] == 'cumulative')
      .toList();
  Map<String, Object?> result(List<Map<String, Object?>> raw, int knowledge) {
    final all = <Map<String, _Fraction?>>[];
    for (final row in raw) {
      final values = <String, _Fraction?>{};
      for (final (i, m) in leaves.indexed) {
        final value = row['v$i'];
        values[_string(m, 'id')] = value == null
            ? null
            : _Fraction(BigInt.parse('$value'), BigInt.one);
      }
      all.add(values);
    }
    for (final m in metrics) {
      final id = _string(m, 'id');
      if (m['type'] == 'cumulative') {
        final window = _object(m['window']);
        final timeIndex = request.groupBy.indexOf(_string(window, 'dimension'));
        final partitions = <String, List<int>>{};
        for (var i = 0; i < raw.length; i++) {
          final key = CanonicalJson.canonicalize([
            for (var d = 0; d < request.groupBy.length; d++)
              if (d != timeIndex) raw[i]['d$d'],
          ]);
          partitions.putIfAbsent(key, () => []).add(i);
        }
        for (final indexes in partitions.values) {
          indexes.sort(
            (a, b) =>
                _compareValue(raw[a]['d$timeIndex'], raw[b]['d$timeIndex']),
          );
          final original = [for (final i in indexes) all[i][id]];
          for (var pos = 0; pos < indexes.length; pos++) {
            final preceding = window['preceding'] as int?;
            final start = preceding == null || pos < preceding
                ? 0
                : pos - preceding;
            _Fraction? value;
            for (var j = start; j <= pos; j++) {
              final next = original[j];
              if (next != null) value = value == null ? next : value.add(next);
            }
            all[indexes[pos]][id] = value;
          }
        }
      } else if (m['type'] == 'ratio' || m['type'] == 'derived') {
        final deps = _dependencies(m).toList();
        for (final values in all) {
          final a = values[deps[0]];
          final b = values[deps[1]];
          values[id] = a == null || b == null
              ? null
              : m['type'] == 'ratio'
              ? a.divide(b)
              : switch (_object(m['expression'])['op']) {
                  'add' => a.add(b),
                  'subtract' => a.add(_Fraction(-b.n, b.d)),
                  'multiply' => _Fraction(a.n * b.n, a.d * b.d),
                  _ => throw StateError('Invalid registered operation'),
                };
        }
      }
      if (masked.contains(id)) {
        for (final v in all) {
          v[id] = null;
        }
      }
    }
    final rows =
        <Map<String, Object?>>[
          for (var i = 0; i < raw.length; i++)
            {
              for (final (d, key) in request.groupBy.indexed)
                key: raw[i]['d$d'],
              for (final m in selected)
                _string(m, 'key'): all[i][_string(m, 'id')]?.json(),
            },
        ]..sort((a, b) {
          for (final key in request.groupBy) {
            final n = _compareValue(a[key], b[key]);
            if (n != 0) return n;
          }
          return 0;
        });
    return {
      'kind': 'result',
      'rows': rows,
      'columns': [
        for (final key in request.groupBy) {'key': key, 'masked': false},
        for (final m in selected)
          {
            'key': m['key'],
            'masked': masked.contains(m['id']),
            'formatRole': m['formatRole'],
          },
      ],
      'explanation': {
        'metrics': request.metrics,
        'metricVersions': versions,
        'modelVersions': {
          for (final m in models.values) _string(m, 'key'): m['id'],
        },
        'dimensions': request.groupBy,
        'dimensionVersions': {
          for (final e in dimensions.entries) e.key: e.value['id'],
        },
        'filters': request.filters,
        'timeRange': [request.from, request.to],
        'knowledgeAt': knowledge,
        'currencyRole': request.currencyRole,
      },
      'appliedGovernance': {
        'filtered': filtered,
        'scope': filtered ? 'row-scoped' : 'org-wide',
      },
      'obligations': <String>[],
    };
  }
}

int _compareValue(Object? a, Object? b) {
  if (a == null) return b == null ? 0 : -1;
  if (b == null) return 1;
  if (a is int && b is int) return a.compareTo(b);
  if (a is bool && b is bool) return (a ? 1 : 0).compareTo(b ? 1 : 0);
  return a.toString().compareTo(b.toString());
}

final class _Fraction {
  _Fraction(BigInt numerator, BigInt denominator)
    : n =
          (denominator.isNegative ? -numerator : numerator) ~/
          numerator.gcd(denominator),
      d = denominator.abs() ~/ numerator.gcd(denominator);
  final BigInt n;
  final BigInt d;
  _Fraction add(_Fraction b) => _Fraction(n * b.d + b.n * d, d * b.d);
  _Fraction? divide(_Fraction b) =>
      b.n == BigInt.zero ? null : _Fraction(n * b.d, d * b.n);
  Object json() => d == BigInt.one
      ? (n.isValidInt ? n.toInt() : n.toString())
      : {'numerator': n.toString(), 'denominator': d.toString()};
}
