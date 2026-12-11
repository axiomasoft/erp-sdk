import 'package:axioma_data/axioma_data.dart';

/// Authz-owned portable tables; migrations remain on the host schema lane.
final class AuthzSchemaModule extends SchemaModule {
  /// Registers authz schema and trusted global bootstrap rows.
  AuthzSchemaModule({Iterable<SchemaSeed> seeds = const [], this.upgradeAt})
    : _seeds = List.unmodifiable(seeds);
  final List<SchemaSeed> _seeds;

  /// Optional host upgrade position adding `default_persona` to pre-existing
  /// `authz_role` tables.
  final int? upgradeAt;
  @override
  String get key => 'authz';
  @override
  List<String> get dependencies => const ['core'];
  @override
  Set<String> get prefixes => const {'authz_'};
  @override
  List<SchemaSeed> get seeds => _seeds;
  @override
  List<SchemaMigration> get migrations => upgradeAt == null
      ? const []
      : [
          SchemaMigration(
            schemaVersion: upgradeAt!,
            moduleVersion: 2,
            changes: const [
              AddColumn(
                'authz_role',
                SchemaColumn(
                  'default_persona',
                  StorageType.text,
                  nullable: true,
                ),
              ),
            ],
          ),
        ];
  @override
  late final List<SchemaTable> tables = List.unmodifiable([
    SchemaTable(
      name: 'authz_role',
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn(
          'version',
          StorageType.int64,
          defaultValue: 1,
        ),
        const SchemaColumn('org_id', StorageType.text, nullable: true),
        const SchemaColumn('key', StorageType.text),
        const SchemaColumn('kind', StorageType.text),
        const SchemaColumn('title', StorageType.text),
        const SchemaColumn(
          'cloned_from_role_id',
          StorageType.text,
          nullable: true,
        ),
        const SchemaColumn('status', StorageType.text),
        const SchemaColumn('default_persona', StorageType.text, nullable: true),
      ],
      references: [],
      indexes: [],
    ),
    SchemaTable(
      name: 'authz_ability',
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn(
          'version',
          StorageType.int64,
          defaultValue: 1,
        ),
        const SchemaColumn('key', StorageType.text),
        const SchemaColumn('source', StorageType.text),
        const SchemaColumn('resource_type', StorageType.text),
        const SchemaColumn('action', StorageType.text),
        const SchemaColumn('sensitivity', StorageType.text),
        const SchemaColumn('risk_class', StorageType.text),
        const SchemaColumn(
          'ai_forbidden',
          StorageType.boolean,
        ),
        const SchemaColumn('title', StorageType.text),
        const SchemaColumn('status', StorageType.text),
      ],
      references: [],
      indexes: [
        SchemaIndex('authz_ability_key_idx', ['key'], unique: true),
      ],
    ),
    SchemaTable(
      name: 'authz_role_ability',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn(
          'version',
          StorageType.int64,
          defaultValue: 1,
        ),
        const SchemaColumn('org_id', StorageType.text),
        const SchemaColumn('role_id', StorageType.text),
        const SchemaColumn('ability_id', StorageType.text),
        const SchemaColumn('condition_axf', StorageType.text, nullable: true),
      ],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('authz_role_ability_org_idx', ['org_id', 'id']),
      ],
    ),
    SchemaTable(
      name: 'authz_user_role',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn(
          'version',
          StorageType.int64,
          defaultValue: 1,
        ),
        const SchemaColumn('org_id', StorageType.text),
        const SchemaColumn('user_id', StorageType.text),
        const SchemaColumn('role_id', StorageType.text),
        const SchemaColumn('valid_from', StorageType.int64),
        const SchemaColumn('valid_to', StorageType.int64, nullable: true),
        const SchemaColumn('granted_by', StorageType.text),
        const SchemaColumn('grant_reason', StorageType.text),
      ],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('authz_user_role_org_idx', ['org_id', 'id']),
      ],
    ),
    SchemaTable(
      name: 'authz_policy',
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn(
          'version',
          StorageType.int64,
          defaultValue: 1,
        ),
        const SchemaColumn('org_id', StorageType.text, nullable: true),
        const SchemaColumn('target_kind', StorageType.text),
        const SchemaColumn('target_key', StorageType.text),
        const SchemaColumn('condition_axf', StorageType.text),
        const SchemaColumn('effect', StorageType.text),
        const SchemaColumn('obligations', StorageType.text, nullable: true),
        const SchemaColumn('priority', StorageType.int64),
        const SchemaColumn('source', StorageType.text),
      ],
      references: [],
      indexes: [],
    ),
    SchemaTable(
      name: 'authz_delegation',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn(
          'version',
          StorageType.int64,
          defaultValue: 1,
        ),
        const SchemaColumn('org_id', StorageType.text),
        const SchemaColumn('from_user_id', StorageType.text),
        const SchemaColumn('to_user_id', StorageType.text),
        const SchemaColumn('scope_kind', StorageType.text),
        const SchemaColumn('role_id', StorageType.text, nullable: true),
        const SchemaColumn('ability_id', StorageType.text, nullable: true),
        const SchemaColumn('resource_ref', StorageType.text, nullable: true),
        const SchemaColumn('expires_at', StorageType.int64),
        const SchemaColumn('granted_at', StorageType.int64),
        const SchemaColumn('reason', StorageType.text),
        const SchemaColumn('revoked_at', StorageType.int64, nullable: true),
        const SchemaColumn('revoked_by', StorageType.text, nullable: true),
      ],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('authz_delegation_org_idx', ['org_id', 'id']),
      ],
    ),
    SchemaTable(
      name: 'authz_resource_grant',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn(
          'version',
          StorageType.int64,
          defaultValue: 1,
        ),
        const SchemaColumn('org_id', StorageType.text),
        const SchemaColumn(
          'subject_user_id',
          StorageType.text,
        ),
        const SchemaColumn('edge_kind', StorageType.text),
        const SchemaColumn('resource_type', StorageType.text),
        const SchemaColumn('resource_id', StorageType.text),
        const SchemaColumn('ability_id', StorageType.text, nullable: true),
        const SchemaColumn('granted_by', StorageType.text),
        const SchemaColumn('valid_to', StorageType.int64, nullable: true),
      ],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('authz_resource_grant_org_idx', ['org_id', 'id']),
      ],
    ),
    SchemaTable(
      name: 'authz_sod_rule',
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn(
          'version',
          StorageType.int64,
          defaultValue: 1,
        ),
        const SchemaColumn('org_id', StorageType.text, nullable: true),
        const SchemaColumn('ability_a_id', StorageType.text),
        const SchemaColumn('ability_b_id', StorageType.text),
        const SchemaColumn('severity', StorageType.text),
        const SchemaColumn('scope', StorageType.text),
        const SchemaColumn('rationale', StorageType.text),
        const SchemaColumn('source', StorageType.text),
      ],
      references: [],
      indexes: [],
    ),
    SchemaTable(
      name: 'authz_role_review',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn(
          'version',
          StorageType.int64,
          defaultValue: 1,
        ),
        const SchemaColumn('org_id', StorageType.text),
        const SchemaColumn('role_id', StorageType.text, nullable: true),
        const SchemaColumn('user_role_id', StorageType.text, nullable: true),
        const SchemaColumn('reviewed_by', StorageType.text),
        const SchemaColumn('reviewed_at', StorageType.int64),
        const SchemaColumn('verdict', StorageType.text),
        const SchemaColumn('next_due', StorageType.int64),
      ],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('authz_role_review_org_idx', ['org_id', 'id']),
      ],
    ),
    SchemaTable(
      name: 'authz_read_audit',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn(
          'version',
          StorageType.int64,
          defaultValue: 1,
        ),
        const SchemaColumn('org_id', StorageType.text),
        const SchemaColumn('user_id', StorageType.text),
        const SchemaColumn('actor_kind', StorageType.text),
        const SchemaColumn(
          'initiator_user_id',
          StorageType.text,
          nullable: true,
        ),
        const SchemaColumn('resource_type', StorageType.text),
        const SchemaColumn('resource_id', StorageType.text),
        const SchemaColumn('sensitivity', StorageType.text),
        const SchemaColumn('occurred_at', StorageType.int64),
        const SchemaColumn('channel', StorageType.text),
        const SchemaColumn(
          'count',
          StorageType.int64,
          defaultValue: 1,
        ),
      ],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('authz_read_audit_org_idx', ['org_id', 'id']),
      ],
    ),
    SchemaTable(
      name: 'authz_approval',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn(
          'version',
          StorageType.int64,
          defaultValue: 1,
        ),
        const SchemaColumn('org_id', StorageType.text),
        const SchemaColumn('resource_type', StorageType.text),
        const SchemaColumn('resource_id', StorageType.text),
        const SchemaColumn('ability_id', StorageType.text),
        const SchemaColumn(
          'first_approver_id',
          StorageType.text,
        ),
        const SchemaColumn(
          'first_approved_at',
          StorageType.int64,
        ),
        const SchemaColumn(
          'required_count',
          StorageType.int64,
          defaultValue: 2,
        ),
        const SchemaColumn('status', StorageType.text),
        const SchemaColumn('reason', StorageType.text),
      ],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('authz_approval_org_idx', ['org_id', 'id']),
      ],
    ),
    SchemaTable(
      name: 'authz_rules_version',
      tenant: true,
      columns: [
        const SchemaColumn('id', StorageType.text),
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn(
          'version',
          StorageType.int64,
          defaultValue: 1,
        ),
        const SchemaColumn('org_id', StorageType.text),
        const SchemaColumn('subject_user_id', StorageType.text, nullable: true),
        const SchemaColumn('bumped_at', StorageType.int64),
        const SchemaColumn('cause', StorageType.text),
      ],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('authz_rules_version_org_idx', ['org_id', 'id']),
      ],
    ),
  ]);
}
