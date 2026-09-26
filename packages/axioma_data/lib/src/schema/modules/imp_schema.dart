import 'package:axioma_data/src/schema/schema_module.dart';

/// imp tables owned by data (canon 01 §8); behavior stays with its domain.
final class ImpSchemaModule extends SchemaModule {
  /// Declares current tables and optional host-provided bootstrap content.
  ImpSchemaModule({Iterable<SchemaSeed> seeds = const []})
    : _seeds = List.unmodifiable(seeds);
  final List<SchemaSeed> _seeds;
  @override
  String get key => 'imp';
  @override
  List<String> get dependencies => ['core'];
  @override
  Set<String> get prefixes => {'imp_'};
  @override
  List<SchemaSeed> get seeds => _seeds;
  @override
  late final List<SchemaTable> tables = List.unmodifiable([
    SchemaTable(
      name: 'imp_batch',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('org_id', StorageType.text),

        const SchemaColumn('source', StorageType.text),

        const SchemaColumn('status', StorageType.text),
      ],
      primaryKey: ['id'],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'imp_row',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('org_id', StorageType.text),

        const SchemaColumn('batch_id', StorageType.text),

        const SchemaColumn('raw', StorageType.text),

        const SchemaColumn('dedup_hash', StorageType.text),

        const SchemaColumn(
          'bank_transaction_id',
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
          table: 'imp_batch',
          columns: ['org_id', 'batch_id'],
          targetColumns: ['org_id', 'id'],
        ),
      ],
      indexes: [
        SchemaIndex('imp_row_org_id_dedup_hash_idx', [
          'org_id',
          'dedup_hash',
        ], unique: true),
      ],
      exclusiveReferences: [],
    ),
  ]);
}
