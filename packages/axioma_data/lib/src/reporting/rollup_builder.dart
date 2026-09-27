part of '../db/axioma_database.dart';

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
    this._database,
    this._query,
    this._request,
    this._actor,
    this._source,
  );
  final AxiomaDatabase _database;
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
    final snapshot = await _database.transaction(() async {
      await _ReportingDialect(_database._db).snapshot();
      final org = OrgId(Ulid.parse(_actor.subject.orgId));
      await _database._db._dialectAdapter.bindOrg(org);
      final key = _rollupKey(_request, _actor);
      _query._rollupSources[key] = _source;
      final projection = _database.projection(
        orgId: org,
        key: 'reporting:$key',
        version: 1,
        source: _source,
        initial: () => 0,
        reduce: (state, event) => (state! as int) + 1,
        clock: _query.clock,
        ids: _query.ids,
      );
      final state = force
          ? await projection.rebuild()
          : await projection.ensureReady();
      final plan = _prepare(
        await _query.registry._load(),
        _request,
        _actor,
        _query.authz,
        _query.limits,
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
      final table = _database._db._table('rpt_rollup');
      final existing =
          await (_database._db.select(table)..where(
                (t) =>
                    t.columnsByName['org_id']!.equals(_actor.subject.orgId) &
                    t.columnsByName['dims_hash']!.equals(key),
              ))
              .getSingleOrNull();
      final value = outcome.toJson();

      final now = _query.clock.nowUtc().microsecondsSinceEpoch;
      final row = <String, Object?>{
        'id': existing?['id'] ?? _query.ids.next().toString(),
        'org_id': _actor.subject.orgId,
        'metric_key': _request.metrics.join(','),
        'dims_hash': key,
        'grain': 'request',
        'period': CanonicalJson.canonicalize([_request.from, _request.to]),
        'value_minor': null,
        'currency': null,
        'watermark': state.watermark,
        'built_at': now,
        'payload': CanonicalJson.canonicalize(value),
        'versions': _rollupBinding(plan),
      };
      if (existing == null) {
        await _database._db._dialectAdapter.insert(table, row);
      } else {
        await (_database._db.update(table)..where(
              (t) =>
                  t.columnsByName['id']!.equals(existing['id']!) &
                  t.columnsByName['org_id']!.equals(_actor.subject.orgId),
            ))
            .write(_database._db._dialectAdapter._row(table, row));
      }
      if (!_query.authz.isQueryCurrent(plan.permit) ||
          plan.maskPermits.any((p) => !_query.authz.isQueryCurrent(p))) {
        throw const _ReportDenied('deny.stale_policy');
      }
      return RollupSnapshot._(state.watermark, outcome);
    });
    if (issued == null ||
        !_query.authz.isQueryCurrent(issued!) ||
        columnPermits.any((p) => !_query.authz.isQueryCurrent(p))) {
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
