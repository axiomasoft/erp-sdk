part of 'reporting.dart';

/// Detached disposable materialization, produced through SemanticQuery.
final class RollupSnapshot {
  RollupSnapshot._(this.watermark, this.result);

  /// Journal position captured atomically with this materialization.
  final int watermark;

  /// Same semantic result shape as a direct _query.
  final SemanticResult result;
}

/// Host-owned builder for a fixed _request over an append-only journal _source.
/// Source reads must participate in this _database's transaction snapshot, as
/// required by ProjectionSource. No consumer receives the _source or executor.
final class RollupBuilder {
  RollupBuilder._(
    this._store,
    this._query,
    this._request,
    this._actor,
    this._source,
  );
  final ReportingPersistence _store;
  final _SemanticQuery _query;
  final SemanticRequest _request;
  final ActorContext _actor;
  final ProjectionSource _source;

  /// Catches the existing projection up and materializes a governed aggregate.
  /// Recomputing from facts keeps arbitrary derived/window metrics exact.
  Future<RollupSnapshot> ensureReady() => _build(false);

  /// Discards projection state and reconstructs from the authoritative journal.
  Future<RollupSnapshot> rebuild() => _build(true);
  Future<RollupSnapshot> _build(bool force) async {
    QueryPermit? issued;
    var columnPermits = <QueryPermit>[];
    final snapshot = await _store.transaction(() async {
      await _store.snapshot();
      final org = OrgId(Ulid.parse(_actor.subject.orgId));
      await _store.bind(org);
      final key = _rollupKey(_request, _actor);
      _query._rollupSources[key] = _source;
      final watermark = await _store.projectionWatermark(
        org: org,
        key: 'reporting:$key',
        source: _source,
        clock: _query._clock,
        ids: _query._ids,
        rebuild: force,
      );
      final plan = _prepare(
        await _query._registry._load(),
        _request,
        _actor,
        _query._authz,
        _query._limits,
        _store,
      );
      issued = plan.permit;
      columnPermits = plan.maskPermits;
      final outcome = await _query._run(
        _request,
        _actor,
        snapshot: false,
        useRollup: false,
      );
      if (outcome is! SemanticResult) {
        throw _ReportDenied((outcome as SemanticReject).reason);
      }
      final existing = await _store.rollup(org, key);
      final value = outcome.toJson();

      final now = _query._clock.nowUtc().microsecondsSinceEpoch;
      final row = <String, Object?>{
        'id': existing?['id'] ?? _query._ids.next().toString(),
        'org_id': _actor.subject.orgId,
        'metric_key': _request.metrics.join(','),
        'dims_hash': key,
        'grain': 'request',
        'period': CanonicalJson.canonicalize([_request.from, _request.to]),
        'value_minor': null,
        'currency': null,
        'watermark': watermark,
        'built_at': now,
        'payload': CanonicalJson.canonicalize(value),
        'versions': _rollupBinding(plan),
      };
      await _store.saveRollup(org, row, exists: existing != null);
      if (!_query._authz.isQueryCurrent(plan.permit) ||
          plan.maskPermits.any((p) => !_query._authz.isQueryCurrent(p))) {
        throw const _ReportDenied('deny.stale_policy');
      }
      return RollupSnapshot._(watermark, outcome);
    });
    if (issued == null ||
        !_query._authz.isQueryCurrent(issued!) ||
        columnPermits.any((p) => !_query._authz.isQueryCurrent(p))) {
      throw const _ReportDenied('deny.stale_policy');
    }
    return snapshot;
  }
}

String _rollupKey(SemanticRequest request, ActorContext actor) => sha256Hex(
  CanonicalJson.canonicalBytes({
    'request': request.toJson(),
    'subject': actor.subject.id,
    'org': actor.subject.orgId,
    'context': {
      'channel': actor.context.channel,
      'actor': actor.context.actorKind,
      'tier': actor.context.aiTier,
      'attrs': actor.context.attrs,
    },
  }),
);
String _rollupBinding(_QueryPlan plan) => CanonicalJson.canonicalize({
  'metrics': plan.versions,
  'models': plan.models.keys.toList(),
  'dimensions': {for (final e in plan.dimensions.entries) e.key: e.value['id']},
  'policy': plan.permit.decision.trace.hash(),
  'mask': plan.maskPermits.map((p) => p.decision.trace.hash()).toList(),
  'masked': plan.masked.toList()..sort(),
});
