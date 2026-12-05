part of '../db/axioma_database.dart';

final _regcontentSnapshotKey = Object();

/// Global host capability. It never appears on an authenticated tenant facet.
final class RegcontentStorage {
  RegcontentStorage._(this.database);

  /// Owning database; global content is kept outside tenant-user facets.
  final AxiomaDatabase database;
  StorageDatabase get _db => database._db;
  static const _mutable = {'regc_tuf_state', 'regc_channel_subscription'};
  static const _immutable = {
    'regc_package',
    'regc_coa_template',
    'regc_apply_log',
    'ref_currency',
    'ref_industry_scheme',
    'ref_party_status_kind',
    'party_identifier_scheme',
  };

  /// Accepted evidence for one trust repository. Every historical accepted
  /// receipt remains authoritative even when the operational cache is stale.
  /// Filtering happens inside storage; no history is truncated or deleted.
  Future<
    ({List<Map<String, Object?>> states, List<Map<String, Object?>> accepted})
  >
  trustEvidence(
    String jurisdiction,
    String channel,
  ) => _db.transaction(() async {
    final state = _db._table('regc_tuf_state');
    final query = _db.select(state)
      ..where(
        (t) =>
            t.columnsByName['jurisdiction']!.equals(jurisdiction) &
            t.columnsByName['channel']!.equals(channel),
      );
    final states = await query.get();
    final postgres = _db.executor.dialect == SqlDialect.postgres;
    String field(String key) => postgres
        ? "(accepted_metadata::jsonb ->> '$key')"
        : "json_extract(accepted_metadata, '\$.$key')";
    final rows = await _db
        .customSelect(
          "SELECT * FROM regc_apply_log WHERE status = 'applied' AND "
          '${field('jurisdiction')} = ${postgres ? r'$1' : '?'} AND '
          '${field('channel')} = ${postgres ? r'$2' : '?'}',
          variables: [
            Variable<String>(jurisdiction),
            Variable<String>(channel),
          ],
        )
        .get();
    return (
      states: states.map(Map<String, Object?>.unmodifiable).toList(),
      accepted: rows
          .map((r) => Map<String, Object?>.unmodifiable(r.data))
          .toList(),
    );
  });

  /// One immutable package identity; does not materialize the global catalog.
  Future<Map<String, Object?>?> packageById(String id) async {
    final table = _db._table('regc_package');
    return (_db.select(
      table,
    )..where((t) => t.columnsByName['id']!.equals(id))).getSingleOrNull();
  }

  /// Accepted receipts for the requested package identities only.
  Future<List<Map<String, Object?>>> appliedPackages(
    Iterable<String> packageIds,
  ) async {
    final ids = packageIds.toSet();
    if (ids.isEmpty) return const [];
    final table = _db._table('regc_apply_log');
    return (_db.select(table)..where(
          (t) =>
              t.columnsByName['status']!.equals('applied') &
              t.columnsByName['package_id']!.isIn(ids),
        ))
        .get();
  }

  /// Latest accepted instant using the immutable package's original lane.
  /// This also preserves advisory freshness for legacy receipts without the
  /// newer accepted_metadata field populated.
  Future<int?> latestAppliedAt(String jurisdiction, String channel) async {
    final postgres = _db.executor.dialect == SqlDialect.postgres;
    String field(String key) => postgres
        ? "(p.signature_meta::jsonb ->> '$key')"
        : "json_extract(p.signature_meta, '\$.$key')";
    final row = await _db
        .customSelect(
          'SELECT MAX(l.applied_at) AS latest FROM regc_apply_log l '
          'JOIN regc_package p ON p.id=l.package_id '
          "WHERE l.status='applied' AND "
          '${field('jurisdiction')} = ${postgres ? r'$1' : '?'} AND '
          '${field('channel')} = ${postgres ? r'$2' : '?'}',
          variables: [
            Variable<String>(jurisdiction),
            Variable<String>(channel),
          ],
        )
        .getSingle();
    return row.data['latest'] as int?;
  }

  /// Serializes imports for this repository, including separate PG connections.
  Future<T> transaction<T>(
    String jurisdiction,
    String channel,
    Future<T> Function() body,
  ) => _db.transaction(() async {
    if (_db.executor.dialect == SqlDialect.postgres) {
      await _db
          .customSelect(
            r'SELECT pg_advisory_xact_lock($1::int4, $2::int4)',
            variables: [
              Variable<int>(fnv1a32('regcontent')),
              Variable<int>(fnv1a32('$jurisdiction\x1f$channel')),
            ],
          )
          .get();
    } else {
      // Obtain the SQLite writer before reading floors (no read->write race).
      await _db.customStatement(
        'UPDATE regc_tuf_state SET version=version WHERE 0=1',
      );
    }
    return runZoned(body, zoneValues: {_regcontentSnapshotKey: database});
  });

  /// Runs [body] inside a named SQL `SAVEPOINT` within the active transaction.
  ///
  /// On any thrown error, issues `ROLLBACK TO SAVEPOINT <name>` and
  /// `RELEASE SAVEPOINT <name>` before rethrowing, preserving earlier
  /// transaction state without downtime.
  Future<T> withSavepoint<T>(String name, Future<T> Function() body) async {
    const DdlPolicy().identifier(name);
    final sp = _db._dialectAdapter.quote(name);
    await _db.customStatement('SAVEPOINT $sp');
    try {
      final result = await body();
      await _db.customStatement('RELEASE SAVEPOINT $sp');
      return result;
    } on Object {
      await _db.customStatement('ROLLBACK TO SAVEPOINT $sp');
      await _db.customStatement('RELEASE SAVEPOINT $sp');
      rethrow;
    }
  }

  /// Reads the finite registry/content catalog with optional tenant binding.
  Future<List<Map<String, Object?>>> rows(String name, {OrgId? orgId}) async {
    if (!_mutable.contains(name) && !_immutable.contains(name)) {
      throw ArgumentError('Not a regulatory storage table');
    }
    final table = _db._table(name);
    if (table.definition.tenant != (orgId != null)) {
      throw ArgumentError('Tenant storage requires an explicit organization');
    }
    return _db.transaction(() async {
      if (orgId != null) await _db._dialectAdapter.bindOrg(orgId);
      final query = _db.select(table);
      if (orgId != null) {
        query.where(
          (t) => t.columnsByName['org_id']!.equals(orgId.value.toString()),
        );
      }
      return (await query.get())
          .map(Map<String, Object?>.unmodifiable)
          .toList();
    });
  }

  /// Inserts immutable dictionaries or appends registry evidence; no SQL port.
  Future<void> append(String name, Map<String, Object?> values) async {
    if (!_immutable.contains(name)) throw ArgumentError('Not appendable');
    final table = _db._table(name);
    if (table.definition.temporalKey.isNotEmpty || table.definition.tenant) {
      throw StateError('Temporal/tenant content needs its owning repository');
    }
    await _db._dialectAdapter.insert(table, _encode(values));
  }

  /// Updates only operational metadata. Accepted floors are rechecked by
  /// client.
  Future<void> put(
    String name,
    Map<String, Object?> values, {
    OrgId? orgId,
  }) async {
    if (!_mutable.contains(name)) throw ArgumentError('Not mutable metadata');
    final table = _db._table(name);
    if (table.definition.tenant != (orgId != null) ||
        (orgId != null && values['org_id'] != orgId.value.toString())) {
      throw ArgumentError('Foreign subscription');
    }
    if (name == 'regc_channel_subscription' &&
        values['scope_key'] != (values['region_scope'] ?? '*')) {
      throw ArgumentError('Noncanonical subscription scope');
    }
    await _db.transaction(() async {
      if (orgId != null) await _db._dialectAdapter.bindOrg(orgId);
      final id = values['id']! as String;
      var predicate = table.columnsByName['id']!.equals(id);
      if (orgId != null) {
        predicate &= table.columnsByName['org_id']!.equals(
          orgId.value.toString(),
        );
      }
      final found = await (_db.select(table)..where((_) => predicate)).get();
      if (found.isEmpty) {
        await _db._dialectAdapter.insert(table, _encode(values));
      } else {
        await (_db.update(table)..where((_) => predicate)).write(
          _db._dialectAdapter._row(table, _encode(values)),
        );
      }
    });
  }

  static Map<String, Object?> _encode(Map<String, Object?> row) => {
    for (final e in row.entries)
      e.key: e.value is Map || e.value is List
          ? CanonicalJson.canonicalize(e.value)
          : e.value,
  };

  static Future<void> _protect(StorageDatabase db) async {
    for (final name in ['regc_package', 'regc_apply_log']) {
      if (!db._catalog.containsKey(name)) continue;
      for (final op in ['UPDATE', 'DELETE']) {
        if (db.executor.dialect == SqlDialect.sqlite) {
          await db.customStatement(
            'CREATE TRIGGER IF NOT EXISTS ${name}_${op.toLowerCase()}_guard '
            'BEFORE $op ON "$name" BEGIN SELECT RAISE(ABORT, '
            "'Regulatory evidence is append-only'); END",
          );
        } else {
          await db.customStatement(
            'CREATE OR REPLACE FUNCTION axioma_regc_immutable() '
            "RETURNS trigger LANGUAGE plpgsql AS 'BEGIN RAISE "
            "EXCEPTION ''Regulatory evidence is append-only''; END'",
          );
          await db.customStatement(
            'DROP TRIGGER IF EXISTS '
            '${name}_${op.toLowerCase()}_guard ON "$name"',
          );
          await db.customStatement(
            'CREATE TRIGGER ${name}_${op.toLowerCase()}_guard '
            'BEFORE $op ON "$name" FOR EACH ROW EXECUTE FUNCTION '
            'axioma_regc_immutable()',
          );
        }
      }
    }
  }
}
