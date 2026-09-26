import 'package:axioma_data/src/schema/schema_module.dart';

/// doc tables owned by data (canon 01 §8); behavior stays with its domain.
final class DocSchemaModule extends SchemaModule {
  /// Declares current tables and optional host-provided bootstrap content.
  DocSchemaModule({Iterable<SchemaSeed> seeds = const []})
    : _seeds = List.unmodifiable(seeds);
  final List<SchemaSeed> _seeds;
  @override
  String get key => 'doc';
  @override
  List<String> get dependencies => ['core'];
  @override
  Set<String> get prefixes => {'doc_'};
  @override
  List<SchemaSeed> get seeds => _seeds;
  @override
  late final List<SchemaTable> tables = List.unmodifiable([
    SchemaTable(
      name: 'doc_document',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('org_id', StorageType.text),

        const SchemaColumn('doc_type', StorageType.text),

        const SchemaColumn('number', StorageType.text),

        const SchemaColumn('doc_date', StorageType.int64),

        const SchemaColumn('party_id', StorageType.text, nullable: true),

        const SchemaColumn('status', StorageType.text),

        const SchemaColumn('currency', StorageType.text),

        const SchemaColumn('total_minor', StorageType.int64),

        const SchemaColumn('total_tax_minor', StorageType.int64),

        const SchemaColumn(
          'tax_calculation_id',
          StorageType.text,
          nullable: true,
        ),

        const SchemaColumn('origin', StorageType.text),

        const SchemaColumn('ext', StorageType.text),

        const SchemaColumn('posted_at', StorageType.int64, nullable: true),

        const SchemaColumn('posted_by', StorageType.text, nullable: true),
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
          table: 'ref_currency',
          columns: ['currency'],
          targetColumns: ['code'],
        ),

        SchemaReference(
          table: 'core_user',
          columns: ['posted_by'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('doc_document_org_id_doc_date_id_idx', [
          'org_id',
          'doc_date',
          'id',
        ]),
      ],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'doc_line',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('org_id', StorageType.text),

        const SchemaColumn('document_id', StorageType.text),

        const SchemaColumn('line_no', StorageType.int64),

        const SchemaColumn('product_ref', StorageType.text, nullable: true),

        const SchemaColumn('qty_nano', StorageType.int64),

        const SchemaColumn('price_minor', StorageType.int64),

        const SchemaColumn('amount_minor', StorageType.int64),

        const SchemaColumn(
          'tax_rule_version_id',
          StorageType.text,
          nullable: true,
        ),

        const SchemaColumn('tax_amount_minor', StorageType.int64),

        const SchemaColumn('ext', StorageType.text),
      ],
      primaryKey: ['id'],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),

        SchemaReference(
          table: 'doc_document',
          columns: ['org_id', 'document_id'],
          targetColumns: ['org_id', 'id'],
        ),
      ],
      indexes: [
        SchemaIndex('doc_line_org_id_document_id_line_no_idx', [
          'org_id',
          'document_id',
          'line_no',
        ], unique: true),
      ],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'doc_draft_entry',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('org_id', StorageType.text),

        const SchemaColumn('status', StorageType.text),

        const SchemaColumn('source', StorageType.text),

        const SchemaColumn('proposed_fields', StorageType.text),

        const SchemaColumn('revision', StorageType.int64),

        const SchemaColumn(
          'journal_entry_id',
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
      ],
      indexes: [],
      exclusiveReferences: [],
    ),

    SchemaTable(
      name: 'doc_attachment',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),

        const SchemaColumn('created_at', StorageType.int64),

        const SchemaColumn('org_id', StorageType.text),

        const SchemaColumn('document_id', StorageType.text, nullable: true),

        const SchemaColumn('draft_id', StorageType.text, nullable: true),

        const SchemaColumn('s3_key', StorageType.text),

        const SchemaColumn('sha256', StorageType.text),

        const SchemaColumn('ocr_result', StorageType.text, nullable: true),

        const SchemaColumn('retention_until', StorageType.int64),
      ],
      primaryKey: ['id'],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),

        SchemaReference(
          table: 'doc_document',
          columns: ['org_id', 'document_id'],
          targetColumns: ['org_id', 'id'],
        ),

        SchemaReference(
          table: 'doc_draft_entry',
          columns: ['org_id', 'draft_id'],
          targetColumns: ['org_id', 'id'],
        ),
      ],
      indexes: [],
      exclusiveReferences: ['document_id', 'draft_id'],
    ),
  ]);
}
