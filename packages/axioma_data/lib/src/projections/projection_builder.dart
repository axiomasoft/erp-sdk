part of '../db/axioma_database.dart';

/// Immutable event read from the owning organization's append-only journal.
final class ProjectionEvent {
  /// Freezes JSON payloads so an asynchronous build cannot observe mutation.
  ProjectionEvent(this.sequence, Object? payload)
    : _json = CanonicalJson.canonicalize(payload);

  /// Positive monotonically ordered journal position.
  final int sequence;
  final String _json;

  /// Fresh JSON value for a pure reducer.
  Object? get payload => jsonDecode(_json);
}

/// Read-only journal boundary. Implementations must honor the supplied org
/// scope.
abstract interface class ProjectionSource {
  /// Largest committed position in this organization, zero for an empty
  /// journal.
  Future<int> head(OrgId orgId);

  /// Ascending events in (after, through], from the same journal snapshot.
  Future<List<ProjectionEvent>> read(
    OrgId orgId, {
    required int after,
    required int through,
  });
}

/// Persisted disposable state and watermark read atomically.
final class ProjectionSnapshot {
  ProjectionSnapshot._(this.watermark, this.version, this._json);

  /// Journal position through which the state is complete.
  final int watermark;

  /// Reducer version used to construct the state.
  final int version;
  final String _json;

  /// Fresh JSON value; mutating it cannot change persisted state.
  Object? get state => jsonDecode(_json);
}

/// Rebuildable tenant projection. Reducers receive only values, never database
/// APIs.
final class ProjectionBuilder {
  ProjectionBuilder._(
    this.database,
    this.orgId,
    this.key,
    this.version,
    this.source,
    this.initial,
    this.reduce,
    this.clock,
    this.ids,
  ) {
    if (key.isEmpty || version < 1) {
      throw ArgumentError('Invalid projection declaration');
    }
  }

  /// Composed storage owning the disposable state.
  final AxiomaDatabase database;

  /// Fixed organization for journal and projection state.
  final OrgId orgId;

  /// Stable projection key within the organization.
  final String key;

  /// Changing this version forces a full rebuild at startup.
  final int version;

  /// Read-only source of truth.
  final ProjectionSource source;

  /// Empty state factory used on every full rebuild.
  final Object? Function() initial;

  /// Pure deterministic state reducer.
  final Object? Function(Object? state, Object? event) reduce;

  /// UTC clock for state updates.
  final Clock clock;

  /// Source of projection record identities.
  final UlidGenerator ids;
  Future<T> _transaction<T>(Future<T> Function() body) =>
      database.transaction(() async {
        await database._db._dialectAdapter.bindOrg(orgId);
        await database._db._dialectAdapter.lockPlugin(
          'projection:${orgId.value}:$key',
        );
        return body();
      });
  Future<Map<String, Object?>?> _row() async {
    final db = database._db;
    return (db.select(db._table('sys_projection_state'))..where(
          (t) =>
              t.columnsByName['org_id']!.equals(orgId.value.toString()) &
              t.columnsByName['projection_key']!.equals(key),
        ))
        .getSingleOrNull();
  }

  /// Called by projectionsReady: verifies watermark/version and catches up.
  Future<ProjectionSnapshot> ensureReady() => _build(force: false);

  /// Discards old state and reduces the complete journal from an empty state.
  Future<ProjectionSnapshot> rebuild() => _build(force: true);

  /// Marks stored state unusable until startup/catch-up rebuilds it.
  Future<void> invalidate() => _transaction(() async {
    final db = database._db;
    final prior = await _row();
    if (prior == null) return;
    await (db.update(db._table('sys_projection_state'))..where(
          (t) =>
              t.columnsByName['org_id']!.equals(orgId.value.toString()) &
              t.columnsByName['projection_key']!.equals(key),
        ))
        .write(
          db._dialectAdapter._row(db._table('sys_projection_state'), {
            'valid': false,
          }),
        );
  });
  Future<ProjectionSnapshot> _build({
    required bool force,
  }) => _transaction(() async {
    final db = database._db;
    final prior = await _row();
    final head = await source.head(orgId);
    if (head < 0 || head > 0x7fffffffffffffff) {
      throw StateError('Invalid journal head');
    }
    final reset =
        force ||
        prior == null ||
        prior['valid'] != true ||
        prior['version'] != version;
    final after = reset ? 0 : prior['watermark']! as int;
    if (after > head) {
      throw StateError('Projection watermark exceeds journal head');
    }
    var state = reset ? initial() : jsonDecode(prior['state']! as String);
    // Round trip detaches state from caller-owned data and rejects non-JSON
    // values.
    state = jsonDecode(CanonicalJson.canonicalize(state));
    final events = List<ProjectionEvent>.of(
      await source.read(orgId, after: after, through: head),
    );
    var previous = after;
    for (final event in events) {
      if (event.sequence <= previous || event.sequence > head) {
        throw StateError('Unordered/out-of-range projection event');
      }
      state = reduce(state, event.payload);
      previous = event.sequence;
    }
    if (previous != head) {
      throw StateError('Journal read did not reach the captured head');
    }
    final payload = CanonicalJson.canonicalize(state);
    final now = clock.nowUtc().microsecondsSinceEpoch;
    final values = <String, Object?>{
      'id': prior?['id'] ?? ids.next().toString(),
      'created_at': prior?['created_at'] ?? now,
      'org_id': orgId.value.toString(),
      'projection_key': key,
      'version': version,
      'state': payload,
      'watermark': head,
      'valid': true,
      'updated_at': now,
    };
    final table = db._table('sys_projection_state');
    if (prior == null) {
      await db._dialectAdapter.insert(table, values);
    } else {
      await (db.update(table)..where(
            (t) =>
                t.columnsByName['id']!.equals(prior['id']!) &
                t.columnsByName['org_id']!.equals(orgId.value.toString()),
          ))
          .write(db._dialectAdapter._row(table, values));
    }
    return ProjectionSnapshot._(head, version, payload);
  });
}
