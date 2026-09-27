import 'package:meta/meta.dart';

/// Ability identifier from the registered catalog.
typedef AbilityKey = String;

/// Durable identity of a decision trace.
typedef DecisionRef = String;

/// Immutable authenticated principal within exactly one organization.
@immutable
final class Subject {
  /// Copies principal attributes and role identifiers.
  Subject(
    this.id,
    this.orgId,
    List<String> roleIds, [
    Map<String, Object?> attrs = const {},
  ]) : roleIds = List.unmodifiable(roleIds),
       attrs = _freezeMap(attrs) {
    _nonempty(id, 'id');
    _nonempty(orgId, 'orgId');
  }

  /// Principal identity.
  final String id;

  /// Tenant identity.
  final String orgId;

  /// Trusted assigned role identities; storage remains authoritative.
  final List<String> roleIds;

  /// Trusted principal attributes.
  final Map<String, Object?> attrs;
  @override
  bool operator ==(Object other) =>
      other is Subject &&
      id == other.id &&
      orgId == other.orgId &&
      _equal(roleIds, other.roleIds) &&
      _equal(attrs, other.attrs);
  @override
  int get hashCode => Object.hash(id, orgId, _hash(roleIds), _hash(attrs));
}

/// Immutable authorization target; null org denotes a global resource.
@immutable
final class ResourceRef {
  /// Constructs a resource or type-level target (null id).
  ResourceRef(
    this.type,
    this.id,
    this.orgId, [
    Map<String, Object?> attrs = const {},
  ]) : attrs = _freezeMap(attrs) {
    _nonempty(type, 'type');
    if (id != null) _nonempty(id!, 'id');
    if (orgId != null) _nonempty(orgId!, 'orgId');
  }

  /// Registered resource type.
  final String type;

  /// Row identity, absent for type-level decisions.
  final String? id;

  /// Tenant, absent only for global resources.
  final String? orgId;

  /// Trusted target attributes.
  final Map<String, Object?> attrs;
  @override
  bool operator ==(Object other) =>
      other is ResourceRef &&
      type == other.type &&
      id == other.id &&
      orgId == other.orgId &&
      _equal(attrs, other.attrs);
  @override
  int get hashCode => Object.hash(type, id, orgId, _hash(attrs));
}

/// Trusted entry-point context, including injected logical time.
@immutable
final class AuthzContext {
  /// Creates validated actor and channel metadata.
  AuthzContext({
    this.channel = 'ui',
    this.actorKind = 'user',
    this.aiTier = 0,
    Map<String, Object?> attrs = const {},
  }) : attrs = _freezeMap(attrs) {
    if (!const {'ui', 'api', 'mcp', 'sync', 'system'}.contains(channel)) {
      throw ArgumentError.value(channel, 'channel');
    }
    if (!const {'user', 'ai', 'system', 'vendor'}.contains(actorKind)) {
      throw ArgumentError.value(actorKind, 'actorKind');
    }
    if (aiTier < 0 || aiTier > 3 || (actorKind == 'user' && aiTier != 0)) {
      throw ArgumentError.value(aiTier, 'aiTier');
    }
  }

  /// Authenticated entry channel.
  final String channel;

  /// Physical actor, independent from the rights-bearing principal.
  final String actorKind;

  /// Trusted autonomy tier; humans use zero.
  final int aiTier;

  /// Injected time and verified confirmation metadata.
  final Map<String, Object?> attrs;
  @override
  bool operator ==(Object other) =>
      other is AuthzContext &&
      channel == other.channel &&
      actorKind == other.actorKind &&
      aiTier == other.aiTier &&
      _equal(attrs, other.attrs);
  @override
  int get hashCode => Object.hash(channel, actorKind, aiTier, _hash(attrs));
}

/// The two possible policy decisions.
enum Effect {
  /// At least one source survives all its conditions.
  allow,

  /// No permitted source remains or a hard boundary rejects the input.
  deny,
}

/// A mandatory PEP action. Equality deduplicates by kind.
@immutable
sealed class Obligation {
  const Obligation();

  /// Stable obligation discriminator.
  String get kind;

  /// Decodes the closed v1 obligation vocabulary.
  static Obligation fromKind(String kind) => switch (kind) {
    'confirm' => const ConfirmObligation(),
    'auditRead' => const AuditReadObligation(),
    'reasonRequired' => const ReasonRequiredObligation(),
    'dualControl' => const DualControlObligation(),
    _ => throw ArgumentError.value(kind, 'kind'),
  };
  @override
  bool operator ==(Object other) => other is Obligation && kind == other.kind;
  @override
  int get hashCode => kind.hashCode;
}

/// Structured confirmation must precede execution.
final class ConfirmObligation extends Obligation {
  /// Creates the confirmation requirement.
  const ConfirmObligation();
  @override
  String get kind => 'confirm';
}

/// Read audit must be durably recorded before releasing data.
final class AuditReadObligation extends Obligation {
  /// Creates the read-audit requirement.
  const AuditReadObligation();
  @override
  String get kind => 'auditRead';
}

/// A nonempty reason must accompany execution.
final class ReasonRequiredObligation extends Obligation {
  /// Creates the reason requirement.
  const ReasonRequiredObligation();
  @override
  String get kind => 'reasonRequired';
}

/// A distinct authorized principal must approve execution.
final class DualControlObligation extends Obligation {
  /// Creates the second-approver requirement.
  const DualControlObligation();
  @override
  String get kind => 'dualControl';
}

/// One versioned fact or predicate outcome in a decision.
final class TraceLine {
  /// Creates a trace line.
  const TraceLine({
    required this.step,
    required this.kind,
    required this.refId,
    this.recordVersion = 1,
    this.priority = 0,
    this.outcome,
  });

  /// Algorithm step.
  final String step;

  /// Source classification.
  final String kind;

  /// Record identity.
  final String refId;

  /// Version observed in the snapshot.
  final int recordVersion;

  /// Deterministic display ordering only.
  final int priority;

  /// Evaluated predicate, absent for a fact.
  final bool? outcome;

  /// Closed representation used by the canonical hash.
  Map<String, Object?> toJson() => {
    'step': step,
    'kind': kind,
    'refId': refId,
    'recordVersion': recordVersion,
    'priority': priority,
    'outcome': outcome,
  };
}

/// Trace data contract. Canonical hashing is implemented below contracts in
/// authz.
abstract base class DecisionTrace {
  /// Creates immutable trace content in deterministic order.
  DecisionTrace(this.ref, Iterable<TraceLine> lines, Iterable<String> warnings)
    : lines = List.unmodifiable(
        lines.toList()..sort((a, b) {
          final p = a.priority.compareTo(b.priority);
          if (p != 0) return p;
          final id = a.refId.compareTo(b.refId);
          if (id != 0) return id;
          return a.step.compareTo(b.step);
        }),
      ),
      warnings = List.unmodifiable(warnings.toSet().toList()..sort());

  /// Durable decision identity, excluded from content hashing.
  final DecisionRef ref;

  /// Ordered source and predicate evidence.
  final List<TraceLine> lines;

  /// Aggregated evaluator diagnostics.
  final List<String> warnings;

  /// SHA-256 over the closed canonical decision content, excluding ref/time.
  String hash();
}

/// Total PDP decision. PEP must satisfy all obligations before proceeding.
@immutable
final class Decision {
  /// Enforces nonempty evidence and empty obligations on deny in all build
  /// modes.
  Decision(
    this.effect,
    this.reason,
    this.trace, [
    Iterable<Obligation> obligations = const [],
  ]) : obligations = List.unmodifiable(
         obligations.toSet().toList()..sort((a, b) => a.kind.compareTo(b.kind)),
       ) {
    if (trace.lines.isEmpty) {
      throw ArgumentError('Decision trace must not be empty');
    }
    if (effect == Effect.deny && this.obligations.isNotEmpty) {
      throw ArgumentError('Deny cannot carry obligations');
    }
    if (effect == Effect.allow
        ? reason != 'allow'
        : !const {
            'deny.cross_org',
            'deny.no_such_ability',
            'deny.no_ability',
            'deny.condition',
          }.contains(reason)) {
      throw ArgumentError.value(reason, 'reason');
    }
  }

  /// Allow or deny.
  final Effect effect;

  /// Stable closed reason vocabulary.
  final String reason;

  /// Complete decision evidence.
  final DecisionTrace trace;

  /// Sorted deduplicated requirements.
  final List<Obligation> obligations;
  @override
  bool operator ==(Object other) =>
      other is Decision &&
      effect == other.effect &&
      reason == other.reason &&
      _equal(obligations, other.obligations) &&
      trace.hash() == other.trace.hash();
  @override
  int get hashCode =>
      Object.hash(effect, reason, Object.hashAll(obligations), trace.hash());
}

/// Typed explanation outcome, including expired or unknown references.
sealed class AuthzExplanation {
  const AuthzExplanation();
}

/// Explanation rendered from recorded evidence, never an LLM inference.
final class RecordedExplanation extends AuthzExplanation {
  /// Binds recorded evidence to its readable rendering.
  const RecordedExplanation(this.trace, this.text);

  /// Recorded trace.
  final DecisionTrace trace;

  /// Human-readable source/predicate chain.
  final String text;
}

/// The requested write trace is not present in the audit store.
final class ExplanationNotFound extends AuthzExplanation {
  /// Preserves the missing reference.
  const ExplanationNotFound(this.ref);

  /// Requested trace identity.
  final DecisionRef ref;
}

/// The sole policy decision boundary, with no hot-path I/O.
abstract interface class Authz {
  /// Evaluates one decision on a prepared snapshot.
  Decision can(
    Subject subject,
    AbilityKey action,
    ResourceRef resource,
    AuthzContext context,
  );

  /// Resolves the subject snapshot once for all pairs.
  List<Decision> canBatch(
    Subject subject,
    List<(AbilityKey, ResourceRef)> pairs,
    AuthzContext context,
  );

  /// Reads a previously persisted write trace.
  AuthzExplanation explain(DecisionRef ref);

  /// Optimistic composition visibility; final authorization always calls can.
  Set<AbilityKey> effectiveAbilities(Subject subject, AuthzContext context);
}

void _nonempty(String value, String name) {
  if (value.isEmpty) {
    throw ArgumentError.value(value, name, 'Must not be empty');
  }
}

Map<String, Object?> _freezeMap(Map<String, Object?> map) =>
    Map.unmodifiable(map.map((k, v) => MapEntry(k, _freeze(v))));
Object? _freeze(Object? v) => switch (v) {
  Map<String, Object?>() => _freezeMap(v),
  List<Object?>() => List<Object?>.unmodifiable(v.map(_freeze)),
  _ => v,
};
bool _equal(Object? a, Object? b) {
  if (a is List && b is List) {
    return a.length == b.length &&
        Iterable<int>.generate(a.length).every((i) => _equal(a[i], b[i]));
  }
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.keys.every((k) => b.containsKey(k) && _equal(a[k], b[k]));
  }
  return a == b;
}

int _hash(Object? v) => switch (v) {
  List() => Object.hashAll(v.map(_hash)),
  Map() => Object.hashAllUnordered(
    v.entries.map((e) => Object.hash(e.key, _hash(e.value))),
  ),
  _ => v.hashCode,
};

/// Optional aggregate authorization implemented by the same policy engine.
abstract interface class QueryAuthz {
  /// Partially evaluates runtime conditions and preserves exact row predicates.
  QueryAuthorization authorizeQuery(
    Subject subject,
    List<(AbilityKey, ResourceRef)> targets,
    AuthzContext context,
  );

  /// Rejects a permit after policy changes or a validity boundary expires.
  bool isQueryCurrent(QueryPermit permit);
}

/// Explicit query denial or a bound, SQL-free authorization result.
sealed class QueryAuthorization {
  const QueryAuthorization();
}

/// Authorization failed before any aggregate fact access.
final class QueryDenied extends QueryAuthorization {
  /// Preserves the policy decision and its diagnostic evidence.
  const QueryDenied(this.decision);

  /// Denied decision.
  final Decision decision;
}

/// One required ability and its exact residual AXF predicate.
final class QueryScope {
  /// Copies the closed AST; its decoder is owned by axioma_utils.
  QueryScope(
    this.action,
    this.resource,
    Map<String, Object?> predicate, {
    required this.orgWide,
  }) : predicate = _freezeMap(predicate);

  /// Required ability.
  final AbilityKey action;

  /// Bound type-level resource.
  final ResourceRef resource;

  /// Immutable serialized AXF; never SQL or caller-supplied code.
  final Map<String, Object?> predicate;

  /// True only when the engine proves unrestricted within-organization access.
  final bool orgWide;
}

/// Short-lived, issuer-validated query permit; never accepted in request JSON.
final class QueryPermit extends QueryAuthorization {
  /// Freezes all inputs and scopes. Only the issuer can establish freshness.
  QueryPermit(
    this.subject,
    this.context,
    Iterable<QueryScope> scopes,
    this.decision,
  ) : scopes = List.unmodifiable(scopes);

  /// Authoritative principal captured by the PDP.
  final Subject subject;

  /// Trusted caller context.
  final AuthzContext context;

  /// Exact scope for every required relation ability.
  final List<QueryScope> scopes;

  /// Runtime verdict, trace and mandatory obligations.
  final Decision decision;
}
