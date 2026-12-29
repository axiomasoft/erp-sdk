//! Studio CQRS registration.
pub mod grid_window;
use crate::{
    application::{StudioConfig, StudioMetadataKernel},
    ports::StudioRepository,
};
use erp_sdk_core::ProblemDetails;
use serde_json::Value;
/// Decode and dispatch an additive extension operation.
pub async fn dispatch<R: StudioRepository>(
    r: &mut R,
    c: StudioConfig<'_>,
    key: &str,
    v: &Value,
) -> Result<bool, ProblemDetails> {
    let mut service = StudioMetadataKernel { repo: r, config: c };
    let err = |e: serde_json::Error| {
        ProblemDetails::from_code("axioma.validation.invalid_payload", e.to_string())
    };
    match key {
        "studio.record.create" => {
            service
                .record(serde_json::from_value(v.clone()).map_err(err)?)
                .await?
        }
        "studio.link.create" => {
            service
                .link(serde_json::from_value(v.clone()).map_err(err)?)
                .await?
        }
        _ => return Ok(false),
    }
    Ok(true)
}

pub mod form_edit;
pub mod ordered_edit;
pub mod palette_search;
pub mod pending_recovery;
pub mod session_window;
pub mod spreadsheet;
pub mod yaml_loader;

pub use ordered_edit::{
    EditConflictSnapshot, OrderedDispatch, OrderedEditAck, OrderedEditChange, OrderedEditQueue,
    OrderedRowSnapshot, SubmitStatus,
};
pub use session_window::{Draft, DraftState, WindowSession, form_checkpoint, paste_spreadsheet};
