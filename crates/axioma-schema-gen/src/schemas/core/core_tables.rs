//! Universal platform core, authz, migration, authority, and command receipt tables.

use crate::dual_db_ddl_generator::{
    ColumnSpec, DialectScope, IndexSpec, LogicalType as T, MutabilityPolicy, RlsConfig, SyncClass,
    TableSpec, opt, req,
};

fn std_global(name: &'static str, extra: Vec<ColumnSpec>, indexes: Vec<IndexSpec>) -> TableSpec {
    let mut columns = vec![
        req("id", T::PrefixedUlid),
        req("created_at", T::UnixEpochMsI64),
    ];
    columns.extend(extra);
    let mutability = MutabilityPolicy::MutableTenant {
        allow_delete: false,
    };
    let rls = RlsConfig::global_catalog();
    TableSpec {
        schema: "public",
        name,
        columns,
        primary_key: vec!["id"],
        mutability,
        rls,
        indexes,
        sync_class: SyncClass::infer_for_baseline(name, mutability, rls),
        dialect_scope: DialectScope::DualDb,
        constraints: vec![],
    }
}

fn std_shared(name: &'static str, extra: Vec<ColumnSpec>, indexes: Vec<IndexSpec>) -> TableSpec {
    let mut columns = vec![
        req("id", T::PrefixedUlid),
        opt("org_id", T::PrefixedUlid),
        req("created_at", T::UnixEpochMsI64),
    ];
    columns.extend(extra);
    let mutability = MutabilityPolicy::MutableTenant {
        allow_delete: false,
    };
    let rls = RlsConfig::shared_nullable_org();
    TableSpec {
        schema: "public",
        name,
        columns,
        primary_key: vec!["id"],
        mutability,
        rls,
        indexes,
        sync_class: SyncClass::infer_for_baseline(name, mutability, rls),
        dialect_scope: DialectScope::DualDb,
        constraints: vec![],
    }
}

fn std_tenant(
    name: &'static str,
    extra: Vec<ColumnSpec>,
    mutability: MutabilityPolicy,
    rls: RlsConfig,
    indexes: Vec<IndexSpec>,
) -> TableSpec {
    let mut columns = vec![
        req("id", T::PrefixedUlid),
        req("org_id", T::PrefixedUlid),
        req("created_at", T::UnixEpochMsI64),
    ];
    columns.extend(extra);
    TableSpec {
        schema: "public",
        name,
        columns,
        primary_key: vec!["org_id", "id"],
        mutability,
        rls,
        indexes,
        sync_class: SyncClass::infer_for_baseline(name, mutability, rls),
        dialect_scope: DialectScope::DualDb,
        constraints: vec![],
    }
}

/// Returns the universal core, authorization, migration, authority, and command receipt tables.
#[must_use]
pub fn axioma_core_tables() -> Vec<TableSpec> {
    let mut_no_del = MutabilityPolicy::MutableTenant {
        allow_delete: false,
    };
    let mut_del = MutabilityPolicy::MutableTenant { allow_delete: true };
    let worm = MutabilityPolicy::AppendOnlyWorm;

    vec![
        TableSpec {
            schema: "public",
            name: "ref_currency",
            columns: vec![
                req("id", T::PrefixedUlid),
                req("code", T::CanonicalText).with_check("length(code) = 3"),
                req("numeric_code", T::CanonicalText).with_check("length(numeric_code) = 3"),
                req("minor_exponent", T::UnixEpochMsI64)
                    .with_check("minor_exponent BETWEEN 0 AND 4"),
                req("rounding_mode_amount", T::CanonicalText).with_check(
                    "rounding_mode_amount IN ('HALF_UP', 'HALF_EVEN', 'FLOOR', 'CEIL', 'WHOLE_UNIT_HALF_UP')",
                ),
                req("rounding_mode_price", T::CanonicalText).with_check(
                    "rounding_mode_price IN ('HALF_UP', 'HALF_EVEN', 'FLOOR', 'CEIL', 'WHOLE_UNIT_HALF_UP')",
                ),
                req("created_at", T::UnixEpochMsI64),
            ],
            primary_key: vec!["id"],
            mutability: mut_no_del,
            rls: RlsConfig::global_catalog(),
            indexes: vec![IndexSpec {
                name: "ref_currency_code_uq",
                columns: vec!["code"],
                unique: true,
                where_clause: None,
            }],
            sync_class: SyncClass::ClassCMasterData,
            dialect_scope: DialectScope::DualDb,
            constraints: vec![],
        },
        TableSpec {
            schema: "public",
            name: "core_organization",
            columns: vec![
                req("id", T::PrefixedUlid),
                req("created_at", T::UnixEpochMsI64),
                req("name", T::CanonicalText),
                req("country_jurisdiction_id", T::CanonicalText),
                req("functional_currency", T::CanonicalText),
                opt("self_party_id", T::PrefixedUlid),
                req("org_kind", T::CanonicalText).with_check(
                    "org_kind IN ('LEGAL_ENTITY', 'SOLE_PROPRIETOR', 'VIRTUAL_ELIMINATION')",
                ),
                opt("tenant_account_id", T::PrefixedUlid),
                req("placement_epoch", T::UnixEpochMsI64).with_check("placement_epoch >= 1"),
                req("write_fence_state", T::CanonicalText).with_check(
                    "write_fence_state IN ('ACTIVE', 'DRAINING_FREEZE', 'MOVED_READ_ONLY', 'ARCHIVED_READ_ONLY')",
                ),
                req("settings", T::SignedJcsText),
                opt("period_locked_until", T::UnixEpochMsI64),
                opt("deleted_at", T::UnixEpochMsI64),
                req("entity_timezone", T::CanonicalText).with_default("'UTC'", "'UTC'"),
                opt("region_pod", T::CanonicalText),
                ColumnSpec::search_norm(),
                ColumnSpec::unknown_fields(),
            ],
            primary_key: vec!["id"],
            mutability: mut_no_del,
            rls: RlsConfig {
                tenant_scoped: true,
                org_column: "id",
                direction_column: None,
                sensitive_column: None,
                allow_in_sandbox: false,
                shared_nullable_org: false,
                tenant_account_scoped: false,
            },
            indexes: vec![],
            sync_class: SyncClass::ClassCMasterData,
            dialect_scope: DialectScope::DualDb,
            constraints: vec![],
        },
        std_global(
            "core_user",
            vec![
                req("email", T::CanonicalText),
                opt("password_hash", T::CanonicalText),
                req("name", T::CanonicalText),
                req("status", T::CanonicalText),
                opt("external_identity_uuid", T::CanonicalText),
            ],
            vec![],
        ),
        std_tenant(
            "core_membership",
            vec![
                req("user_id", T::PrefixedUlid),
                req("role", T::CanonicalText),
                opt("direction_scope", T::CanonicalText),
                opt("last_active_persona", T::CanonicalText),
            ],
            mut_del,
            RlsConfig::tenant(),
            vec![IndexSpec {
                name: "core_membership_org_user_idx",
                columns: vec!["org_id", "user_id"],
                unique: false,
                where_clause: None,
            }],
        ),
        std_shared(
            "authz_role",
            vec![
                req("version", T::UnixEpochMsI64),
                req("key", T::CanonicalText),
                req("kind", T::CanonicalText),
                req("title", T::CanonicalText),
                opt("cloned_from_role_id", T::PrefixedUlid),
                req("status", T::CanonicalText),
                opt("default_persona", T::CanonicalText),
            ],
            vec![IndexSpec {
                name: "authz_role_org_key_idx",
                columns: vec!["org_id", "key"],
                unique: false,
                where_clause: None,
            }],
        ),
        std_global(
            "authz_ability",
            vec![
                req("version", T::UnixEpochMsI64),
                req("key", T::CanonicalText),
                req("source", T::CanonicalText),
                req("resource_type", T::CanonicalText),
                req("action", T::CanonicalText),
                req("sensitivity", T::CanonicalText),
                req("risk_class", T::CanonicalText),
                req("ai_forbidden", T::BoolFlag),
                req("title", T::CanonicalText),
                req("status", T::CanonicalText),
            ],
            vec![IndexSpec {
                name: "authz_ability_key_uq",
                columns: vec!["key"],
                unique: true,
                where_clause: None,
            }],
        ),
        std_tenant(
            "authz_role_ability",
            vec![
                req("version", T::UnixEpochMsI64),
                req("role_id", T::PrefixedUlid),
                req("ability_id", T::PrefixedUlid),
                opt("condition_axf", T::CanonicalText),
            ],
            mut_del,
            RlsConfig::tenant(),
            vec![],
        ),
        std_tenant(
            "authz_user_role",
            vec![
                req("version", T::UnixEpochMsI64),
                req("user_id", T::PrefixedUlid),
                req("role_id", T::PrefixedUlid),
                req("valid_from", T::UnixEpochMsI64),
                opt("valid_to", T::UnixEpochMsI64),
                req("granted_by", T::CanonicalText),
                req("grant_reason", T::CanonicalText),
            ],
            mut_del,
            RlsConfig::tenant(),
            vec![IndexSpec {
                name: "authz_user_role_org_user_idx",
                columns: vec!["org_id", "user_id"],
                unique: false,
                where_clause: None,
            }],
        ),
        std_shared(
            "authz_policy",
            vec![
                req("version", T::UnixEpochMsI64),
                req("target_kind", T::CanonicalText),
                req("target_key", T::CanonicalText),
                req("condition_axf", T::CanonicalText),
                req("effect", T::CanonicalText),
                req("obligations", T::SignedJcsText),
                req("priority", T::UnixEpochMsI64),
                req("source", T::CanonicalText),
            ],
            vec![],
        ),
        std_tenant(
            "authz_delegation",
            vec![
                req("version", T::UnixEpochMsI64),
                req("from_user_id", T::PrefixedUlid),
                req("to_user_id", T::PrefixedUlid),
                req("scope_kind", T::CanonicalText),
                opt("role_id", T::PrefixedUlid),
                opt("ability_id", T::PrefixedUlid),
                opt("resource_ref", T::CanonicalText),
                req("expires_at", T::UnixEpochMsI64),
                req("granted_at", T::UnixEpochMsI64),
                req("reason", T::CanonicalText),
                opt("revoked_at", T::UnixEpochMsI64),
                opt("revoked_by", T::CanonicalText),
                req("re_delegable", T::BoolFlag),
            ],
            mut_no_del,
            RlsConfig::tenant(),
            vec![],
        ),
        std_tenant(
            "authz_resource_grant",
            vec![
                req("version", T::UnixEpochMsI64),
                req("subject_user_id", T::PrefixedUlid),
                req("edge_kind", T::CanonicalText),
                req("resource_type", T::CanonicalText),
                req("resource_id", T::CanonicalText),
                req("ability_id", T::PrefixedUlid),
                req("granted_by", T::CanonicalText),
                opt("valid_to", T::UnixEpochMsI64),
            ],
            mut_del,
            RlsConfig::tenant(),
            vec![],
        ),
        std_shared(
            "authz_sod_rule",
            vec![
                req("version", T::UnixEpochMsI64),
                req("ability_a_id", T::CanonicalText),
                req("ability_b_id", T::CanonicalText),
                req("severity", T::CanonicalText),
                req("scope", T::CanonicalText),
                req("rationale", T::CanonicalText),
                req("source", T::CanonicalText),
            ],
            vec![],
        ),
        std_tenant(
            "authz_role_review",
            vec![
                req("version", T::UnixEpochMsI64),
                req("role_id", T::PrefixedUlid),
                req("user_role_id", T::PrefixedUlid),
                req("reviewed_by", T::CanonicalText),
                req("reviewed_at", T::UnixEpochMsI64),
                req("verdict", T::CanonicalText),
                req("next_due", T::UnixEpochMsI64),
            ],
            mut_no_del,
            RlsConfig::tenant(),
            vec![],
        ),
        std_tenant(
            "authz_read_audit",
            vec![
                req("version", T::UnixEpochMsI64),
                req("user_id", T::CanonicalText),
                req("actor_kind", T::CanonicalText),
                opt("initiator_user_id", T::CanonicalText),
                req("resource_type", T::CanonicalText),
                req("resource_id", T::CanonicalText),
                req("sensitivity", T::CanonicalText),
                req("occurred_at", T::UnixEpochMsI64),
                req("channel", T::CanonicalText),
                req("row_count", T::UnixEpochMsI64),
            ],
            worm,
            RlsConfig::tenant(),
            vec![IndexSpec {
                name: "authz_read_audit_org_ts_idx",
                columns: vec!["org_id", "occurred_at", "id"],
                unique: false,
                where_clause: None,
            }],
        ),
        std_tenant(
            "authz_approval",
            vec![
                req("version", T::UnixEpochMsI64),
                req("resource_type", T::CanonicalText),
                req("resource_id", T::CanonicalText),
                req("ability_id", T::CanonicalText),
                req("first_approver_id", T::CanonicalText),
                req("first_approved_at", T::UnixEpochMsI64),
                opt("first_approver_staff_epoch", T::UnixEpochMsI64),
                req("required_count", T::UnixEpochMsI64),
                req("status", T::CanonicalText),
                opt("reason", T::CanonicalText),
            ],
            mut_no_del,
            RlsConfig::tenant(),
            vec![],
        ),
        std_tenant(
            "authz_rules_version",
            vec![
                req("version", T::UnixEpochMsI64),
                opt("subject_user_id", T::PrefixedUlid),
                req("bumped_at", T::UnixEpochMsI64),
                req("cause", T::CanonicalText),
            ],
            mut_no_del,
            RlsConfig::tenant(),
            vec![],
        ),
        std_tenant(
            "mode_migration_run",
            vec![
                req("source_installation", T::CanonicalText),
                req("snapshot_digest", T::CanonicalText),
                req("snapshot", T::SignedJcsText),
                req("state", T::CanonicalText),
                req("checkpoint", T::SignedJcsText),
                opt("placement_epoch", T::UnixEpochMsI64),
                opt("xor_table_digest", T::CanonicalText),
            ],
            mut_no_del,
            RlsConfig::tenant(),
            vec![],
        ),
        std_tenant(
            "sync_authority",
            vec![
                req("resource", T::CanonicalText),
                req("node_id", T::CanonicalText),
                req("token", T::CanonicalText),
                req("writer_epoch", T::UnixEpochMsI64),
                req("placement_epoch", T::UnixEpochMsI64),
                req("high_water_effect_seq", T::UnixEpochMsI64),
            ],
            mut_no_del,
            RlsConfig::tenant(),
            vec![],
        ),
        std_tenant(
            "cmd_receipt",
            vec![
                req("command_type", T::CanonicalText),
                req("idempotency_key", T::CanonicalText),
                req("payload_sha256", T::CanonicalText),
                req("status", T::CanonicalText).with_check(
                    "status IN ('IN_PROGRESS', 'COMMITTING', 'AMBIGUOUS', 'COMPLETED')",
                ),
                opt("lease_token", T::CanonicalText),
                opt("lease_until_epoch_secs", T::UnixEpochMsI64),
                opt("status_code", T::UnixEpochMsI64),
                opt("result_json", T::CanonicalText),
                opt("commit_wal_lsn", T::CanonicalText),
                req("updated_at", T::UnixEpochMsI64),
            ],
            mut_no_del,
            RlsConfig::tenant(),
            vec![IndexSpec {
                name: "cmd_receipt_org_idemp_uq",
                columns: vec!["org_id", "idempotency_key"],
                unique: true,
                where_clause: None,
            }],
        ),
    ]
}
