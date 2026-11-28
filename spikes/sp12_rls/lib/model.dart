import 'dart:convert';
import 'package:crypto/crypto.dart';

typedef AbilityKey = String;

enum Effect { allow, deny }

class Subject {
  Subject(
    this.id,
    this.orgId,
    this.roleIds, [
    Map<String, Object?> attrs = const {},
  ]) : attrs = Map.unmodifiable(attrs);
  final String id, orgId;
  final List<String> roleIds;
  final Map<String, Object?> attrs;
}

class ResourceRef {
  const ResourceRef(this.type, this.id, this.orgId, [this.attrs = const {}]);
  final String type;
  final String? id, orgId;
  final Map<String, Object?> attrs;
}

class AuthzContext {
  const AuthzContext({
    this.channel = 'ui',
    this.actorKind = 'user',
    this.aiTier = 0,
    this.attrs = const {},
  });
  final String channel, actorKind;
  final int aiTier;
  final Map<String, Object?> attrs;
}

class Obligation {
  const Obligation(this.kind);
  final String kind;
}

class DecisionTrace {
  DecisionTrace(Iterable<String> entries)
    : entries = List.unmodifiable(entries);
  final List<String> entries;
  String get hash =>
      sha256.convert(utf8.encode(jsonEncode(entries))).toString();
}

class Decision {
  Decision(
    this.effect,
    this.reason,
    Iterable<String> trace, [
    Iterable<String> obligations = const [],
  ]) : trace = DecisionTrace(trace),
       obligations = List.unmodifiable(obligations.map(Obligation.new));
  final Effect effect;
  final String reason;
  final DecisionTrace trace;
  final List<Obligation> obligations;
}

class AttrBag {
  AttrBag(this.subject, this.resource, this.context);
  final Subject subject;
  final ResourceRef resource;
  final AuthzContext context;
  final List<String> warnings = [];
  Object? read(String path) {
    final v = switch (path) {
      'subject.id' => subject.id,
      'subject.org_id' => subject.orgId,
      'resource.type' => resource.type,
      'resource.id' => resource.id,
      'resource.org_id' => resource.orgId,
      'context.channel' => context.channel,
      'context.actor_kind' => context.actorKind,
      'context.ai_tier' => context.aiTier,
      _ when path.startsWith('subject.') => subject.attrs[path.substring(8)],
      _ when path.startsWith('resource.') => resource.attrs[path.substring(9)],
      _ when path.startsWith('context.') => context.attrs[path.substring(8)],
      _ => null,
    };
    if (v == null) warnings.add('missing:$path');
    return v;
  }
}

const attributes = {
  'subject.id',
  'subject.org_id',
  'subject.cost_center',
  'subject.post_limit_minor',
  'subject.post_limit_currency',
  'resource.type',
  'resource.id',
  'resource.org_id',
  'resource.state',
  'resource.created_by',
  'resource.cost_center',
  'resource.amount_minor',
  'resource.currency',
  'resource.amount_in_functional_minor',
  'resource.sensitivity',
  'context.channel',
  'context.actor_kind',
  'context.ai_tier',
  'context.now',
  'context.confirmation_present',
  'context.ai_max_tier_for_action',
};

sealed class AxfExpr {
  const AxfExpr();
  Object? eval(AttrBag bag);
  Iterable<String> get paths;
  void validate() {
    for (final p in paths) {
      if (!attributes.contains(p)) throw ArgumentError('Unknown attribute: $p');
    }
  }
}

class Attr extends AxfExpr {
  const Attr(this.path);
  final String path;
  @override
  Object? eval(AttrBag bag) => bag.read(path);
  @override
  Iterable<String> get paths => [path];
}

class Lit extends AxfExpr {
  const Lit(this.value);
  final Object? value;
  @override
  Object? eval(AttrBag bag) => value;
  @override
  Iterable<String> get paths => const [];
}

// Invalid/missing operands propagate internally. Only a true predicate grants
// access; NOT and ternary cannot turn a missing operand into permission.
class Binary extends AxfExpr {
  const Binary(this.op, this.left, this.right);
  final String op;
  final AxfExpr left, right;
  @override
  Iterable<String> get paths => [...left.paths, ...right.paths];
  @override
  Object? eval(AttrBag bag) {
    final a = left.eval(bag), b = right.eval(bag);
    if (op == 'and') {
      return a == false || b == false
          ? false
          : (a is bool && b is bool ? a && b : null);
    }
    if (op == 'or') {
      return a == true || b == true
          ? true
          : (a is bool && b is bool ? false : null);
    }
    if (a == null || b == null || a.runtimeType != b.runtimeType) {
      bag.warnings.add('invalid:$op');
      return null;
    }
    return switch (op) {
      'eq' => a == b,
      'ne' => a != b,
      'le' when a is int && b is int => a <= b,
      _ => null,
    };
  }
}

class Not extends AxfExpr {
  const Not(this.child);
  final AxfExpr child;
  @override
  Iterable<String> get paths => child.paths;
  @override
  Object? eval(AttrBag bag) {
    final v = child.eval(bag);
    return v is bool ? !v : null;
  }
}

class Ternary extends AxfExpr {
  const Ternary(this.condition, this.yes, this.no);
  final AxfExpr condition, yes, no;
  @override
  Iterable<String> get paths => [...condition.paths, ...yes.paths, ...no.paths];
  @override
  Object? eval(AttrBag bag) {
    final v = condition.eval(bag);
    return v is bool ? (v ? yes : no).eval(bag) : null;
  }
}

class Ability {
  const Ability(
    this.key,
    this.type, {
    this.orphaned = false,
    this.aiForbidden = false,
  });
  final String key, type;
  final bool orphaned, aiForbidden;
}

class SourceEntry {
  SourceEntry(
    this.id,
    this.roleId,
    Iterable<AxfExpr> conditions, {
    this.kind = 'role',
    this.version = 1,
  }) : conditions = List.unmodifiable(conditions) {
    for (final c in this.conditions) {
      c.validate();
    }
  }
  final String id, roleId, kind;
  final int version;
  final List<AxfExpr> conditions;
}

class Policy {
  Policy(
    this.id,
    this.targetKind,
    this.targetKey,
    this.condition, {
    this.obligation,
    this.priority = 0,
    this.orgId,
    this.version = 1,
  }) {
    condition.validate();
  }
  final String id, targetKind, targetKey;
  final String? orgId, obligation;
  final int priority, version;
  final AxfExpr condition;
  bool applies(Ability ability, SourceEntry source) => switch (targetKind) {
    'ability' => ability.key == targetKey,
    'role' => source.roleId == targetKey,
    'resource_type' => ability.type == targetKey,
    _ => false,
  };
}

class CompiledSource {
  CompiledSource(this.source, this.conditions, this.obligations);
  final SourceEntry source;
  final List<(String, AxfExpr)> conditions;
  final List<Policy> obligations;
}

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
      ),
  ];
}

Decision decide(
  Subject subject,
  Ability? ability,
  ResourceRef resource,
  AuthzContext context,
  List<CompiledSource> sources, {
  String version = '1',
}) {
  Decision deny(String reason, [Iterable<String> trace = const []]) =>
      Decision(Effect.deny, reason, trace);
  if (resource.orgId != null && resource.orgId != subject.orgId) {
    return deny('deny.cross_org');
  }
  if (ability == null || ability.orphaned || ability.type != resource.type) {
    return deny('deny.no_such_ability');
  }
  if (sources.isEmpty) return deny('deny.no_ability');
  final bag = AttrBag(subject, resource, context),
      trace = <String>['version:$version'];
  final obligations = <String>{};
  var allowed = false;
  for (final s in sources) {
    var survives = true;
    for (final (id, c) in s.conditions) {
      final ok = c.eval(bag) == true;
      trace.add('$id:$ok');
      if (!ok) survives = false;
    }
    if (survives) {
      allowed = true;
      trace.add('${s.source.kind}:${s.source.id}@${s.source.version}');
    }
    // Obligations apply to all applicable sources, even one suppressed by a
    // condition, provided at least one source ultimately authorizes the action.
    for (final p in s.obligations) {
      if (p.condition.eval(bag) == true) obligations.add(p.obligation!);
    }
  }
  trace.addAll(bag.warnings);
  if (!allowed) return deny('deny.condition', trace);
  return Decision(Effect.allow, 'allow', trace, obligations.toList()..sort());
}
