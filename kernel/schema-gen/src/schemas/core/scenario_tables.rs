//! Tenant-owned agent saga progress, immutable step receipts, bank grant terms,
//! and lexical categorization memory table specs.
use crate::{
    LogicalType::{
        BoolFlag, CanonicalText as Text, MoneyMinorI64, PrefixedUlid as Id, SignedJcsText,
        UnixEpochMsI64,
    },
    MutabilityPolicy::{AppendOnlyWorm, MutableTenant},
    TableSpec,
    dual_db_ddl_generator::{opt, req, tbl, uq},
};

/// Install after the agent run, party, bank account and command receipt tables.
#[must_use]
pub fn tables() -> Vec<TableSpec> {
    let mutable = MutableTenant {
        allow_delete: false,
    };
    vec![
        tbl(
            "agt_scenario_runs",
            vec![
                req("run_id", Id),
                req("scenario_code", Text),
                req("plan_jcs", SignedJcsText),
                req("total_steps", MoneyMinorI64).with_check("total_steps BETWEEN 1 AND 64"),
                req("completed_steps", MoneyMinorI64)
                    .with_check("completed_steps BETWEEN 0 AND total_steps"),
                req("status", Text).with_check(
                    "status IN ('running','compensating','compensated','retrying','completed')",
                ),
            ],
            mutable,
            vec![],
        ),
        tbl(
            "agt_idempotency_records",
            vec![
                req("scenario_run_id", Id),
                req("step_id", Text),
                req("direction", Text).with_check("direction IN ('execute','compensate')"),
                req("idempotency_key", Text).with_check("length(idempotency_key) = 64"),
                req("receipt_id", Id),
                req("lease_status", Text)
                    .with_check("lease_status IN ('executed','compensated_tombstone','reversed')"),
                opt("entry_id", Id),
            ],
            AppendOnlyWorm,
            vec![
                uq("agt_step_key_uq", vec!["org_id", "idempotency_key"]),
                uq("agt_step_receipt_uq", vec!["org_id", "receipt_id"]),
            ],
        ),
        tbl(
            "agt_bank_grant_terms",
            vec![
                req("account_id", Id),
                req("grantor_id", Id),
                req("authorization_jcs", SignedJcsText),
                req("expires_at_ms", UnixEpochMsI64),
                req("revoked", BoolFlag),
            ],
            mutable,
            vec![],
        ),
        tbl(
            "org_categorization_memory",
            vec![
                req("party_id", Id),
                req("account_id", Id),
                req("category", Text),
                req("purpose_key", Text),
                req("confirmed_count", MoneyMinorI64).with_check("confirmed_count >= 0"),
            ],
            mutable,
            vec![uq(
                "org_memory_pattern_uq",
                vec![
                    "org_id",
                    "account_id",
                    "party_id",
                    "purpose_key",
                    "category",
                ],
            )],
        ),
    ]
}

/// Foreign-key clauses appended when compiling scenario tables.
#[must_use]
pub fn foreign_keys(table: &str) -> &'static str {
    match table {
        "agt_scenario_runs" => {
            ",\n    FOREIGN KEY (org_id, run_id) REFERENCES agt_run (org_id, id)"
        }
        "agt_idempotency_records" => {
            ",\n    FOREIGN KEY (org_id, scenario_run_id) REFERENCES agt_scenario_runs (org_id, id),\n    FOREIGN KEY (org_id, receipt_id) REFERENCES cmd_receipt (org_id, id)"
        }
        "agt_bank_grant_terms" => {
            ",\n    FOREIGN KEY (org_id, account_id) REFERENCES bnk_account (org_id, id)"
        }
        "org_categorization_memory" => {
            ",\n    FOREIGN KEY (org_id, party_id) REFERENCES party_party (org_id, id),\n    FOREIGN KEY (org_id, account_id) REFERENCES bnk_account (org_id, id)"
        }
        _ => "",
    }
}
