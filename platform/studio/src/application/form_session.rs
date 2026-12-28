//! Coordinate synchronous edits, delayed formula completions, and row conflicts on a form.
use std::collections::BTreeMap;

use erp_sdk_core::{Money, MoneyError, PrefixedUlid};

use crate::domain::form_session::{
    CellPatch, DocumentRows, EditReceipt, FormError, FormSession as SessionState, PasteTsvRange,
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
enum OpKind {
    Paste {
        rows: Vec<PrefixedUlid>,
        columns: Vec<String>,
        tsv: String,
    },
    EditCell {
        row_id: PrefixedUlid,
        field: String,
        value: Money,
        expected_revision: u32,
    },
    DeleteRow {
        row_id: PrefixedUlid,
        expected_revision: u32,
    },
    ResolveConflict {
        row_id: PrefixedUlid,
        field: String,
        observed_revision: u32,
        choice: ConflictChoice,
    },
}

#[derive(Clone, Debug)]
struct CommittedOp {
    binding: OpKind,
    receipt: EditReceipt,
}

#[derive(Clone, Debug)]
enum RevisionDiff {
    Initial(DocumentRows),
    Changed {
        cells: BTreeMap<(PrefixedUlid, String), Money>,
        deleted_row: Option<PrefixedUlid>,
        restored_row: Option<(PrefixedUlid, BTreeMap<String, Money>)>,
    },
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
    committed_ops: BTreeMap<PrefixedUlid, CommittedOp>,
    deleted_row_snapshots: BTreeMap<PrefixedUlid, BTreeMap<String, Money>>,
    revision_history: BTreeMap<u32, RevisionDiff>,
    open_conflicts: BTreeMap<(PrefixedUlid, String), RowConflict>,
    saved_consent: Option<SavedConsent>,
}

impl<C: DomainCalculator> FormSession<C> {
    /// Bind a validated document to its calculator.
    pub fn new(state: SessionState, calculator: C) -> Self {
        let mut revision_history = BTreeMap::new();
        revision_history.insert(
            state.sequence(),
            RevisionDiff::Initial(state.rows().clone()),
        );
        Self {
            state,
            calculator,
            document_id: None,
            committed_ops: BTreeMap::new(),
            deleted_row_snapshots: BTreeMap::new(),
            revision_history,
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

    /// Monotonic working revision synchronized directly with domain state.
    pub fn current_revision(&self) -> u32 {
        self.state.sequence()
    }

    /// Apply a complete paste as one revision, enforcing `op` idempotency across all session operations.
    pub fn paste(
        &mut self,
        op: PrefixedUlid,
        range: PasteTsvRange<'_>,
    ) -> Result<EditReceipt, FormError> {
        let binding = OpKind::Paste {
            rows: range.rows.to_vec(),
            columns: range.columns.iter().map(|c| (*c).to_owned()).collect(),
            tsv: range.tsv.to_owned(),
        };
        if let Some(existing) = self.committed_ops.get(&op) {
            if existing.binding == binding {
                return Ok(existing.receipt.clone());
            }
            return Err(FormError::InvalidRange);
        }
        let receipt = self
            .state
            .apply_t0_atomic(op.clone(), range, &self.calculator)?;
        self.record_receipt_diff(&receipt, None, None);
        self.committed_ops.insert(
            op,
            CommittedOp {
                binding,
                receipt: receipt.clone(),
            },
        );
        Ok(receipt)
    }

    /// Publish an asynchronous result fenced to its input revision.
    pub fn finish_cascade(
        &mut self,
        generation: u32,
        result: Calculation,
    ) -> Result<EditReceipt, FormError> {
        let receipt = self.state.apply_t1(generation, result)?;
        self.record_receipt_diff(&receipt, None, None);
        Ok(receipt)
    }

    /// Check whether an operation key was already committed before attempting a retry.
    pub fn lookup_operation(&self, op: &PrefixedUlid) -> Option<&EditReceipt> {
        self.committed_ops.get(op).map(|entry| &entry.receipt)
    }

    /// Return `true` if `row_id` was deleted and is absent from the authoritative document state.
    pub fn is_row_deleted(&self, row_id: &PrefixedUlid) -> bool {
        self.deleted_row_snapshots.contains_key(row_id) && !self.state.rows().contains_key(row_id)
    }

    /// Read the authoritative value for `(row_id, field)` directly from committed domain state.
    pub fn live_value(&self, row_id: &PrefixedUlid, field: &str) -> Option<Money> {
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

    /// Apply a single cell edit checked against `client_op_id` idempotency, currency, row existence,
    /// and `expected_revision`.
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
        let binding = OpKind::EditCell {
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
        self.validate_input_money(value)?;
        if field.is_empty() {
            return Err(FormError::InvalidRange);
        }
        if self.is_row_deleted(&row_id) {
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
            let base_value = self.value_at_revision(expected_revision, &row_id, field);
            let conflict = RowConflict {
                document_id: self.document_id.clone(),
                row_id: row_id.clone(),
                field: field.to_owned(),
                expected_revision,
                current_revision: current_rev,
                kind: ConflictKind::ValueChanged {
                    base_value,
                    entered_value: value,
                    current_value: current_value
                        .unwrap_or_else(|| Money::zero(self.state.currency())),
                },
                consent_valid: false,
                requires_recalculation: true,
            };
            self.open_conflicts
                .insert((row_id, field.to_owned()), conflict.clone());
            return Ok(EditOutcome::Conflict(conflict));
        }
        let receipt = self.state.apply_single_cell_checked(
            op.clone(),
            &row_id,
            field,
            value,
            &self.calculator,
        )?;
        self.record_receipt_diff(&receipt, None, None);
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

    /// Record a row deletion from another device/author directly in domain state, updating column totals,
    /// invalidating prior consent, and reopening any conflict on the deleted row.
    /// Never modifies any neighbor row.
    pub fn mark_row_deleted(
        &mut self,
        op: PrefixedUlid,
        expected_revision: u32,
        row_id: PrefixedUlid,
    ) -> Result<u32, FormError> {
        let binding = OpKind::DeleteRow {
            row_id: row_id.clone(),
            expected_revision,
        };
        if let Some(existing) = self.committed_ops.get(&op) {
            if existing.binding == binding {
                return Ok(existing.receipt.sequence);
            }
            return Err(FormError::InvalidRange);
        }
        if self.is_row_deleted(&row_id) {
            if expected_revision != self.current_revision() {
                return Err(FormError::StaleCascade);
            }
            return Ok(self.current_revision());
        }
        let Some(old_row) = self.state.rows().get(&row_id).cloned() else {
            return Err(FormError::InvalidRange);
        };
        if expected_revision != self.current_revision() {
            return Err(FormError::StaleCascade);
        }
        let receipt = self.state.remove_row(op.clone(), &row_id)?;
        let new_rev = receipt.sequence;
        self.deleted_row_snapshots.insert(row_id.clone(), old_row);
        self.record_receipt_diff(&receipt, Some(row_id.clone()), None);
        self.invalidate_consent();
        // Reopen any existing conflict on this row as RowDeleted with cleared consent and exact base value.
        let keys_to_reopen: Vec<(PrefixedUlid, String)> = self
            .open_conflicts
            .keys()
            .filter(|(r, _)| *r == row_id)
            .cloned()
            .collect();
        for key in keys_to_reopen {
            let (base_value, entered_value) = match self.open_conflicts.get(&key) {
                Some(conflict) => {
                    let entered = match &conflict.kind {
                        ConflictKind::ValueChanged { entered_value, .. }
                        | ConflictKind::RowDeleted { entered_value, .. } => *entered_value,
                    };
                    let base = self.value_at_revision(conflict.expected_revision, &key.0, &key.1);
                    (base, entered)
                }
                None => continue,
            };
            if let Some(conflict) = self.open_conflicts.get_mut(&key) {
                conflict.current_revision = new_rev;
                conflict.consent_valid = false;
                conflict.requires_recalculation = true;
                conflict.kind = ConflictKind::RowDeleted {
                    base_value,
                    entered_value,
                };
            }
        }
        self.committed_ops
            .insert(op, CommittedOp { binding, receipt });
        Ok(new_rev)
    }

    /// Resolve an open conflict against `observed_revision` with mandatory recalculation.
    ///
    /// Checks `op` idempotency before inspecting open conflicts so retries return the original receipt.
    /// Validates compatibility between `choice` and conflict kind, and restores deleted rows atomically.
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
        let binding = OpKind::ResolveConflict {
            row_id: row_id.clone(),
            field: field.to_owned(),
            observed_revision,
            choice: choice.clone(),
        };
        if let Some(existing) = self.committed_ops.get(&op) {
            if existing.binding == binding {
                return Ok(ResolveOutcome::Resolved(existing.receipt.clone()));
            }
            return Err(FormError::InvalidRange);
        }
        let key = (row_id.clone(), field.to_owned());
        let Some(existing) = self.open_conflicts.get(&key).cloned() else {
            return Ok(ResolveOutcome::MissingConflict);
        };
        let current_rev = self.current_revision();
        let entered_value = match &existing.kind {
            ConflictKind::ValueChanged { entered_value, .. }
            | ConflictKind::RowDeleted { entered_value, .. } => *entered_value,
        };
        self.validate_input_money(entered_value)?;
        let is_deleted = self.is_row_deleted(&row_id);
        if observed_revision != current_rev || existing.current_revision != current_rev {
            self.invalidate_consent();
            let updated = if is_deleted {
                self.open_row_deleted_conflict(
                    row_id,
                    field,
                    existing.expected_revision,
                    entered_value,
                )
            } else {
                let current_value = self
                    .live_value(&row_id, field)
                    .unwrap_or_else(|| Money::zero(self.state.currency()));
                let base_value = self.value_at_revision(existing.expected_revision, &row_id, field);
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

        let receipt = match (is_deleted, &choice) {
            (true, ConflictChoice::KeepEntered | ConflictChoice::AcceptCurrent) => {
                // Must choose RestoreDeletedRow or ConfirmDeletion explicitly; never touch a neighbor row.
                self.invalidate_consent();
                let c = self.open_row_deleted_conflict(
                    row_id,
                    field,
                    existing.expected_revision,
                    entered_value,
                );
                return Ok(ResolveOutcome::Reopened(c));
            }
            (false, ConflictChoice::RestoreDeletedRow | ConflictChoice::ConfirmDeletion) => {
                // Incompatible choice for a live-row value conflict; keep conflict open without mutating state.
                self.invalidate_consent();
                let current_value = self
                    .live_value(&row_id, field)
                    .unwrap_or_else(|| Money::zero(self.state.currency()));
                let base_value = self.value_at_revision(existing.expected_revision, &row_id, field);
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
                return Ok(ResolveOutcome::Reopened(c));
            }
            (false, ConflictChoice::KeepEntered) => {
                let r = self.state.apply_single_cell_checked(
                    op.clone(),
                    &row_id,
                    field,
                    entered_value,
                    &self.calculator,
                )?;
                self.record_receipt_diff(&r, None, None);
                r
            }
            (false, ConflictChoice::AcceptCurrent) => {
                let current_value = self
                    .live_value(&row_id, field)
                    .ok_or(FormError::InvalidRange)?;
                let r = self.state.apply_single_cell_checked(
                    op.clone(),
                    &row_id,
                    field,
                    current_value,
                    &self.calculator,
                )?;
                self.record_receipt_diff(&r, None, None);
                r
            }
            (true, ConflictChoice::RestoreDeletedRow) => {
                let snapshot = self
                    .deleted_row_snapshots
                    .get(&row_id)
                    .cloned()
                    .unwrap_or_default();
                let r = self.state.restore_row_and_apply_t0(
                    op.clone(),
                    row_id.clone(),
                    snapshot,
                    field,
                    entered_value,
                    &self.calculator,
                )?;
                // Only publish the restoration after calculation and commit succeed.
                self.deleted_row_snapshots.remove(&row_id);
                let final_row = self.state.rows().get(&row_id).cloned().unwrap_or_default();
                self.record_receipt_diff(&r, None, Some((row_id.clone(), final_row)));
                self.reopen_sibling_conflicts_after_restore(&row_id, r.sequence);
                r
            }
            (true, ConflictChoice::ConfirmDeletion) => {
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
                binding,
                receipt: receipt.clone(),
            },
        );
        Ok(ResolveOutcome::Resolved(receipt))
    }

    fn validate_input_money(&self, value: Money) -> Result<(), FormError> {
        Money::new(value.minor, value.currency)?;
        let expected = self.state.currency();
        if value.currency != expected {
            return Err(MoneyError::CurrencyMismatch {
                left: expected,
                right: value.currency,
            }
            .into());
        }
        Ok(())
    }

    fn value_at_revision(
        &self,
        revision: u32,
        row_id: &PrefixedUlid,
        field: &str,
    ) -> Option<Money> {
        if !self.revision_history.contains_key(&revision) {
            return None;
        }
        for (_, entry) in self.revision_history.range(..=revision).rev() {
            match entry {
                RevisionDiff::Initial(rows) => {
                    return rows.get(row_id).and_then(|row| row.get(field)).copied();
                }
                RevisionDiff::Changed {
                    cells,
                    deleted_row,
                    restored_row,
                } => {
                    if let Some(money) = cells.get(&(row_id.clone(), field.to_owned())) {
                        return Some(*money);
                    }
                    if deleted_row.as_ref() == Some(row_id) {
                        return None;
                    }
                    if let Some((restored_id, snapshot)) = restored_row
                        && restored_id == row_id
                    {
                        return snapshot.get(field).copied();
                    }
                }
            }
        }
        None
    }

    fn record_receipt_diff(
        &mut self,
        receipt: &EditReceipt,
        deleted_row: Option<PrefixedUlid>,
        restored_row: Option<(PrefixedUlid, BTreeMap<String, Money>)>,
    ) {
        let mut cells = BTreeMap::new();
        for patch in &receipt.patch {
            let CellPatch::Add { path, .. } = patch;
            if let Some((row_id, field)) = parse_cell_patch_path(path)
                && let Some(money) = self.state.rows().get(&row_id).and_then(|r| r.get(&field))
            {
                cells.insert((row_id, field), *money);
            }
        }
        self.revision_history.insert(
            receipt.sequence,
            RevisionDiff::Changed {
                cells,
                deleted_row,
                restored_row,
            },
        );
    }

    fn reopen_sibling_conflicts_after_restore(&mut self, row_id: &PrefixedUlid, new_rev: u32) {
        let sibling_keys: Vec<(PrefixedUlid, String)> = self
            .open_conflicts
            .keys()
            .filter(|(r, _)| r == row_id)
            .cloned()
            .collect();
        for key in sibling_keys {
            let current_value = self
                .live_value(&key.0, &key.1)
                .unwrap_or_else(|| Money::zero(self.state.currency()));
            let Some((expected_rev, entered_value)) =
                self.open_conflicts.get(&key).map(|conflict| {
                    let entered = match &conflict.kind {
                        ConflictKind::ValueChanged { entered_value, .. }
                        | ConflictKind::RowDeleted { entered_value, .. } => *entered_value,
                    };
                    (conflict.expected_revision, entered)
                })
            else {
                continue;
            };
            let base_value = self.value_at_revision(expected_rev, &key.0, &key.1);
            if let Some(conflict) = self.open_conflicts.get_mut(&key) {
                conflict.current_revision = new_rev;
                conflict.consent_valid = false;
                conflict.requires_recalculation = true;
                conflict.kind = ConflictKind::ValueChanged {
                    base_value,
                    entered_value,
                    current_value,
                };
            }
        }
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
        let base_value = self.value_at_revision(expected_revision, &row_id, field);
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
}

fn parse_cell_patch_path(path: &str) -> Option<(PrefixedUlid, String)> {
    let rest = path.strip_prefix("/rows/")?;
    let (raw_id, raw_field) = rest.split_once('/')?;
    let row_id = raw_id.parse::<PrefixedUlid>().ok()?;
    Some((row_id, unescape_json_pointer(raw_field)))
}

fn unescape_json_pointer(token: &str) -> String {
    let mut out = String::with_capacity(token.len());
    let mut chars = token.chars();
    while let Some(c) = chars.next() {
        if c == '~' {
            match chars.next() {
                Some('0') => out.push('~'),
                Some('1') => out.push('/'),
                Some(other) => {
                    out.push('~');
                    out.push(other);
                }
                None => out.push('~'),
            }
        } else {
            out.push(c);
        }
    }
    out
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
    use erp_sdk_core::canonicalize_jcs_bytes;
    use erp_sdk_core::{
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
        let schema = |root| erp_sdk_ports::UiSchemaDocument {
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
        let page = erp_sdk_ports::QueryPage {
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

    #[test]
    fn c01_op_key_checked_across_paste_edit_delete_and_resolve() -> TestResult {
        let (mut session, rows) = make_session(20, &[1, 2])?;
        let r1 = rows[0].clone();
        let r2 = rows[1].clone();

        // Paste with op1 -> rev 1; exact replay returns original receipt without advancing revision.
        let op_paste = id("cmd", 1)?;
        let paste_receipt = session
            .paste(
                op_paste.clone(),
                PasteTsvRange {
                    rows: &rows,
                    columns: &["price"],
                    tsv: "100.00\n200.00",
                },
            )
            .map_err(|e| format!("{e:?}"))?;
        let paste_replay = session
            .paste(
                op_paste.clone(),
                PasteTsvRange {
                    rows: &rows,
                    columns: &["price"],
                    tsv: "100.00\n200.00",
                },
            )
            .map_err(|e| format!("{e:?}"))?;
        assert_eq!(paste_replay, paste_receipt);
        assert_eq!(session.current_revision(), 1);
        // Reusing op_paste for a different paste or edit/delete/resolve is rejected without effect.
        assert_eq!(
            session.paste(
                op_paste.clone(),
                PasteTsvRange {
                    rows: &rows,
                    columns: &["price"],
                    tsv: "999.00\n200.00",
                },
            ),
            Err(FormError::InvalidRange)
        );
        assert_eq!(
            session.mark_row_deleted(op_paste.clone(), 1, r1.clone()),
            Err(FormError::InvalidRange)
        );
        assert_eq!(session.live_value(&r1, "price"), Some(eur(10000)?));

        // Edit with op_edit -> rev 2; reusing op_edit for mark_row_deleted MUST fail without deleting r1.
        let op_edit = id("cmd", 2)?;
        let EditOutcome::Applied(edit_receipt) = session
            .apply_edit_checked(op_edit.clone(), 1, r2.clone(), "price", eur(25000)?)
            .map_err(|e| format!("{e:?}"))?
        else {
            return Err("expected Applied".into());
        };
        assert_eq!(edit_receipt.sequence, 2);
        assert_eq!(
            session.mark_row_deleted(op_edit.clone(), 2, r1.clone()),
            Err(FormError::InvalidRange)
        );
        assert_eq!(session.lookup_operation(&op_edit), Some(&edit_receipt));
        assert!(!session.is_row_deleted(&r1));
        assert_eq!(session.current_revision(), 2);

        // Delete r2 with op_del -> rev 3; exact replay returns 3; different row/rev fails.
        let op_del = id("cmd", 3)?;
        assert_eq!(
            session.mark_row_deleted(op_del.clone(), 2, r2.clone()),
            Ok(3)
        );
        assert_eq!(
            session.mark_row_deleted(op_del.clone(), 2, r2.clone()),
            Ok(3)
        );
        assert_eq!(
            session.mark_row_deleted(op_del.clone(), 2, r1.clone()),
            Err(FormError::InvalidRange)
        );
        assert_eq!(
            session.mark_row_deleted(op_del.clone(), 3, r1.clone()),
            Err(FormError::InvalidRange)
        );
        assert!(!session.is_row_deleted(&r1));

        // Open conflict on deleted r2 and resolve with ConfirmDeletion using op_res.
        let EditOutcome::Conflict(c) = session
            .apply_edit_checked(id("cmd", 4)?, 2, r2.clone(), "price", eur(26000)?)
            .map_err(|e| format!("{e:?}"))?
        else {
            return Err("expected RowDeleted conflict".into());
        };
        assert_eq!(c.current_revision, 3);
        let op_res = id("cmd", 5)?;
        let ResolveOutcome::Resolved(res_receipt) = session
            .resolve_conflict(
                op_res.clone(),
                r2.clone(),
                "price",
                3,
                ConflictChoice::ConfirmDeletion,
            )
            .map_err(|e| format!("{e:?}"))?
        else {
            return Err("expected Resolved on ConfirmDeletion".into());
        };
        // Replaying the committed resolution AFTER open_conflicts removal returns the same receipt (not MissingConflict).
        let replay_res = session
            .resolve_conflict(
                op_res.clone(),
                r2.clone(),
                "price",
                3,
                ConflictChoice::ConfirmDeletion,
            )
            .map_err(|e| format!("{e:?}"))?;
        assert_eq!(replay_res, ResolveOutcome::Resolved(res_receipt.clone()));
        // Reusing op_res with a different choice or row is rejected without side effect.
        assert_eq!(
            session.resolve_conflict(
                op_res.clone(),
                r2.clone(),
                "price",
                3,
                ConflictChoice::RestoreDeletedRow,
            ),
            Err(FormError::InvalidRange)
        );
        assert_eq!(
            session.apply_edit_checked(op_res, 3, r1.clone(), "price", eur(12300)?),
            Err(FormError::InvalidRange)
        );
        assert!(session.is_row_deleted(&r2));
        assert_eq!(session.live_value(&r1, "price"), Some(eur(10000)?));
        assert_eq!(session.current_revision(), 3);
        Ok(())
    }

    #[test]
    fn c02_atomic_restore_failure_and_incompatible_choice_rejection() -> TestResult {
        struct ToggleFailCalc {
            fail: std::sync::Arc<std::sync::atomic::AtomicBool>,
        }
        impl DomainCalculator for ToggleFailCalc {
            fn recalculate_t0(
                &self,
                doc: &DocState<'_>,
                cone: &[String],
                accumulators: &AccumulatorView<'_>,
            ) -> Result<Calculation, FormError> {
                if self.fail.load(std::sync::atomic::Ordering::SeqCst) {
                    return Err(FormError::InvalidDecimal);
                }
                Fee.recalculate_t0(doc, cone, accumulators)
            }
        }

        let fail = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
        let dag =
            DirtyConeDag::new([("price".into(), "fee".into())]).map_err(|e| format!("{e:?}"))?;
        let ids = [id("row", 1)?, id("row", 2)?];
        let rows: DocumentRows = ids.iter().cloned().map(|r| (r, BTreeMap::new())).collect();
        let state = SessionState::new(rows, CCY, 2, dag).map_err(|e| format!("{e:?}"))?;
        let mut session = FormSession::new(state, ToggleFailCalc { fail: fail.clone() });
        let r1 = ids[0].clone();
        let r2 = ids[1].clone();

        session
            .paste(
                id("cmd", 1)?,
                PasteTsvRange {
                    rows: &ids,
                    columns: &["price"],
                    tsv: "100.00\n200.00",
                },
            )
            .map_err(|e| format!("{e:?}"))?;

        // Live-row ValueChanged conflict rejects ConfirmDeletion and RestoreDeletedRow without closing conflict.
        session
            .apply_edit_checked(id("cmd", 2)?, 1, r2.clone(), "price", eur(30000)?)
            .map_err(|e| format!("{e:?}"))?;
        session
            .apply_edit_checked(id("cmd", 3)?, 1, r2.clone(), "price", eur(25000)?)
            .map_err(|e| format!("{e:?}"))?;
        let bad_confirm = session
            .resolve_conflict(
                id("cmd", 4)?,
                r2.clone(),
                "price",
                2,
                ConflictChoice::ConfirmDeletion,
            )
            .map_err(|e| format!("{e:?}"))?;
        assert!(matches!(
            bad_confirm,
            ResolveOutcome::Reopened(rc) if matches!(rc.kind, ConflictKind::ValueChanged { .. }) && !rc.consent_valid
        ));
        let bad_restore = session
            .resolve_conflict(
                id("cmd", 5)?,
                r2.clone(),
                "price",
                2,
                ConflictChoice::RestoreDeletedRow,
            )
            .map_err(|e| format!("{e:?}"))?;
        assert!(matches!(
            bad_restore,
            ResolveOutcome::Reopened(rc) if matches!(rc.kind, ConflictKind::ValueChanged { .. }) && !rc.consent_valid
        ));
        assert!(session.conflict_for(&r2, "price").is_some());
        assert_eq!(session.live_value(&r2, "price"), Some(eur(30000)?));
        assert_eq!(session.current_revision(), 2);

        // Delete r2 -> rev 3; fail calculator during RestoreDeletedRow -> row MUST stay deleted atomically.
        assert_eq!(
            session.mark_row_deleted(id("cmd", 6)?, 2, r2.clone()),
            Ok(3)
        );
        assert_eq!(
            session
                .state()
                .accumulators()
                .total("price")
                .map(|m| m.minor),
            Some(10000)
        );
        fail.store(true, std::sync::atomic::Ordering::SeqCst);
        let op_fail_restore = id("cmd", 7)?;
        assert_eq!(
            session.resolve_conflict(
                op_fail_restore.clone(),
                r2.clone(),
                "price",
                3,
                ConflictChoice::RestoreDeletedRow,
            ),
            Err(FormError::InvalidDecimal)
        );
        assert!(session.is_row_deleted(&r2));
        assert!(!session.state().rows().contains_key(&r2));
        assert_eq!(session.live_value(&r2, "price"), None);
        assert_eq!(session.current_revision(), 3);
        assert_eq!(session.lookup_operation(&op_fail_restore), None);
        assert!(session.conflict_for(&r2, "price").is_some());
        assert_eq!(
            session
                .state()
                .accumulators()
                .total("price")
                .map(|m| m.minor),
            Some(10000)
        );

        // Overflow on RestoreDeletedRow also leaves row deleted and totals untouched.
        fail.store(false, std::sync::atomic::Ordering::SeqCst);
        assert_eq!(
            session.apply_edit_checked(id("cmd", 8)?, 3, r1.clone(), "price", eur(MAX_GL_MINOR)?),
            Ok(EditOutcome::Applied(EditReceipt {
                sequence: 4,
                cascade_gen: 4,
                ack_client_op_id: id("cmd", 8)?,
                patch: vec![
                    crate::domain::form_session::CellPatch::Add {
                        path: format!("/rows/{r1}/fee"),
                        value: WireMoney::new(100_000_000_000_000, CCY),
                    },
                    crate::domain::form_session::CellPatch::Add {
                        path: format!("/rows/{r1}/price"),
                        value: WireMoney::new(MAX_GL_MINOR, CCY),
                    },
                ],
            }))
        );
        // Refresh r2 conflict onto rev 4 and attempt restore -> overflow leaves r2 deleted.
        let _ = session
            .resolve_conflict(
                id("cmd", 9)?,
                r2.clone(),
                "price",
                3,
                ConflictChoice::RestoreDeletedRow,
            )
            .map_err(|e| format!("{e:?}"))?;
        assert_eq!(
            session.resolve_conflict(
                id("cmd", 10)?,
                r2.clone(),
                "price",
                4,
                ConflictChoice::RestoreDeletedRow,
            ),
            Err(FormError::Money(MoneyError::AmountOutOfRange(
                MAX_GL_MINOR + 25000
            )))
        );
        assert!(session.is_row_deleted(&r2));
        assert!(!session.state().rows().contains_key(&r2));
        assert_eq!(session.current_revision(), 4);

        // Lower r1 back so restore succeeds; retry with same op returns exact receipt.
        session
            .apply_edit_checked(id("cmd", 11)?, 4, r1.clone(), "price", eur(10000)?)
            .map_err(|e| format!("{e:?}"))?;
        let _ = session
            .resolve_conflict(
                id("cmd", 12)?,
                r2.clone(),
                "price",
                4,
                ConflictChoice::RestoreDeletedRow,
            )
            .map_err(|e| format!("{e:?}"))?;
        let op_ok_restore = id("cmd", 13)?;
        let ResolveOutcome::Resolved(ok_receipt) = session
            .resolve_conflict(
                op_ok_restore.clone(),
                r2.clone(),
                "price",
                5,
                ConflictChoice::RestoreDeletedRow,
            )
            .map_err(|e| format!("{e:?}"))?
        else {
            return Err("expected Resolved restore".into());
        };
        assert_eq!(ok_receipt.sequence, 6);
        assert!(!session.is_row_deleted(&r2));
        assert_eq!(session.live_value(&r2, "price"), Some(eur(25000)?));
        assert_eq!(session.live_value(&r2, "fee"), Some(eur(2500)?));
        assert_eq!(session.live_value(&r1, "price"), Some(eur(10000)?));
        assert_eq!(
            session
                .state()
                .accumulators()
                .total("price")
                .map(|m| m.minor),
            Some(35000)
        );
        assert_eq!(
            session.state().accumulators().total("fee").map(|m| m.minor),
            Some(3500)
        );
        assert_eq!(
            session.resolve_conflict(
                op_ok_restore,
                r2,
                "price",
                5,
                ConflictChoice::RestoreDeletedRow,
            ),
            Ok(ResolveOutcome::Resolved(ok_receipt))
        );
        Ok(())
    }

    #[test]
    fn c03_exact_base_value_across_paste_sibling_edit_resolve_and_delete() -> TestResult {
        let (mut session, rows) = make_session(30, &[1, 2])?;
        let r1 = rows[0].clone();
        let r2 = rows[1].clone();

        // Rev 1: initial paste sets r1=100.00, r2=240.00.
        session
            .paste(
                id("cmd", 1)?,
                PasteTsvRange {
                    rows: &rows,
                    columns: &["price"],
                    tsv: "100.00\n240.00",
                },
            )
            .map_err(|e| format!("{e:?}"))?;
        // Rev 2: another author updates r2 to 300.00.
        session
            .apply_edit_checked(id("cmd", 2)?, 1, r2.clone(), "price", eur(30000)?)
            .map_err(|e| format!("{e:?}"))?;
        // Local edit based on rev 1 MUST report base_value=240.00 (NOT 300.00!).
        let EditOutcome::Conflict(c1) = session
            .apply_edit_checked(id("cmd", 3)?, 1, r2.clone(), "price", eur(25000)?)
            .map_err(|e| format!("{e:?}"))?
        else {
            return Err("expected Conflict".into());
        };
        assert_eq!(
            c1.kind,
            ConflictKind::ValueChanged {
                base_value: Some(eur(24000)?),
                entered_value: eur(25000)?,
                current_value: eur(30000)?,
            }
        );

        // Rev 3: sibling row r1 edited; stale edit on r2 based on rev 2 MUST report base_value=300.00.
        session
            .apply_edit_checked(id("cmd", 4)?, 2, r1.clone(), "price", eur(15000)?)
            .map_err(|e| format!("{e:?}"))?;
        let EditOutcome::Conflict(c2) = session
            .apply_edit_checked(id("cmd", 5)?, 2, r2.clone(), "price", eur(27000)?)
            .map_err(|e| format!("{e:?}"))?
        else {
            return Err("expected Conflict".into());
        };
        assert_eq!(
            c2.kind,
            ConflictKind::ValueChanged {
                base_value: Some(eur(30000)?),
                entered_value: eur(27000)?,
                current_value: eur(30000)?,
            }
        );

        // Rev 4: resolve conflict on r2 with KeepEntered -> 270.00 (fee 27.00).
        session
            .resolve_conflict(
                id("cmd", 6)?,
                r2.clone(),
                "price",
                3,
                ConflictChoice::KeepEntered,
            )
            .map_err(|e| format!("{e:?}"))?;
        // Rev 5: edit r2 to 400.00; stale edit based on rev 4 sees base_value=270.00.
        session
            .apply_edit_checked(id("cmd", 7)?, 4, r2.clone(), "price", eur(40000)?)
            .map_err(|e| format!("{e:?}"))?;
        let EditOutcome::Conflict(c3) = session
            .apply_edit_checked(id("cmd", 8)?, 4, r2.clone(), "price", eur(35000)?)
            .map_err(|e| format!("{e:?}"))?
        else {
            return Err("expected Conflict".into());
        };
        assert_eq!(
            c3.kind,
            ConflictKind::ValueChanged {
                base_value: Some(eur(27000)?),
                entered_value: eur(35000)?,
                current_value: eur(40000)?,
            }
        );

        // Unknown/unavailable base revision returns base_value=None (never fabricates current_value).
        let EditOutcome::Conflict(c_unknown) = session
            .apply_edit_checked(id("cmd", 9)?, 99, r2.clone(), "price", eur(36000)?)
            .map_err(|e| format!("{e:?}"))?
        else {
            return Err("expected Conflict on unknown base revision".into());
        };
        assert_eq!(
            c_unknown.kind,
            ConflictKind::ValueChanged {
                base_value: None,
                entered_value: eur(36000)?,
                current_value: eur(40000)?,
            }
        );

        // Rev 6: delete r2; existing conflict based on rev 0 (empty) keeps base_value=None,
        // and conflict based on rev 1 keeps base_value=240.00.
        let _ = session
            .apply_edit_checked(id("cmd", 10)?, 1, r2.clone(), "price", eur(22000)?)
            .map_err(|e| format!("{e:?}"))?;
        assert_eq!(
            session.mark_row_deleted(id("cmd", 11)?, 5, r2.clone()),
            Ok(6)
        );
        assert_eq!(
            session.conflict_for(&r2, "price").map(|c| &c.kind),
            Some(&ConflictKind::RowDeleted {
                base_value: Some(eur(24000)?),
                entered_value: eur(22000)?,
            })
        );
        // Edit based on rev 0 (before paste) against deleted row has base_value=None.
        let EditOutcome::Conflict(c_rev0) = session
            .apply_edit_checked(id("cmd", 12)?, 0, r2, "price", eur(11000)?)
            .map_err(|e| format!("{e:?}"))?
        else {
            return Err("expected RowDeleted Conflict".into());
        };
        assert_eq!(
            c_rev0.kind,
            ConflictKind::RowDeleted {
                base_value: None,
                entered_value: eur(11000)?,
            }
        );
        Ok(())
    }

    #[test]
    fn c04_foreign_currency_rejected_without_mutation() -> TestResult {
        let (mut session, rows) = make_session(40, &[1, 2])?;
        let r1 = rows[0].clone();
        let r2 = rows[1].clone();
        let usd = Money::new(24050, CurrencyCode::USD).map_err(|e| e.to_string())?;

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
        session.record_consent(r2.clone(), "price".into(), 1, eur(20000)?);

        // Normal edit with USD rejected; EUR value, consent, and revision untouched.
        assert_eq!(
            session.apply_edit_checked(id("cmd", 2)?, 1, r2.clone(), "price", usd),
            Err(FormError::Money(MoneyError::CurrencyMismatch {
                left: CurrencyCode::EUR,
                right: CurrencyCode::USD,
            }))
        );
        assert_eq!(session.current_revision(), 1);
        assert_eq!(session.live_value(&r2, "price"), Some(eur(20000)?));
        assert!(session.has_valid_consent(&r2, "price"));
        assert_eq!(session.lookup_operation(&id("cmd", 2)?), None);

        // Stale-revision conflict attempt with USD also rejected without opening conflict or clearing consent.
        assert_eq!(
            session.apply_edit_checked(id("cmd", 3)?, 0, r2.clone(), "price", usd),
            Err(FormError::Money(MoneyError::CurrencyMismatch {
                left: CurrencyCode::EUR,
                right: CurrencyCode::USD,
            }))
        );
        assert_eq!(session.conflict_for(&r2, "price"), None);
        assert!(session.has_valid_consent(&r2, "price"));

        // Deleted-row edit attempt with USD also rejected without mutating neighbor row or revision.
        assert_eq!(
            session.mark_row_deleted(id("cmd", 4)?, 1, r2.clone()),
            Ok(2)
        );
        assert_eq!(
            session.apply_edit_checked(id("cmd", 5)?, 1, r2.clone(), "price", usd),
            Err(FormError::Money(MoneyError::CurrencyMismatch {
                left: CurrencyCode::EUR,
                right: CurrencyCode::USD,
            }))
        );
        assert_eq!(session.conflict_for(&r2, "price"), None);
        assert_eq!(session.live_value(&r1, "price"), Some(eur(10000)?));
        assert_eq!(session.current_revision(), 2);
        Ok(())
    }

    #[test]
    fn c05_domain_state_paste_totals_cascade_and_rollback_parity() -> TestResult {
        let (mut session, rows) = make_session(50, &[1, 2])?;
        let r1 = rows[0].clone();
        let r2 = rows[1].clone();

        // Parity check: old direct domain FormSession vs new application FormSession on identical input.
        let dag_ref =
            DirtyConeDag::new([("price".into(), "fee".into())]).map_err(|e| format!("{e:?}"))?;
        let rows_ref: DocumentRows = rows.iter().cloned().map(|r| (r, BTreeMap::new())).collect();
        let mut ref_state =
            SessionState::new(rows_ref, CCY, 2, dag_ref).map_err(|e| format!("{e:?}"))?;
        let op_seed = id("cmd", 1)?;
        let r_old = ref_state
            .apply_t0_atomic(
                op_seed.clone(),
                PasteTsvRange {
                    rows: &rows,
                    columns: &["price"],
                    tsv: "100.00\n200.00",
                },
                &Fee,
            )
            .map_err(|e| format!("{e:?}"))?;
        let r_new = session
            .paste(
                op_seed,
                PasteTsvRange {
                    rows: &rows,
                    columns: &["price"],
                    tsv: "100.00\n200.00",
                },
            )
            .map_err(|e| format!("{e:?}"))?;
        assert_eq!(r_old, r_new);
        assert_eq!(ref_state.rows(), session.state().rows());
        assert_eq!(ref_state.accumulators(), session.state().accumulators());
        assert_eq!(ref_state.sequence(), session.current_revision());

        let pre_delete_gen = session.state().cascade_gen();
        // Delete r2 -> domain state().rows(), totals, sequence, and cascade_gen all stay aligned.
        assert_eq!(
            session.mark_row_deleted(id("cmd", 2)?, 1, r2.clone()),
            Ok(2)
        );
        assert_eq!(session.current_revision(), session.state().sequence());
        assert!(!session.state().rows().contains_key(&r2));
        assert_eq!(session.live_value(&r2, "price"), None);
        assert_eq!(
            session
                .state()
                .accumulators()
                .total("price")
                .map(|m| m.minor),
            Some(10000)
        );
        assert_eq!(
            session.state().accumulators().total("fee").map(|m| m.minor),
            Some(1000)
        );
        // Legacy paste into the deleted row is rejected consistently.
        assert_eq!(
            session.paste(
                id("cmd", 3)?,
                PasteTsvRange {
                    rows: std::slice::from_ref(&r2),
                    columns: &["price"],
                    tsv: "50.00",
                },
            ),
            Err(FormError::InvalidRange)
        );
        // Delayed cascade from before deletion is fenced as stale.
        assert_eq!(
            session.finish_cascade(pre_delete_gen, Calculation::default()),
            Err(FormError::StaleCascade)
        );
        // Neighbor row accepted effect is completely preserved.
        assert_eq!(session.live_value(&r1, "price"), Some(eur(10000)?));
        assert_eq!(session.state().rows()[&r1]["fee"], eur(1000)?);
        Ok(())
    }
}
