//! Coordinate synchronous edits, delayed formula completions, and row conflicts on a form.
use std::collections::{BTreeMap, BTreeSet};

use axioma_core::{Money, PrefixedUlid};

use crate::domain::form_session::{
    EditReceipt, FormError, FormSession as SessionState, PasteTsvRange,
};
use crate::ports::domain_calculator::{Calculation, DomainCalculator};

/// Classification of a concurrent edit conflict on a stable row key.
#[derive(Clone, Debug, Eq, PartialEq)]
pub enum ConflictKind {
    /// Another author updated the cell after the client's base revision.
    ValueChanged {
        /// Value known at the client's base revision, if present.
        base_value: Option<Money>,
        /// Unapplied amount entered by this client.
        entered_value: Money,
        /// Current authoritative amount on the server revision.
        current_value: Money,
    },
    /// Another author deleted the row; writes must never fall back to a neighbor row.
    RowDeleted {
        /// Value known before deletion, if present.
        base_value: Option<Money>,
        /// Unapplied amount entered by this client.
        entered_value: Money,
    },
}

/// Persistent row-keyed conflict snapshot stored independently of viewport order or sorting.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct RowConflict {
    /// Optional document identifier when the host scopes sessions to a document key.
    pub document_id: Option<PrefixedUlid>,
    /// Stable row identity (never a visual index).
    pub row_id: PrefixedUlid,
    /// Edited field/column key.
    pub field: String,
    /// Revision the client originally based its edit on.
    pub expected_revision: u32,
    /// Authoritative revision observed when the conflict was detected or reopened.
    pub current_revision: u32,
    /// Exact conflict classification separating value updates from row deletions.
    pub kind: ConflictKind,
    /// Always `false` until the user explicitly resolves the latest revision.
    pub consent_valid: bool,
    /// Always `true`: resolving a conflict requires recalculating derived fields and totals.
    pub requires_recalculation: bool,
}

/// Outcome of checking an idempotent edit against committed operations and current revision.
#[derive(Clone, Debug, Eq, PartialEq)]
pub enum EditOutcome {
    /// Edit was applied and recalculated once.
    Applied(EditReceipt),
    /// Operation key was already committed with the exact same binding; no new transition occurred.
    Replayed(EditReceipt),
    /// Revision moved or row was deleted; no automatic version bump was performed.
    Conflict(RowConflict),
}

/// Explicit user decision to resolve a row conflict.
#[derive(Clone, Debug, Eq, PartialEq)]
pub enum ConflictChoice {
    /// Keep this client's entered value on top of the current revision (value-change conflicts only).
    KeepEntered,
    /// Accept the remote author's current value and discard the local entered value.
    AcceptCurrent,
    /// Explicitly restore a deleted row with this client's entered value.
    RestoreDeletedRow,
    /// Explicitly accept deletion of the row without touching any neighbor row.
    ConfirmDeletion,
}

/// Outcome of attempting to resolve a previously opened conflict.
#[derive(Clone, Debug, Eq, PartialEq)]
pub enum ResolveOutcome {
    /// Conflict resolved on the expected revision with a fresh recalculated receipt.
    Resolved(EditReceipt),
    /// A newer revision arrived before resolution; prior consent was cleared and comparison reopened.
    Reopened(RowConflict),
    /// No active conflict exists for the specified `(row_id, field)`.
    MissingConflict,
}

#[derive(Clone, Debug, Eq, PartialEq)]
struct OpBinding {
    row_id: PrefixedUlid,
    field: String,
    value: Money,
    expected_revision: u32,
}

#[derive(Clone, Debug)]
struct CommittedOp {
    binding: OpBinding,
    receipt: EditReceipt,
}

#[derive(Clone, Debug, Eq, PartialEq)]
struct SavedConsent {
    row_id: PrefixedUlid,
    field: String,
    revision: u32,
    value: Money,
}

/// Active form and its domain-specific formula evaluator.
pub struct FormSession<C> {
    state: SessionState,
    calculator: C,
    document_id: Option<PrefixedUlid>,
    scale: Option<u8>,
    revision_offset: u32,
    committed_ops: BTreeMap<PrefixedUlid, CommittedOp>,
    deleted_rows: BTreeSet<PrefixedUlid>,
    last_known_values: BTreeMap<(PrefixedUlid, String), Money>,
    revision_values: BTreeMap<(u32, PrefixedUlid, String), Money>,
    open_conflicts: BTreeMap<(PrefixedUlid, String), RowConflict>,
    saved_consent: Option<SavedConsent>,
}

impl<C: DomainCalculator> FormSession<C> {
    /// Bind a validated document to its calculator.
    pub fn new(state: SessionState, calculator: C) -> Self {
        Self {
            state,
            calculator,
            document_id: None,
            scale: None,
            revision_offset: 0,
            committed_ops: BTreeMap::new(),
            deleted_rows: BTreeSet::new(),
            last_known_values: BTreeMap::new(),
            revision_values: BTreeMap::new(),
            open_conflicts: BTreeMap::new(),
            saved_consent: None,
        }
    }

    /// Attach a stable document key for multi-document isolation checks.
    pub fn with_document_id(mut self, document_id: PrefixedUlid) -> Self {
        self.document_id = Some(document_id);
        self
    }

    /// Access committed state for rendering or persistence.
    pub fn state(&self) -> &SessionState {
        &self.state
    }

    /// Monotonic working revision including deletion transitions.
    pub fn current_revision(&self) -> u32 {
        self.state.sequence().saturating_add(self.revision_offset)
    }

    /// Apply a complete paste as one revision.
    pub fn paste(
        &mut self,
        op: PrefixedUlid,
        range: PasteTsvRange<'_>,
    ) -> Result<EditReceipt, FormError> {
        self.state.apply_t0_atomic(op, range, &self.calculator)
    }

    /// Publish an asynchronous result fenced to its input revision.
    pub fn finish_cascade(
        &mut self,
        generation: u32,
        result: Calculation,
    ) -> Result<EditReceipt, FormError> {
        self.state.apply_t1(generation, result)
    }

    /// Check whether an operation key was already committed before attempting a retry.
    pub fn lookup_operation(&self, op: &PrefixedUlid) -> Option<&EditReceipt> {
        self.committed_ops.get(op).map(|entry| &entry.receipt)
    }

    /// Return `true` if `row_id` was marked deleted by another device or author.
    pub fn is_row_deleted(&self, row_id: &PrefixedUlid) -> bool {
        self.deleted_rows.contains(row_id)
    }

    /// Read the authoritative value for `(row_id, field)` respecting row deletions.
    pub fn live_value(&self, row_id: &PrefixedUlid, field: &str) -> Option<Money> {
        if self.deleted_rows.contains(row_id) {
            return None;
        }
        self.state.rows().get(row_id)?.get(field).copied()
    }

    /// Record explicit user consent for a value at `revision`.
    pub fn record_consent(
        &mut self,
        row_id: PrefixedUlid,
        field: String,
        revision: u32,
        value: Money,
    ) {
        self.saved_consent = Some(SavedConsent {
            row_id,
            field,
            revision,
            value,
        });
    }

    /// Check whether stored consent still matches the current authoritative revision and value.
    pub fn has_valid_consent(&self, row_id: &PrefixedUlid, field: &str) -> bool {
        let Some(consent) = &self.saved_consent else {
            return false;
        };
        consent.row_id == *row_id
            && consent.field == field
            && consent.revision == self.current_revision()
            && self.live_value(row_id, field) == Some(consent.value)
    }

    /// Inspect an open conflict by stable `(row_id, field)` regardless of viewport scroll or sort order.
    pub fn conflict_for(&self, row_id: &PrefixedUlid, field: &str) -> Option<&RowConflict> {
        self.open_conflicts.get(&(row_id.clone(), field.to_owned()))
    }

    /// Apply a single cell edit checked against `client_op_id` idempotency, row existence, and `expected_revision`.
    ///
    /// On a concurrent update or row deletion, returns [`EditOutcome::Conflict`] without advancing the
    /// revision, invalidates any prior consent, and never writes into a neighbor row.
    pub fn apply_edit_checked(
        &mut self,
        op: PrefixedUlid,
        expected_revision: u32,
        row_id: PrefixedUlid,
        field: &str,
        value: Money,
    ) -> Result<EditOutcome, FormError> {
        let binding = OpBinding {
            row_id: row_id.clone(),
            field: field.to_owned(),
            value,
            expected_revision,
        };
        if let Some(existing) = self.committed_ops.get(&op) {
            if existing.binding == binding {
                return Ok(EditOutcome::Replayed(existing.receipt.clone()));
            }
            return Err(FormError::InvalidRange);
        }
        if self.deleted_rows.contains(&row_id) {
            self.invalidate_consent();
            let conflict = self.open_row_deleted_conflict(row_id, field, expected_revision, value);
            return Ok(EditOutcome::Conflict(conflict));
        }
        let Some(row) = self.state.rows().get(&row_id) else {
            return Err(FormError::InvalidRange);
        };
        let current_rev = self.current_revision();
        let current_value = row.get(field).copied();
        if expected_revision != current_rev {
            self.invalidate_consent();
            let base_value = self
                .revision_values
                .get(&(expected_revision, row_id.clone(), field.to_owned()))
                .or_else(|| {
                    self.last_known_values
                        .get(&(row_id.clone(), field.to_owned()))
                })
                .copied()
                .or(current_value);
            let conflict = RowConflict {
                document_id: self.document_id.clone(),
                row_id: row_id.clone(),
                field: field.to_owned(),
                expected_revision,
                current_revision: current_rev,
                kind: ConflictKind::ValueChanged {
                    base_value,
                    entered_value: value,
                    current_value: current_value.unwrap_or_else(|| Money::zero(value.currency)),
                },
                consent_valid: false,
                requires_recalculation: true,
            };
            self.open_conflicts
                .insert((row_id, field.to_owned()), conflict.clone());
            return Ok(EditOutcome::Conflict(conflict));
        }
        let mut receipt = self.commit_single_cell(op.clone(), &row_id, field, value)?;
        receipt.sequence = self.current_revision();
        self.last_known_values
            .insert((row_id.clone(), field.to_owned()), value);
        self.revision_values
            .insert((receipt.sequence, row_id.clone(), field.to_owned()), value);
        // If another user updates the same cell while a conflict is open, reopen it at the new revision
        // and keep consent invalidated rather than silently dropping the pending comparison.
        if let Some(existing) = self.open_conflicts.get_mut(&(row_id, field.to_owned())) {
            let (base_value, entered_value) = match &existing.kind {
                ConflictKind::ValueChanged {
                    base_value,
                    entered_value,
                    ..
                } => (*base_value, *entered_value),
                ConflictKind::RowDeleted {
                    base_value,
                    entered_value,
                } => (*base_value, *entered_value),
            };
            existing.current_revision = receipt.sequence;
            existing.consent_valid = false;
            existing.requires_recalculation = true;
            existing.kind = ConflictKind::ValueChanged {
                base_value,
                entered_value,
                current_value: value,
            };
            self.invalidate_consent();
        }
        self.committed_ops.insert(
            op,
            CommittedOp {
                binding,
                receipt: receipt.clone(),
            },
        );
        Ok(EditOutcome::Applied(receipt))
    }

    /// Record a row deletion from another device/author, invalidating prior consent and reopening any conflict.
    /// Never modifies any neighbor row.
    pub fn mark_row_deleted(
        &mut self,
        op: PrefixedUlid,
        expected_revision: u32,
        row_id: PrefixedUlid,
    ) -> Result<u32, FormError> {
        if !self.state.rows().contains_key(&row_id) {
            return Err(FormError::InvalidRange);
        }
        if self.deleted_rows.contains(&row_id) {
            return Ok(self.current_revision());
        }
        if expected_revision != self.current_revision() {
            return Err(FormError::StaleCascade);
        }
        let snapshot: Vec<(String, Money)> = self
            .state
            .rows()
            .get(&row_id)
            .map(|r| r.iter().map(|(k, v)| (k.clone(), *v)).collect())
            .unwrap_or_default();
        for (field, money) in &snapshot {
            self.last_known_values
                .insert((row_id.clone(), field.clone()), *money);
            self.revision_values
                .insert((expected_revision, row_id.clone(), field.clone()), *money);
        }
        self.deleted_rows.insert(row_id.clone());
        self.revision_offset = self
            .revision_offset
            .checked_add(1)
            .ok_or(FormError::RevisionOverflow)?;
        let new_rev = self.current_revision();
        self.invalidate_consent();
        // Reopen any existing conflict on this row as RowDeleted with cleared consent.
        for ((r, field), conflict) in self.open_conflicts.iter_mut() {
            if *r == row_id {
                let entered_value = match &conflict.kind {
                    ConflictKind::ValueChanged { entered_value, .. }
                    | ConflictKind::RowDeleted { entered_value, .. } => *entered_value,
                };
                let base_value = self
                    .last_known_values
                    .get(&(row_id.clone(), field.clone()))
                    .copied();
                conflict.current_revision = new_rev;
                conflict.consent_valid = false;
                conflict.requires_recalculation = true;
                conflict.kind = ConflictKind::RowDeleted {
                    base_value,
                    entered_value,
                };
            }
        }
        // Record the deletion op key as a synthetic receipt so retries can verify it.
        let receipt = EditReceipt {
            sequence: new_rev,
            cascade_gen: self.state.cascade_gen(),
            ack_client_op_id: op.clone(),
            patch: vec![],
        };
        let fallback_currency = snapshot
            .first()
            .map_or(axioma_core::CurrencyCode::EUR, |(_, m)| m.currency);
        self.committed_ops.insert(
            op,
            CommittedOp {
                binding: OpBinding {
                    row_id,
                    field: "__row_deleted__".into(),
                    value: Money::zero(fallback_currency),
                    expected_revision,
                },
                receipt,
            },
        );
        Ok(new_rev)
    }

    /// Resolve an open conflict against `observed_revision` with mandatory recalculation.
    ///
    /// If the authoritative revision moved again before resolution, invalidates prior consent,
    /// leaves document rows unchanged, and returns [`ResolveOutcome::Reopened`].
    pub fn resolve_conflict(
        &mut self,
        op: PrefixedUlid,
        row_id: PrefixedUlid,
        field: &str,
        observed_revision: u32,
        choice: ConflictChoice,
    ) -> Result<ResolveOutcome, FormError> {
        let key = (row_id.clone(), field.to_owned());
        let Some(existing) = self.open_conflicts.get(&key).cloned() else {
            return Ok(ResolveOutcome::MissingConflict);
        };
        let current_rev = self.current_revision();
        let entered_value = match &existing.kind {
            ConflictKind::ValueChanged { entered_value, .. }
            | ConflictKind::RowDeleted { entered_value, .. } => *entered_value,
        };
        if observed_revision != current_rev || existing.current_revision != current_rev {
            self.invalidate_consent();
            let updated = if self.deleted_rows.contains(&row_id) {
                self.open_row_deleted_conflict(
                    row_id,
                    field,
                    existing.expected_revision,
                    entered_value,
                )
            } else {
                let current_value = self
                    .live_value(&row_id, field)
                    .unwrap_or_else(|| Money::zero(entered_value.currency));
                let base_value = match &existing.kind {
                    ConflictKind::ValueChanged { base_value, .. }
                    | ConflictKind::RowDeleted { base_value, .. } => *base_value,
                };
                let c = RowConflict {
                    document_id: self.document_id.clone(),
                    row_id: row_id.clone(),
                    field: field.to_owned(),
                    expected_revision: existing.expected_revision,
                    current_revision: current_rev,
                    kind: ConflictKind::ValueChanged {
                        base_value,
                        entered_value,
                        current_value,
                    },
                    consent_valid: false,
                    requires_recalculation: true,
                };
                self.open_conflicts.insert(key, c.clone());
                c
            };
            return Ok(ResolveOutcome::Reopened(updated));
        }

        let is_deleted = self.deleted_rows.contains(&row_id);
        let receipt = match choice {
            ConflictChoice::KeepEntered if is_deleted => {
                // Must choose RestoreDeletedRow or ConfirmDeletion explicitly; never touch a neighbor row.
                let c = self.open_row_deleted_conflict(
                    row_id,
                    field,
                    existing.expected_revision,
                    entered_value,
                );
                return Ok(ResolveOutcome::Reopened(c));
            }
            ConflictChoice::KeepEntered => {
                let mut r = self.commit_single_cell(op.clone(), &row_id, field, entered_value)?;
                r.sequence = self.current_revision();
                self.last_known_values.insert(key.clone(), entered_value);
                r
            }
            ConflictChoice::AcceptCurrent if is_deleted => {
                let c = self.open_row_deleted_conflict(
                    row_id,
                    field,
                    existing.expected_revision,
                    entered_value,
                );
                return Ok(ResolveOutcome::Reopened(c));
            }
            ConflictChoice::AcceptCurrent => {
                let current_value = self
                    .live_value(&row_id, field)
                    .unwrap_or_else(|| Money::zero(entered_value.currency));
                let mut r = self.commit_single_cell(op.clone(), &row_id, field, current_value)?;
                r.sequence = self.current_revision();
                self.last_known_values.insert(key.clone(), current_value);
                r
            }
            ConflictChoice::RestoreDeletedRow => {
                self.deleted_rows.remove(&row_id);
                let mut r = self.commit_single_cell(op.clone(), &row_id, field, entered_value)?;
                r.sequence = self.current_revision();
                self.last_known_values.insert(key.clone(), entered_value);
                r
            }
            ConflictChoice::ConfirmDeletion => {
                self.invalidate_consent();
                EditReceipt {
                    sequence: current_rev,
                    cascade_gen: self.state.cascade_gen(),
                    ack_client_op_id: op.clone(),
                    patch: vec![],
                }
            }
        };
        self.open_conflicts.remove(&key);
        self.committed_ops.insert(
            op,
            CommittedOp {
                binding: OpBinding {
                    row_id,
                    field: field.to_owned(),
                    value: entered_value,
                    expected_revision: current_rev,
                },
                receipt: receipt.clone(),
            },
        );
        Ok(ResolveOutcome::Resolved(receipt))
    }

    fn invalidate_consent(&mut self) {
        self.saved_consent = None;
    }

    fn open_row_deleted_conflict(
        &mut self,
        row_id: PrefixedUlid,
        field: &str,
        expected_revision: u32,
        entered_value: Money,
    ) -> RowConflict {
        let base_value = self
            .last_known_values
            .get(&(row_id.clone(), field.to_owned()))
            .copied();
        let conflict = RowConflict {
            document_id: self.document_id.clone(),
            row_id: row_id.clone(),
            field: field.to_owned(),
            expected_revision,
            current_revision: self.current_revision(),
            kind: ConflictKind::RowDeleted {
                base_value,
                entered_value,
            },
            consent_valid: false,
            requires_recalculation: true,
        };
        self.open_conflicts
            .insert((row_id, field.to_owned()), conflict.clone());
        conflict
    }

    fn state_scale(&mut self) -> Result<u8, FormError> {
        if let Some(scale) = self.scale {
            return Ok(scale);
        }
        let value = serde_json::to_value(&self.state).map_err(|_| FormError::StateEncoding)?;
        let scale = value
            .get("scale")
            .and_then(serde_json::Value::as_u64)
            .and_then(|s| u8::try_from(s).ok())
            .ok_or(FormError::StateEncoding)?;
        self.scale = Some(scale);
        Ok(scale)
    }

    fn commit_single_cell(
        &mut self,
        op: PrefixedUlid,
        row_id: &PrefixedUlid,
        field: &str,
        value: Money,
    ) -> Result<EditReceipt, FormError> {
        let scale = self.state_scale()?;
        let tsv = format_minor_decimal(value.minor, scale);
        let rows = [row_id.clone()];
        let columns = [field];
        self.state.apply_t0_atomic(
            op,
            PasteTsvRange {
                rows: &rows,
                columns: &columns,
                tsv: &tsv,
            },
            &self.calculator,
        )
    }
}

fn format_minor_decimal(minor: i64, scale: u8) -> String {
    let neg = minor < 0;
    let abs = minor.unsigned_abs();
    let sign = if neg { "-" } else { "" };
    if scale == 0 {
        return format!("{sign}{abs}");
    }
    let divisor = 10u128.pow(u32::from(scale));
    let whole = u128::from(abs) / divisor;
    let frac = u128::from(abs) % divisor;
    format!("{sign}{whole}.{frac:0width$}", width = usize::from(scale))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::domain::{
        catalog_guard::{CatalogError, CatalogGuard},
        form_session::{DirtyConeDag, DocumentRows},
        grid_window::{
            GridCell, GridCursor, GridRow, GridSnapshot, GridWindowDto, SeekIndex,
            SelectionSummaryDto,
        },
    };
    use crate::ports::domain_calculator::{AccumulatorView, DocState};
    use axioma_core::canonicalize_jcs_bytes;
    use axioma_core::{
        CurrencyCode, MAX_GL_MINOR, Money, MoneyError, RationalRate, RoundingMode, WireMoney,
        apply_rational_rate,
    };
    use serde_json::json;
    use std::collections::BTreeMap;

    const CCY: CurrencyCode = CurrencyCode::EUR;
    type TestResult = Result<(), String>;

    fn id(prefix: &str, n: u64) -> Result<PrefixedUlid, String> {
        PrefixedUlid::from_parts(prefix, 0, 0, n).map_err(|e| e.to_string())
    }

    /// A ten percent fee, evaluated only when its input is dirty.
    struct Fee;
    impl DomainCalculator for Fee {
        fn recalculate_t0(
            &self,
            doc: &DocState<'_>,
            cone: &[String],
            accumulators: &AccumulatorView<'_>,
        ) -> Result<Calculation, FormError> {
            let mut result = Calculation::default();
            if cone.iter().any(|column| column == "fee") {
                for (id, field) in doc.edited().keys() {
                    let amount = doc.value(id, field).ok_or(FormError::InvalidRange)?;
                    let fee = apply_rational_rate(
                        amount.minor,
                        RationalRate::new(1, 10)?,
                        RoundingMode::HalfUp,
                    )?;
                    result
                        .patch
                        .insert((id.clone(), "fee".into()), Money::new(fee, CCY)?);
                }
                result.accumulators.insert(
                    "fee_basis".into(),
                    accumulators.total("price").ok_or(FormError::InvalidRange)?,
                );
            }
            Ok(result)
        }
    }

    #[test]
    fn form_grid_smoke_tsv_edit_cycle_and_overflow_atomic() -> TestResult {
        let edges = [("price".into(), "fee".into())];
        assert!(matches!(
            DirtyConeDag::new(
                edges
                    .clone()
                    .into_iter()
                    .chain([("fee".into(), "price".into())])
            ),
            Err(FormError::CyclicFormulaDep)
        ));
        let dag = DirtyConeDag::new(edges).map_err(|e| format!("{e:?}"))?;
        let ids = [id("row", 1)?, id("row", 2)?];
        let rows: DocumentRows = ids
            .iter()
            .cloned()
            .map(|id| (id, BTreeMap::new()))
            .collect();
        let state = SessionState::new(rows, CCY, 2, dag).map_err(|e| format!("{e:?}"))?;
        let mut session = FormSession::new(state, Fee);
        let op = id("cmd", 1)?;
        let range = |tsv| PasteTsvRange {
            rows: &ids,
            columns: &["price"],
            tsv,
        };
        let receipt = session
            .paste(op.clone(), range("12,345\r\n-1.005\r\n"))
            .map_err(|e| format!("{e:?}"))?;
        assert_eq!(
            (
                receipt.sequence,
                receipt.cascade_gen,
                &receipt.ack_client_op_id
            ),
            (1, 1, &op)
        );
        let state = session.state();
        assert_eq!(state.rows()[&ids[0]]["price"].minor, 1235);
        assert_eq!(state.rows()[&ids[1]]["price"].minor, -101);
        assert_eq!(state.rows()[&ids[0]]["fee"].minor, 124);
        assert_eq!(state.rows()[&ids[1]]["fee"].minor, -10);
        assert_eq!(
            state.accumulators().total("price").map(|m| m.minor),
            Some(1134)
        );
        assert_eq!(
            state
                .accumulators()
                .calculated("fee_basis")
                .map(|m| m.minor),
            Some(1134)
        );
        let wire = serde_json::to_value(&receipt.patch).map_err(|e| e.to_string())?;
        assert_eq!(
            wire[0],
            json!({"op":"add","path":format!("/rows/{}/fee", ids[0]),"value":{"currency":"EUR","minor":"124"}})
        );
        assert_eq!(wire.as_array().map(Vec::len), Some(4));

        let before = state.rows().clone();
        let totals = canonicalize_jcs_bytes(state.accumulators()).map_err(|e| e.to_string())?;
        let errors = session.paste(id("cmd", 2)?, range("9999999999999.99\n0.01"));
        assert_eq!(
            errors,
            Err(FormError::Money(MoneyError::AmountOutOfRange(
                MAX_GL_MINOR + 1
            )))
        );
        assert_eq!(
            session.finish_cascade(0, Calculation::default()),
            Err(FormError::StaleCascade)
        );
        assert_eq!(session.state().rows(), &before);
        assert_eq!(
            canonicalize_jcs_bytes(session.state().accumulators()).map_err(|e| e.to_string())?,
            totals
        );
        assert_eq!(
            (
                session.state().sequence(),
                session.state().cascade_gen(),
                session.state().ack_client_op_id()
            ),
            (1, 1, Some(&op))
        );
        let mut delayed = Calculation::default();
        delayed
            .patch
            .insert((ids[1].clone(), "fee".into()), Money::zero(CCY));
        let follow = session
            .finish_cascade(1, delayed)
            .map_err(|e| format!("{e:?}"))?;
        assert_eq!(
            (follow.sequence, follow.cascade_gen, follow.ack_client_op_id),
            (2, 1, op)
        );
        assert_eq!(
            session.state().accumulators().total("fee").map(|m| m.minor),
            Some(124)
        );
        Ok(())
    }

    #[test]
    fn form_grid_smoke_catalog_guard_and_grid_window_jcs() -> TestResult {
        let catalog = CatalogGuard::from_schema().map_err(|e| format!("{e:?}"))?;
        let kpi =
            json!({"id":"balance","component":"AfKpi","label":"Balance","metricKey":"balance"});
        let page = json!({"id":"root","component":"AfPage","children":[kpi]});
        let schema = |root| axioma_ports::UiSchemaDocument {
            form_key: "grid".into(),
            version: 1,
            schema_sha256: String::new(),
            schema_json: json!({"root": root}),
        };
        assert_eq!(catalog.validate_document(&schema(page)), Ok(()));
        assert_eq!(
            catalog.validate_document(&schema(
                json!({"component":"AfPage","children":[{"component":"AfField"}]})
            )),
            Err(CatalogError::IllegalEdge)
        );
        let key = GridCursor {
            sort_key: "a|b".into(),
            ulid: id("row", 1)?,
        };
        let cells =
            BTreeMap::from([("balance".into(), GridCell::Money(WireMoney::new(1235, CCY)))]);
        let snapshot = GridSnapshot {
            query_epoch: 7,
            pinned_watermark: 9_007_199_254_740_993,
        };
        let page = axioma_ports::QueryPage {
            data: json!([GridRow {
                key: key.clone(),
                cells: cells.clone()
            }]),
            next_cursor: Some(format!("a|b|{}", key.ulid)),
        };
        let window = GridWindowDto::from_query_page(snapshot, page, vec![cells])?;
        let bytes = canonicalize_jcs_bytes(&window).map_err(|e| e.to_string())?;
        let mut json: serde_json::Value =
            serde_json::from_slice(&bytes).map_err(|e| e.to_string())?;
        assert_eq!(
            json["rows"][0]["cells"]["balance"],
            json!({"currency":"EUR","minor":"1235"})
        );
        assert_eq!(json["pinnedWatermark"], "9007199254740993");
        let decoded: GridWindowDto = serde_json::from_slice(&bytes).map_err(|e| e.to_string())?;
        assert_eq!(decoded, window);
        assert_eq!(
            canonicalize_jcs_bytes(&decoded).map_err(|e| e.to_string())?,
            bytes
        );
        let mut oversized = json.clone();
        let row = &oversized["rows"][0];
        oversized["rows"] = json!(vec![row; crate::domain::grid_window::MAX_WINDOW_ROWS + 1]);
        assert!(serde_json::from_value::<GridWindowDto>(oversized).is_err());
        json["pinnedFooterRows"] = json!([{}, {}, {}]);
        assert!(serde_json::from_value::<GridWindowDto>(json).is_err());
        let mut seek = SeekIndex::new(snapshot);
        seek.record(99_998, &window)?;
        assert_eq!(seek.at_or_before(snapshot, 100_000), Some((99_999, &key)));
        assert_eq!(
            seek.at_or_before(
                GridSnapshot {
                    query_epoch: 8,
                    ..snapshot
                },
                100_000
            ),
            None
        );
        let summary = SelectionSummaryDto::calculate(CCY, [-2, -3].map(|n| WireMoney::new(n, CCY)))
            .map_err(|e| e.to_string())?;
        assert_eq!(summary.sum.minor, -5);
        assert_eq!(summary.average, Some(WireMoney::new(-3, CCY)));
        Ok(())
    }

    fn eur(minor: i64) -> Result<Money, String> {
        Money::new(minor, CCY).map_err(|e| e.to_string())
    }

    fn make_session(
        doc_n: u64,
        row_nums: &[u64],
    ) -> Result<(FormSession<Fee>, Vec<PrefixedUlid>), String> {
        let dag =
            DirtyConeDag::new([("price".into(), "fee".into())]).map_err(|e| format!("{e:?}"))?;
        let ids: Vec<_> = row_nums
            .iter()
            .map(|n| id("row", *n))
            .collect::<Result<_, _>>()?;
        let rows: DocumentRows = ids.iter().cloned().map(|r| (r, BTreeMap::new())).collect();
        let state = SessionState::new(rows, CCY, 2, dag).map_err(|e| format!("{e:?}"))?;
        let session = FormSession::new(state, Fee).with_document_id(id("doc", doc_n)?);
        Ok((session, ids))
    }

    #[test]
    fn row_conflict_idempotent_recovery_and_consent_invalidation() -> TestResult {
        // O10: Recover a lost response for the same client_op_id once, then handle a foreign price edit.
        let (mut session_a, rows_a) = make_session(1, &[1, 2])?;
        let (mut session_b, rows_b) = make_session(2, &[101, 102])?;
        let r1 = rows_a[0].clone();
        let r2 = rows_a[1].clone();

        // Seed rows so A has r1=100.00, r2=240.00 and B has r101=7.00, r102=8.00.
        let seed_a = session_a
            .paste(
                id("cmd", 1)?,
                PasteTsvRange {
                    rows: &rows_a,
                    columns: &["price"],
                    tsv: "100.00\n240.00",
                },
            )
            .map_err(|e| format!("{e:?}"))?;
        assert_eq!(seed_a.sequence, 1);
        session_b
            .paste(
                id("cmd", 1)?,
                PasteTsvRange {
                    rows: &rows_b,
                    columns: &["price"],
                    tsv: "7.00\n8.00",
                },
            )
            .map_err(|e| format!("{e:?}"))?;

        // First edit on r2 at rev 1 -> commits once to rev 2; pretend the response was lost.
        let op_first = id("cmd", 2)?;
        let val_first = eur(24050)?;
        let first = session_a
            .apply_edit_checked(op_first.clone(), 1, r2.clone(), "price", val_first)
            .map_err(|e| format!("{e:?}"))?;
        let EditOutcome::Applied(first_receipt) = first else {
            return Err("expected Applied outcome".into());
        };
        assert_eq!(first_receipt.sequence, 2);
        assert_eq!(session_a.current_revision(), 2);

        // Recovery checks key before retrying: same key + same binding replays rev 2 once.
        assert_eq!(session_a.lookup_operation(&op_first), Some(&first_receipt));
        let replay = session_a
            .apply_edit_checked(op_first.clone(), 1, r2.clone(), "price", val_first)
            .map_err(|e| format!("{e:?}"))?;
        assert_eq!(replay, EditOutcome::Replayed(first_receipt.clone()));
        assert_eq!(session_a.current_revision(), 2);

        // Reusing the committed key with a different value is rejected.
        assert_eq!(
            session_a.apply_edit_checked(op_first, 1, r2.clone(), "price", eur(99900)?,),
            Err(FormError::InvalidRange)
        );

        // Record prior consent on rev 2, then let another author update r2.price -> rev 3.
        session_a.record_consent(r2.clone(), "price".into(), 2, val_first);
        assert!(session_a.has_valid_consent(&r2, "price"));
        let other = session_a
            .apply_edit_checked(id("cmd", 3)?, 2, r2.clone(), "price", eur(30000)?)
            .map_err(|e| format!("{e:?}"))?;
        assert!(matches!(other, EditOutcome::Applied(r) if r.sequence == 3));

        // Second edit based on stale rev 2 does NOT advance to rev 4 automatically; consent is cleared.
        let entered = eur(25000)?;
        let conflict = session_a
            .apply_edit_checked(id("cmd", 4)?, 2, r2.clone(), "price", entered)
            .map_err(|e| format!("{e:?}"))?;
        let EditOutcome::Conflict(c) = conflict else {
            return Err("expected Conflict on stale revision".into());
        };
        assert_eq!(session_a.current_revision(), 3);
        assert!(!session_a.has_valid_consent(&r2, "price"));
        assert!(!c.consent_valid);
        assert!(c.requires_recalculation);
        assert_eq!(
            c.kind,
            ConflictKind::ValueChanged {
                base_value: Some(val_first),
                entered_value: entered,
                current_value: eur(30000)?,
            }
        );

        // A newer revision arrives before resolution -> resolve_conflict reopens instead of overwriting.
        session_a
            .apply_edit_checked(id("cmd", 5)?, 3, r2.clone(), "price", eur(31000)?)
            .map_err(|e| format!("{e:?}"))?;
        let reopened = session_a
            .resolve_conflict(
                id("cmd", 6)?,
                r2.clone(),
                "price",
                3,
                ConflictChoice::KeepEntered,
            )
            .map_err(|e| format!("{e:?}"))?;
        let ResolveOutcome::Reopened(reopened_conflict) = reopened else {
            return Err("expected Reopened when revision moved again".into());
        };
        assert_eq!(reopened_conflict.current_revision, 4);
        assert_eq!(session_a.live_value(&r2, "price"), Some(eur(31000)?));

        // Resolve explicitly on rev 4 with recalculation of derived `fee`.
        let resolved = session_a
            .resolve_conflict(
                id("cmd", 7)?,
                r2.clone(),
                "price",
                4,
                ConflictChoice::KeepEntered,
            )
            .map_err(|e| format!("{e:?}"))?;
        let ResolveOutcome::Resolved(receipt) = resolved else {
            return Err("expected Resolved on current revision".into());
        };
        assert_eq!(receipt.sequence, 5);
        assert_eq!(session_a.live_value(&r2, "price"), Some(entered));
        assert_eq!(session_a.live_value(&r2, "fee"), Some(eur(2500)?));
        assert_eq!(session_a.live_value(&r1, "price"), Some(eur(10000)?));

        // Document B stayed completely isolated.
        assert_eq!(session_b.current_revision(), 1);
        assert_eq!(session_b.live_value(&rows_b[1], "price"), Some(eur(800)?));
        Ok(())
    }

    #[test]
    fn row_deletion_conflict_never_writes_neighbor_row_and_supports_explicit_restore() -> TestResult
    {
        // O14: Conflict persists by row key, deletion separates from value change, neighbor row untouched.
        let (mut session, rows) = make_session(10, &[10, 20])?;
        let neighbor = rows[0].clone();
        let target = rows[1].clone();

        session
            .paste(
                id("cmd", 1)?,
                PasteTsvRange {
                    rows: &rows,
                    columns: &["price"],
                    tsv: "100.00\n200.00",
                },
            )
            .map_err(|e| format!("{e:?}"))?;
        session.record_consent(target.clone(), "price".into(), 1, eur(20000)?);

        // Second device deletes target row at rev 1 -> rev 2.
        let del_rev = session
            .mark_row_deleted(id("cmd", 2)?, 1, target.clone())
            .map_err(|e| format!("{e:?}"))?;
        assert_eq!(del_rev, 2);
        assert!(session.is_row_deleted(&target));
        assert_eq!(session.live_value(&target, "price"), None);
        assert!(!session.has_valid_consent(&target, "price"));
        // Neighbor row is completely untouched.
        assert_eq!(session.live_value(&neighbor, "price"), Some(eur(10000)?));

        // First device tries to edit deleted row -> RowDeleted conflict, zero write to neighbor row.
        let entered = eur(24050)?;
        let out = session
            .apply_edit_checked(id("cmd", 3)?, 1, target.clone(), "price", entered)
            .map_err(|e| format!("{e:?}"))?;
        let EditOutcome::Conflict(c) = out else {
            return Err("expected RowDeleted conflict".into());
        };
        assert_eq!(
            c.kind,
            ConflictKind::RowDeleted {
                base_value: Some(eur(20000)?),
                entered_value: entered,
            }
        );
        // Conflict remains addressable by stable ULID regardless of sorting/scrolling.
        assert_eq!(session.conflict_for(&target, "price"), Some(&c));
        assert_eq!(session.live_value(&neighbor, "price"), Some(eur(10000)?));

        // KeepEntered on a deleted row is rejected and reopens as RowDeleted.
        let kept = session
            .resolve_conflict(
                id("cmd", 4)?,
                target.clone(),
                "price",
                2,
                ConflictChoice::KeepEntered,
            )
            .map_err(|e| format!("{e:?}"))?;
        assert!(
            matches!(kept, ResolveOutcome::Reopened(rc) if matches!(rc.kind, ConflictKind::RowDeleted { .. }))
        );
        assert_eq!(session.live_value(&neighbor, "price"), Some(eur(10000)?));

        // Explicit RestoreDeletedRow re-inserts the row and recalculates `fee` on monotonic rev 3.
        let restored = session
            .resolve_conflict(
                id("cmd", 5)?,
                target.clone(),
                "price",
                2,
                ConflictChoice::RestoreDeletedRow,
            )
            .map_err(|e| format!("{e:?}"))?;
        let ResolveOutcome::Resolved(receipt) = restored else {
            return Err("expected Resolved on RestoreDeletedRow".into());
        };
        assert_eq!(receipt.sequence, 3);
        assert_eq!(session.current_revision(), 3);
        assert!(!session.is_row_deleted(&target));
        assert_eq!(session.live_value(&target, "price"), Some(entered));
        assert_eq!(session.live_value(&target, "fee"), Some(eur(2405)?));
        assert_eq!(session.live_value(&neighbor, "price"), Some(eur(10000)?));
        assert_eq!(session.conflict_for(&target, "price"), None);
        Ok(())
    }
}
