part of 'reporting.dart';

/// Structured governance obligations attached to a rewritten semantic query.
final class QuerySecurityObligations {
  /// Records whether sensitive rows were masked/excluded prior to aggregation.
  const QuerySecurityObligations({this.maskedSensitiveRows = false});

  /// True when [MandatorySecurityRewriter] excluded sensitive entries before
  /// `GROUP BY` / aggregation (`ADR-012`).
  final bool maskedSensitiveRows;

  /// Serializes obligations for explanation / API transport.
  Map<String, Object?> toJson() => {
    'maskedSensitiveRows': maskedSensitiveRows,
  };
}

/// Result of rewriting a SQL query through [MandatorySecurityRewriter].
final class SensitiveSqlRewrite {
  /// Captures the rewritten SQL and resulting [obligations].
  const SensitiveSqlRewrite({
    required this.sql,
    required this.obligations,
  });

  /// Rewritten SQL with `NOT <alias>."<column>"` injected before `GROUP BY`.
  final String sql;

  /// Governance obligations (`maskedSensitiveRows: true` when filtered).
  final QuerySecurityObligations obligations;
}

/// Enforces non-bypassable exclusion of sensitive `fin_journal_entry` rows
/// (both debit and credit legs) strictly BEFORE `GROUP BY` / aggregation when
/// `readSensitive == false` (`ADR-012`, `Premortem K4`).
abstract final class MandatorySecurityRewriter {
  /// Returns `true` ONLY when the caller explicitly carries sensitive-read
  /// clearance (`read_sensitive == true` on context or subject and never
  /// explicitly `false`). Absent attributes fail closed (`false`).
  static bool canReadSensitive(ActorContext actor) {
    if (actor.context.attrs['read_sensitive'] == false ||
        actor.subject.attrs['read_sensitive'] == false) {
      return false;
    }
    return actor.context.attrs['read_sensitive'] == true ||
        actor.subject.attrs['read_sensitive'] == true;
  }

  /// Resolves the model's registered sensitivity attribute path, if declared.
  static String? sensitivityAttributePath(Map<String, Object?> model) {
    final attrs = _object(model['attributes']);
    if (attrs.containsKey('resource.is_sensitive_entry')) {
      return 'resource.is_sensitive_entry';
    }
    if (attrs.containsKey('resource.is_sensitive')) {
      return 'resource.is_sensitive';
    }
    return null;
  }

  /// Builds a pre-aggregation `QueryScope` (`NOT is_sensitive_entry`) when
  /// [readSensitive] is `false`.
  static QueryScope? buildSensitivityScope({
    required Map<String, Object?> model,
    required String orgId,
    required bool readSensitive,
  }) {
    if (readSensitive) return null;
    final attrPath = sensitivityAttributePath(model);
    if (attrPath == null) return null;
    return QueryScope(
      _string(model, 'readAbility'),
      ResourceRef(_string(model, 'resourceType'), null, orgId),
      Not(Attr(attrPath)).toJson(),
      orgWide: false,
    );
  }

  /// Rewrites a SQL query over `fin_journal_entry` / `fin_journal_line` by
  /// injecting `NOT <entryAlias>."<sensitiveColumn>"` into `WHERE` strictly
  /// before `GROUP BY` / `ORDER BY` / `LIMIT` when [readSensitive] is `false`.
  static SensitiveSqlRewrite rewriteSql(
    String sql, {
    required bool readSensitive,
    String entryAlias = 'e',
    String sensitiveColumn = 'is_sensitive_entry',
  }) {
    const DdlPolicy().identifier(entryAlias);
    const DdlPolicy().identifier(sensitiveColumn);
    if (readSensitive) {
      return SensitiveSqlRewrite(
        sql: sql,
        obligations: const QuerySecurityObligations(),
      );
    }
    final filter = 'NOT $entryAlias."$sensitiveColumn"';
    final splitClause = RegExp(
      r'\b(GROUP\s+BY|HAVING|ORDER\s+BY|LIMIT)\b',
      caseSensitive: false,
    ).firstMatch(sql);
    final head = splitClause == null
        ? sql
        : sql.substring(0, splitClause.start);
    final tail = splitClause == null ? '' : sql.substring(splitClause.start);
    final hasWhere = RegExp(r'\bWHERE\b', caseSensitive: false).hasMatch(head);
    final rewrittenHead = hasWhere
        ? '${head.trimRight()} AND ($filter) '
        : '${head.trimRight()} WHERE ($filter) ';
    return SensitiveSqlRewrite(
      sql: '$rewrittenHead$tail'.trimRight(),
      obligations: const QuerySecurityObligations(maskedSensitiveRows: true),
    );
  }
}

/// Static index-coverage guard rejecting semantic queries that filter on
/// columns lacking a covering index with leading `org_id`
/// (`ERR_QUERY_MISSING_INDEX`).
final class QueryCostGuard {
  /// Creates a guard over declared [SchemaTable] metadata keyed by table name.
  const QueryCostGuard(this.tables);

  /// Convenience constructor indexing every table across [modules].
  factory QueryCostGuard.fromModules(Iterable<SchemaModule> modules) =>
      QueryCostGuard({
        for (final module in modules)
          for (final table in module.tables) table.name: table,
      });

  /// Canonical rejection code for unindexed filter columns.
  static const String missingIndexCode = 'ERR_QUERY_MISSING_INDEX';

  /// Declared table schemas used for static index lookup.
  final Map<String, SchemaTable> tables;

  /// Returns `true` iff [column] is covered by an index or key on [table]
  /// whose leading column is [tenantColumn] (`org_id`).
  bool isColumnCoveredByOrgLeadingIndex(
    SchemaTable table,
    String column, {
    String tenantColumn = 'org_id',
  }) {
    if (column == tenantColumn) return true;
    if (table.tenant && column == 'id') return true;
    if (table.primaryKey.isNotEmpty &&
        table.primaryKey.first == tenantColumn &&
        table.primaryKey.contains(column)) {
      return true;
    }
    for (final index in table.indexes) {
      if (index.columns.isNotEmpty &&
          index.columns.first == tenantColumn &&
          index.columns.contains(column)) {
        return true;
      }
    }
    return false;
  }

  /// Validates that every column in [filterColumns] is covered by an index
  /// leading with [tenantColumn]; returns `ERR_QUERY_MISSING_INDEX` on the
  /// first unindexed column.
  SemanticReject? verifyTableFilters({
    required SchemaTable table,
    required Iterable<String> filterColumns,
    String tenantColumn = 'org_id',
  }) {
    for (final col in filterColumns) {
      if (!isColumnCoveredByOrgLeadingIndex(
        table,
        col,
        tenantColumn: tenantColumn,
      )) {
        return const SemanticReject(missingIndexCode);
      }
    }
    return null;
  }

  /// Resolves [relation] in [tables] and validates [filterColumns].
  SemanticReject? verifyRelationFilter({
    required String relation,
    required Iterable<String> filterColumns,
    String tenantColumn = 'org_id',
  }) {
    final table = tables[relation];
    if (table == null) return const SemanticReject(missingIndexCode);
    return verifyTableFilters(
      table: table,
      filterColumns: filterColumns,
      tenantColumn: tenantColumn,
    );
  }
}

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

SchemaTable? _trySchema(ReportingPersistence store, String relation) =>
    store.schemaOrNull(relation);

String? _physicalSensitivityColumn(SchemaTable? table) {
  if (table == null) return null;
  if (table.columns.any((c) => c.name == 'is_sensitive_entry')) {
    return 'is_sensitive_entry';
  }
  if (table.columns.any((c) => c.name == 'is_sensitive')) {
    return 'is_sensitive';
  }
  return null;
}

typedef _RequiredSensitivityHeader = ({
  String targetRelation,
  String sensitiveColumn,
  String? localCol,
  String? targetCol,
});

List<_RequiredSensitivityHeader> _requiredSensitivityHeaders(
  ReportingPersistence store,
  String relation,
  SchemaTable? schemaTable,
) {
  final required = <_RequiredSensitivityHeader>[];
  if (schemaTable != null) {
    for (final ref in schemaTable.references) {
      if (ref.table == relation || ref.table == 'core_organization') continue;
      final targetTable = _trySchema(store, ref.table);
      final targetHasEntryFlag =
          targetTable != null &&
          targetTable.columns.any((c) => c.name == 'is_sensitive_entry');
      final isJournalLineToEntry =
          relation == 'fin_journal_line' && ref.table == 'fin_journal_entry';
      if (!targetHasEntryFlag && !isJournalLineToEntry) continue;
      final pairs = <(String, String)>[
        for (var i = 0; i < ref.columns.length; i++)
          if (!(ref.columns[i] == 'org_id' && ref.targetColumns[i] == 'org_id'))
            (ref.columns[i], ref.targetColumns[i]),
      ];
      final localCol = pairs.length == 1 ? pairs.single.$1 : null;
      final targetCol = pairs.length == 1 ? pairs.single.$2 : null;
      required.add((
        targetRelation: ref.table,
        sensitiveColumn: targetHasEntryFlag
            ? 'is_sensitive_entry'
            : _physicalSensitivityColumn(targetTable) ?? 'is_sensitive_entry',
        localCol: localCol,
        targetCol: targetCol,
      ));
    }
  }
  if (relation == 'fin_journal_line' &&
      !required.any((h) => h.targetRelation == 'fin_journal_entry')) {
    final entryTable = _trySchema(store, 'fin_journal_entry');
    required.add((
      targetRelation: 'fin_journal_entry',
      sensitiveColumn:
          _physicalSensitivityColumn(entryTable) ?? 'is_sensitive_entry',
      localCol: 'entry_id',
      targetCol: 'id',
    ));
  }
  return required;
}

({String targetModelId, Map<String, Object?> join})? _findMatchingHeaderJoin({
  required _Catalog catalog,
  required String modelId,
  required _RequiredSensitivityHeader requiredHeader,
}) {
  final sourceModel = catalog.models[modelId];
  if (sourceModel == null) return null;
  final matches = <({String targetModelId, Map<String, Object?> join})>[];
  for (final rawJoin in _objects(sourceModel['joins'])) {
    final targetId = _string(rawJoin, 'targetModel');
    final targetModel = catalog.models[targetId];
    if (targetModel == null) continue;
    if (_string(targetModel, 'relation') != requiredHeader.targetRelation) {
      continue;
    }
    if (requiredHeader.localCol != null &&
        rawJoin['localColumn'] != requiredHeader.localCol) {
      continue;
    }
    if (requiredHeader.targetCol != null &&
        rawJoin['targetColumn'] != requiredHeader.targetCol) {
      continue;
    }
    final attrPath = MandatorySecurityRewriter.sensitivityAttributePath(
      targetModel,
    );
    if (attrPath == null) continue;
    final attrs = _object(targetModel['attributes']);
    if (attrs[attrPath] != requiredHeader.sensitiveColumn) continue;
    matches.add((
      targetModelId: targetId,
      join: {'source': modelId, ...rawJoin},
    ));
  }
  if (matches.length != 1) return null;
  return matches.single;
}

_QueryPlan _prepare(
  _Catalog catalog,
  SemanticRequest input,
  ActorContext actor,
  QueryAuthz authz,
  ReportingLimits limits,
  ReportingPersistence store,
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
  // Static QueryCostGuard: every filter column (using the exact resolved
  // dimension version honoring `request.dimensionVersions`) must be covered by
  // an index leading with `org_id` (`ERR_QUERY_MISSING_INDEX`) from THIS
  // database composition's own catalog.
  for (final filter in request.filters) {
    final dim = dimensions[_string(filter, 'dimension')]!;
    final model = models[_string(dim, 'modelId')]!;
    final relation = _string(model, 'relation');
    final col = _string(dim, 'column');
    final table = _trySchema(store, relation);
    if (table != null &&
        !const QueryCostGuard(
          {},
        ).isColumnCoveredByOrgLeadingIndex(table, col)) {
      throw const _ReportDenied(QueryCostGuard.missingIndexCode);
    }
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
  final scopesByModel = <String, List<QueryScope>>{
    for (final id in models.keys)
      id: [
        for (final (i, t) in scopedTargets.indexed)
          if (t.$1 == id) permit.scopes[i],
      ],
  };

  // MandatorySecurityRewriter: when readSensitive == false, inject pre-GROUP BY
  // `NOT is_sensitive_entry` / `NOT is_sensitive` filter on any active model
  // carrying sensitivity flags, AND require every child model referencing a
  // sensitive entry header (e.g. `fin_journal_line -> fin_journal_entry`) to
  // join THAT exact physical header table along its FK columns. Unrelated
  // reachable models (e.g. `party_party`) are never accepted as substitutes.
  final readSensitive = MandatorySecurityRewriter.canReadSensitive(actor);
  var maskedSensitiveRows = false;
  if (!readSensitive) {
    final activeModelIds = models.keys.toList();
    for (final modelId in activeModelIds) {
      final model = models[modelId]!;
      final relation = _string(model, 'relation');
      final schemaTable = _trySchema(store, relation);
      final physicalSensCol = _physicalSensitivityColumn(schemaTable);
      final directScope = MandatorySecurityRewriter.buildSensitivityScope(
        model: model,
        orgId: actor.subject.orgId,
        readSensitive: false,
      );
      if (physicalSensCol != null || relation == 'fin_journal_entry') {
        final mappedAttr = MandatorySecurityRewriter.sensitivityAttributePath(
          model,
        );
        final attrs = _object(model['attributes']);
        if (directScope == null ||
            mappedAttr == null ||
            (physicalSensCol != null && attrs[mappedAttr] != physicalSensCol)) {
          throw const _ReportDenied('deny.unmapped_sensitivity_guard');
        }
      }
      if (directScope != null) {
        scopesByModel[modelId]!.add(directScope);
        maskedSensitiveRows = true;
      }

      final requiredHeaders = _requiredSensitivityHeaders(
        store,
        relation,
        schemaTable,
      );
      for (final reqHeader in requiredHeaders) {
        final directAttr = MandatorySecurityRewriter.sensitivityAttributePath(
          model,
        );
        if (directScope != null &&
            directAttr != null &&
            _object(model['attributes'])[directAttr] ==
                reqHeader.sensitiveColumn) {
          continue;
        }
        final matched = _findMatchingHeaderJoin(
          catalog: catalog,
          modelId: modelId,
          requiredHeader: reqHeader,
        );
        if (matched == null) {
          throw const _ReportDenied('deny.unmapped_sensitivity_guard');
        }
        final headerScope = MandatorySecurityRewriter.buildSensitivityScope(
          model: catalog.models[matched.targetModelId]!,
          orgId: actor.subject.orgId,
          readSensitive: false,
        );
        if (headerScope == null) {
          throw const _ReportDenied('deny.unmapped_sensitivity_guard');
        }
        joins.putIfAbsent(matched.targetModelId, () => matched.join);
        models.putIfAbsent(
          matched.targetModelId,
          () => catalog.models[matched.targetModelId]!,
        );
        scopesByModel.putIfAbsent(matched.targetModelId, () => <QueryScope>[]);
        final headerScopes = scopesByModel[matched.targetModelId]!;
        if (!headerScopes.any(
          (s) =>
              CanonicalJson.canonicalize(s.predicate) ==
              CanonicalJson.canonicalize(headerScope.predicate),
        )) {
          headerScopes.add(headerScope);
        }
        maskedSensitiveRows = true;
      }
    }
  }

  final filtered = permit.scopes.any((s) => !s.orgWide) || maskedSensitiveRows;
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
    scopesByModel,
    filtered: filtered,
    maskedSensitiveRows: maskedSensitiveRows,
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
    this.maskedSensitiveRows = false,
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
  final bool maskedSensitiveRows;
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
        if (maskedSensitiveRows) 'maskedSensitiveRows': true,
      },
      if (maskedSensitiveRows)
        'reportingObligations': QuerySecurityObligations(
          maskedSensitiveRows: maskedSensitiveRows,
        ).toJson(),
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
