part of 'pdp.dart';

// Residualization reuses the canonical source compiler and AXF evaluator.
// No SQL, independent grants or widened policies live in this boundary.
QueryAuthorization _authorizeQuery(
  Pdp pdp,
  Subject input,
  List<(AbilityKey, ResourceRef)> targets,
  AuthzContext context,
) {
  pdp._advance(context);
  pdp.lookups++;
  final snapshot = pdp.snapshot(input);
  final subject = snapshot.subject;
  final lines = <TraceLine>[];
  final obligations = <Obligation>{};
  Decision decision(Effect effect, String reason) {
    final trace = CanonicalDecisionTrace(
      pdp.newRef(),
      [
        ...lines,
        TraceLine(
          step: 'query',
          kind: 'verdict',
          refId: reason,
          outcome: effect == Effect.allow,
        ),
      ],
      const [],
      {
        'subject': subject.id,
        'org': subject.orgId,
        'subjectVersion': snapshot.subjectVersion,
        'orgVersion': snapshot.orgVersion,
        'context': {
          'channel': context.channel,
          'actor': context.actorKind,
          'tier': context.aiTier,
          'attrs': context.attrs,
        },
        'targets': [
          for (final (ability, resource) in targets)
            {'ability': ability, 'type': resource.type, 'org': resource.orgId},
        ],
        'obligations': obligations.map((o) => o.kind).toList()..sort(),
        'effect': effect.name,
        'reason': reason,
      },
    );
    return Decision(
      effect,
      effect == Effect.allow
          ? 'allow'
          : const {
              'deny.cross_org',
              'deny.no_such_ability',
              'deny.no_ability',
              'deny.condition',
            }.contains(reason)
          ? reason
          : 'deny.condition',
      trace,
      effect == Effect.allow ? obligations : const [],
    );
  }

  QueryDenied deny(String reason) => QueryDenied(decision(Effect.deny, reason));
  if (targets.isEmpty || targets.length > 256) {
    return deny('deny.query_targets');
  }
  final scopes = <QueryScope>[];
  for (final (action, target) in targets) {
    final ability = pdp._catalog[action];
    if (target.orgId != subject.orgId) return deny('deny.cross_org');
    if (target.id != null || target.attrs.isNotEmpty) {
      return deny('deny.query_target');
    }
    if (ability == null || ability.orphaned || ability.type != target.type) {
      return deny('deny.no_such_ability');
    }
    final bag = attributeBag(subject, target, context);
    AxfExpr sources(Subject principal, List<CompiledSource> entries) {
      final env = attributeBag(principal, target, context);
      AxfExpr result = const Lit(false);
      for (final source in entries) {
        AxfExpr conjunction = const Lit(true);
        lines.add(
          TraceLine(
            step: 'query',
            kind: source.source.kind,
            refId: source.source.id,
            recordVersion: source.source.version,
          ),
        );
        for (final (id, expr) in source.conditions) {
          conjunction = _fold(Binary('and', conjunction, _bind(expr, env)));
          lines.add(
            TraceLine(step: 'query.condition', kind: 'policy', refId: id),
          );
        }
        result = _fold(Binary('or', result, conjunction));
        // The ordinary PDP collects obligations from all applicable sources.
        // Row-dependent obligations are conservatively required for the whole
        // query, never dropped by aggregation.
        for (final policy in source.obligations) {
          final rowDependent = policy.condition.paths.any(
            (path) =>
                path.startsWith('resource.') &&
                !const {'resource.type', 'resource.org_id'}.contains(path),
          );
          final outcome = policy.condition.compile()(
            attributeBag(principal, target, context),
          );
          if (rowDependent || outcome.value || outcome.warnings.isNotEmpty) {
            obligations.add(Obligation.fromKind(policy.obligation!));
          }
        }
      }
      return result;
    }

    var residual = sources(subject, snapshot.sources[action] ?? const []);
    for (final edge in snapshot.delegations) {
      if (edge.revoked ||
          pdp.now >= edge.expiresAt ||
          edge.action != null && edge.action != action) {
        continue;
      }
      final parent = snapshot.parents[edge.from];
      if (parent == null) continue;
      final parentResidual = sources(
        parent.subject,
        (parent.sources[action] ?? const [])
            .where(
              (s) => edge.roleId == null || s.source.roleId == edge.roleId,
            )
            .toList(),
      );
      final childSources = compileSources(subject, ability, [
        SourceEntry(edge.id, edge.roleId ?? '', [], kind: 'delegation'),
      ], pdp._policies.values);
      var delegated = _fold(
        Binary('and', parentResidual, sources(subject, childSources)),
      );
      if (edge.resourceId != null) {
        delegated = _fold(
          Binary(
            'and',
            delegated,
            Binary('eq', const Attr('resource.id'), Lit(edge.resourceId)),
          ),
        );
      }
      residual = _fold(Binary('or', residual, delegated));
    }
    // Bind resource.type/org constants, but never fabricate row attributes.
    residual = _bind(residual, bag);
    if (residual is Lit && residual.value != true) {
      return deny('deny.condition');
    }
    scopes.add(
      QueryScope(
        action,
        target,
        residual.toJson(),
        orgWide: residual is Lit && residual.value == true,
      ),
    );
  }
  final permit = QueryPermit(
    subject,
    context,
    scopes,
    decision(Effect.allow, 'allow'),
  );
  pdp._queryLeases[permit] = snapshot;
  return permit;
}

AxfExpr _bind(AxfExpr expr, AttrBag bag) => _fold(switch (expr) {
  Attr(:final path)
      when path.startsWith('resource.') &&
          !const {'resource.type', 'resource.org_id'}.contains(path) =>
    expr,
  Attr(:final path) => Lit(bag.values[path]),
  Lit() => expr,
  Binary(:final op, :final left, :final right) => Binary(
    op,
    _bind(left, bag),
    _bind(right, bag),
  ),
  Not(:final child) => Not(_bind(child, bag)),
  Ternary(:final condition, :final yes, :final no) => Ternary(
    _bind(condition, bag),
    _bind(yes, bag),
    _bind(no, bag),
  ),
});

AxfExpr _fold(AxfExpr e) {
  if (e.paths.isEmpty) return Lit(e.eval(AttrBag({})));
  if (e is Binary && e.op == 'and') {
    if (e.left is Lit && (e.left as Lit).value == false ||
        e.right is Lit && (e.right as Lit).value == false) {
      return const Lit(false);
    }
    if (e.left is Lit && (e.left as Lit).value == true) return e.right;
    if (e.right is Lit && (e.right as Lit).value == true) return e.left;
  }
  if (e is Binary && e.op == 'or') {
    if (e.left is Lit && (e.left as Lit).value == true ||
        e.right is Lit && (e.right as Lit).value == true) {
      return const Lit(true);
    }
    if (e.left is Lit && (e.left as Lit).value == false) return e.right;
    if (e.right is Lit && (e.right as Lit).value == false) return e.left;
  }
  return e;
}
