//! Generic PDF/A and tabular `.xlsx` rendering port (`DocumentRenderPort`).

use erp_sdk_core::{OrgId, ProblemDetails};
use serde::{Deserialize, Serialize};

use crate::BoxFuture;

/// High-level request to render a PDF/A form or document.
///
/// Parameterized by template type `T` (defaults to `String` for product-neutral usage;
/// vertical products may instantiate `PdfRenderRequest<ProductTemplateEnum>`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PdfRenderRequest<T = String> {
    /// Tenant organization identifier.
    pub org_id: OrgId,
    /// Form or report template identifier.
    pub template: T,
    /// RFC 8785 canonical JSON payload for the template.
    pub canonical_payload_jcs: String,
    /// Optional embedded XML for hybrid PDF/A-3u.
    pub embedded_xml_bytes: Option<Vec<u8>>,
    /// Whether to produce PDF/A-3u instead of PDF/A-2u.
    pub pdf_a3u_hybrid: bool,
}

/// Rendered PDF/A artifact.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PdfArtifact {
    /// Raw PDF/A bytes.
    pub pdf_bytes: Vec<u8>,
    /// SHA-256 hex digest of `pdf_bytes`.
    pub sha256_hex: String,
    /// PDF/A profile string (`"PDF/A-2u"` or `"PDF/A-3u"`).
    pub profile: String,
    /// Render duration in milliseconds.
    pub render_duration_ms: u64,
}

/// High-level request to export a tabular report as `.xlsx`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TabularExportSpec {
    /// Tenant organization identifier.
    pub org_id: OrgId,
    /// Worksheet title.
    pub sheet_title: String,
    /// Ordered column headers.
    pub column_headers: Vec<String>,
    /// Whether to emit live `SUBTOTAL(9, ...)` summary formulas.
    pub include_subtotal_formulas: bool,
}

/// Generic PDF/A (`Typst`) and `.xlsx` (`rust_xlsxwriter`) rendering port.
pub trait DocumentRenderPort<T = String>: Send + Sync {
    /// Renders a form or document into PDF/A-2u or hybrid PDF/A-3u.
    fn render_pdf<'a>(
        &'a self,
        request: &'a PdfRenderRequest<T>,
    ) -> BoxFuture<'a, Result<PdfArtifact, ProblemDetails>>;

    /// Exports structured tabular rows into an `.xlsx` byte payload.
    fn export_tabular_xlsx<'a>(
        &'a self,
        spec: &'a TabularExportSpec,
        rows: &'a [Vec<String>],
    ) -> BoxFuture<'a, Result<Vec<u8>, ProblemDetails>>;
}
