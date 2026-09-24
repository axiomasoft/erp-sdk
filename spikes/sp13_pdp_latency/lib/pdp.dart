import 'package:sp12_rls/model.dart';
export 'package:sp12_rls/model.dart';

typedef SubjectKey = (String, String);
SubjectKey keyOf(Subject s) => (s.orgId, s.id);

class Role {
  Role(
    this.id,
    Map<String, List<AxfExpr>> abilities, {
    this.orgId,
    this.version = 1,
  }) : abilities = Map.unmodifiable(
         abilities.map((k, v) => MapEntry(k, List<AxfExpr>.unmodifiable(v))),
       ) {
    for (final cs in this.abilities.values) {
      for (final c in cs) {
        c.validate();
      }
    }
  }
  final String id;
  final String? orgId;
  final int version;
  final Map<String, List<AxfExpr>> abilities;
}

class Assignment {
  const Assignment(this.roleId, {this.from = 0, this.to});
  final String roleId;
  final int from;
  final int? to;
  bool active(int now) => from <= now && (to == null || now < to!);
}

// Bounded depth-one delegation fixture for cache expiry/revocation evidence.
// Full delegation/ReBAC/SoD remains outside P2.13.
class Delegation {
  const Delegation(
    this.id,
    this.from,
    this.to,
    this.expiresAt, {
    this.action,
    this.roleId,
    this.revoked = false,
  });
  final String id;
  final SubjectKey from, to;
  final int expiresAt;
  final String? action, roleId;
  final bool revoked;
}

class ResourceGrant {
  const ResourceGrant(
    this.id,
    this.subject,
    this.action,
    this.resourceId, {
    this.expiresAt,
  });
  final String id, action, resourceId;
  final SubjectKey subject;
  final int? expiresAt;
}

class Snapshot {
  Snapshot(
    this.subject,
    this.subjectVersion,
    this.orgVersion,
    this.until,
    this.sources,
    this.delegations,
  );
  final Subject subject;
  final int subjectVersion, orgVersion, until;
  final Map<String, List<CompiledSource>> sources;
  final List<Delegation> delegations;
}

class Pdp {
  Pdp(Iterable<Ability> abilities, {required this.clock})
    : _catalog = {for (final a in abilities) a.key: a};
  final int Function() clock;
  final Map<String, Ability> _catalog;
  final _subjects = <SubjectKey, Subject>{};
  final _assignments = <SubjectKey, List<Assignment>>{};
  final _roles = <String, Role>{};
  final _policies = <String, Policy>{};
  final _delegations = <String, Delegation>{};
  final _grants = <String, ResourceGrant>{};
  final _subjectVersions = <SubjectKey, int>{}, _orgVersions = <String, int>{};
  final _cache = <SubjectKey, Snapshot>{};
  final compilations = <SubjectKey, int>{};
  int lookups = 0, _time = 0;
  Iterable<Subject> get subjects => _subjects.values;
  Iterable<Role> get roles => _roles.values;
  Iterable<Policy> get policies => _policies.values;
  Iterable<Ability> get abilities => _catalog.values;
  int get now {
    final n = clock();
    if (n > _time) _time = n;
    return _time;
  }

  void putSubject(Subject s, {List<Assignment>? assignments}) {
    final key = keyOf(s);
    _subjects[key] = Subject(
      s.id,
      s.orgId,
      List.unmodifiable(s.roleIds),
      s.attrs,
    );
    _assignments[key] = List.unmodifiable(
      assignments ?? s.roleIds.map((r) => Assignment(r)),
    );
    _bump(key);
  }

  void _bump(SubjectKey key) {
    _subjectVersions.update(key, (v) => v + 1, ifAbsent: () => 1);
    // Changes to a delegator also invalidate its direct delegates. Recursive
    // chains are not admitted by this spike fixture.
    for (final d in _delegations.values) {
      if (d.from == key) {
        _subjectVersions.update(d.to, (v) => v + 1, ifAbsent: () => 1);
      }
    }
  }

  Set<SubjectKey> holders(String roleId) => {
    for (final entry in _assignments.entries)
      if (entry.value.any((a) => a.roleId == roleId) &&
          (_roles[roleId]?.orgId == null ||
              _roles[roleId]!.orgId == entry.key.$1))
        entry.key,
  };
  void putRole(Role role) {
    final before = holders(role.id);
    _roles[role.id] = role;
    for (final key in {...before, ...holders(role.id)}) {
      _bump(key);
    }
  }

  void putPolicy(Policy policy) {
    final old = _policies[policy.id];
    _policies[policy.id] = policy;
    final affected = <SubjectKey>{}, orgs = <String>{};
    for (final p in [?old, policy]) {
      if (p.targetKind == 'role') {
        affected.addAll(
          holders(p.targetKey).where((k) => p.orgId == null || p.orgId == k.$1),
        );
      } else {
        orgs.addAll(
          _subjects.keys
              .map((k) => k.$1)
              .where((org) => p.orgId == null || p.orgId == org),
        );
      }
    }
    for (final org in orgs) {
      _orgVersions.update(org, (v) => v + 1, ifAbsent: () => 1);
    }
    for (final key in affected) {
      if (!orgs.contains(key.$1)) _bump(key);
    }
  }

  void putDelegation(Delegation d) {
    if (d.from.$1 != d.to.$1 ||
        d.from == d.to ||
        (d.action == null) == (d.roleId == null)) {
      throw ArgumentError('Invalid depth-one delegation');
    }
    if (_delegations.values.any((e) => e.to == d.from || e.from == d.to)) {
      throw ArgumentError('Delegation chains are outside this fixture');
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

  void putGrant(ResourceGrant g) {
    final old = _grants[g.id];
    _grants[g.id] = g;
    if (old != null) _bump(old.subject);
    _bump(g.subject);
  }

  void removeGrant(String id) {
    final g = _grants.remove(id);
    if (g != null) _bump(g.subject);
  }

  Snapshot snapshot(Subject input) {
    lookups++;
    final key = keyOf(input), subject = _subjects[key];
    if (subject == null) return Snapshot(input, 0, 0, 0, {}, []);
    final time = now,
        sv = _subjectVersions[key] ?? 0,
        ov = _orgVersions[key.$1] ?? 0;
    final cached = _cache[key];
    if (cached != null &&
        cached.subjectVersion == sv &&
        cached.orgVersion == ov &&
        time < cached.until) {
      return cached;
    }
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
              SourceEntry(role.id, role.id, entry.value, version: role.version),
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
      if (!d.revoked && time < d.expiresAt) delegates.add(d);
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
    return _cache[key] = Snapshot(
      subject,
      sv,
      ov,
      until,
      Map.unmodifiable(sources),
      List.unmodifiable(delegates),
    );
  }

  Decision can(
    Subject subject,
    AbilityKey action,
    ResourceRef resource,
    AuthzContext context,
  ) => _decide(snapshot(subject), action, resource, context);
  List<Decision> canBatch(
    Subject subject,
    List<(AbilityKey, ResourceRef)> pairs,
    AuthzContext context,
  ) {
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
    AuthzContext context,
  ) {
    final ability = _catalog[action], subject = compiled.subject;
    var sources = compiled.sources[action] ?? const <CompiledSource>[];
    // Evaluate the delegator's *current* conditions on the actual row/context,
    // never cache an allow decision. This fixture supports exactly depth one.
    for (final d in compiled.delegations) {
      if (ability == null || d.revoked || now >= d.expiresAt) continue;
      if (d.action != null && d.action != action) continue;
      final from = _subjects[d.from];
      if (from == null) continue;
      final parent = snapshot(from);
      final parentSources = (parent.sources[action] ?? const <CompiledSource>[])
          .where((s) => d.roleId == null || s.source.roleId == d.roleId)
          .toList();
      final verdict = decide(from, ability, resource, context, parentSources);
      if (verdict.effect != Effect.allow) continue;
      final entry = SourceEntry(
        d.id,
        d.roleId ?? '',
        [],
        kind: 'delegation',
        version: parent.subjectVersion,
      );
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
      version: '${compiled.orgVersion}/${compiled.subjectVersion}',
    );
  }
}
