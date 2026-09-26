part of '../db/axioma_database.dart';

/// Immutable, historically versioned extension declaration.
final class ExtFieldDefinition implements TemporalRow {
  /// Declares a namespaced field, optionally in one organization's user
  /// namespace.
  ExtFieldDefinition({
    required this.entity,
    required this.owner,
    required this.fieldKey,
    required this.type,
    required Map<String, String> labels,
    this.orgId,
    this.indexed = false,
    this.required = false,
    Iterable<String> enumValues = const [],
    this.validFrom = '1970-01-01',
    this.validTo,
    this.id = '',
    this.recordedAt = 0,
    this.createdAt = 0,
    this.supersededById,
    this.supersededAt,
  }) : labels = Map.unmodifiable(labels),
       enumValues = List.unmodifiable(enumValues) {
    ExtIndex(entity: entity, owner: owner, fieldKey: fieldKey, type: type);
    if ((orgId == null && owner == 'user') ||
        (orgId != null && owner != 'user') ||
        labels.isEmpty ||
        labels.values.any((v) => v.isEmpty) ||
        (type == ExtValueType.enumeration && this.enumValues.isEmpty) ||
        this.enumValues.toSet().length != this.enumValues.length) {
      throw ArgumentError('Invalid extension declaration');
    }
  }

  /// Entity table.
  final String entity;

  /// Plugin or user namespace.
  final String owner;

  /// Namespaced key.
  final String fieldKey;

  /// Portable scalar type.
  final ExtValueType type;

  /// Organization for user fields; null for global plugin fields.
  final OrgId? orgId;

  /// Whether a deployment-time index must be installed.
  final bool indexed;

  /// Whether values must contain this field.
  final bool required;

  /// Localized UI labels.
  final Map<String, String> labels;

  /// Permitted enumeration values.
  final List<String> enumValues;

  /// UTC microseconds when this declaration version was created.
  final int createdAt;
  @override
  final String id;
  @override
  final String validFrom;
  @override
  final String? validTo;
  @override
  final int recordedAt;
  @override
  final String? supersededById;
  @override
  final int? supersededAt;

  /// Rejects invalid scalar representations before storage.
  void validate(Object? value) {
    if (value == null && !required) return;
    final valid = switch (type) {
      ExtValueType.text => value is String,
      ExtValueType.int || ExtValueType.money =>
        value is int &&
            value >= -0x8000000000000000 &&
            value <= 0x7fffffffffffffff,
      ExtValueType.bool => value is bool,
      ExtValueType.ref =>
        value is String &&
            RegExp(r'^[0-7][0-9A-HJKMNP-TV-Z]{25}$').hasMatch(value),
      ExtValueType.enumeration => value is String && enumValues.contains(value),
      ExtValueType.date => value is String && _validIsoDate(value),
    };
    if (!valid) {
      throw ArgumentError('Invalid extension value: $owner.$fieldKey');
    }
  }
}

bool _validIsoDate(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
  final date = DateTime.tryParse(value);
  return date != null &&
      date.year >= 1 &&
      date.toIso8601String().substring(0, 10) == value;
}

final class _FieldCodec implements TemporalCodec<ExtFieldDefinition> {
  _FieldCodec(this.clock);
  final Clock clock;
  @override
  String get tableName => 'ext_field_def';
  @override
  Map<String, Object?> encode(ExtFieldDefinition row) => {
    'created_at': row.id.isEmpty
        ? clock.nowUtc().microsecondsSinceEpoch
        : row.createdAt,
    'scope_key': row.orgId?.value.toString() ?? 'global',
    'org_id': row.orgId?.value.toString(),
    'entity': row.entity,
    'owner': row.owner,
    'field_key': row.fieldKey,
    'value_type': row.type == ExtValueType.enumeration ? 'enum' : row.type.name,
    'indexed': row.indexed,
    'required': row.required,
    'label_i18n': CanonicalJson.canonicalize(row.labels),
    'enum_values': CanonicalJson.canonicalize(row.enumValues),
  };
  @override
  ExtFieldDefinition decode(Map<String, Object?> v) => ExtFieldDefinition(
    entity: v['entity']! as String,
    owner: v['owner']! as String,
    fieldKey: v['field_key']! as String,
    type: v['value_type'] == 'enum'
        ? ExtValueType.enumeration
        : ExtValueType.values.byName(v['value_type']! as String),
    labels: (jsonDecode(v['label_i18n']! as String) as Map)
        .cast<String, String>(),
    orgId: v['org_id'] == null
        ? null
        : OrgId(Ulid.parse(v['org_id']! as String)),
    indexed: v['indexed']! as bool,
    required: v['required']! as bool,
    enumValues: (jsonDecode(v['enum_values']! as String) as List)
        .cast<String>(),
    id: v['id']! as String,
    createdAt: v['created_at']! as int,
    validFrom: v['valid_from']! as String,
    validTo: v['valid_to'] as String?,
    recordedAt: v['recorded_at']! as int,
    supersededById: v['superseded_by_id'] as String?,
    supersededAt: v['superseded_at'] as int?,
  );
}

/// Registry whose immutable scope controls both reads and writes.
final class ExtFieldRegistry {
  ExtFieldRegistry._(this.database, Clock clock, UlidGenerator ids, this.orgId)
    : _repo = DriftTemporalRepository(
        database._db,
        _FieldCodec(clock),
        clock,
        ids,
        null,
        scopeFilter: (table) {
          final column = table['org_id']!;
          return column.isNull() |
              (orgId == null
                  ? const Constant(false)
                  : column.equals(orgId.value.toString()));
        },
      );

  /// Composed storage owning this registry.
  final AxiomaDatabase database;
  final TemporalRepository<ExtFieldDefinition> _repo;

  /// Null is the deployment/global scope, never another tenant.
  final OrgId? orgId;
  Future<T> _transaction<T>(Future<T> Function() body) =>
      database.transaction(() async {
        if (orgId != null) await database._db._dialectAdapter.bindOrg(orgId!);
        return body();
      });

  /// Appends a declaration through the sole temporal write path.
  Future<ExtFieldDefinition> declare(
    ExtFieldDefinition field, {
    List<String> supersedes = const [],
  }) {
    if (field.orgId != orgId) throw ArgumentError('Foreign registry scope');
    final table = database._db._table(field.entity).definition;
    if (!table.columns.any((c) => c.name == 'ext')) {
      throw ArgumentError('Entity has no ext column');
    }
    if (field.indexed &&
        !table.extIndexes.any(
          (i) =>
              i.owner == field.owner &&
              i.fieldKey == field.fieldKey &&
              i.type == field.type,
        )) {
      throw StateError(
        'Deploy the extension index before declaring indexed:true',
      );
    }
    return _transaction(() => _repo.supersede(field, supersedes: supersedes));
  }

  /// Global plugin declarations plus only this organization's user
  /// declarations.
  Future<List<ExtFieldDefinition>> asOf(
    DateTime date, {
    DateTime? knowledgeAt,
  }) => _transaction(
    () async => (await _repo.asOf(date, knowledgeAt: knowledgeAt))
        .where((f) => f.orgId == null || f.orgId == orgId)
        .toList(growable: false),
  );

  /// Persistent ordinal from append-only scoped declaration revisions.
  /// Registration, supersession and retirement each append a new version.
  Future<int> aiToolSchemaVersion() => _transaction(() async {
    final db = database._db;
    final table = db._table('ext_field_def');
    final count = table.columnsByName['id']!.count();
    final query = db.selectOnly(table)..addColumns([count]);
    final column = table.columnsByName['org_id']!;
    query.where(
      column.isNull() |
          (orgId == null
              ? const Constant(false)
              : column.equals(orgId!.value.toString())),
    );
    return (await query.getSingle()).read(count)! + 1;
  });

  /// Fingerprint of an exact temporal slice, including scheduled expiration.
  Future<String> schemaFingerprint(DateTime date) async {
    final rows = await asOf(date);
    final payload = CanonicalJson.canonicalize(
      rows
          .map(
            (f) => {
              'entity': f.entity,
              'owner': f.owner,
              'key': f.fieldKey,
              'type': f.type.name,
              'org_id': f.orgId?.value.toString(),
              'indexed': f.indexed,
              'required': f.required,
              'labels': f.labels,
              'enum_values': f.enumValues,
              'id': f.id,
              'valid_from': f.validFrom,
              'valid_to': f.validTo,
              'recorded_at': f.recordedAt,
            },
          )
          .toList(),
    );
    return sha256Hex(Uint8List.fromList(utf8.encode(payload)));
  }

  /// Validates complete extension JSON, rejecting undeclared namespaces/keys.
  Future<Map<String, Object?>> validate(
    String entity,
    Map<String, Object?> input,
    DateTime date,
  ) async {
    final copy = (jsonDecode(jsonEncode(input)) as Map).cast<String, Object?>();
    final fields = (await asOf(date)).where((f) => f.entity == entity).toList();
    for (final namespace in copy.entries) {
      if (namespace.value is! Map) {
        throw ArgumentError('Extension namespace must be an object');
      }
      for (final key in (namespace.value! as Map).keys) {
        if (!fields.any((f) => f.owner == namespace.key && f.fieldKey == key)) {
          throw ArgumentError('Undeclared extension field');
        }
      }
    }
    for (final field in fields) {
      field.validate((copy[field.owner] as Map?)?[field.fieldKey]);
    }
    CanonicalJson.canonicalize(copy);
    return copy;
  }

  /// Stores a complete, validated ext object in one tenant's existing entity.
  Future<void> write({
    required String entity,
    required Ulid id,
    required Map<String, Object?> values,
    required DateTime date,
  }) async {
    if (orgId == null) {
      throw StateError('Extension values require an organization');
    }
    final copy = await validate(entity, values, date);
    await _transaction(() async {
      final db = database._db;
      final table = db._table(entity);
      if (!table.definition.tenant ||
          table.definition.temporalKey.isNotEmpty ||
          ![
            'party_party',
            'doc_document',
            'doc_line',
            'ref_article',
          ].contains(entity)) {
        throw StateError('Entity requires its domain write path');
      }
      final count =
          await (db.update(table)..where(
                (t) =>
                    t.columnsByName['id']!.equals(id.toString()) &
                    t.columnsByName['org_id']!.equals(orgId!.value.toString()),
              ))
              .write(
                db._dialectAdapter._row(table, {
                  'ext': CanonicalJson.canonicalize(copy),
                }),
              );
      if (count != 1) throw StateError('Entity not found in organization');
    });
  }

  /// Uses the same typed expression as the deployed index.
  Future<List<String>> matching({
    required String entity,
    required String owner,
    required String fieldKey,
    required Object value,
    required DateTime date,
    required Pagination pagination,
  }) async {
    if (orgId == null) throw StateError('Queries require an organization');
    final field = (await asOf(date)).singleWhere(
      (f) => f.entity == entity && f.owner == owner && f.fieldKey == fieldKey,
    )..validate(value);
    if (!field.indexed) throw StateError('Field is not indexed');
    final i = ExtIndex(
      entity: entity,
      owner: owner,
      fieldKey: fieldKey,
      type: field.type,
    );
    return _transaction(
      () async => (await _ExtDialect(database._db).matching(
        i,
        orgId!,
        value,
        pagination,
      )).map((r) => r['id']! as String).toList(),
    );
  }
}
