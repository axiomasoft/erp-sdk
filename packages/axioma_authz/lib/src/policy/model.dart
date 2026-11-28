import 'package:axioma_authz/src/policy/attr_dictionary.dart';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_utils/axioma_utils.dart';

export 'package:axioma_contracts/axioma_contracts.dart';
export 'package:axioma_utils/axioma_utils.dart'
    show
        Attr,
        AttrBag,
        AxfExpr,
        Binary,
        CompiledPredicate,
        Lit,
        Not,
        PredicateOutcome,
        Ternary;

/// Catalog entry describing one action and its resource type.
class Ability {
  /// Catalog entry describing one action and its resource type.
  const Ability(
    this.key,
    this.type, {
    this.orphaned = false,
    this.aiForbidden = false,
  });

  /// Canonical ability key used by callers and policy bindings.
  final String key;

  /// Resource type governed by this ability or table.
  final String type;

  /// Whether the owning contribution was removed; access then fails closed.
  final bool orphaned;

  /// Whether AI actors are categorically excluded from this ability.
  final bool aiForbidden;
}

/// One role, grant or delegated source with all its own conditions.
class SourceEntry {
  /// One role, grant or delegated source with all its own conditions.
  SourceEntry(
    this.id,
    this.roleId,
    Iterable<AxfExpr> conditions, {
    this.kind = 'role',
    this.version = 1,
    Set<String> declaredAttributes = const {},
  }) : conditions = List.unmodifiable(conditions) {
    for (final c in this.conditions) {
      c.validate(policyAttributes(declaredAttributes));
    }
  }

  /// Stable identity of this source record.
  final String id;

  /// Role identity whose current composition is used.
  final String roleId;

  /// Evidence discriminator for the source kind.
  final String kind;

  /// Persisted revision included in decision evidence.
  final int version;

  /// All predicates that must hold for this source to survive.
  final List<AxfExpr> conditions;
}

/// Validated allow-if condition or obligation; negative policies do not exist.
class Policy {
  /// Validated allow-if condition or obligation; negative policies do not
  /// exist.
  Policy(
    this.id,
    this.targetKind,
    this.targetKey,
    this.condition, {
    this.obligation,
    this.priority = 0,
    this.orgId,
    this.version = 1,
    Set<String> declaredAttributes = const {},
  }) {
    condition.validate(policyAttributes(declaredAttributes));
    if (!const {'ability', 'role', 'resource_type'}.contains(targetKind)) {
      throw ArgumentError.value(targetKind);
    }
    if (obligation != null) Obligation.fromKind(obligation!);
  }

  /// Stable identity of this source record.
  final String id;

  /// Selector kind: ability, role, or resource_type.
  final String targetKind;

  /// Exact key matched by the selector.
  final String targetKey;

  /// Owning organization; null denotes a global SDK template.
  final String? orgId;

  /// Obligation kind, or null for an allow-if policy.
  final String? obligation;

  /// Deterministic ordering within the evidence trace.
  final int priority;

  /// Persisted revision included in decision evidence.
  final int version;

  /// Validated pure AXF predicate.
  final AxfExpr condition;

  /// Whether this policy binds to the current ability/source pair.
  bool applies(Ability ability, SourceEntry source) => switch (targetKind) {
    'ability' => ability.key == targetKey,
    'role' => source.roleId == targetKey,
    'resource_type' => ability.type == targetKey,
    _ => false,
  };
}

/// A source bound to its applicable predicates and policy metadata.
class CompiledSource {
  /// A source bound to its applicable predicates and policy metadata.
  CompiledSource(this.source, this.conditions, this.obligations, this.policies)
    : predicates = {for (final (id, expr) in conditions) id: expr.compile()},
      obligationPredicates = {
        for (final policy in obligations) policy.id: policy.condition.compile(),
      };

  /// Predicates compiled once while building the snapshot.
  final Map<String, CompiledPredicate> predicates;

  /// Compiled obligation predicates indexed by policy identity.
  final Map<String, CompiledPredicate> obligationPredicates;

  /// Current policy definitions in the committed configuration.
  final Map<String, Policy> policies;

  /// Immutable provenance and original conditions.
  final SourceEntry source;

  /// All predicates that must hold for this source to survive.
  final List<(String, AxfExpr)> conditions;

  /// Applicable obligation policies evaluated after any source survives.
  final List<Policy> obligations;
}

/// Binds sorted policies to sorted sources using one canonical path.
List<CompiledSource> compileSources(
  Subject subject,
  Ability ability,
  Iterable<SourceEntry> sources,
  Iterable<Policy> policies,
) {
  final sorted =
      policies
          .where((p) => p.orgId == null || p.orgId == subject.orgId)
          .toList()
        ..sort((a, b) {
          final v = a.priority.compareTo(b.priority);
          return v == 0 ? a.id.compareTo(b.id) : v;
        });
  final ordered = sources.toList()..sort((a, b) => a.id.compareTo(b.id));
  return [
    for (final s in ordered)
      CompiledSource(
        s,
        [
          for (var i = 0; i < s.conditions.length; i++)
            ('${s.id}:$i', s.conditions[i]),
          if (ability.aiForbidden)
            (
              'catalog.ai_forbidden',
              const Binary('ne', Attr('context.actor_kind'), Lit('ai')),
            ),
          for (final p in sorted)
            if (p.obligation == null && p.applies(ability, s))
              ('${p.id}@${p.version}', p.condition),
        ],
        [
          for (final p in sorted)
            if (p.obligation != null && p.applies(ability, s)) p,
        ],
        {for (final p in sorted) '${p.id}@${p.version}': p},
      ),
  ];
}
