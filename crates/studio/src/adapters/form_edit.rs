//! Transient, direct-entry money fields and row-keyed document drafts.
//! `FieldEdit`/`DraftForm` inputs are denominated in minor units for legacy compatibility;
//! `DocumentDraft` unifies field, cell, and paste edits by `(document_id, row_id, field)` key.
use crate::{
    domain::form_session::{
        CellPatch, DirtyConeDag, DocumentRows, EditReceipt, FormError, FormSession, PasteTsvRange,
    },
    ports::domain_calculator::{AccumulatorView, Calculation, DocState, DomainCalculator},
};
use erp_sdk_core::{CurrencyCode, Money, PrefixedUlid, ProblemDetails, WireMoney};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

/// One edit to a row-anchored, formula-free draft field.
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct FieldEdit {
    row_id: PrefixedUlid,
    field: String,
    value: Money,
    client_op_id: PrefixedUlid,
}

/// Originating UI surface for a row-keyed edit.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EditSource {
    /// Standalone form field.
    Field,
    /// Single grid cell editor.
    Cell,
    /// Spreadsheet paste (single- or multi-cell).
    Paste,
}

/// Active editor cursor anchored to a stable row identity and field name.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CellCursor {
    /// Owning row identifier (never a visual index).
    pub row_id: PrefixedUlid,
    /// Field/column key.
    pub field: String,
}

/// Unified edit request routed by `(document_id, row_id, field)` across all input surfaces.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct RowEdit {
    /// Target document identity.
    pub document_id: PrefixedUlid,
    /// Target row identity owned by `document_id`.
    pub row_id: PrefixedUlid,
    /// Field/column key within the row.
    pub field: String,
    /// Exact monetary amount in the document's currency.
    pub value: Money,
    /// Client operation ULID used for idempotent completion coalescing and ordering.
    pub client_op_id: PrefixedUlid,
    /// Which UI entry path produced this edit.
    pub source: EditSource,
}

/// Successful outcome of a row-keyed edit, including the document total and cursor state.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RowEditOutcome {
    /// Owning document identifier.
    pub document_id: PrefixedUlid,
    /// Edited row identifier.
    pub row_id: PrefixedUlid,
    /// Edited field name.
    pub field: String,
    /// Applied amount read back by explicit row/field path.
    pub applied_value: WireMoney,
    /// Authoritative column total after the edit (if present).
    pub total: Option<WireMoney>,
    /// Authoritative RFC 6902 receipt (reused when completions are coalesced).
    pub receipt: EditReceipt,
    /// `true` when this call coalesced with an already-committed identical completion.
    pub coalesced: bool,
    /// Total number of recalculations executed on this document instance.
    pub recalc_count: u64,
    /// Active cursor after applying the edit.
    pub cursor: Option<CellCursor>,
}

/// Structured rejection for a row-keyed edit, preserving the entered value for comparison.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RowEditRejection {
    /// Canonical RFC 9457 error payload.
    pub problem: ProblemDetails,
    /// Target document identifier.
    pub document_id: PrefixedUlid,
    /// Target row identifier that failed validation.
    pub row_id: PrefixedUlid,
    /// Target field name.
    pub field: String,
    /// Unapplied value entered by the user, preserved for side-by-side comparison.
    pub attempted_value: Money,
    /// Existing committed value for `(row_id, field)`, if the row and field still exist.
    pub current_value: Option<Money>,
    /// Originating client operation identifier.
    pub client_op_id: PrefixedUlid,
    /// Unchanged committed sequence of the document.
    pub sequence: u32,
    /// Always `false` on rejection.
    pub applied: bool,
}

struct DirectEntry;
impl DomainCalculator for DirectEntry {
    fn recalculate_t0(
        &self,
        _: &DocState<'_>,
        _: &[String],
        _: &AccumulatorView<'_>,
    ) -> Result<Calculation, FormError> {
        // This form has no dependent formulas. The session itself maintains its column totals.
        Ok(Calculation::default())
    }
}

fn is_valid_field_name(field: &str) -> bool {
    !field.is_empty()
        && field.len() <= 64
        && field
            .bytes()
            .all(|c| c.is_ascii_alphanumeric() || c == b'_')
}

fn field_pointer(row_id: &PrefixedUlid, field: &str) -> String {
    let escaped = field.replace('~', "~0").replace('/', "~1");
    format!("/rows/{row_id}/{escaped}")
}

/// Read a cell value from an RFC 6902 patch strictly by its `/rows/{row_id}/{field}` path.
pub fn read_patch_field(
    patch: &[CellPatch],
    row_id: &PrefixedUlid,
    field: &str,
) -> Option<WireMoney> {
    let target = field_pointer(row_id, field);
    patch.iter().find_map(|entry| match entry {
        CellPatch::Add { path, value } if path == &target => Some(*value),
        _ => None,
    })
}

/// Read a cell value from a JSON receipt regardless of property order (e.g. `total` before `patch`),
/// leaving `cursor` untouched when the response belongs to a different row or field.
pub fn read_response_field_preserving_cursor(
    cursor: &mut Option<CellCursor>,
    row_id: &PrefixedUlid,
    field: &str,
    response: &serde_json::Value,
) -> Option<WireMoney> {
    let target = field_pointer(row_id, field);
    let value = response
        .get("patch")
        .and_then(serde_json::Value::as_array)?
        .iter()
        .find_map(|entry| {
            let path = entry.get("path")?.as_str()?;
            if path == target {
                serde_json::from_value(entry.get("value")?.clone()).ok()
            } else {
                None
            }
        });
    if value.is_some()
        && cursor
            .as_ref()
            .is_none_or(|c| c.row_id == *row_id && c.field == field)
    {
        *cursor = Some(CellCursor {
            row_id: row_id.clone(),
            field: field.to_owned(),
        });
    }
    value
}

/// A transient single-row form, bound to the row and currency of its first edit.
pub struct DraftForm {
    row: PrefixedUlid,
    currency: CurrencyCode,
    state: FormSession,
}
impl DraftForm {
    /// Apply a direct field edit and return the authoritative RFC 6902 acknowledgement.
    pub fn edit(slot: &mut Option<Self>, input: FieldEdit) -> Result<EditReceipt, ProblemDetails> {
        let invalid =
            |e: &str| ProblemDetails::from_code("axioma.studio.invalid_edit", e).with_status(422);
        if !is_valid_field_name(&input.field) {
            return Err(invalid("invalid field binding"));
        }
        if slot.is_none() {
            let state = FormSession::new(
                BTreeMap::from([(input.row_id.clone(), BTreeMap::new())]),
                input.value.currency,
                0,
                DirtyConeDag::default(),
            )
            .map_err(|_| invalid("invalid draft"))?;
            *slot = Some(Self {
                row: input.row_id.clone(),
                currency: input.value.currency,
                state,
            });
        }
        let form = slot.as_mut().ok_or_else(|| invalid("missing draft"))?;
        if form.row != input.row_id || form.currency != input.value.currency {
            return Err(invalid("draft identity mismatch"));
        }
        form.state
            .apply_t0_atomic(
                input.client_op_id,
                PasteTsvRange {
                    rows: std::slice::from_ref(&input.row_id),
                    columns: &[&input.field],
                    tsv: &input.value.minor.to_string(),
                },
                &DirectEntry,
            )
            .map_err(|e| invalid(&format!("{e:?}")))
    }
}

/// Structured outcome of a validated multi-row paste operation.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PasteOutcome {
    /// Owning document identifier.
    pub document_id: PrefixedUlid,
    /// Originating client operation identifier.
    pub client_op_id: PrefixedUlid,
    /// Authoritative RFC 6902 receipt (reused on idempotent replay).
    pub receipt: EditReceipt,
    /// Number of rows applied (or originally applied on replay).
    pub applied_rows: usize,
    /// `true` when this call replayed an already-committed identical paste.
    pub replayed: bool,
    /// Total number of recalculations executed on this document instance.
    pub recalc_count: u64,
}

/// Structured rejection for a multi-row paste operation, preserving the raw TSV input
/// and the address of any missing, foreign, or invalid row/column.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PasteRejection {
    /// Canonical RFC 9457 error payload.
    pub problem: ProblemDetails,
    /// Target document identifier.
    pub document_id: PrefixedUlid,
    /// Originating client operation identifier.
    pub client_op_id: PrefixedUlid,
    /// Exact raw TSV entered by the user, preserved for correction and retry.
    pub raw_tsv: String,
    /// Address of the failing row key, if applicable.
    pub row_id: Option<PrefixedUlid>,
    /// 1-based row index inside the paste range, if applicable.
    pub row_index: Option<usize>,
    /// Column key that failed validation, if applicable.
    pub column: Option<String>,
    /// Unchanged committed sequence of the document.
    pub sequence: u32,
    /// Always `0` on atomic rejection.
    pub applied_rows: usize,
    /// Always `false` on atomic rejection.
    pub applied: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
enum OpPayload {
    Row {
        row_id: PrefixedUlid,
        field: String,
        value: Money,
    },
    Paste {
        rows: Vec<PrefixedUlid>,
        columns: Vec<String>,
        tsv: String,
    },
}

#[derive(Clone)]
struct CommittedOp {
    payload: OpPayload,
    receipt: EditReceipt,
    total: Option<WireMoney>,
}

/// Multi-row, document-scoped draft coordinating field, cell, and paste edits by row key.
pub struct DocumentDraft {
    document_id: PrefixedUlid,
    schema_id: String,
    currency: CurrencyCode,
    state: FormSession,
    latest_op: Option<PrefixedUlid>,
    committed: BTreeMap<PrefixedUlid, CommittedOp>,
    recalc_count: u64,
    cursor: Option<CellCursor>,
}

impl DocumentDraft {
    /// Open a document draft with an explicit set of owned rows and validated currency.
    pub fn new(
        document_id: PrefixedUlid,
        schema_id: impl Into<String>,
        currency: CurrencyCode,
        rows: DocumentRows,
    ) -> Result<Self, ProblemDetails> {
        let invalid =
            |e: &str| ProblemDetails::from_code("axioma.studio.invalid_edit", e).with_status(422);
        let schema_id = schema_id.into();
        if schema_id.trim().is_empty() {
            return Err(invalid("empty schema id"));
        }
        let scale = currency.try_scale().map_err(|e| invalid(&e.to_string()))?;
        let state = FormSession::new(rows, currency, scale.decimals(), DirtyConeDag::default())
            .map_err(|e| invalid(&format!("{e:?}")))?;
        Ok(Self {
            document_id,
            schema_id,
            currency,
            state,
            latest_op: None,
            committed: BTreeMap::new(),
            recalc_count: 0,
            cursor: None,
        })
    }

    /// Document identifier owning this draft.
    pub fn document_id(&self) -> &PrefixedUlid {
        &self.document_id
    }

    /// Schema identifier bound to this draft.
    pub fn schema_id(&self) -> &str {
        &self.schema_id
    }

    /// Active editor cursor.
    pub fn cursor(&self) -> Option<&CellCursor> {
        self.cursor.as_ref()
    }

    /// Set the active cursor only if the row exists in this document.
    pub fn set_cursor(
        &mut self,
        row_id: PrefixedUlid,
        field: impl Into<String>,
    ) -> Result<(), ProblemDetails> {
        let field = field.into();
        if !is_valid_field_name(&field) {
            return Err(ProblemDetails::from_code(
                "axioma.studio.invalid_edit",
                "invalid field binding",
            )
            .with_status(422));
        }
        if !self.state.rows().contains_key(&row_id) {
            return Err(ProblemDetails::from_code(
                "axioma.studio.row_not_found",
                "row does not belong to document",
            )
            .with_status(404));
        }
        self.cursor = Some(CellCursor { row_id, field });
        Ok(())
    }

    /// Read a committed cell value by row identity and field name.
    pub fn read_cell(&self, row_id: &PrefixedUlid, field: &str) -> Option<Money> {
        self.state.rows().get(row_id)?.get(field).copied()
    }

    /// Authoritative column total.
    pub fn total(&self, field: &str) -> Option<Money> {
        self.state.accumulators().total(field)
    }

    /// Committed patch sequence for this document draft.
    pub fn sequence(&self) -> u32 {
        self.state.sequence()
    }

    /// Number of recalculations executed on this document draft.
    pub fn recalc_count(&self) -> u64 {
        self.recalc_count
    }

    /// Apply a field, cell, or single-cell paste edit via one row-keyed calculation path.
    /// Repeated completion events for the same `(client_op_id, row_id, field, value)` coalesce
    /// into a single recalculation and return the original receipt.
    pub fn edit_row(&mut self, input: RowEdit) -> Result<RowEditOutcome, RowEditRejection> {
        let sequence = self.state.sequence();
        let reject = |code: &str, status: u16, msg: &str, current: Option<Money>, hint: &str| {
            RowEditRejection {
                problem: ProblemDetails::from_code(code, msg)
                    .with_status(status)
                    .with_hint(hint),
                document_id: input.document_id.clone(),
                row_id: input.row_id.clone(),
                field: input.field.clone(),
                attempted_value: input.value,
                current_value: current,
                client_op_id: input.client_op_id.clone(),
                sequence,
                applied: false,
            }
        };
        if input.document_id != self.document_id {
            return Err(reject(
                "axioma.studio.document_mismatch",
                422,
                "edit targets a different document",
                None,
                "Route the edit to the draft instance matching documentId.",
            ));
        }
        if !is_valid_field_name(&input.field) {
            return Err(reject(
                "axioma.studio.invalid_edit",
                422,
                "invalid field binding",
                None,
                "Provide an ASCII identifier field name up to 64 characters.",
            ));
        }
        if input.value.currency != self.currency {
            return Err(reject(
                "axioma.studio.currency_mismatch",
                422,
                "edit currency does not match document currency",
                self.read_cell(&input.row_id, &input.field),
                "Convert explicitly or switch the document currency with recalculation.",
            ));
        }
        if !self.state.rows().contains_key(&input.row_id) {
            return Err(reject(
                "axioma.studio.row_not_found",
                404,
                "row missing or belongs to another document",
                None,
                "Keep the entered value for comparison, reload the document, and retry on a valid row key.",
            ));
        }
        let current = self.read_cell(&input.row_id, &input.field);
        let payload = OpPayload::Row {
            row_id: input.row_id.clone(),
            field: input.field.clone(),
            value: input.value,
        };
        if let Some(prev) = self.committed.get(&input.client_op_id) {
            if prev.payload == payload {
                let applied_value =
                    read_patch_field(&prev.receipt.patch, &input.row_id, &input.field)
                        .unwrap_or_else(|| input.value.into());
                return Ok(RowEditOutcome {
                    document_id: self.document_id.clone(),
                    row_id: input.row_id,
                    field: input.field,
                    applied_value,
                    total: prev.total,
                    receipt: prev.receipt.clone(),
                    coalesced: true,
                    recalc_count: self.recalc_count,
                    cursor: self.cursor.clone(),
                });
            }
            return Err(reject(
                "axioma.studio.stale_edit",
                409,
                "clientOpId already committed with different content",
                current,
                "Assign a new clientOpId for a distinct edit.",
            ));
        }
        if self.latest_op.as_ref().is_some_and(|last| {
            last.prefix() != input.client_op_id.prefix() || last >= &input.client_op_id
        }) {
            return Err(reject(
                "axioma.studio.stale_edit",
                409,
                "operation already superseded",
                current,
                "Reload the current draft sequence and issue a newer clientOpId.",
            ));
        }
        let formatted = input.value.format_major('.').map_err(|e| {
            reject(
                "axioma.studio.invalid_edit",
                422,
                &e.to_string(),
                current,
                "Supply a valid amount in the document currency.",
            )
        })?;
        let receipt = self
            .state
            .apply_t0_atomic(
                input.client_op_id.clone(),
                PasteTsvRange {
                    rows: std::slice::from_ref(&input.row_id),
                    columns: &[&input.field],
                    tsv: &formatted,
                },
                &DirectEntry,
            )
            .map_err(|e| {
                reject(
                    "axioma.studio.invalid_edit",
                    422,
                    &format!("{e:?}"),
                    current,
                    "Review the entered value and retry with a valid amount.",
                )
            })?;
        self.recalc_count += 1;
        let total = self
            .state
            .accumulators()
            .total(&input.field)
            .map(WireMoney::from);
        let applied_value = read_patch_field(&receipt.patch, &input.row_id, &input.field)
            .unwrap_or_else(|| input.value.into());
        self.latest_op = Some(input.client_op_id.clone());
        self.committed.insert(
            input.client_op_id,
            CommittedOp {
                payload,
                receipt: receipt.clone(),
                total,
            },
        );
        Ok(RowEditOutcome {
            document_id: self.document_id.clone(),
            row_id: input.row_id,
            field: input.field,
            applied_value,
            total,
            receipt,
            coalesced: false,
            recalc_count: self.recalc_count,
            cursor: self.cursor.clone(),
        })
    }

    /// Apply a validated multi-row/column spreadsheet paste directly against existing row keys,
    /// returning a structured [`PasteRejection`] with the raw TSV and failing address on error.
    pub fn apply_paste_checked(
        &mut self,
        document_id: &PrefixedUlid,
        client_op_id: PrefixedUlid,
        rows: &[PrefixedUlid],
        columns: &[&str],
        tsv: &str,
    ) -> Result<PasteOutcome, PasteRejection> {
        let sequence = self.state.sequence();
        let reject = |code: &str,
                      status: u16,
                      msg: &str,
                      row_id: Option<PrefixedUlid>,
                      row_index: Option<usize>,
                      column: Option<String>| {
            let mut problem = ProblemDetails::from_code(code, msg).with_status(status);
            if let Some(ref rid) = row_id {
                problem.hint = Some(format!(
                    "Row {rid} rejected; entered TSV preserved without modifying sequence {sequence}."
                ));
            } else {
                problem.hint = Some(format!(
                    "Paste rejected; entered TSV preserved without modifying sequence {sequence}."
                ));
            }
            PasteRejection {
                problem,
                document_id: document_id.clone(),
                client_op_id: client_op_id.clone(),
                raw_tsv: tsv.to_owned(),
                row_id,
                row_index,
                column,
                sequence,
                applied_rows: 0,
                applied: false,
            }
        };
        if document_id != &self.document_id {
            return Err(reject(
                "axioma.studio.document_mismatch",
                422,
                "paste targets a different document",
                None,
                None,
                None,
            ));
        }
        if rows.is_empty() || columns.is_empty() {
            return Err(reject(
                "axioma.studio.invalid_range",
                422,
                "empty paste range",
                None,
                None,
                None,
            ));
        }
        for (idx, row_id) in rows.iter().enumerate() {
            if !self.state.rows().contains_key(row_id) {
                return Err(reject(
                    "axioma.studio.row_not_found",
                    404,
                    "paste contains missing or foreign row key",
                    Some(row_id.clone()),
                    Some(idx + 1),
                    None,
                ));
            }
        }
        for &col in columns {
            if !is_valid_field_name(col) {
                return Err(reject(
                    "axioma.studio.invalid_edit",
                    422,
                    "invalid field binding",
                    None,
                    None,
                    Some(col.to_owned()),
                ));
            }
        }
        // Unified idempotency check across field, cell, and paste entry paths (T05-02).
        let payload = OpPayload::Paste {
            rows: rows.to_vec(),
            columns: columns.iter().map(|c| (*c).to_owned()).collect(),
            tsv: tsv.to_owned(),
        };
        if let Some(prev) = self.committed.get(&client_op_id) {
            if prev.payload == payload {
                return Ok(PasteOutcome {
                    document_id: self.document_id.clone(),
                    client_op_id,
                    receipt: prev.receipt.clone(),
                    applied_rows: rows.len(),
                    replayed: true,
                    recalc_count: self.recalc_count,
                });
            }
            return Err(reject(
                "axioma.studio.stale_edit",
                409,
                "clientOpId already committed with different content",
                None,
                None,
                None,
            ));
        }
        if self
            .latest_op
            .as_ref()
            .is_some_and(|last| last.prefix() != client_op_id.prefix() || last >= &client_op_id)
        {
            return Err(reject(
                "axioma.studio.stale_edit",
                409,
                "operation already superseded",
                None,
                None,
                None,
            ));
        }
        let mut normalized = Vec::with_capacity(rows.len());
        let mut lines = tsv.lines();
        for (row_idx, row_id) in rows.iter().enumerate() {
            let line = lines.next().ok_or_else(|| {
                reject(
                    "axioma.studio.invalid_range",
                    422,
                    "missing paste row",
                    Some(row_id.clone()),
                    Some(row_idx + 1),
                    None,
                )
            })?;
            let mut cells = line.split('\t');
            let mut out = Vec::with_capacity(columns.len());
            for &col in columns {
                let raw = cells.next().ok_or_else(|| {
                    reject(
                        "axioma.studio.invalid_range",
                        422,
                        "missing paste cell",
                        Some(row_id.clone()),
                        Some(row_idx + 1),
                        Some(col.to_owned()),
                    )
                })?;
                let parsed = Money::parse_major(raw, self.currency).map_err(|e| {
                    reject(
                        "axioma.studio.invalid_edit",
                        422,
                        &e.to_string(),
                        Some(row_id.clone()),
                        Some(row_idx + 1),
                        Some(col.to_owned()),
                    )
                })?;
                out.push(parsed.format_major('.').map_err(|e| {
                    reject(
                        "axioma.studio.invalid_edit",
                        422,
                        &e.to_string(),
                        Some(row_id.clone()),
                        Some(row_idx + 1),
                        Some(col.to_owned()),
                    )
                })?);
            }
            if cells.next().is_some() {
                return Err(reject(
                    "axioma.studio.invalid_range",
                    422,
                    "extra paste cell",
                    Some(row_id.clone()),
                    Some(row_idx + 1),
                    None,
                ));
            }
            normalized.push(out.join("\t"));
        }
        if lines.next().is_some() {
            return Err(reject(
                "axioma.studio.invalid_range",
                422,
                "extra paste row",
                None,
                Some(rows.len() + 1),
                None,
            ));
        }
        let receipt = self
            .state
            .apply_t0_atomic(
                client_op_id.clone(),
                PasteTsvRange {
                    rows,
                    columns,
                    tsv: &normalized.join("\n"),
                },
                &DirectEntry,
            )
            .map_err(|e| {
                reject(
                    "axioma.studio.invalid_edit",
                    422,
                    &format!("{e:?}"),
                    None,
                    None,
                    None,
                )
            })?;
        self.recalc_count += 1;
        let total = columns
            .first()
            .and_then(|col| self.state.accumulators().total(col))
            .map(WireMoney::from);
        self.latest_op = Some(client_op_id.clone());
        self.committed.insert(
            client_op_id.clone(),
            CommittedOp {
                payload,
                receipt: receipt.clone(),
                total,
            },
        );
        Ok(PasteOutcome {
            document_id: self.document_id.clone(),
            client_op_id,
            receipt,
            applied_rows: rows.len(),
            replayed: false,
            recalc_count: self.recalc_count,
        })
    }

    /// Apply a validated multi-row/column spreadsheet paste directly against existing row keys.
    pub fn apply_paste(
        &mut self,
        document_id: &PrefixedUlid,
        client_op_id: PrefixedUlid,
        rows: &[PrefixedUlid],
        columns: &[&str],
        tsv: &str,
    ) -> Result<EditReceipt, ProblemDetails> {
        self.apply_paste_checked(document_id, client_op_id, rows, columns, tsv)
            .map(|o| o.receipt)
            .map_err(|r| r.problem)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn ulid(prefix: &str, n: u64) -> Result<PrefixedUlid, String> {
        PrefixedUlid::from_parts(prefix, 0, 0, n).map_err(|e| e.to_string())
    }

    fn rub(minor: i64) -> Result<Money, String> {
        Money::new(minor, CurrencyCode::RUB).map_err(|e| e.to_string())
    }

    fn make_doc(doc: PrefixedUlid, rows: &[(PrefixedUlid, i64)]) -> Result<DocumentDraft, String> {
        let mut map = DocumentRows::new();
        for (row_id, minor) in rows {
            map.insert(
                row_id.clone(),
                BTreeMap::from([("amount".into(), rub(*minor)?)]),
            );
        }
        DocumentDraft::new(doc, "docs.goods_receipt", CurrencyCode::RUB, map).map_err(|e| e.detail)
    }

    #[test]
    fn o7_isolates_two_documents_and_rejects_foreign_or_missing_row_with_comparison()
    -> Result<(), String> {
        let doc_a_id = ulid("doc", 1)?;
        let doc_b_id = ulid("doc", 2)?;
        let (a1, a2) = (ulid("row", 11)?, ulid("row", 12)?);
        let (b1, b2) = (ulid("row", 21)?, ulid("row", 22)?);
        let mut doc_a = make_doc(
            doc_a_id.clone(),
            &[(a1.clone(), 10_000), (a2.clone(), 24_000)],
        )?;
        let mut doc_b = make_doc(doc_b_id.clone(), &[(b1.clone(), 700), (b2.clone(), 800)])?;

        // Edit a2 = 240,50 RUB via Cell and b2 = 9,00 RUB via Field.
        let out_a = doc_a
            .edit_row(RowEdit {
                document_id: doc_a_id.clone(),
                row_id: a2.clone(),
                field: "amount".into(),
                value: rub(24_050)?,
                client_op_id: ulid("cmd", 1)?,
                source: EditSource::Cell,
            })
            .map_err(|e| e.problem.detail)?;
        let out_b = doc_b
            .edit_row(RowEdit {
                document_id: doc_b_id.clone(),
                row_id: b2.clone(),
                field: "amount".into(),
                value: rub(900)?,
                client_op_id: ulid("cmd", 2)?,
                source: EditSource::Field,
            })
            .map_err(|e| e.problem.detail)?;

        assert_eq!(out_a.total.map(|m| m.minor), Some(34_050));
        assert_eq!(out_b.total.map(|m| m.minor), Some(1_600));

        // Attempt to substitute b2 into document A — must reject, preserve entered value, leave A unchanged.
        let rejected = doc_a
            .edit_row(RowEdit {
                document_id: doc_a_id.clone(),
                row_id: b2.clone(),
                field: "amount".into(),
                value: rub(99_900)?,
                client_op_id: ulid("cmd", 3)?,
                source: EditSource::Paste,
            })
            .err()
            .ok_or("foreign row b2 was accepted in document A")?;
        assert_eq!(rejected.problem.code, "axioma.studio.row_not_found");
        assert_eq!(rejected.problem.status, 404);
        assert!(!rejected.applied);
        assert_eq!(rejected.attempted_value, rub(99_900)?);
        assert_eq!(rejected.current_value, None);
        assert_eq!(rejected.sequence, 1);
        assert_eq!(doc_a.recalc_count(), 1);

        // Retry after rejection with a valid row key a1 succeeds and does not touch B.
        let retry = doc_a
            .edit_row(RowEdit {
                document_id: doc_a_id,
                row_id: a1.clone(),
                field: "amount".into(),
                value: rub(10_000)?,
                client_op_id: ulid("cmd", 4)?,
                source: EditSource::Field,
            })
            .map_err(|e| e.problem.detail)?;
        assert_eq!(retry.receipt.sequence, 2);
        assert_eq!(doc_a.read_cell(&a1, "amount"), Some(rub(10_000)?));
        assert_eq!(doc_a.read_cell(&a2, "amount"), Some(rub(24_050)?));
        assert_eq!(doc_a.total("amount"), Some(rub(34_050)?));
        assert_eq!(doc_b.read_cell(&b1, "amount"), Some(rub(700)?));
        assert_eq!(doc_b.read_cell(&b2, "amount"), Some(rub(900)?));
        assert_eq!(doc_b.total("amount"), Some(rub(1_600)?));
        assert_eq!(doc_b.sequence(), 1);
        Ok(())
    }

    #[test]
    fn o8_coalesces_enter_and_blur_and_preserves_cursor_when_total_precedes_patch()
    -> Result<(), String> {
        let doc_a_id = ulid("doc", 1)?;
        let (a1, a2) = (ulid("row", 11)?, ulid("row", 12)?);
        let mut doc_a = make_doc(doc_a_id.clone(), &[(a1.clone(), 0), (a2.clone(), 0)])?;

        // Paste both amounts (100 and 240 RUB) through the unified document draft.
        let pasted = doc_a
            .apply_paste(
                &doc_a_id,
                ulid("cmd", 1)?,
                &[a1.clone(), a2.clone()],
                &["amount"],
                "100,00\n240,00",
            )
            .map_err(|e| e.detail)?;
        assert_eq!(pasted.sequence, 1);
        assert_eq!(doc_a.total("amount"), Some(rub(34_000)?));

        // Focus a2.amount and edit 240 -> 240,50; Enter (Cell) and Blur (Field) fire with same client_op_id.
        doc_a
            .set_cursor(a2.clone(), "amount")
            .map_err(|e| e.detail)?;
        let op2 = ulid("cmd", 2)?;
        let first = doc_a
            .edit_row(RowEdit {
                document_id: doc_a_id.clone(),
                row_id: a2.clone(),
                field: "amount".into(),
                value: rub(24_050)?,
                client_op_id: op2.clone(),
                source: EditSource::Cell,
            })
            .map_err(|e| e.problem.detail)?;
        let second = doc_a
            .edit_row(RowEdit {
                document_id: doc_a_id.clone(),
                row_id: a2.clone(),
                field: "amount".into(),
                value: rub(24_050)?,
                client_op_id: op2.clone(),
                source: EditSource::Field,
            })
            .map_err(|e| e.problem.detail)?;
        assert!(!first.coalesced);
        assert!(second.coalesced);
        assert_eq!(first.receipt, second.receipt);
        assert_eq!(doc_a.sequence(), 2);
        assert_eq!(doc_a.recalc_count(), 2);
        assert_eq!(first.total.map(|m| m.minor), Some(34_050));

        // Same client_op_id with mutated value must be rejected as conflict.
        let conflict = doc_a
            .edit_row(RowEdit {
                document_id: doc_a_id,
                row_id: a2.clone(),
                field: "amount".into(),
                value: rub(24_100)?,
                client_op_id: op2,
                source: EditSource::Paste,
            })
            .err()
            .ok_or("conflicting replay was accepted")?;
        assert_eq!(conflict.problem.status, 409);

        // Response contains total first and a1 before a2; reading a2.amount must not fall back to patch[0],
        // and a late response for a1 must not move the cursor away from a2.amount.
        let response = json!({
            "total": { "currency": "RUB", "minor": "34050" },
            "patch": [
                { "op": "add", "path": format!("/rows/{a1}/amount"), "value": { "currency": "RUB", "minor": "10000" } },
                { "op": "add", "path": format!("/rows/{a2}/amount"), "value": { "currency": "RUB", "minor": "24050" } }
            ]
        });
        let mut cursor = doc_a.cursor().cloned();
        let read_a2 = read_response_field_preserving_cursor(&mut cursor, &a2, "amount", &response)
            .ok_or("missing a2.amount")?;
        assert_eq!(read_a2.minor, 24_050);
        assert_eq!(
            cursor.as_ref().map(|c| (&c.row_id, c.field.as_str())),
            Some((&a2, "amount"))
        );
        let read_a1 = read_response_field_preserving_cursor(&mut cursor, &a1, "amount", &response)
            .ok_or("missing a1.amount")?;
        assert_eq!(read_a1.minor, 10_000);
        assert_eq!(
            cursor.as_ref().map(|c| (&c.row_id, c.field.as_str())),
            Some((&a2, "amount"))
        );
        Ok(())
    }

    #[test]
    fn rollback_parity_between_legacy_draft_form_and_document_draft() -> Result<(), String> {
        let doc_id = ulid("doc", 1)?;
        let row_id = ulid("row", 1)?;
        let op = ulid("cmd", 1)?;
        let mut legacy_slot = None;
        let legacy_receipt = DraftForm::edit(
            &mut legacy_slot,
            FieldEdit {
                row_id: row_id.clone(),
                field: "amount".into(),
                value: rub(10_000)?,
                client_op_id: op.clone(),
            },
        )
        .map_err(|e| e.detail)?;

        let mut doc = make_doc(doc_id.clone(), &[(row_id.clone(), 0)])?;
        let new_outcome = doc
            .edit_row(RowEdit {
                document_id: doc_id,
                row_id,
                field: "amount".into(),
                value: rub(10_000)?,
                client_op_id: op,
                source: EditSource::Field,
            })
            .map_err(|e| e.problem.detail)?;

        assert_eq!(legacy_receipt, new_outcome.receipt);
        Ok(())
    }

    #[test]
    fn paste_rejection_preserves_input_and_unified_replay_works_across_paths() -> Result<(), String>
    {
        let doc_a = ulid("doc", 1)?;
        let a1 = ulid("row", 11)?;
        let a2 = ulid("row", 12)?;
        let b2 = ulid("row", 22)?;
        let mut doc = make_doc(doc_a.clone(), &[(a1.clone(), 10_000), (a2.clone(), 24_000)])?;

        // T05-01: Paste with missing/foreign second row preserves raw TSV, row address, seq=0.
        let op1 = ulid("cmd", 1)?;
        let rej = doc
            .apply_paste_checked(
                &doc_a,
                op1.clone(),
                &[a1.clone(), b2.clone()],
                &["amount"],
                "100\n240,50",
            )
            .err()
            .ok_or("paste with foreign second row must fail")?;
        assert_eq!(rej.problem.status, 404);
        assert_eq!(rej.problem.code, "axioma.studio.row_not_found");
        assert_eq!(rej.raw_tsv, "100\n240,50");
        assert_eq!(rej.row_id, Some(b2));
        assert_eq!(rej.row_index, Some(2));
        assert_eq!(rej.applied_rows, 0);
        assert!(!rej.applied);
        assert_eq!(rej.sequence, 0);
        assert_eq!(doc.read_cell(&a1, "amount"), Some(rub(10_000)?));
        assert_eq!(doc.read_cell(&a2, "amount"), Some(rub(24_000)?));

        // Corrected retry with valid rows succeeds and commits once.
        let first = doc
            .apply_paste_checked(
                &doc_a,
                op1.clone(),
                &[a1.clone(), a2.clone()],
                &["amount"],
                "100\n240,50",
            )
            .map_err(|e| e.problem.detail)?;
        assert!(!first.replayed);
        assert_eq!(first.applied_rows, 2);
        assert_eq!(first.recalc_count, 1);

        // T05-02: Identical paste replay returns original receipt without recalculating.
        let replay = doc
            .apply_paste_checked(
                &doc_a,
                op1.clone(),
                &[a1.clone(), a2.clone()],
                &["amount"],
                "100\n240,50",
            )
            .map_err(|e| e.problem.detail)?;
        assert!(replay.replayed);
        assert_eq!(replay.receipt, first.receipt);
        assert_eq!(replay.recalc_count, 1);
        assert_eq!(doc.sequence(), 1);

        // T05-02: Reusing op1 with modified TSV gives 409 conflict without mutating rows.
        let conflict = doc
            .apply_paste_checked(
                &doc_a,
                op1.clone(),
                &[a1.clone(), a2.clone()],
                &["amount"],
                "100\n999,00",
            )
            .err()
            .ok_or("conflicting paste replay must fail")?;
        assert_eq!(conflict.problem.status, 409);
        assert_eq!(conflict.raw_tsv, "100\n999,00");
        assert_eq!(doc.read_cell(&a2, "amount"), Some(rub(24_050)?));

        // T05-02: Cross-path reuse of paste op1 in edit_row also returns 409 conflict.
        let cross = doc
            .edit_row(RowEdit {
                document_id: doc_a,
                row_id: a2,
                field: "amount".into(),
                value: rub(24_050)?,
                client_op_id: op1,
                source: EditSource::Cell,
            })
            .err()
            .ok_or("cross-path reuse of committed op must fail")?;
        assert_eq!(cross.problem.status, 409);
        assert_eq!(doc.recalc_count(), 1);
        Ok(())
    }
}
