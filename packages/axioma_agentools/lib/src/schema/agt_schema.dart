import 'package:axioma_data/axioma_data.dart';

/// Canonical L3 AgenTools schema module (`agt_*`) with tenant `FORCE RLS`.
///
/// Replaces legacy `ai_pending_action` / `AssistantQueueSchemaModule`.
final class AgtSchemaModule extends SchemaModule {
  /// Creates the AgenTools schema module.
  const AgtSchemaModule();

  @override
  String get key => 'agt';

  @override
  Set<String> get prefixes => const {'agt'};

  static SchemaReference _orgFk() => SchemaReference(
    table: 'core_organization',
    columns: const ['org_id'],
    targetColumns: const ['id'],
  );

  @override
  List<SchemaTable> get tables => [
    SchemaTable(
      name: 'agt_session',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('actor_id', StorageType.text),
        SchemaColumn('title', StorageType.text),
        SchemaColumn('taint_mode', StorageType.text, defaultValue: 'clean'),
        SchemaColumn('is_tainted', StorageType.boolean, defaultValue: false),
        SchemaColumn(
          'frozen_write_tools_jcs',
          StorageType.text,
          defaultValue: '[]',
        ),
        SchemaColumn(
          'allowed_party_ids_jcs',
          StorageType.text,
          defaultValue: '[]',
        ),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('updated_at', StorageType.int64),
      ],
      references: [_orgFk()],
    ),
    SchemaTable(
      name: 'agt_run',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('session_id', StorageType.text),
        SchemaColumn('action_id', StorageType.text),
        SchemaColumn('proposal_id', StorageType.text),
        SchemaColumn('token_id', StorageType.text),
        SchemaColumn('tool_name', StorageType.text),
        SchemaColumn('status', StorageType.text, defaultValue: 'pending'),
        SchemaColumn('payload_json', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('updated_at', StorageType.int64),
      ],
      references: [_orgFk()],
      indexes: [
        SchemaIndex(
          'agt_run_org_token_uidx',
          const ['org_id', 'token_id'],
          unique: true,
        ),
      ],
    ),
    SchemaTable(
      name: 'agt_event_streams',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('action_id', StorageType.text),
        SchemaColumn('current_seq', StorageType.int64, defaultValue: 0),
      ],
      references: [_orgFk()],
      indexes: [
        SchemaIndex(
          'agt_event_streams_uidx',
          const ['org_id', 'action_id'],
          unique: true,
        ),
      ],
    ),
    SchemaTable(
      name: 'agt_events',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('action_id', StorageType.text),
        SchemaColumn('seq', StorageType.int64),
        SchemaColumn('event_id', StorageType.text),
        SchemaColumn('kind', StorageType.text),
        SchemaColumn('event_version', StorageType.int64),
        SchemaColumn('spec_rev', StorageType.text),
        SchemaColumn('actor_type', StorageType.text),
        SchemaColumn('actor_id', StorageType.text),
        SchemaColumn('ts', StorageType.text),
        SchemaColumn('ts_text', StorageType.text),
        SchemaColumn('payload_json', StorageType.text),
        SchemaColumn('epoch', StorageType.int64, nullable: true),
        SchemaColumn('prev_hash', StorageType.text, nullable: true),
        SchemaColumn('content_hash', StorageType.text),
        SchemaColumn('expected_prev_seq', StorageType.int64),
        SchemaColumn('global_position', StorageType.int64, defaultValue: 0),
      ],
      references: [_orgFk()],
      indexes: [
        SchemaIndex(
          'agt_events_action_seq_uidx',
          const ['org_id', 'action_id', 'seq'],
          unique: true,
        ),
        SchemaIndex(
          'agt_events_event_id_uidx',
          const ['org_id', 'event_id'],
          unique: true,
        ),
      ],
    ),
    SchemaTable(
      name: 'agt_idempotency_records',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('tool_name', StorageType.text),
        SchemaColumn('idempotency_key', StorageType.text),
        SchemaColumn('fingerprint', StorageType.text),
        SchemaColumn('state', StorageType.text),
        SchemaColumn('lease_token', StorageType.text, nullable: true),
        SchemaColumn('lease_until', StorageType.text, nullable: true),
        SchemaColumn('attempt', StorageType.int64, defaultValue: 1),
        SchemaColumn('result_json', StorageType.text, nullable: true),
        SchemaColumn('result_digest', StorageType.text, nullable: true),
        SchemaColumn('expires_at', StorageType.text),
      ],
      references: [_orgFk()],
      indexes: [
        SchemaIndex(
          'agt_idem_scope_uidx',
          const ['org_id', 'tool_name', 'idempotency_key'],
          unique: true,
        ),
      ],
    ),
    SchemaTable(
      name: 'agt_confirmation_tokens',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('token_id', StorageType.text),
        SchemaColumn('token_digest', StorageType.text),
        SchemaColumn('purpose', StorageType.text),
        SchemaColumn('outcome', StorageType.text),
        SchemaColumn('expires_at', StorageType.text),
        SchemaColumn('presented_at', StorageType.text),
        SchemaColumn('bound_policy_epoch', StorageType.int64, defaultValue: 0),
        SchemaColumn(
          'bound_engagement_epoch',
          StorageType.int64,
          defaultValue: 0,
        ),
        SchemaColumn(
          'superseded_by_proposal_id',
          StorageType.text,
          nullable: true,
        ),
      ],
      references: [_orgFk()],
      indexes: [
        SchemaIndex(
          'agt_confirm_token_uidx',
          const ['org_id', 'token_id'],
          unique: true,
        ),
      ],
    ),
    SchemaTable(
      name: 'agt_scenario_runs',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('module_id', StorageType.text),
        SchemaColumn('scenario_id', StorageType.text),
        SchemaColumn('status', StorageType.text, defaultValue: 'queued'),
        SchemaColumn('attempt_count', StorageType.int64, defaultValue: 0),
        SchemaColumn('step_cursor', StorageType.int64, defaultValue: 0),
        SchemaColumn(
          'external_request_sent',
          StorageType.boolean,
          defaultValue: false,
        ),
        SchemaColumn('state_json', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('updated_at', StorageType.int64),
      ],
      references: [_orgFk()],
    ),
    SchemaTable(
      name: 'agt_autonomy_grants',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('principal_id', StorageType.text),
        SchemaColumn('tool_name', StorageType.text),
        SchemaColumn('max_budget_minor', StorageType.int64, defaultValue: 0),
        SchemaColumn('spent_budget_minor', StorageType.int64, defaultValue: 0),
        SchemaColumn('expires_at', StorageType.text),
        SchemaColumn(
          'issuer_engagement_id',
          StorageType.text,
          defaultValue: 'default',
        ),
        SchemaColumn(
          'issuer_engagement_epoch',
          StorageType.int64,
          defaultValue: 0,
        ),
        SchemaColumn('created_at', StorageType.int64),
      ],
      references: [_orgFk()],
    ),
    SchemaTable(
      name: 'agt_taint_envelope',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('run_id', StorageType.text),
        SchemaColumn('source_trust', StorageType.text),
        SchemaColumn('data_hash', StorageType.text),
        SchemaColumn('policy_label', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
      ],
      references: [_orgFk()],
    ),
    SchemaTable(
      name: 'agt_epoch_fences',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('fence_kind', StorageType.text),
        SchemaColumn('scope_id', StorageType.text),
        SchemaColumn('epoch', StorageType.int64, defaultValue: 0),
        SchemaColumn('updated_at', StorageType.int64),
      ],
      references: [_orgFk()],
      indexes: [
        SchemaIndex(
          'agt_epoch_fences_uidx',
          const ['org_id', 'fence_kind', 'scope_id'],
          unique: true,
        ),
      ],
    ),
  ];
}
