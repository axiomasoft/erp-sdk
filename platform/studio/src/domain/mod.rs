//! Metadata declarations.
pub mod authorized_screen;
pub mod catalog_guard;
pub mod dialect;
pub mod form_session;
pub mod grid_window;
pub mod key_ledger_reconciler;
pub mod metadata_kernel;
pub mod schema_builder;
pub mod screen_validator;
pub mod slot_guard;

use erp_sdk_core::ProblemDetails;

/// Builds a canonical `422` validation error for studio domain operations.
pub fn invalid(detail: impl ToString) -> ProblemDetails {
    ProblemDetails::from_code("axioma.validation.invalid_payload", detail.to_string())
}

pub(crate) fn ir_problem(code: &str) -> ProblemDetails {
    let mut error = invalid(code).with_status(422);
    error.problem_type = format!("urn:axioma:problem:studio:{}", code.to_ascii_lowercase());
    error.code = code.into();
    error
}
