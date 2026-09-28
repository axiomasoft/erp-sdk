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
