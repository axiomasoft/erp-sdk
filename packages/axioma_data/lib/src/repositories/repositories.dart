part of '../db/axioma_database.dart';

/// Typed tenant party; extension JSON is canonicalized by the shared utility.
final class PartyRecord {
  /// Creates a party read model with an immutable extension map.
  PartyRecord({
    required this.id,
    required this.orgId,
    required this.kind,
    required this.name,
    required Map<String, Object?> extension,
    required this.isActive,
  }) : extension = Map.unmodifiable(extension);

  /// Stable ULID identity of this record.
  final Ulid id;

  /// Organization permanently owning this record or data facet.
  final OrgId orgId;

  /// Domain discriminator stored as text.
  final String kind;

  /// SQL identifier, or the user-facing display name on a record.
  final String name;

  /// Decoded canonical extension JSON.
  final Map<String, Object?> extension;

  /// Whether this party can be selected for new work.
  final bool isActive;
}

/// Minimal document read model; timestamps remain integer UTC epoch units.
final class DocumentRecord {
  /// Creates an immutable document read model.
  const DocumentRecord({
    required this.id,
    required this.orgId,
    required this.partyId,
    required this.number,
    required this.date,
    required this.currency,
    required this.totalMinor,
    required this.totalTaxMinor,
    required this.status,
  });

  /// Stable ULID identity of this record.
  final Ulid id;

  /// Organization permanently owning this record or data facet.
  final OrgId orgId;

  /// Party in the same organization, when supplied.
  final Ulid? partyId;

  /// Human-readable document number.
  final String number;

  /// Business date independent of local time zones.
  final BusinessDate date;

  /// Three-letter currency code.
  final String currency;

  /// Document amount in integer minor units.
  final int totalMinor;

  /// Tax amount in integer minor units.
  final int totalTaxMinor;

  /// Stored document lifecycle state.
  final String status;
}

abstract base class _TenantRepository<T> {
  _TenantRepository(this._access, this._tableName);
  final _TenantDataAccess _access;
  final String _tableName;
  StorageDatabase get _db => _access._database._db;
  _SchemaTable get _table => _db._table(_tableName);
  Expression<bool> _org(_SchemaTable t) =>
      t.columnsByName['org_id']!.equals(_access.orgId.value.toString());
  T _decode(Map<String, Object?> row);
  Future<Result<T?>> get(Ulid id) => _guard(
    () async {
      final result = await _access.transaction(() async {
        final query = _db.select(
          _table,
        )..where((t) => _org(t) & t.columnsByName['id']!.equals(id.toString()));
        final row = await query.getSingleOrNull();
        if (row != null) {
          await _access._authorize(_tableName, row, audit: false);
        }
        return row;
      });
      if (result != null) {
        await _access._authorize(_tableName, result, audit: true);
      }
      return result == null ? null : _decode(result);
    },
  );
  Future<Result<List<T>>> list(Pagination pagination) => _guard(
    () async {
      final rows = await _access.transaction(() async {
        final query = _db.select(_table)
          ..where(_org)
          ..orderBy([(t) => OrderingTerm(expression: t.columnsByName['id']!)])
          ..limit(pagination.limit, offset: pagination.offset);
        final rows = await query.get();
        for (final row in rows) {
          await _access._authorize(_tableName, row, audit: false);
        }
        return rows;
      });
      for (final row in rows) {
        await _access._authorize(_tableName, row, audit: true);
      }
      return rows.map(_decode).toList(growable: false);
    },
  );
}

/// Bound party repository. Every query includes org_id even under PostgreSQL
/// RLS.
final class PartyRepository extends _TenantRepository<PartyRecord> {
  PartyRepository._(_TenantDataAccess access) : super(access, 'party_party');
  @override
  PartyRecord _decode(Map<String, Object?> row) => PartyRecord(
    id: Ulid.parse(row['id']! as String),
    orgId: OrgId(Ulid.parse(row['org_id']! as String)),
    kind: row['kind']! as String,
    name: row['name']! as String,
    extension: jsonDecode(row['ext']! as String)! as Map<String, Object?>,
    isActive: row['is_active']! as bool,
  );

  /// Inserts a party in this repository’s organization.
  Future<Result<PartyRecord>> create({
    required Ulid id,
    required String kind,
    required String name,
    required int createdAtEpoch,
    Map<String, Object?> extension = const {},
  }) async {
    if (name.trim().isEmpty || kind.trim().isEmpty) {
      return Result.failure(
        ValidationFailure(message: 'Party name and kind are required'),
      );
    }
    return _guard(
      () => _access.transaction(() async {
        _access._requireHostWrite('party.party.create');
        final values = <String, Object?>{
          'id': id.toString(),
          'org_id': _access.orgId.value.toString(),
          'created_at': createdAtEpoch,
          'kind': kind,
          'name': name,
          'name_sort_key': name.trim().toLowerCase().replaceAll('ё', 'е'),
          'ext': CanonicalJson.canonicalize(extension),
          'is_active': true,
        };
        await _db._dialectAdapter.insert(_table, values);
        return _decode(values);
      }),
    );
  }
}

/// Draft document repository. Posting remains the downstream command write
/// path.
final class DocumentRepository extends _TenantRepository<DocumentRecord> {
  DocumentRepository._(_TenantDataAccess access)
    : super(access, 'doc_document');
  @override
  DocumentRecord _decode(Map<String, Object?> row) => DocumentRecord(
    id: Ulid.parse(row['id']! as String),
    orgId: OrgId(Ulid.parse(row['org_id']! as String)),
    partyId: row['party_id'] == null
        ? null
        : Ulid.parse(row['party_id']! as String),
    number: row['number']! as String,
    date: BusinessDate.ofUtc(
      DateTime.fromMillisecondsSinceEpoch(row['doc_date']! as int, isUtc: true),
    ),
    currency: row['currency']! as String,
    totalMinor: row['total_minor']! as int,
    totalTaxMinor: row['total_tax_minor']! as int,
    status: row['status']! as String,
  );

  /// Creates a draft after checking that its party belongs to this
  /// organization.
  Future<Result<DocumentRecord>> createDraft({
    required Ulid id,
    required String number,
    required BusinessDate date,
    required String currency,
    required int totalMinor,
    required int totalTaxMinor,
    required int createdAtEpoch,
    Ulid? partyId,
  }) async {
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency) || number.trim().isEmpty) {
      return Result.failure(
        ValidationFailure(message: 'Invalid document fields'),
      );
    }
    final result = await _guard(
      () => _access.transaction(() async {
        _access._requireHostWrite('doc.document.create');
        if (partyId != null) {
          final party = await _access.parties.get(partyId);
          if (party is Err<PartyRecord?>) {
            return Result<DocumentRecord>.failure(party.failure);
          }
          if (party.valueOrNull == null) {
            return Result<DocumentRecord>.failure(
              PermissionFailure(
                message: 'Party is outside the organization',
                action: 'doc.create',
              ),
            );
          }
        }

        final values = <String, Object?>{
          'id': id.toString(),
          'org_id': _access.orgId.value.toString(),
          'created_at': createdAtEpoch,
          'doc_type': 'draft',
          'number': number,
          'doc_date': DateTime.utc(
            date.year,
            date.month,
            date.day,
          ).millisecondsSinceEpoch,
          'party_id': partyId?.toString(),
          'status': 'draft',
          'currency': currency,
          'total_minor': totalMinor,
          'total_tax_minor': totalTaxMinor,
          'tax_calculation_id': null,
          'origin': 'user',
          'ext': '{}',
          'posted_at': null,
          'posted_by': null,
        };
        await _db._dialectAdapter.insert(_table, values);
        return Result<DocumentRecord>.ok(_decode(values));
      }),
    );
    return switch (result) {
      Ok(:final value) => value,
      Err(:final failure) => Result.failure(failure),
    };
  }
}

/// Host-owned, org-scoped persistence for the authz module's declared tables.
/// Module code receives repositories, never this bootstrap/control-plane port.
extension AuthzStorageAccess on AxiomaDatabase {
  /// Opens the authz namespace for a trusted control-plane service.
  AuthzStorage authzStorage(OrgId orgId) => AuthzStorage._(this, orgId);
}

/// Typed-table access confined to authz; all SQL remains private to data.
final class AuthzStorage {
  AuthzStorage._(this._database, this.orgId);
  final AxiomaDatabase _database;

  /// Permanent tenant scope.
  final OrgId orgId;
  StorageDatabase get _db => _database._db;
  _SchemaTable _table(String name) {
    if (!name.startsWith('authz_')) throw ArgumentError.value(name, 'table');
    return _db._table(name);
  }

  /// Serializes one org's control-plane mutation and its version bumps.
  Future<T> transaction<T>(Future<T> Function() body) {
    // Drift has no public transaction-status accessor; reject publication
    // from nested transactions until an upstream public equivalent exists.
    // ignore: invalid_use_of_internal_member
    if (!identical(_db.resolvedEngine, _db)) {
      throw StateError('Authz requires a committed transaction boundary');
    }
    return _db.transaction(() async {
      await _db._dialectAdapter.bindOrg(orgId);
      if (_db.executor.dialect == SqlDialect.postgres) {
        await _db
            .customSelect(
              r'SELECT pg_advisory_xact_lock(17495::int4, $1::int4)',
              variables: [Variable<int>(fnv1a32(orgId.value.toString()))],
            )
            .get();
      }
      return body();
    });
  }

  Expression<bool> _scope(_SchemaTable t, {bool includeGlobal = true}) {
    final column = t.columnsByName['org_id'];
    if (column == null) return const Constant(true);
    final own = column.equals(orgId.value.toString());
    return includeGlobal ? own | column.isNull() : own;
  }

  /// Loads a consistent org snapshot; global catalog/template rows are
  /// readable.
  Future<List<Map<String, Object?>>> rows(String name) async {
    final table = _table(name);
    final query = _db.select(table)..where(_scope);
    return query.get();
  }

  /// Advances the installation authz clock under a database lock.
  /// Call inside this port's transaction before loading authorization state.
  Future<int> advanceAnchor(int proposed, String newId) async {
    const key = 'authz.monotonic_anchor';
    await _db._dialectAdapter.lockPlugin(key);
    final table = _db._table('sys_setting');
    final previous = await (_db.select(
      table,
    )..where((t) => t.columnsByName['key']!.equals(key))).getSingleOrNull();
    final old = previous == null
        ? 0
        : jsonDecode(previous['value']! as String) as int;
    final anchor = proposed > old ? proposed : old;
    if (previous != null && old == anchor) return anchor;
    final values = <String, Object?>{
      'id': previous?['id'] ?? newId,
      'created_at': previous?['created_at'] ?? anchor,
      'key': key,
      'value': jsonEncode(anchor),
      'value_type': 'integer',
      'declaration_version': 1,
      'updated_at': anchor,
    };
    if (previous == null) {
      await _db._dialectAdapter.insert(table, values);
    } else {
      await (_db.update(table)
            ..where((t) => t.columnsByName['id']!.equals(previous['id']!)))
          .write(_db._dialectAdapter._row(table, values));
    }
    return anchor;
  }

  /// Removes only a role membership link; role and assignment history remain.
  Future<void> removeRoleAbility(String id) async {
    final table = _table('authz_role_ability');
    await (_db.delete(table)..where(
          (t) =>
              t.columnsByName['id']!.equals(id) &
              _scope(t, includeGlobal: false),
        ))
        .go();
  }

  /// Stores one full write trace in the existing append-only command audit.
  Future<void> recordWriteTrace({
    required String id,
    required int at,
    required String actor,
    required String actorKind,
    required String action,
    required String resourceType,
    required String resourceId,
    required String correlation,
    required Map<String, Object?> payload,
  }) async {
    final table = _db._table('sys_audit_record');
    await _db._dialectAdapter.insert(table, {
      'id': id,
      'created_at': at,
      'org_id': orgId.value.toString(),
      'actor_kind': actorKind,
      'actor_id': actor,
      'initiator_user_id': actorKind == 'ai' ? actor : null,
      'action': action,
      'object_type': resourceType,
      'object_id': resourceId,
      'old_json': null,
      'new_json': CanonicalJson.canonicalize(payload),
      'reason': null,
      'correlation_id': correlation,
    });
  }

  /// Reads a recorded trace strictly within this organization.
  Future<Map<String, Object?>?> writeTrace(String id) async {
    final table = _db._table('sys_audit_record');
    final row =
        await (_db.select(table)..where(
              (t) =>
                  t.columnsByName['id']!.equals(id) &
                  _scope(t, includeGlobal: false),
            ))
            .getSingleOrNull();
    if (row == null || row['new_json'] == null) return null;
    return jsonDecode(row['new_json']! as String) as Map<String, Object?>;
  }

  /// Inserts or updates one own-org record; global templates are seed-owned.
  Future<void> save(String name, Map<String, Object?> values) async {
    final table = _table(name);
    if (table.columnsByName.containsKey('org_id') &&
        values['org_id'] != orgId.value.toString()) {
      throw ArgumentError('Authz write outside organization');
    }
    final id = values['id'];
    if (id is! String || id.isEmpty) {
      throw ArgumentError('Missing authz identity');
    }
    if (!values.keys.every(table.columnsByName.containsKey)) {
      throw ArgumentError('Unknown authz field');
    }
    final query = _db.select(table)
      ..where((t) => t.columnsByName['id']!.equals(id));
    final old = await query.getSingleOrNull();
    if (old == null) {
      await _db._dialectAdapter.insert(table, values);
      return;
    }
    if (table.columnsByName.containsKey('org_id') &&
        old['org_id'] != orgId.value.toString()) {
      throw ArgumentError('Foreign authz identity');
    }
    if (name == 'authz_read_audit' || name == 'authz_role_review') {
      throw StateError('Append-only authz record');
    }
    if (name == 'authz_delegation') {
      for (final entry in values.entries) {
        if (!const {'revoked_at', 'revoked_by'}.contains(entry.key) &&
            entry.value != old[entry.key]) {
          throw StateError('Delegation changes require a new record');
        }
      }
      if (old['revoked_at'] != null) {
        throw StateError('Revocation is irreversible');
      }
    }
    final update = _db.update(table)
      ..where(
        (t) =>
            t.columnsByName['id']!.equals(id) & _scope(t, includeGlobal: false),
      );
    await update.write(_db._dialectAdapter._row(table, values));
  }
}
