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
  _TenantRepository(this.access, this.tableName);
  final OrgDataAccess access;
  final String tableName;
  StorageDatabase get db => access.database._db;
  _SchemaTable get table => db._table(tableName);
  Expression<bool> _org(_SchemaTable t) =>
      t.columnsByName['org_id']!.equals(access.orgId.value.toString());
  T _decode(Map<String, Object?> row);
  Future<Result<T?>> get(Ulid id) => _guard(
    () => access.transaction(() async {
      final query = db.select(table)
        ..where((t) => _org(t) & t.columnsByName['id']!.equals(id.toString()));
      final row = await query.getSingleOrNull();
      return row == null ? null : _decode(row);
    }),
  );
  Future<Result<List<T>>> list(Pagination pagination) => _guard(
    () => access.transaction(() async {
      final query = db.select(table)
        ..where(_org)
        ..orderBy([(t) => OrderingTerm(expression: t.columnsByName['id']!)])
        ..limit(pagination.limit, offset: pagination.offset);
      return (await query.get()).map(_decode).toList(growable: false);
    }),
  );
}

/// Bound party repository. Every query includes org_id even under PostgreSQL
/// RLS.
final class PartyRepository extends _TenantRepository<PartyRecord> {
  PartyRepository._(OrgDataAccess access) : super(access, 'party_party');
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
      () => access.transaction(() async {
        final values = <String, Object?>{
          'id': id.toString(),
          'org_id': access.orgId.value.toString(),
          'created_at': createdAtEpoch,
          'kind': kind,
          'name': name,
          'name_sort_key': name.trim().toLowerCase().replaceAll('ё', 'е'),
          'ext': CanonicalJson.canonicalize(extension),
          'is_active': true,
        };
        await db._dialectAdapter.insert(table, values);
        return _decode(values);
      }),
    );
  }
}

/// Draft document repository. Posting remains the downstream command write
/// path.
final class DocumentRepository extends _TenantRepository<DocumentRecord> {
  DocumentRepository._(OrgDataAccess access) : super(access, 'doc_document');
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
      () => access.transaction(() async {
        if (partyId != null) {
          final party = await access.parties.get(partyId);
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
          'org_id': access.orgId.value.toString(),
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
        await db._dialectAdapter.insert(table, values);
        return Result<DocumentRecord>.ok(_decode(values));
      }),
    );
    return switch (result) {
      Ok(:final value) => value,
      Err(:final failure) => Result.failure(failure),
    };
  }
}
