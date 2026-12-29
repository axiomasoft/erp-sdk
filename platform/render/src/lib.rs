//! Sandboxed Typst 0.15.1 PDF/A-2u & PDF/A-3u compiler, isolated [`TypstWorkerPool`],
//! domain-neutral QR/PDF417 barcodes, signature stamp guard, and `rust_xlsxwriter`
//! (`constant_memory`) `.xlsx` export kernel (`#![forbid(unsafe_code)]`, 0 product tokens).

#![forbid(unsafe_code)]

pub mod barcodes;
pub mod pdfa_compiler;
pub mod pivot_export;
pub mod port_adapter;
pub mod scan_normalizer;
pub mod signature_guard;
pub mod typst_worker_pool;
pub mod typst_world;
pub mod xlsx_writer;

use thiserror::Error;

/// FFI-aligned success status code.
pub const AXIOMA_RS_OK: i32 = 0;
/// Invalid UTF-8 input.
pub const AXIOMA_RS_ERR_INVALID_UTF8: i32 = 2;
/// Invalid RFC 8785 JCS input.
pub const AXIOMA_RS_ERR_INVALID_JCS_INPUT: i32 = 3;
/// Typst compilation or sandbox access error.
pub const AXIOMA_RS_ERR_TYPST_COMPILE_FAILED: i32 = 20;
/// PDF/A-2u / PDF/A-3u conformance or signature policy error.
pub const AXIOMA_RS_ERR_PDFA_CONFORMANCE_FAILED: i32 = 21;
/// XLSX writer I/O error.
pub const AXIOMA_RS_ERR_XLSX_STREAM_IO_FAILED: i32 = 22;
/// XLSX limit exceeded (`10^15 - 1` mantissa ceiling or `tmpfs` TMPDIR).
pub const AXIOMA_RS_ERR_XLSX_LIMIT_EXCEEDED: i32 = 23;

/// Canonical error type for `axioma-render`.
#[derive(Debug, Error)]
pub enum RenderError {
    /// Input JSON/JCS failed parsing or canonicalization.
    #[error("invalid JCS input: {0}")]
    InvalidJcsInput(String),

    /// Input bytes are not valid UTF-8.
    #[error("invalid UTF-8 input: {0}")]
    InvalidUtf8(String),

    /// Sandbox violation inside [`AxiomaTypstWorld`].
    #[error("sandbox access denied: {0}")]
    SandboxAccessDenied(String),

    /// Typst template compilation or layout failed.
    #[error("typst compilation failed: {0}")]
    TypstCompileFailed(String),

    /// Typst compilation exceeded the worker pool hard timeout.
    #[error("typst compilation timed out after {timeout_ms} ms")]
    TypstTimeout {
        /// Enforced hard timeout in milliseconds.
        timeout_ms: u64,
    },

    /// Typst worker pool capacity or runaway-worker quarantine ceiling reached.
    #[error("typst worker pool exhausted: {0}")]
    TypstPoolExhausted(String),

    /// PDF/A-2u or PDF/A-3u conformance failure.
    #[error("PDF/A conformance failed: {0}")]
    PdfaConformanceFailed(String),

    /// Facsimile stamp forbidden on regulated/primary document.
    #[error("facsimile stamp is forbidden on document kind {doc_kind:?}")]
    FacsimileForbiddenOnStatutoryDoc {
        /// Document kind that rejected the facsimile stamp.
        doc_kind: signature_guard::DocKind,
    },

    /// Invalid electronic signature metadata.
    #[error("invalid stamp metadata: {0}")]
    InvalidStampMetadata(String),

    /// Invalid barcode payload.
    #[error("invalid barcode input: {0}")]
    InvalidBarcodeInput(String),

    /// XLSX writer I/O or state machine failure.
    #[error("XLSX stream I/O failed: {0}")]
    XlsxStreamIoFailed(String),

    /// XLSX writer limit exceeded (IEEE-754 `10^15 - 1` mantissa or `tmpfs` TMPDIR).
    #[error("XLSX limit exceeded: {0}")]
    XlsxLimitExceeded(String),
}

impl RenderError {
    /// Returns the deterministic status code.
    #[must_use]
    pub const fn ffi_status_code(&self) -> i32 {
        match self {
            Self::InvalidUtf8(_) => AXIOMA_RS_ERR_INVALID_UTF8,
            Self::InvalidJcsInput(_) | Self::InvalidBarcodeInput(_) => {
                AXIOMA_RS_ERR_INVALID_JCS_INPUT
            }
            Self::SandboxAccessDenied(_)
            | Self::TypstCompileFailed(_)
            | Self::TypstTimeout { .. }
            | Self::TypstPoolExhausted(_) => AXIOMA_RS_ERR_TYPST_COMPILE_FAILED,
            Self::PdfaConformanceFailed(_)
            | Self::FacsimileForbiddenOnStatutoryDoc { .. }
            | Self::InvalidStampMetadata(_) => AXIOMA_RS_ERR_PDFA_CONFORMANCE_FAILED,
            Self::XlsxStreamIoFailed(_) => AXIOMA_RS_ERR_XLSX_STREAM_IO_FAILED,
            Self::XlsxLimitExceeded(_) => AXIOMA_RS_ERR_XLSX_LIMIT_EXCEEDED,
        }
    }
}

pub use barcodes::{
    Pdf417Matrix, crc16_ccitt_false, encode_pdf417_matrix, render_pdf417_cmyk_svg,
    render_pdf417_typst_cmyk, render_qr_svg,
};
pub use pdfa_compiler::{
    AttachedFileRelationship, EmbeddedXmlAttachment, PdfaCompileOptions, PdfaProfile,
    RenderTypstPdfaRequest, RenderedPdfaArtifact, TypstTemplateBundle, compile_pdfa,
    compile_pdfa_strict, compile_pdfa_with_options, compile_pdfa_with_relationship,
    compile_pdfa_with_source_attachment,
};
pub use port_adapter::TypstDocumentRenderAdapter;
pub use signature_guard::{
    BlueEsigStamp, BlueEsigStampLabels, DocKind, RenderSignaturePolicyGuard, StampMode,
    render_blue_esig_stamp_svg, render_blue_esig_stamp_svg_with_labels,
};
pub use typst_worker_pool::{TypstWorkerPool, TypstWorkerPoolConfig, TypstWorkerPoolStats};
pub use typst_world::{
    AxiomaTypstWorld, DataInjectionMode, FontBlob, REQUEST_DATA_VIRTUAL_PATH,
    default_cyrillic_fonts,
};
pub use xlsx_writer::{
    MAX_SAFE_EXCEL_MINOR, XlsxCell, assert_disk_backed_tmpdir, format_minor_kopecks,
    sanitize_formula_text, write_xlsx_constant_memory,
};

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-render";
