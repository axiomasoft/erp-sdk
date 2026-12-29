//! Canonical form checkpoints, normalized spreadsheet paste, transient draft state,
//! and pinned grid window sessions.

use std::sync::Mutex;

use erp_sdk_core::{PrefixedUlid, ProblemDetails, TenantCtx, jcs_sha256_hex};
use erp_sdk_ports::SemanticQuery;

use crate::adapters::{
    form_edit,
    grid_window::{WindowRequest, fetch_window},
    spreadsheet,
};
use crate::domain::form_session::{EditReceipt, FormError, FormSession, PasteTsvRange, StateToken};
use crate::domain::grid_window::GridWindowDto;
use crate::ports::domain_calculator::DomainCalculator;

/// Canonical checkpoint for the host's undo and recovery stack.
pub fn form_checkpoint(form: &FormSession) -> Result<StateToken, FormError> {
    form.state_token(zstd::bulk::compress, |bytes| {
        *blake3::hash(bytes).as_bytes()
    })
}

/// Normalize spreadsheet grouping only in the integral part of well-formed triads.
/// The SDK owns the decimal parser, rounding, rectangle and atomic commit.
pub fn paste_spreadsheet(
    form: &mut FormSession,
    op: PrefixedUlid,
    range: PasteTsvRange<'_>,
    calculator: &impl DomainCalculator,
) -> Result<EditReceipt, FormError> {
    let spaces = [' ', '\u{a0}', '\u{2009}', '\u{202f}'];
    let mut normalized = String::with_capacity(range.tsv.len());
    for cell in range.tsv.split_inclusive(['\t', '\n']) {
        let value = cell.trim();
        let unsigned = value.strip_prefix(['+', '-']).unwrap_or(value);
        let (whole, fraction) = unsigned.split_once([',', '.']).unwrap_or((unsigned, ""));
        if fraction.contains(spaces) {
            return Err(FormError::InvalidDecimal);
        }
        if whole.contains(spaces) {
            for (index, group) in whole.split(spaces).enumerate() {
                if !(if index == 0 { 1..=3 } else { 3..=3 }).contains(&group.len())
                    || !group.bytes().all(|b| b.is_ascii_digit())
                {
                    return Err(FormError::InvalidDecimal);
                }
            }
        }
        normalized.extend(cell.chars().filter(|ch| !spaces.contains(ch)));
    }
    form.apply_t0_atomic(
        op,
        PasteTsvRange {
            tsv: &normalized,
            ..range
        },
        calculator,
    )
}

/// Transient in-memory form draft state shared across transports.
#[derive(Default)]
pub struct Draft {
    /// Active form draft, when initialized.
    pub form: Option<form_edit::DraftForm>,
    /// Most recently accepted client operation id.
    pub latest: Option<PrefixedUlid>,
    /// Set of acknowledged client operation ids for idempotency.
    pub acknowledged: std::collections::BTreeSet<PrefixedUlid>,
    /// Active spreadsheet grid session and currency, when opened.
    pub grid: Option<(erp_sdk_core::CurrencyCode, FormSession)>,
}

/// A single transient draft and its last accepted operation, shared by both transports.
#[derive(Default)]
pub struct DraftState(pub(crate) Mutex<Draft>);

impl DraftState {
    /// Check the operation before decoding the amount. Failed previews remain retryable.
    pub fn edit<'de>(
        &self,
        payload: impl serde::Deserializer<'de>,
    ) -> Result<EditReceipt, ProblemDetails> {
        use serde::Deserialize;
        let invalid = |e: String| {
            ProblemDetails::from_code("axioma.validation.invalid_payload", e).with_status(422)
        };
        let input = serde_json::Value::deserialize(payload).map_err(|e| invalid(e.to_string()))?;
        let id = input["clientOpId"]
            .as_str()
            .ok_or_else(|| invalid("missing operation".into()))?;
        let op = PrefixedUlid::parse(id).map_err(|e| invalid(e.to_string()))?;
        let mut state = self.0.lock().map_err(|_| {
            ProblemDetails::from_code("axioma.studio.invalid_session", "form lock poisoned")
                .with_status(500)
        })?;
        if state
            .latest
            .as_ref()
            .is_some_and(|last| last.prefix() != op.prefix() || last >= &op)
        {
            return Err(ProblemDetails::from_code(
                "axioma.studio.stale_edit",
                "operation already superseded",
            )
            .with_status(409));
        }
        if input["kind"] == "AckDirective" {
            let directive = PrefixedUlid::parse(input["directiveId"].as_str().unwrap_or_default())
                .map_err(|e| invalid(e.to_string()))?;
            state.acknowledged.insert(directive);
            if state.acknowledged.len() > 256 {
                state.acknowledged.pop_first();
            }
            state.latest = Some(op.clone());
            return Ok(EditReceipt {
                ack_client_op_id: op,
                sequence: state.grid.as_ref().map_or(0, |(_, grid)| grid.sequence()),
                cascade_gen: state
                    .grid
                    .as_ref()
                    .map_or(0, |(_, grid)| grid.cascade_gen()),
                patch: vec![],
            });
        }
        if input["kind"] == "PasteTsvRange" {
            let receipt = spreadsheet::apply(&mut state, op.clone(), input)?;
            state.latest = Some(op);
            return Ok(receipt);
        }
        let edit = serde_json::from_value(input).map_err(|e| invalid(e.to_string()))?;
        let receipt = form_edit::DraftForm::edit(&mut state.form, edit)?;
        state.latest = Some(op);
        Ok(receipt)
    }
}

struct ActiveWindow {
    epoch: u32,
    filters_hash: String,
    pin: Option<i64>,
}

/// Session fence shared by the opaque native handle and authenticated HTTP grid.
/// Only the selection and horizon survive a read, never rows or authorization.
#[derive(Default)]
pub struct WindowSession(Mutex<Option<ActiveWindow>>);

impl WindowSession {
    /// Pin the first successful result and discard late completions after filter changes.
    pub async fn fetch(
        &self,
        port: &dyn SemanticQuery,
        ctx: &TenantCtx,
        mut request: WindowRequest,
    ) -> Result<GridWindowDto, ProblemDetails> {
        let invalid = |msg: &str| {
            ProblemDetails::from_code("axioma.studio.invalid_session", msg).with_status(422)
        };
        let lock = || self.0.lock().map_err(|_| invalid("grid lock poisoned"));
        if !(80..=200).contains(&request.limit) {
            // Preserve the SDK's HTTP validation code without advancing the epoch.
            return fetch_window(port, ctx, &request).await;
        }
        let filters_hash =
            jcs_sha256_hex(&request.filters).map_err(|_| invalid("invalid filters"))?;
        {
            let mut slot = lock()?;
            if slot.as_ref().is_none_or(|a| request.query_epoch > a.epoch) {
                if request.cursor.is_some() {
                    return Err(invalid("new epoch requires first page"));
                }
                *slot = Some(ActiveWindow {
                    epoch: request.query_epoch,
                    filters_hash: filters_hash.clone(),
                    pin: None,
                });
            }
            let active = slot
                .as_ref()
                .filter(|a| a.epoch == request.query_epoch && a.filters_hash == filters_hash)
                .ok_or_else(|| invalid("stale epoch or changed filters"))?;
            if let Some(pin) = active.pin {
                let pin = pin.to_string();
                if request.pinned_watermark.as_ref().is_some_and(|p| p != &pin)
                    || request
                        .cursor
                        .as_ref()
                        .is_some_and(|c| c.sort_key.split('/').next() != Some(&pin))
                {
                    return Err(invalid("snapshot mismatch"));
                }
                request.pinned_watermark = Some(pin);
            } else if request.cursor.is_some() {
                return Err(invalid("first page pending"));
            }
        }
        let window = fetch_window(port, ctx, &request).await?;
        let mut slot = lock()?;
        let active = slot
            .as_mut()
            .filter(|a| a.epoch == request.query_epoch)
            .ok_or_else(|| invalid("superseded grid read"))?;
        let pin = window.snapshot.pinned_watermark;
        if active.pin.is_some_and(|p| p != pin)
            || request
                .pinned_watermark
                .is_some_and(|p| p != pin.to_string())
        {
            return Err(invalid("snapshot changed"));
        }
        active.pin = Some(pin);
        Ok(window)
    }
}
