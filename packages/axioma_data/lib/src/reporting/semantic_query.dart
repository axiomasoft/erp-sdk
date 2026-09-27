// Closed content decoders use these errors for invalid input; the API
// translates
// them to explicit rejection without exposing schema or SQL.
// ignore_for_file: avoid_catching_errors

part of '../db/axioma_database.dart';

/// Authenticated caller supplied by the host, never decoded from report input.
final class ActorContext {
  /// Binds an initiator to trusted channel/autonomy metadata.
  const ActorContext(this.subject, this.context);

  /// Initiator whose rights constrain both human and AI callers.
  final Subject subject;

  /// Trusted runtime context.
  final AuthzContext context;
}

/// Closed, immutable semantic input. Identifiers always refer to the catalog.
final class SemanticRequest {
  /// Validates and freezes request JSON. Times use UTC epoch microseconds;
  /// timeRange is half-open, asOf is inclusive transaction time.
  SemanticRequest.fromJson(Map<String, Object?> input)
    : _json = CanonicalJson.canonicalize(input) {
    _fields(input, {
      'metrics',
      'groupBy',
      'filters',
      'timeRange',
      'currencyRole',
      'asOf',
      'versions',
      'dimensionVersions',
    });
    final period = input['timeRange'];
    final names = input['metrics'];
    final groups = input['groupBy'];
    final pins = input['versions'];
    if (period is! List ||
        period.length != 2 ||
        period.any((v) => v is! int) ||
        names is! List ||
        names.any((v) => v is! String || v.isEmpty) ||
        groups != null &&
            (groups is! List || groups.any((v) => v is! String || v.isEmpty)) ||
        pins != null &&
            (pins is! Map ||
                pins.entries.any(
                  (e) => e.key is! String || e.value is! String,
                ))) {
      throw ArgumentError('Invalid request shape');
    }
    if (metrics.isEmpty ||
        metrics.length > 32 ||
        metrics.toSet().length != metrics.length ||
        groupBy.length > 12 ||
        groupBy.toSet().length != groupBy.length ||
        filters.length > 32 ||
        from >= to ||
        !{'functional', 'transaction'}.contains(currencyRole)) {
      throw ArgumentError('Invalid semantic request');
    }
    if (input['asOf'] != null && input['asOf'] is! int) {
      throw ArgumentError('Invalid asOf');
    }
    for (final f in filters) {
      _fields(f, {'dimension', 'op', 'value'});
      _string(f, 'dimension');
      if (!{'eq', 'ne', 'lt', 'le', 'gt', 'ge'}.contains(f['op']) ||
          f['value'] is! String && f['value'] is! int && f['value'] is! bool) {
        throw ArgumentError('Invalid filter');
      }
    }
    if (versions.keys.any((k) => !metrics.contains(k))) {
      throw ArgumentError('Unknown version pin');
    }
  }
  final String _json;

  /// Fresh JSON value; caller mutation cannot change this request.
  Map<String, Object?> toJson() => jsonDecode(_json) as Map<String, Object?>;

  /// Selected certified metric keys.
  List<String> get metrics => (toJson()['metrics']! as List).cast<String>();

  /// Ordered dimension keys.
  List<String> get groupBy =>
      ((toJson()['groupBy'] ?? []) as List).cast<String>();

  /// Approved comparisons over catalog dimensions.
  List<Map<String, Object?>> get filters => _objects(toJson()['filters']);

  /// Inclusive event-time boundary.
  int get from => (toJson()['timeRange']! as List)[0] as int;

  /// Exclusive event-time boundary.
  int get to => (toJson()['timeRange']! as List)[1] as int;

  /// Functional by default; transaction requires currency grouping.
  String get currencyRole =>
      (toJson()['currencyRole'] ?? 'functional') as String;

  /// Inclusive knowledge cutoff, captured from the host clock when omitted.
  int? get asOf => toJson()['asOf'] as int?;

  /// Optional immutable dimension IDs for reproducing prior grouping
  /// definitions.
  Map<String, String> get dimensionVersions => Map<String, String>.from(
    (toJson()['dimensionVersions'] ?? <String, String>{}) as Map,
  );

  /// Optional immutable metric IDs for reproducing past definitions.
  Map<String, String> get versions => Map<String, String>.from(
    (toJson()['versions'] ?? <String, String>{}) as Map,
  );
}

/// Shared human-drill and MCP boundary; both clients call these same methods.
abstract interface class SemanticQuery {
  /// Certified semantic names and valid combinations, without physical schema.
  Future<Map<String, Object?>> describe();

  /// Checks content and authorization before executing any fact query.
  Future<SemanticValidation> validate(
    SemanticRequest request,
    ActorContext actor,
  );

  /// Runs the governed query and fulfills obligations before data release.
  Future<SemanticOutcome> run(SemanticRequest request, ActorContext actor);
}

/// Validation without fact reads.
final class SemanticValidation {
  /// Null means valid; any reason is an explicit rejection.
  const SemanticValidation(this.reason);

  /// Machine-readable rejection, if any.
  final String? reason;

  /// Whether execution is admissible at validation time.
  bool get allowed => reason == null;
}

/// Distinguishes denial from an authorized empty result.
sealed class SemanticOutcome {
  const SemanticOutcome();

  /// Stable transport value shared by UI and MCP.
  Map<String, Object?> toJson();
}

/// Explicit denial; never represented as an empty set of facts.
final class SemanticReject extends SemanticOutcome {
  /// Creates a semantic or governance rejection.
  const SemanticReject(this.reason);

  /// Safe reason without SQL/schema internals.
  final String reason;
  @override
  Map<String, Object?> toJson() => {'kind': 'reject', 'reason': reason};
}

/// Detached result plus explanation from the same execution snapshot.
final class SemanticResult extends SemanticOutcome {
  SemanticResult._(Map<String, Object?> value)
    : _json = CanonicalJson.canonicalize(value);
  final String _json;
  @override
  Map<String, Object?> toJson() => jsonDecode(_json) as Map<String, Object?>;
}

/// Host PEP must durably fulfill every obligation before the response escapes.
/// Throwing or returning false prevents delivery and rolls back the run record.
typedef ReportingObligations =
    Future<bool> Function(
      ActorContext actor,
      SemanticRequest request,
      Decision decision,
      List<Obligation> obligations,
    );

/// Host-controlled bounds apply identically to every client channel.
final class ReportingLimits {
  /// Bounds group cardinality and registered join traversal depth.
  const ReportingLimits({this.maxRows = 10000, this.maxJoinDepth = 8});

  /// Exceeding this bound rejects the whole result instead of truncating
  /// totals.
  final int maxRows;

  /// Limits ambiguous/cyclic entity-graph exploration.
  final int maxJoinDepth;
}

final class _SemanticQuery implements SemanticQuery {
  _SemanticQuery(
    this.database,
    this.authz,
    this.clock,
    this.ids,
    this.fulfill,
    this.limits,
  ) {
    if (limits.maxRows < 1 ||
        limits.maxRows > 1000000 ||
        limits.maxJoinDepth < 1 ||
        limits.maxJoinDepth > 32) {
      throw ArgumentError('Invalid reporting limits');
    }
  }
  final AxiomaDatabase database;
  final QueryAuthz authz;
  final Clock clock;
  final UlidGenerator ids;
  final ReportingObligations? fulfill;
  final ReportingLimits limits;
  final _rollupSources = <String, ProjectionSource>{};
  MetricRegistry get registry => MetricRegistry._(database);
  @override
  Future<Map<String, Object?>> describe() async {
    final c = await registry._load();
    final current = <String, Map<String, Object?>>{};
    for (final m in c.metrics.values) {
      final key = _string(m, 'key');
      if (current[key] == null ||
          (m['version']! as int) > (current[key]!['version']! as int)) {
        current[key] = m;
      }
    }
    return {
      'metrics': [
        for (final m in current.values)
          {
            for (final key in [
              'key',
              'version',
              'type',
              'currencyRole',
              'statutorySafe',
              'scopeSemantics',
              'rowScopedAllowed',
              'formatRole',
            ])
              key: m[key],
            'id': m['id'],
          },
      ],
      'models': [
        for (final m in c.models.values)
          {'key': m['key'], 'version': m['version']},
      ],
      'dimensions': [
        for (final d in c.dimensions.values)
          {
            'key': d['key'],
            'kind': d['kind'],
            'dataType': d['dataType'],
          },
      ],
      'validCombos': [
        for (final m in current.values)
          {
            'metric': m['key'],
            'dimensions': _reachableDimensions(c, m, limits.maxJoinDepth),
          },
      ],
    };
  }

  @override
  Future<SemanticValidation> validate(
    SemanticRequest request,
    ActorContext actor,
  ) async {
    try {
      final plan = _prepare(
        await registry._load(),
        request,
        actor,
        authz,
        limits,
      );
      _ReportingDialect(database._db).compile(
        plan,
        request.asOf ?? clock.nowUtc().microsecondsSinceEpoch,
        limits.maxRows,
      );
      return const SemanticValidation(null);
    } on _ReportDenied catch (e) {
      return SemanticValidation(e.reason);
    } on ArgumentError {
      return const SemanticValidation('invalid.request');
    } on TypeError {
      return const SemanticValidation('invalid.request');
    }
  }

  @override
  Future<SemanticOutcome> run(SemanticRequest request, ActorContext actor) =>
      _run(request, actor);
  Future<SemanticOutcome> _run(
    SemanticRequest request,
    ActorContext actor, {
    bool snapshot = true,
    bool useRollup = true,
  }) async {
    QueryPermit? issued;
    var columnPermits = const <QueryPermit>[];
    try {
      final outcome = await database.transaction(() async {
        final dialect = _ReportingDialect(database._db);
        if (snapshot) await dialect.snapshot();
        final org = OrgId(Ulid.parse(actor.subject.orgId));
        await database._db._dialectAdapter.bindOrg(org);
        await database._db._dialectAdapter.bindUser(actor.subject.id);
        final c = await registry._load();
        final plan = _prepare(c, request, actor, authz, limits);
        final knowledge = request.asOf ?? clock.nowUtc().microsecondsSinceEpoch;
        final resolved = SemanticRequest.fromJson({
          ...plan.request.toJson(),
          'asOf': knowledge,
          'versions': {
            for (final m in plan.selected) _string(m, 'key'): _string(m, 'id'),
          },
          'dimensionVersions': {
            for (final e in plan.dimensions.entries) e.key: e.value['id'],
          },
        });
        final compiled = dialect.compile(plan, knowledge, limits.maxRows);
        issued = plan.permit;
        columnPermits = plan.maskPermits;
        if (!authz.isQueryCurrent(plan.permit)) {
          throw const _ReportDenied('deny.stale_policy');
        }
        Map<String, Object?>? result;
        var cacheHit = false;
        final key = _rollupKey(request, actor);
        final source = _rollupSources[key];
        if (useRollup && request.asOf != null && source != null) {
          final table = database._db._table('rpt_rollup');
          final cached =
              await (database._db.select(table)..where(
                    (t) =>
                        t.columnsByName['org_id']!.equals(actor.subject.orgId) &
                        t.columnsByName['dims_hash']!.equals(key),
                  ))
                  .getSingleOrNull();
          if (cached != null &&
              cached['versions'] == _rollupBinding(plan) &&
              cached['watermark'] == await source.head(org)) {
            result =
                jsonDecode(cached['payload']! as String)
                    as Map<String, Object?>;
            cacheHit = true;
          }
        }
        if (result == null) {
          final raw = await dialect.execute(compiled);
          if (raw.length > limits.maxRows) {
            throw const _ReportDenied('limit.rows');
          }
          result = plan.result(raw, knowledge);
        }
        final obligations = {
          ...plan.permit.decision.obligations,
          for (final permit in plan.maskPermits) ...permit.decision.obligations,
          if (plan.models.values.any((m) => m['sensitive'] == true))
            const AuditReadObligation(),
        }.toList()..sort((a, b) => a.kind.compareTo(b.kind));
        result['obligations'] = [for (final o in obligations) o.kind];
        if (obligations.isNotEmpty) {
          var satisfied = false;
          if (fulfill != null) {
            try {
              satisfied = await fulfill!(
                actor,
                resolved,
                plan.permit.decision,
                obligations,
              );
            } on Exception {
              satisfied = false;
            }
          }
          if (!satisfied) {
            throw const _ReportDenied('deny.obligation_unhandled');
          }
        }
        if (!authz.isQueryCurrent(plan.permit) ||
            plan.maskPermits.any((p) => !authz.isQueryCurrent(p))) {
          throw const _ReportDenied('deny.stale_policy');
        }
        final payload = CanonicalJson.canonicalize(result);
        await database._db._dialectAdapter.insert(
          database._db._table('rpt_run'),
          {
            'id': ids.next().toString(),
            'org_id': actor.subject.orgId,
            'report_key': request.metrics.join(','),
            'definition_version_id': null,
            'metric_versions': CanonicalJson.canonicalize(plan.versions),
            'period': CanonicalJson.canonicalize([request.from, request.to]),
            'params': CanonicalJson.canonicalize(resolved.toJson()),
            'generated_at': clock.nowUtc().microsecondsSinceEpoch,
            'knowledge_at': knowledge,
            'currency_role': request.currencyRole,
            'presentation_currency': null,
            'fx_policy': 'posted-functional',
            'result_hash': sha256Hex(utf8.encode(payload)),
            'payload_ref': payload,
            'compiled_sql': CanonicalJson.canonicalize({
              'source': cacheHit ? 'rollup' : 'direct',
              'sql': compiled.sql,
              'bindings': compiled.params,
            }),
          },
        );
        // No await between this freshness check and returning the captured
        // data.
        if (!authz.isQueryCurrent(plan.permit) ||
            plan.maskPermits.any((p) => !authz.isQueryCurrent(p))) {
          throw const _ReportDenied('deny.stale_policy');
        }
        return SemanticResult._(result);
      });
      if (issued == null ||
          !authz.isQueryCurrent(issued!) ||
          columnPermits.any((p) => !authz.isQueryCurrent(p))) {
        return const SemanticReject('deny.stale_policy');
      }
      return outcome;
    } on _ReportDenied catch (e) {
      return SemanticReject(e.reason);
    } on ArgumentError {
      return const SemanticReject('invalid.request');
    } on TypeError {
      return const SemanticReject('invalid.request');
    } on Exception {
      return const SemanticReject('execution.failed');
    }
  }
}

final class _ReportDenied implements Exception {
  const _ReportDenied(this.reason);
  final String reason;
}
