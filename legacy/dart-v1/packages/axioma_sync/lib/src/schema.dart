import 'package:axioma_data/axioma_data.dart';

/// H9 queue schema, composed by the host on the single Drift schema lane.
final class SyncSchemaModule extends SchemaModule {
  @override
  String get key => 'sync';
  @override
  List<String> get dependencies => ['core'];
  @override
  Set<String> get prefixes => {'sync_'};
  @override
  List<SchemaTable> get tables => [
    _table(
      'sync_outbox',
      [
        _text('idempotency_key'),
        _text('item_type'),
        _text('aggregate_id'),
        _integer('logical_version'),
        _text('payload'),
        _text('policy'),
        _text('status'),
        _integer('attempt_count'),
        _integer('next_attempt_at', nullable: true),
        _text('last_error', nullable: true),
        _integer('created_at'),
      ],
      indexes: [
        SchemaIndex('sync_outbox_key', [
          'org_id',
          'idempotency_key',
        ], unique: true),
        SchemaIndex('sync_outbox_due', ['org_id', 'status', 'next_attempt_at']),
        SchemaIndex('sync_outbox_aggregate', [
          'org_id',
          'item_type',
          'aggregate_id',
          'logical_version',
        ]),
      ],
    ),
    _table(
      'sync_inbox',
      [
        _text('idempotency_key'),
        _text('item_type'),
        _text('payload'),
        _integer('received_at'),
        _text('status'),
        _text('reason', nullable: true),
      ],
      indexes: [
        SchemaIndex('sync_inbox_key', [
          'org_id',
          'idempotency_key',
        ], unique: true),
      ],
    ),
    _table('sync_conflict_log', [
      _text('item_type'),
      _text('aggregate_id'),
      _text('local_payload'),
      _text('remote_payload'),
      _text('resolution'),
      _text('resolver'),
      _text('correlation_id'),
      _integer('created_at'),
    ]),
    _table(
      'sync_conflict_delivery',
      [_text('conflict_id')],
      indexes: [
        SchemaIndex('sync_conflict_delivery_key', [
          'org_id',
          'conflict_id',
        ], unique: true),
      ],
    ),
  ];
}

SchemaColumn _text(String name, {bool nullable = false}) =>
    SchemaColumn(name, StorageType.text, nullable: nullable);
SchemaColumn _integer(String name, {bool nullable = false}) =>
    SchemaColumn(name, StorageType.int64, nullable: nullable);
SchemaTable _table(
  String name,
  List<SchemaColumn> columns, {
  List<SchemaIndex> indexes = const [],
}) => SchemaTable(
  name: name,
  tenant: true,
  columns: [_text('id'), _text('org_id'), ...columns],
  references: [
    SchemaReference(
      table: 'core_organization',
      columns: ['org_id'],
      targetColumns: ['id'],
    ),
  ],
  indexes: indexes,
);
