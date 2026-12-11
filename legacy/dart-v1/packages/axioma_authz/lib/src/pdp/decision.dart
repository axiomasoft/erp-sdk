import 'package:axioma_authz/src/policy/model.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Canonical trace implementation; refs do not influence decision equality.
final class CanonicalDecisionTrace extends DecisionTrace {
  /// Creates a trace from the exact decision content.
  CanonicalDecisionTrace(
    super.ref,
    super.lines,
    super.warnings,
    Map<String, Object?> input,
  ) : _input = Map.unmodifiable(input);
  final Map<String, Object?> _input;
  late final String _hash = sha256Hex(
    CanonicalJson.canonicalBytes({
      ..._input,
      'lines': lines.map((l) => l.toJson()).toList(),
      'warnings': warnings,
    }),
  );
  @override
  String hash() => _hash;
}

/// Audit-backed trace lookup. Hosts hydrate recorded write traces before use.
// A host-owned persistence boundary with multiple implementations.
// ignore: one_member_abstracts
abstract interface class TraceStore {
  /// Returns only a previously persisted write trace.
  DecisionTrace? find(DecisionRef ref);
}

/// Maps trusted context and the authoritative snapshot subject into AXF inputs.
AttrBag attributeBag(
  Subject subject,
  ResourceRef resource,
  AuthzContext context,
) => AttrBag({
  for (final e in subject.attrs.entries) 'subject.${e.key}': e.value,
  for (final e in resource.attrs.entries) 'resource.${e.key}': e.value,
  if (resource.attrs['ext'] case final Map<String, Object?> ext)
    for (final e in ext.entries) 'resource.ext.${e.key}': e.value,
  for (final e in context.attrs.entries) 'context.${e.key}': e.value,
  'subject.id': subject.id,
  'subject.org_id': subject.orgId,
  'subject.roles': subject.roleIds,
  'resource.type': resource.type,
  'resource.id': resource.id,
  'resource.org_id': resource.orgId,
  'context.channel': context.channel,
  'context.actor_kind': context.actorKind,
  'context.ai_tier': context.aiTier,
});

/// Normative steps 0–7 over precompiled, immutable source entries.
Decision decide(
  Subject subject,
  Ability? ability,
  ResourceRef resource,
  AuthzContext context,
  List<CompiledSource> sources, {
  required String action,
  required DecisionRef ref,
  Iterable<TraceLine> facts = const [],
  bool optimistic = false,
}) {
  final lines = <TraceLine>[...facts];
  final warnings = <String>[];
  Decision finish(
    Effect effect,
    String reason, [
    Iterable<Obligation> obligations = const [],
  ]) {
    if (effect == Effect.deny) {
      lines.add(
        TraceLine(step: 'deny', kind: 'ability', refId: reason, outcome: false),
      );
    }
    final kinds = obligations.map((o) => o.kind).toSet().toList()..sort();
    final trace = CanonicalDecisionTrace(ref, lines, warnings, {
      'subject_id': subject.id,
      'subject_org': subject.orgId,
      'action': action,
      'resource_type': resource.type,
      'resource_id': resource.id,
      'resource_org': resource.orgId,
      'effect': effect.name,
      'reason': reason,
      'obligations': kinds,
    });
    return Decision(effect, reason, trace, obligations);
  }

  if (resource.orgId != null && resource.orgId != subject.orgId) {
    return finish(Effect.deny, 'deny.cross_org');
  }
  if (ability == null || ability.orphaned || ability.type != resource.type) {
    return finish(Effect.deny, 'deny.no_such_ability');
  }
  if (sources.isEmpty) return finish(Effect.deny, 'deny.no_ability');
  final bag = attributeBag(subject, resource, context);
  final obligations = <Obligation>{};
  var allowed = false;
  for (final source in sources) {
    lines.add(
      TraceLine(
        step: 'source',
        kind: source.source.kind,
        refId: source.source.id,
        recordVersion: source.source.version,
      ),
    );
    var survives = true;
    for (final (id, expr) in source.conditions) {
      final outcome =
          optimistic && expr.paths.any((p) => p.startsWith('resource.'))
          ? PredicateOutcome(true, const [])
          : source.predicates[id]!(bag);
      warnings.addAll(outcome.warnings);
      final metadata = source.policies[id];
      lines.add(
        TraceLine(
          step: 'condition',
          kind: 'policy',
          refId: id,
          recordVersion: metadata?.version ?? source.source.version,
          priority: metadata?.priority ?? 0,
          outcome: outcome.value,
        ),
      );
      if (!outcome.value) survives = false;
    }
    if (survives) allowed = true;
  }
  if (!allowed) return finish(Effect.deny, 'deny.condition');
  final evaluated = <String>{};
  for (final source in sources) {
    for (final policy in source.obligations) {
      if (!evaluated.add(policy.id)) continue;
      final outcome = source.obligationPredicates[policy.id]!(bag);
      warnings.addAll(outcome.warnings);
      lines.add(
        TraceLine(
          step: 'obligation',
          kind: 'policy',
          refId: policy.id,
          recordVersion: policy.version,
          priority: policy.priority,
          outcome: outcome.value,
        ),
      );
      if (outcome.value || outcome.warnings.isNotEmpty) {
        obligations.add(Obligation.fromKind(policy.obligation!));
      }
    }
  }
  return finish(Effect.allow, 'allow', obligations);
}
