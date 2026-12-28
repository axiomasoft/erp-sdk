//! Document lifecycle state machine, multi-leg balanced posting plans, and posting hooks.

use std::collections::{BTreeMap, BTreeSet};

use erp_sdk_core::{
    BusinessDate, CurrencyCode, DocumentId, Money, PrefixedUlid, ProblemDetails, QtyMicro,
    TenantCtx,
};
use erp_sdk_ports::BoxFuture;
use serde::{Deserialize, Serialize};
use serde_json::Value;

/// Canonical transactional document lifecycle status.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DocumentStatus {
    /// Editable draft.
    Draft,
    /// Passed structural & business validation.
    Validated,
    /// Submitted into an acyclic approval DAG.
    InApproval,
    /// Approved by all required nodes and ready to post.
    Approved,
    /// Committed to the general ledger and registers.
    Posted,
    /// Reversed via exact red-storno compensating entries.
    Reversed,
    /// Archived read-only historical record.
    Archived,
}

impl DocumentStatus {
    /// Returns `true` iff transitioning from `self` to `next` is legal.
    #[must_use]
    pub const fn can_transition_to(self, next: Self) -> bool {
        matches!(
            (self, next),
            (Self::Draft, Self::Validated | Self::Archived)
                | (
                    Self::Validated,
                    Self::Draft | Self::InApproval | Self::Posted | Self::Archived
                )
                | (Self::InApproval, Self::Approved | Self::Draft)
                | (Self::Approved, Self::Posted | Self::Draft)
                | (Self::Posted, Self::Reversed | Self::Archived)
                | (Self::Reversed, Self::Archived)
        )
    }

    /// Validates and returns `next`, failing closed on illegal transitions.
    pub fn transition_to(self, next: Self) -> Result<Self, ProblemDetails> {
        if self.can_transition_to(next) {
            Ok(next)
        } else {
            Err(ProblemDetails::from_code(
                "axioma.workflow.illegal_transition",
                format!("cannot transition document from `{self:?}` to `{next:?}`"),
            )
            .with_status(409))
        }
    }
}

/// Side of a double-entry general ledger leg.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PostingSide {
    /// Debit side (`Dt`).
    Debit,
    /// Credit side (`Ct`).
    Credit,
}

impl PostingSide {
    /// Returns the opposite posting side used for exact reversal entries.
    #[must_use]
    pub const fn opposite(self) -> Self {
        match self {
            Self::Debit => Self::Credit,
            Self::Credit => Self::Debit,
        }
    }
}

/// Single leg inside a balanced multi-leg double-entry journal posting.
///
/// Supports real compound ERP entries such as `Dt 41.01 (1000) + Dt 19.03 (200) = Ct 60.01 (1200)`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LedgerLeg {
    /// Unique immutable leg identifier.
    pub line_id: PrefixedUlid,
    /// Target account code or identifier (e.g. `"41.01"`, `"19.03"`, `"60.01"`).
    pub account_code: String,
    /// Debit or credit side.
    pub side: PostingSide,
    /// Exact strictly positive minor-unit amount.
    pub amount: Money,
    /// Short posting explanation.
    pub memo: String,
    /// Analytical subconto dimensions (e.g. `party_id`, `warehouse_id`, `item_id`).
    pub dimensions: BTreeMap<String, String>,
}

/// Sign of an accumulation register movement.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RegisterSign {
    /// Increases running balance (`+`).
    Receipt,
    /// Decreases running balance (`-`).
    Expense,
}

impl RegisterSign {
    /// Returns the opposite movement sign used for exact reversal deltas.
    #[must_use]
    pub const fn opposite(self) -> Self {
        match self {
            Self::Receipt => Self::Expense,
            Self::Expense => Self::Receipt,
        }
    }
}

/// Signed movement delta emitted into an accumulation register on document post.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AccumulationDelta {
    /// Target accumulation register key.
    pub register_key: String,
    /// Receipt (`+`) or expense (`-`).
    pub sign: RegisterSign,
    /// Grouping dimensions (e.g. `warehouse`, `item`).
    pub dimensions: BTreeMap<String, String>,
    /// Monetary resource deltas.
    pub money_deltas: BTreeMap<String, Money>,
    /// Fixed-scale quantity resource deltas.
    pub qty_deltas: BTreeMap<String, QtyMicro>,
}

/// Effective-dated record written into an information register on document post.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InfoRegisterWrite {
    /// Target info register key.
    pub register_key: String,
    /// Valid-from business date.
    pub valid_from: BusinessDate,
    /// Slice key dimensions.
    pub dimensions: BTreeMap<String, String>,
    /// Stored attribute values.
    pub values: BTreeMap<String, Value>,
}

/// Additive document relation created during posting.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DocumentLinkWrite {
    /// Named relation identifier (e.g. `"purchase_order"`).
    pub link_name: String,
    /// Target entity key (e.g. `"procurement.purchase_order"`).
    pub target_entity: String,
    /// Target record identifier.
    pub target_id: PrefixedUlid,
}

/// Complete atomic posting plan produced by a document posting hook.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PostingCommitPlan {
    /// Source document identifier.
    pub document_id: DocumentId,
    /// Source document kind key.
    pub doc_kind: String,
    /// Economic posting date.
    pub economic_date: BusinessDate,
    /// Compound double-entry general ledger legs (`sum(Debit) == sum(Credit)` per currency).
    pub ledger_legs: Vec<LedgerLeg>,
    /// Accumulation register movements.
    pub accumulation_deltas: Vec<AccumulationDelta>,
    /// Information register writes.
    pub info_writes: Vec<InfoRegisterWrite>,
    /// Cross-document traceability links.
    pub document_links: Vec<DocumentLinkWrite>,
}

fn invalid_posting(detail: impl Into<String>) -> ProblemDetails {
    ProblemDetails::from_code("axioma.workflow.invalid_posting", detail.into()).with_status(422)
}

impl PostingCommitPlan {
    /// Validates unique leg IDs, strictly positive amounts, and checked `i128` double-entry balance
    /// per currency across all ledger legs.
    pub fn validate(&self) -> Result<(), ProblemDetails> {
        let mut seen_ids = BTreeSet::new();
        let mut balances: BTreeMap<CurrencyCode, i128> = BTreeMap::new();

        for leg in &self.ledger_legs {
            if !seen_ids.insert(&leg.line_id) {
                return Err(invalid_posting(format!(
                    "duplicate ledger leg id `{}`",
                    leg.line_id
                )));
            }
            if leg.account_code.trim().is_empty() {
                return Err(invalid_posting("ledger leg account_code must be non-empty"));
            }
            if leg.amount.minor <= 0 {
                return Err(invalid_posting(format!(
                    "ledger leg `{}` amount must be strictly positive",
                    leg.line_id
                )));
            }
            let signed = match leg.side {
                PostingSide::Debit => i128::from(leg.amount.minor),
                PostingSide::Credit => i128::from(leg.amount.minor)
                    .checked_neg()
                    .ok_or_else(|| invalid_posting("ledger leg negation overflow"))?,
            };
            let entry = balances.entry(leg.amount.currency).or_insert(0_i128);
            *entry = entry
                .checked_add(signed)
                .ok_or_else(|| invalid_posting("ledger balance accumulator overflow"))?;
        }

        for (currency, net) in balances {
            if net != 0 {
                return Err(invalid_posting(format!(
                    "unbalanced ledger posting for currency {currency}: net={net}"
                )));
            }
        }

        for delta in &self.accumulation_deltas {
            if delta.register_key.trim().is_empty() {
                return Err(invalid_posting(
                    "accumulation delta register_key must be non-empty",
                ));
            }
            for (k, money) in &delta.money_deltas {
                if money.minor < 0 {
                    return Err(invalid_posting(format!(
                        "accumulation delta `{}.{k}` money must be non-negative (use sign)",
                        delta.register_key
                    )));
                }
            }
            for (k, qty) in &delta.qty_deltas {
                if qty.raw() < 0 {
                    return Err(invalid_posting(format!(
                        "accumulation delta `{}.{k}` qty must be non-negative (use sign)",
                        delta.register_key
                    )));
                }
            }
        }

        for write in &self.info_writes {
            if write.register_key.trim().is_empty() {
                return Err(invalid_posting(
                    "info register write register_key must be non-empty",
                ));
            }
        }
        Ok(())
    }

    /// Generates an exact compensating reversal plan (flips `Debit <-> Credit` and `Receipt <-> Expense`).
    pub fn to_reversal(&self, reversal_date: BusinessDate) -> Result<Self, ProblemDetails> {
        self.validate()?;
        let ledger_legs = self
            .ledger_legs
            .iter()
            .enumerate()
            .map(|(idx, leg)| -> Result<LedgerLeg, ProblemDetails> {
                // Derive a guaranteed-unique deterministic reversal leg ID per index.
                let rev_id = PrefixedUlid::from_parts(
                    "jln",
                    0x5245_565F_0000_u64,
                    0,
                    u64::try_from(idx)
                        .map_err(|_| invalid_posting("reversal leg index overflow"))?
                        .checked_add(1)
                        .ok_or_else(|| invalid_posting("reversal leg index overflow"))?,
                )
                .map_err(|e| invalid_posting(format!("failed to derive reversal leg id: {e}")))?;
                Ok(LedgerLeg {
                    line_id: rev_id,
                    account_code: leg.account_code.clone(),
                    side: leg.side.opposite(),
                    amount: leg.amount,
                    memo: format!("REVERSAL: {}", leg.memo),
                    dimensions: leg.dimensions.clone(),
                })
            })
            .collect::<Result<Vec<_>, _>>()?;

        let accumulation_deltas = self
            .accumulation_deltas
            .iter()
            .map(|d| AccumulationDelta {
                register_key: d.register_key.clone(),
                sign: d.sign.opposite(),
                dimensions: d.dimensions.clone(),
                money_deltas: d.money_deltas.clone(),
                qty_deltas: d.qty_deltas.clone(),
            })
            .collect();

        Ok(Self {
            document_id: self.document_id.clone(),
            doc_kind: self.doc_kind.clone(),
            economic_date: reversal_date,
            ledger_legs,
            accumulation_deltas,
            info_writes: Vec::new(),
            document_links: Vec::new(),
        })
    }

    /// Merges validated legs, deltas, info writes, and links from `other` into `self`.
    pub fn merge_from(&mut self, other: Self) -> Result<(), ProblemDetails> {
        self.ledger_legs.extend(other.ledger_legs);
        self.accumulation_deltas.extend(other.accumulation_deltas);
        self.info_writes.extend(other.info_writes);
        self.document_links.extend(other.document_links);
        self.validate()
    }
}

/// Execution context passed to [`DocumentPostingHook`] implementations.
#[derive(Debug, Clone)]
pub struct PostingContext {
    /// Verified tenant/org/actor context.
    pub tenant_ctx: TenantCtx,
    /// Source document identifier.
    pub document_id: DocumentId,
    /// Source document kind key.
    pub doc_kind: String,
    /// Economic posting date.
    pub economic_date: BusinessDate,
    /// Serialized document header & tabular lines payload.
    pub payload: Value,
}

/// Extension hook participating in document validation, posting, and unposting/reversal.
pub trait DocumentPostingHook: Send + Sync {
    /// Unique hook identifier.
    fn hook_id(&self) -> &str;

    /// Document kind keys handled by this hook.
    fn doc_kinds(&self) -> &[String];

    /// Deterministic ordering priority (lower executes first).
    fn priority(&self) -> i32 {
        100
    }

    /// Optional pre-validation check executed before posting.
    fn before_validate<'a>(
        &'a self,
        _ctx: &'a PostingContext,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        Box::pin(async { Ok(()) })
    }

    /// Builds balanced ledger legs and register deltas for the target document.
    fn build_posting_plan<'a>(
        &'a self,
        ctx: &'a PostingContext,
    ) -> BoxFuture<'a, Result<PostingCommitPlan, ProblemDetails>>;

    /// Optional compensating check executed before reversing a posted document.
    fn on_unpost<'a>(
        &'a self,
        _ctx: &'a PostingContext,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        Box::pin(async { Ok(()) })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validates_multi_leg_vat_posting_and_reversal() -> Result<(), Box<dyn std::error::Error>> {
        let doc_id = DocumentId::from_parts(1, 0, 1);
        let date = BusinessDate::new(2026, 5, 1)?;
        let rub = CurrencyCode::RUB;

        let plan = PostingCommitPlan {
            document_id: doc_id.clone(),
            doc_kind: "trade.goods_receipt".to_owned(),
            economic_date: date,
            ledger_legs: vec![
                LedgerLeg {
                    line_id: PrefixedUlid::from_parts("jln", 1, 0, 1)?,
                    account_code: "41.01".to_owned(),
                    side: PostingSide::Debit,
                    amount: Money::new(100_000, rub)?,
                    memo: "Inventory net".to_owned(),
                    dimensions: BTreeMap::new(),
                },
                LedgerLeg {
                    line_id: PrefixedUlid::from_parts("jln", 1, 0, 2)?,
                    account_code: "19.03".to_owned(),
                    side: PostingSide::Debit,
                    amount: Money::new(20_000, rub)?,
                    memo: "Input VAT".to_owned(),
                    dimensions: BTreeMap::new(),
                },
                LedgerLeg {
                    line_id: PrefixedUlid::from_parts("jln", 1, 0, 3)?,
                    account_code: "60.01".to_owned(),
                    side: PostingSide::Credit,
                    amount: Money::new(120_000, rub)?,
                    memo: "Supplier payable".to_owned(),
                    dimensions: BTreeMap::new(),
                },
            ],
            accumulation_deltas: vec![AccumulationDelta {
                register_key: "trade.stock_balance".to_owned(),
                sign: RegisterSign::Receipt,
                dimensions: BTreeMap::from([("item".to_owned(), "sku_1".to_owned())]),
                money_deltas: BTreeMap::from([("cost".to_owned(), Money::new(100_000, rub)?)]),
                qty_deltas: BTreeMap::from([("qty".to_owned(), QtyMicro(5_000_000))]),
            }],
            info_writes: vec![],
            document_links: vec![],
        };

        plan.validate()?;
        let reversal = plan.to_reversal(BusinessDate::new(2026, 5, 2)?)?;
        reversal.validate()?;
        assert_eq!(reversal.ledger_legs[0].side, PostingSide::Credit);
        assert_eq!(reversal.ledger_legs[2].side, PostingSide::Debit);
        assert_eq!(reversal.accumulation_deltas[0].sign, RegisterSign::Expense);

        let mut unbalanced = plan;
        unbalanced.ledger_legs[2].amount = Money::new(119_999, rub)?;
        assert!(unbalanced.validate().is_err());

        assert!(
            DocumentStatus::Draft
                .transition_to(DocumentStatus::Validated)
                .is_ok()
        );
        assert!(
            DocumentStatus::Draft
                .transition_to(DocumentStatus::Posted)
                .is_err()
        );
        Ok(())
    }
}
