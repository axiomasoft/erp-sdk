import 'package:axioma_data/src/schema/schema_module.dart';

/// core tables owned by data (canon 01 §8); behavior stays with its domain.
final class CoreSchemaModule extends SchemaModule {
  /// Declares current tables and optional host-provided bootstrap content.
  CoreSchemaModule({Iterable<SchemaSeed> seeds = const []})
    : _seeds = List.unmodifiable(seeds);
  final List<SchemaSeed> _seeds;
  @override
  String get key => 'core';
  @override
  List<String> get dependencies => ['ref'];
  @override
  Set<String> get prefixes => {'core_', 'party_'};
  @override
  List<SchemaSeed> get seeds => _seeds;
  @override
  late final List<SchemaTable> tables = List.unmodifiable([
    SchemaTable(
      name: 'core_organization',
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('name', StorageType.text),

        const SchemaColumn('country_jurisdiction_id', StorageType.text),

        const SchemaColumn('functional_currency', StorageType.text),

        const SchemaColumn('self_party_id', StorageType.text, nullable: true),

        const SchemaColumn('settings', StorageType.text),

        const SchemaColumn(
          'period_locked_until',
          StorageType.int64,
          nullable: true,
        ),

        const SchemaColumn('deleted_at', StorageType.int64, nullable: true),
      ],
      primaryKey: ['id'],
      references: [
        SchemaReference(
          table: 'ref_jurisdiction',
          columns: ['country_jurisdiction_id'],
          targetColumns: ['id'],
        ),

        SchemaReference(
          table: 'ref_currency',
          columns: ['functional_currency'],
          targetColumns: ['code'],
        ),

        SchemaReference(
          table: 'party_party',
          columns: ['id', 'self_party_id'],
          targetColumns: ['org_id', 'id'],
        ),
      ],
      indexes: [],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'core_user',
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('email', StorageType.text),

        const SchemaColumn('password_hash', StorageType.text, nullable: true),

        const SchemaColumn('name', StorageType.text),

        const SchemaColumn('status', StorageType.text),
      ],
      primaryKey: ['id'],
      references: [],
      indexes: [
        SchemaIndex('core_user_email_idx', ['email'], unique: true),
      ],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'core_membership',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('org_id', StorageType.text),

        const SchemaColumn('user_id', StorageType.text),

        const SchemaColumn('role', StorageType.text),

        const SchemaColumn('direction_scope', StorageType.text, nullable: true),
      ],
      primaryKey: ['id'],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),

        SchemaReference(
          table: 'core_user',
          columns: ['user_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('core_membership_org_id_user_id_idx', [
          'org_id',
          'user_id',
        ], unique: true),
      ],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'party_party',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('org_id', StorageType.text),

        const SchemaColumn('kind', StorageType.text),

        const SchemaColumn('name', StorageType.text),

        const SchemaColumn('name_sort_key', StorageType.text),

        const SchemaColumn('ext', StorageType.text),

        const SchemaColumn('is_active', StorageType.boolean),
      ],
      primaryKey: ['id'],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('party_party_org_id_name_sort_key_id_idx', [
          'org_id',
          'name_sort_key',
          'id',
        ]),
      ],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'party_identifier_scheme',
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('scheme_key', StorageType.text),

        const SchemaColumn('validation', StorageType.text),
      ],
      primaryKey: ['id'],
      references: [],
      indexes: [
        SchemaIndex('party_identifier_scheme_scheme_key_idx', [
          'scheme_key',
        ], unique: true),
      ],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'party_identifier',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('org_id', StorageType.text),

        const SchemaColumn('party_id', StorageType.text),

        const SchemaColumn('scheme_id', StorageType.text),

        const SchemaColumn('value', StorageType.text),

        const SchemaColumn('source', StorageType.text),

        const SchemaColumn('valid_from', StorageType.int64),

        const SchemaColumn('valid_to', StorageType.int64, nullable: true),

        const SchemaColumn('recorded_at', StorageType.int64),

        const SchemaColumn(
          'superseded_by_id',
          StorageType.text,
          nullable: true,
        ),
      ],
      primaryKey: ['id'],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),

        SchemaReference(
          table: 'party_party',
          columns: ['org_id', 'party_id'],
          targetColumns: ['org_id', 'id'],
        ),

        SchemaReference(
          table: 'party_identifier_scheme',
          columns: ['scheme_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'party_industry_code',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('org_id', StorageType.text),

        const SchemaColumn('party_id', StorageType.text),

        const SchemaColumn('scheme_id', StorageType.text),

        const SchemaColumn('code', StorageType.text),
      ],
      primaryKey: ['id'],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),

        SchemaReference(
          table: 'party_party',
          columns: ['org_id', 'party_id'],
          targetColumns: ['org_id', 'id'],
        ),

        SchemaReference(
          table: 'ref_industry_scheme',
          columns: ['scheme_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'party_status',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('org_id', StorageType.text),

        const SchemaColumn('party_id', StorageType.text),

        const SchemaColumn('status_kind_id', StorageType.text),

        const SchemaColumn('source', StorageType.text),

        const SchemaColumn('valid_from', StorageType.int64),

        const SchemaColumn('valid_to', StorageType.int64, nullable: true),

        const SchemaColumn('recorded_at', StorageType.int64),

        const SchemaColumn(
          'superseded_by_id',
          StorageType.text,
          nullable: true,
        ),
      ],
      primaryKey: ['id'],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),

        SchemaReference(
          table: 'party_party',
          columns: ['org_id', 'party_id'],
          targetColumns: ['org_id', 'id'],
        ),

        SchemaReference(
          table: 'ref_party_status_kind',
          columns: ['status_kind_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'party_registration',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('org_id', StorageType.text),

        const SchemaColumn('party_id', StorageType.text),

        const SchemaColumn('jurisdiction_id', StorageType.text),

        const SchemaColumn('valid_from', StorageType.int64),

        const SchemaColumn('valid_to', StorageType.int64, nullable: true),

        const SchemaColumn('recorded_at', StorageType.int64),

        const SchemaColumn(
          'superseded_by_id',
          StorageType.text,
          nullable: true,
        ),
      ],
      primaryKey: ['id'],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),

        SchemaReference(
          table: 'party_party',
          columns: ['org_id', 'party_id'],
          targetColumns: ['org_id', 'id'],
        ),

        SchemaReference(
          table: 'ref_jurisdiction',
          columns: ['jurisdiction_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [],
      exclusiveReferences: [],
    ),
  ]);
}
