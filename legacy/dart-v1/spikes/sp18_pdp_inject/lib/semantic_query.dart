import 'package:semantic_perf/perf.dart';
import 'package:sp12_rls/model.dart';
export 'package:sp12_rls/model.dart'
    show Subject, AuthzContext, AxfExpr, Binary, Attr, Lit;

/// Host-authenticated identity, never deserialized from metric-tool arguments.
class Actor {
  const Actor(this.subject, this.context);
  final Subject subject;
  final AuthzContext context;
}

class RowScope {
  const RowScope.all() : branches = null;
  RowScope.branches(Iterable<int> values)
    : branches = Set.unmodifiable(values) {
    if (branches!.any((b) => b < 1)) throw ArgumentError('Invalid branch');
  }
  final Set<int>? branches;
}

class Grant {
  Grant({
    required this.scope,
    Iterable<AxfExpr> conditions = const [],
    Iterable<String> obligations = const [],
    this.maskAmounts = false,
  }) : conditions = List.unmodifiable(conditions),
       obligations = Set.unmodifiable(obligations);

  /// null is absent evidence; RowScope.all is an explicit tenant-wide grant.
  final RowScope? scope;
  final List<AxfExpr> conditions;
  final Set<String> obligations;
  final bool maskAmounts;
}

const requiredAbilities = {
  'journal.read': 'journal',
  'account.read': 'account',
  'account_group.read': 'account_group',
};

/// Bounded authz fixture: reuse SP-12's runtime evaluator, not a new PDP engine.
/// Row grants are trusted, exact branch scopes. Arbitrary AXF row SQL and the
/// conservative RLS superset from SP-12 are intentionally not used for aggregates.
class FixtureAuthz {
  FixtureAuthz(Map<(String, String), Map<String, Grant>> grants)
    : grants = Map.unmodifiable(
        grants.map(
          (key, value) => MapEntry(key, Map<String, Grant>.unmodifiable(value)),
        ),
      );
  final Map<(String, String), Map<String, Grant>> grants;
  ({Decision decision, Grant? grant}) can(
    Actor actor,
    String action,
    String type,
  ) {
    final subject = actor.subject;
    final grant = grants[(subject.orgId, subject.id)]?[action];
    final ability = Ability(action, type);
    final sources = grant == null
        ? <SourceEntry>[]
        : [SourceEntry('grant:$action', 'fixture', grant.conditions)];
    final policies = [
      if (grant != null)
        for (final o in grant.obligations)
          Policy(
            'obligation:$o',
            'ability',
            action,
            const Lit(true),
            obligation: o,
          ),
    ];
    final decision = decide(
      subject,
      ability,
      ResourceRef(type, null, subject.orgId),
      actor.context,
      compileSources(subject, ability, sources, policies),
    );
    return (decision: decision, grant: grant);
  }
}

class Metric {
  const Metric(this.key, {this.orgWide = false, this.rowScopedAllowed = false});
  final String key;
  final bool orgWide, rowScopedAllowed;
}

const catalog = {
  'turnover': Metric('turnover'),
  'org_turnover': Metric('org_turnover', orgWide: true),
  'visible_turnover': Metric(
    'visible_turnover',
    orgWide: true,
    rowScopedAllowed: true,
  ),
};

class SemanticRequest {
  const SemanticRequest(this.metric, this.from, this.to);
  final String metric, from, to;
  static SemanticRequest parse(Map<String, Object?> input) {
    if (input.keys.toSet().difference({'metric', 'from', 'to'}).isNotEmpty ||
        input.length != 3)
      throw const FormatException('request.fields');
    final metric = input['metric'], from = input['from'], to = input['to'];
    if (metric is! String || !catalog.containsKey(metric))
      throw const FormatException('request.metric');
    bool date(Object? value) {
      if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value))
        return false;
      final parsed = DateTime.tryParse(value);
      return parsed != null &&
          parsed.toIso8601String().substring(0, 10) == value;
    }

    if (!date(from) ||
        !date(to) ||
        (from as String).compareTo(to as String) >= 0)
      throw const FormatException('request.period');
    return SemanticRequest(metric, from, to);
  }
}

sealed class Outcome {
  Map<String, Object?> toJson();
}

class Reject extends Outcome {
  Reject(this.reason);
  final String reason;
  @override
  Map<String, Object?> toJson() => {'kind': 'reject', 'reason': reason};
}

class MetricResult extends Outcome {
  MetricResult(
    this.rows, {
    required this.filtered,
    required this.masked,
    required this.obligations,
    required this.metric,
  });
  final List<Map<String, Object?>> rows;
  final bool filtered, masked;
  final List<String> obligations;
  final String metric;
  @override
  Map<String, Object?> toJson() => {
    'kind': 'result',
    'rows': rows,
    'columns': [
      {'key': 'account_id', 'masked': false},
      {'key': 'label', 'masked': false},
      {'key': 'debit_minor', 'masked': masked},
      {'key': 'credit_minor', 'masked': masked},
    ],
    'appliedGovernance': {
      'filtered': filtered,
      'scope': filtered ? 'row-scoped' : 'org-wide',
    },
    'obligations': obligations,
    'explanation': {
      'metric': metric,
      'dimensions': ['account', 'account_group'],
      'governance': filtered ? 'visible branches only' : 'organization',
    },
  };
}

class Compilation {
  Compilation(this.sql, List<Object> parameters, this.predicate)
    : parameters = List.unmodifiable(parameters);
  final String sql, predicate;
  final List<Object> parameters;
}

typedef Fulfill = Future<void> Function(List<String> obligations);

/// Shared governed path for both adapters. Diagnostic SQL goes only to a
/// host-owned sink; caller-facing results never contain it.
class SemanticQuery {
  SemanticQuery(this._db, this._authz, {this.auditCompilation});
  final PerfDb _db;
  final FixtureAuthz _authz;
  final void Function(Compilation)? auditCompilation;
  int executedQueries = 0;

  Future<Outcome> run(
    Map<String, Object?> input,
    Actor actor, {
    Fulfill? fulfill,
  }) async {
    final SemanticRequest request;
    try {
      request = SemanticRequest.parse(input);
    } on FormatException catch (e) {
      return Reject(e.message);
    }
    final org = int.tryParse(actor.subject.orgId);
    if (org == null ||
        org < 1 ||
        '$org' != actor.subject.orgId ||
        actor.subject.id.isEmpty)
      return Reject('deny.identity');
    Set<int>? branches;
    var masked = false;
    final obligations = <String>{};
    for (final ability in requiredAbilities.entries) {
      final result = _authz.can(actor, ability.key, ability.value);
      if (result.decision.effect != Effect.allow)
        return Reject(result.decision.reason);
      final grant = result.grant!;
      if (grant.scope == null) return Reject('deny.missing_predicate');
      final allowed = grant.scope!.branches;
      if (allowed != null)
        branches = branches == null
            ? {...allowed}
            : branches.intersection(allowed);
      masked |= grant.maskAmounts;
      obligations.addAll(result.decision.obligations.map((o) => o.kind));
    }
    final metric = catalog[request.metric]!;
    if (metric.orgWide && branches != null && !metric.rowScopedAllowed)
      return Reject('deny.partial_org_aggregate');
    final orderedObligations = obligations.toList()..sort();
    if (obligations.isNotEmpty && fulfill == null)
      return Reject('deny.obligation_unhandled');
    final args = <Object>[];
    String bind(Object value) {
      args.add(value);
      return _db.p(args.length);
    }

    final predicates = ['e.org_id=${bind(org)}'];
    if (branches != null) {
      final ordered = branches.toList()..sort();
      predicates.add(
        ordered.isEmpty
            ? '1=0'
            : 'e.branch_id IN (${ordered.map(bind).join(',')})',
      );
    }
    final predicate = predicates.join(' AND ');
    final period =
        'e.occurred_on>=${bind(request.from)} AND e.occurred_on<${bind(request.to)}';
    String amount(String side) => masked
        ? 'CAST(NULL AS BIGINT)'
        : "CAST(SUM(CASE WHEN l.side='$side' THEN l.base_amount_minor ELSE 0 END) AS BIGINT)";
    final sql =
        '''SELECT a.id AS account_id,g.label,
      ${amount('D')} AS debit_minor,${amount('C')} AS credit_minor
      FROM fin_journal_entry e JOIN fin_journal_line l ON l.entry_id=e.id
      JOIN ref_account a ON a.id=l.account_id JOIN ref_account_group g ON g.id=a.group_id
      WHERE $predicate AND $period GROUP BY a.id,g.label ORDER BY a.id''';
    auditCompilation?.call(Compilation(sql, args, predicate));
    executedQueries++;
    final rows = await _db.rows(sql, args);
    // This is the PEP boundary: no payload leaves before every obligation is
    // handled. A failing sink is a rejection, not a successful data response.
    if (obligations.isNotEmpty) {
      try {
        await fulfill!(orderedObligations);
      } catch (_) {
        return Reject('deny.obligation_failed');
      }
    }
    return MetricResult(
      rows,
      filtered: branches != null,
      masked: masked,
      obligations: orderedObligations,
      metric: metric.key,
    );
  }
}

/// Transport fixtures, not real UI/MCP servers. Both take host-bound actor
/// and PEP callback, and forward the same untrusted request without rewriting it.
class HumanDrill {
  HumanDrill(this.query, this.actor, {this.fulfill});
  final SemanticQuery query;
  final Actor actor;
  final Fulfill? fulfill;
  Future<Outcome> call(Map<String, Object?> input) =>
      query.run(input, actor, fulfill: fulfill);
}

class McpMetricTool {
  McpMetricTool(this.query, this.initiator, {this.fulfill});
  final SemanticQuery query;
  final Actor initiator;
  final Fulfill? fulfill;
  Future<Outcome> call(Map<String, Object?> input) =>
      query.run(input, initiator, fulfill: fulfill);
}
