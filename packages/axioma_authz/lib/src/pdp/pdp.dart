import 'package:axioma_authz/src/pdp/decision.dart';
import 'package:axioma_authz/src/policy/attr_dictionary.dart';
import 'package:axioma_authz/src/policy/model.dart';

export '../policy/model.dart';

part 'query_authorization.dart';

/// Organization and user identity used for cache and version keys.
typedef SubjectKey = (String, String);

/// Extracts the tenant-qualified identity of a subject.
SubjectKey keyOf(Subject s) => (s.orgId, s.id);

/// Immutable role composition; conditions are ANDed per ability.
class Role {
  /// Immutable role composition; conditions are ANDed per ability.
  Role(
    this.id,
    Map<String, List<AxfExpr>> abilities, {
    this.orgId,
    this.version = 1,
    Set<String> declaredAttributes = const {},
  }) : declaredAttributes = Set.unmodifiable(declaredAttributes),
       abilities = Map.unmodifiable(
         abilities.map((k, v) => MapEntry(k, List<AxfExpr>.unmodifiable(v))),
       ) {
    for (final cs in this.abilities.values) {
      for (final c in cs) {
        c.validate(policyAttributes(this.declaredAttributes));
      }
    }
  }

  /// Stable identity of this source record.
  final String id;

  /// Owning organization; null denotes a global SDK template.
  final String? orgId;

  /// Persisted revision included in decision evidence.
  final int version;

  /// Explicit ability keys and their conjunctive source conditions.
  final Map<String, List<AxfExpr>> abilities;

  /// Host-declared profile or resource extension paths.
  final Set<String> declaredAttributes;
}

/// Half-open validity interval for a role assignment.
class Assignment {
  /// Half-open validity interval for a role assignment.
  const Assignment(this.roleId, {this.from = 0, this.to});

  /// Role identity whose current composition is used.
  final String roleId;

  /// Inclusive start or originating tenant-qualified subject.
  final int from;

  /// Exclusive end or receiving tenant-qualified subject.
  final int? to;

  /// Whether the assignment is valid at the supplied logical time.
  bool active(int now) => from <= now && (to == null || now < to!);
}

/// Expiring, non-transitive delegation of a role or ability.
class Delegation {
  /// Creates an expiring edge; resourceId optionally narrows an ability.
  const Delegation(
    this.id,
    this.from,
    this.to,
    this.expiresAt, {
    this.action,
    this.roleId,
    this.revoked = false,
    this.resourceId,
  });

  /// Stable identity of this source record.
  final String id;

  /// Inclusive start or originating tenant-qualified subject.
  final SubjectKey from;

  /// Exclusive end or receiving tenant-qualified subject.
  final SubjectKey to;

  /// Exclusive expiry in monotonic epoch milliseconds.
  final int expiresAt;

  /// Exact registered ability key.
  final String? action;

  /// Role identity whose current composition is used.
  final String? roleId;

  /// Whether this edge has been permanently revoked.
  final bool revoked;

  /// Resource identity restricting this grant or edge.
  final String? resourceId;
}

/// An ability granted on one resource, optionally time bounded.
class ResourceGrant {
  /// An ability granted on one resource, optionally time bounded.
  const ResourceGrant(
    this.id,
    this.subject,
    this.action,
    this.resourceId, {
    this.expiresAt,
  });

  /// Stable identity of this source record.
  final String id;

  /// Exact registered ability key.
  final String action;

  /// Resource identity restricting this grant or edge.
  final String resourceId;

  /// Authoritative principal bound into the compiled state.
  final SubjectKey subject;

  /// Exclusive expiry in monotonic epoch milliseconds.
  final int? expiresAt;
}

/// Compiled sources and direct delegants at a pair of version stamps.
class Snapshot {
  /// Compiled sources and direct delegants at a pair of version stamps.
  Snapshot(
    this.subject,
    this.subjectVersion,
    this.orgVersion,
    this.until,
    this.sources,
    this.delegations,
    this.parents,
  );

  /// Authoritative principal bound into the compiled state.
  final Subject subject;

  /// Committed version of this subject and its dependencies.
  final int subjectVersion;

  /// Committed version of organization-wide rules.
  final int orgVersion;

  /// Earliest future validity boundary requiring recompilation.
  final int until;

  /// Ability-indexed, immutable direct source lists.
  final Map<String, List<CompiledSource>> sources;

  /// Incoming edges retained for live/dead decision evidence.
  final List<Delegation> delegations;

  /// Direct-only delegant snapshots; delegated rights never propagate.
  final Map<SubjectKey, Snapshot> parents;
}

/// Synchronous deny-by-default policy engine over committed state.
class Pdp implements Authz, QueryAuthz {
  /// Synchronous deny-by-default policy engine over committed state.
  Pdp(
    Iterable<Ability> abilities, {
    required this.clock,
    required this.newRef,
    this.traceStore,
  }) : _catalog = {for (final a in abilities) a.key: a};
  final _queryLeases = Expando<Snapshot>();

  @override
  QueryAuthorization authorizeQuery(
    Subject subject,
    List<(AbilityKey, ResourceRef)> targets,
    AuthzContext context,
  ) => _authorizeQuery(this, subject, targets, context);

  @override
  bool isQueryCurrent(QueryPermit permit) {
    _advance(permit.context);
    final issued = _queryLeases[permit];
    if (issued == null || now >= issued.until) return false;
    final current = snapshot(permit.subject);
    return current.subjectVersion == issued.subjectVersion &&
        current.orgVersion == issued.orgVersion;
  }

  /// Trusted monotonic clock, hydrated before synchronous decisions.
  final int Function() clock;

  /// Supplies a fresh trace identity, excluded from its content hash.
  final DecisionRef Function() newRef;

  /// Previously persisted write evidence for explain().
  final TraceStore? traceStore;
  final _orgAttrs = <String, Map<String, Object?>>{};
  final Map<String, Ability> _catalog;
  final _subjects = <SubjectKey, Subject>{};
  final _assignments = <SubjectKey, List<Assignment>>{};
  final _roles = <String, Role>{};
  final _policies = <String, Policy>{};
  final _delegations = <String, Delegation>{};
  final _grants = <String, ResourceGrant>{};
  final _subjectVersions = <SubjectKey, int>{};
  final _orgVersions = <String, int>{};
  final _cache = <SubjectKey, Snapshot>{};
  final _directCache = <SubjectKey, Snapshot>{};

  /// Per-subject compilation counts for coherence/performance checks.
  final compilations = <SubjectKey, int>{};

  /// Number of public decision snapshot resolutions.
  int lookups = 0;
  int _time = 0;

  /// Authoritative profiles currently loaded into this engine.
  Iterable<Subject> get subjects => _subjects.values;

  /// Current role definitions in the committed configuration.
  Iterable<Role> get roles => _roles.values;

  /// Current policy definitions in the committed configuration.
  Iterable<Policy> get policies => _policies.values;

  /// Explicit ability keys and their conjunctive source conditions.
  Iterable<Ability> get abilities => _catalog.values;

  /// Maximum observed logical clock; wall-clock rollback cannot revive rights.
  int get now {
    final n = clock();
    if (n > _time) _time = n;
    return _time;
  }

  /// Replaces a trusted profile and assignments, invalidating dependants.
  void putSubject(Subject s, {List<Assignment>? assignments}) {
    final key = keyOf(s);
    _subjects[key] = Subject(
      s.id,
      s.orgId,
      List.unmodifiable(s.roleIds),
      s.attrs,
    );
    _assignments[key] = List.unmodifiable(
      assignments ?? s.roleIds.map(Assignment.new),
    );
    _bump(key);
  }

  void _bump(SubjectKey key) {
    final pending = <SubjectKey>[key];
    final visited = <SubjectKey>{};
    while (pending.isNotEmpty) {
      final current = pending.removeLast();
      if (!visited.add(current)) continue;
      _subjectVersions.update(current, (v) => v + 1, ifAbsent: () => 1);
      for (final edge in _delegations.values) {
        if (edge.from == current && !edge.revoked && edge.expiresAt > now) {
          pending.add(edge.to);
        }
      }
    }
  }

  /// Invalidates organization-wide policy snapshots.
  void bumpOrg(String org) =>
      _orgVersions.update(org, (v) => v + 1, ifAbsent: () => 1);

  /// Publishes resolved organization settings and bumps their stamp.
  void putOrgAttributes(String org, Map<String, Object?> attrs) {
    _orgAttrs[org] = Map.unmodifiable(attrs);
    bumpOrg(org);
  }

  /// Replaces catalog metadata and invalidates affected organizations.
  void putAbility(Ability ability) {
    _catalog[ability.key] = ability;
    _subjects.keys.map((k) => k.$1).toSet().forEach(bumpOrg);
  }

  /// Finds present and future assignees of the given role.
  Set<SubjectKey> holders(String roleId) => {
    for (final entry in _assignments.entries)
      if (entry.value.any((a) => a.roleId == roleId) &&
          (_roles[roleId]?.orgId == null ||
              _roles[roleId]!.orgId == entry.key.$1))
        entry.key,
  };

  /// Replaces a role and invalidates its holders and their delegates.
  void putRole(Role role) {
    final before = holders(role.id);
    _roles[role.id] = role;
    ({...before, ...holders(role.id)}).forEach(_bump);
  }

  /// Replaces a policy and invalidates both previous and new scopes.
  void putPolicy(Policy policy) {
    final old = _policies[policy.id];
    _policies[policy.id] = policy;
    final orgs = <String>{};
    for (final p in [?old, policy]) {
      if (p.orgId != null) {
        orgs.add(p.orgId!);
      } else {
        orgs.addAll(_subjects.keys.map((k) => k.$1));
      }
    }
    orgs.forEach(bumpOrg);
  }

  /// Publishes an edge and bumps both ends and live descendants.
  void putDelegation(Delegation d) {
    if (d.from.$1 != d.to.$1 ||
        d.from == d.to ||
        (d.action == null) == (d.roleId == null)) {
      throw ArgumentError('Invalid depth-one delegation');
    }
    final old = _delegations[d.id];
    _delegations[d.id] = d;
    if (old != null) {
      _bump(old.from);
      _bump(old.to);
    }
    _bump(d.from);
    _bump(d.to);
  }

  /// Replaces a resource grant and invalidates old and new recipients.
  void putGrant(ResourceGrant g) {
    final old = _grants[g.id];
    _grants[g.id] = g;
    if (old != null) _bump(old.subject);
    _bump(g.subject);
  }

  /// Revokes a source and invalidates its recipient and delegates.
  void removeGrant(String id) {
    final g = _grants.remove(id);
    if (g != null) _bump(g.subject);
  }

  /// Resolves or recompiles a snapshot by both versions and time boundary.
  Snapshot snapshot(Subject input, {bool directOnly = false}) {
    final cache = directOnly ? _directCache : _cache;
    final key = keyOf(input);
    final stored = _subjects[key];
    if (stored == null) return Snapshot(input, 0, 0, 0, {}, [], {});
    final time = now;
    final sv = _subjectVersions[key] ?? 0;
    final ov = _orgVersions[key.$1] ?? 0;
    final cached = cache[key];
    if (cached != null &&
        cached.subjectVersion == sv &&
        cached.orgVersion == ov &&
        time < cached.until) {
      return cached;
    }
    final subject = Subject(stored.id, stored.orgId, stored.roleIds, {
      ...stored.attrs,
      for (final e
          in (_orgAttrs[stored.orgId] ?? const <String, Object?>{}).entries)
        'org.${e.key}': e.value,
    });
    var until = 0x7fffffffffffffff;
    void boundary(int? t) {
      if (t != null && t > time && t < until) until = t;
    }

    final raw = <String, List<SourceEntry>>{};
    for (final assignment in _assignments[key]!) {
      boundary(assignment.from);
      boundary(assignment.to);
      if (!assignment.active(time)) continue;
      final role = _roles[assignment.roleId];
      if (role == null || (role.orgId != null && role.orgId != key.$1)) {
        continue;
      }
      for (final entry in role.abilities.entries) {
        raw
            .putIfAbsent(entry.key, () => [])
            .add(
              SourceEntry(
                role.id,
                role.id,
                entry.value,
                version: role.version,
                declaredAttributes: role.declaredAttributes,
              ),
            );
      }
    }
    for (final g in _grants.values) {
      if (g.subject != key) continue;
      boundary(g.expiresAt);
      if (g.expiresAt != null && time >= g.expiresAt!) continue;
      raw
          .putIfAbsent(g.action, () => [])
          .add(
            SourceEntry(g.id, '', [
              Binary('eq', const Attr('resource.id'), Lit(g.resourceId)),
            ], kind: 'grant'),
          );
    }
    final delegates = <Delegation>[];
    for (final d in _delegations.values) {
      if (d.to != key) continue;
      boundary(d.expiresAt);
      delegates.add(d);
    }
    delegates.sort((a, b) => a.id.compareTo(b.id));
    final sources = <String, List<CompiledSource>>{};
    for (final entry in raw.entries) {
      final ability = _catalog[entry.key];
      if (ability == null || ability.orphaned) continue;
      sources[entry.key] = List.unmodifiable(
        compileSources(subject, ability, entry.value, _policies.values),
      );
    }
    compilations.update(key, (v) => v + 1, ifAbsent: () => 1);
    final parents = <SubjectKey, Snapshot>{};
    if (!directOnly) {
      for (final edge in delegates) {
        final parent = _subjects[edge.from];
        if (parent == null || edge.revoked || time >= edge.expiresAt) continue;
        final compiled = snapshot(parent, directOnly: true);
        parents[edge.from] = compiled;
        boundary(compiled.until);
      }
    }
    return cache[key] = Snapshot(
      subject,
      sv,
      ov,
      until,
      Map.unmodifiable(sources),
      List.unmodifiable(delegates),
      Map.unmodifiable(parents),
    );
  }

  /// Publishes one committed storage snapshot without flushing unaffected
  /// users.
  void adopt(
    Pdp next,
    Map<SubjectKey, int> subjectVersions,
    Map<String, int> orgVersions,
  ) {
    for (final key in _subjects.keys) {
      if (_subjects[key] != next._subjects[key]) {
        _cache.remove(key);
        _directCache.remove(key);
      }
    }
    _catalog
      ..clear()
      ..addAll(next._catalog);
    _subjects
      ..clear()
      ..addAll(next._subjects);
    _roles
      ..clear()
      ..addAll(next._roles);
    _assignments
      ..clear()
      ..addAll(next._assignments);
    _policies
      ..clear()
      ..addAll(next._policies);
    _delegations
      ..clear()
      ..addAll(next._delegations);
    _grants
      ..clear()
      ..addAll(next._grants);
    _orgAttrs
      ..clear()
      ..addAll(next._orgAttrs);
    _subjectVersions
      ..clear()
      ..addAll(subjectVersions);
    _orgVersions
      ..clear()
      ..addAll(orgVersions);
    if (next._time > _time) _time = next._time;
  }

  void _advance(AuthzContext context) {
    final value = context.attrs['now'];
    final instant = value is DateTime
        ? value.toUtc().millisecondsSinceEpoch
        : value;
    if (instant is int && instant > _time) _time = instant;
    now;
  }

  @override
  Decision can(
    Subject subject,
    AbilityKey action,
    ResourceRef resource,
    AuthzContext context,
  ) {
    if (resource.orgId != null && resource.orgId != subject.orgId) {
      return decide(
        subject,
        null,
        resource,
        context,
        const [],
        action: action,
        ref: newRef(),
      );
    }
    _advance(context);
    lookups++;
    return _decide(snapshot(subject), action, resource, context);
  }

  @override
  List<Decision> canBatch(
    Subject subject,
    List<(AbilityKey, ResourceRef)> pairs,
    AuthzContext context,
  ) {
    _advance(context);
    lookups++;
    final compiled = snapshot(subject);
    return [
      for (final (action, resource) in pairs)
        _decide(compiled, action, resource, context),
    ];
  }

  Decision _decide(
    Snapshot compiled,
    String action,
    ResourceRef resource,
    AuthzContext context, {
    bool optimistic = false,
  }) {
    final ability = _catalog[action];
    final subject = compiled.subject;
    if (resource.orgId != null && resource.orgId != subject.orgId ||
        ability == null ||
        ability.orphaned) {
      return decide(
        subject,
        ability,
        resource,
        context,
        const [],
        action: action,
        ref: newRef(),
      );
    }
    var sources = compiled.sources[action] ?? const <CompiledSource>[];
    final facts = <TraceLine>[];
    for (final d in compiled.delegations) {
      if (d.action != null && d.action != action) continue;
      if (!optimistic && d.resourceId != null && d.resourceId != resource.id) {
        continue;
      }
      final from = _subjects[d.from];
      var alive = !d.revoked && now < d.expiresAt && from != null;
      if (alive) {
        // Direct roles/grants only: delegation never becomes a delegant source.
        final parent = compiled.parents[d.from]!;
        final parentSources =
            (parent.sources[action] ?? const <CompiledSource>[])
                .where((s) => d.roleId == null || s.source.roleId == d.roleId)
                .toList();
        final verdict = decide(
          parent.subject,
          ability,
          resource,
          context,
          parentSources,
          action: action,
          ref: newRef(),
          optimistic: optimistic,
        );
        alive = verdict.effect == Effect.allow;
        facts.addAll(
          verdict.trace.lines.map(
            (l) => TraceLine(
              step: l.step,
              kind: l.kind,
              refId: '${d.id}/delegant/${l.refId}',
              recordVersion: l.recordVersion,
              priority: l.priority,
              outcome: l.outcome,
            ),
          ),
        );
      }
      facts.add(
        TraceLine(
          step: 'source',
          kind: 'delegation',
          refId:
              '${d.id}/${d.revoked
                  ? 'revoked'
                  : now >= d.expiresAt
                  ? 'expired'
                  : alive
                  ? 'live'
                  : 'delegant-denied'}',
          outcome: alive,
        ),
      );
      if (!alive) continue;
      final entry = SourceEntry(d.id, d.roleId ?? '', [], kind: 'delegation');
      sources = [
        ...sources,
        ...compileSources(subject, ability, [entry], _policies.values),
      ];
    }
    return decide(
      subject,
      ability,
      resource,
      context,
      sources,
      action: action,
      ref: newRef(),
      facts: facts,
      optimistic: optimistic,
    );
  }

  @override
  Set<AbilityKey> effectiveAbilities(Subject subject, AuthzContext context) {
    _advance(context);
    lookups++;
    final compiled = snapshot(subject);
    return {
      for (final a in _catalog.values)
        if (_decide(
              compiled,
              a.key,
              ResourceRef(a.type, null, subject.orgId),
              context,
              optimistic: true,
            ).effect ==
            Effect.allow)
          a.key,
    };
  }

  @override
  AuthzExplanation explain(DecisionRef ref) {
    final trace = traceStore?.find(ref);
    return trace == null
        ? ExplanationNotFound(ref)
        : RecordedExplanation(
            trace,
            trace.lines
                .map(
                  (l) =>
                      '${l.step}: ${l.kind} ${l.refId} '
                      'v${l.recordVersion} ${l.outcome ?? ''}',
                )
                .join('\n'),
          );
  }
}
