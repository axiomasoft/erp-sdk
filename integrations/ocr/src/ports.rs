//! OCR decoder, audit, and clean-custody ports.

use erp_sdk_authz::bank_memo::UntrustedData;
use erp_sdk_core::{OrgId, ProblemDetails};
use erp_sdk_ports::{
    BoxFuture, CustodyBlobRef, FileCustodyPort, OcrExtractionRequest, OcrSecurityFlag, SandboxQuota,
};

use crate::pdf_hidden_span_sanitizer::DecodedPage;

/// Custody adapter with a trusted malware-scan record for the exact tenant and immutable blob.
pub trait OcrFileCustodyPort: FileCustodyPort {
    /// Return the attested byte length only for a CLEAN blob. Reject unknown or pending status.
    fn clean_size<'a>(
        &'a self,
        org: &'a OrgId,
        source: &'a CustodyBlobRef,
    ) -> BoxFuture<'a, Result<u64, ProblemDetails>>;
}

/// Sandboxed format decoder; quotas apply during decoding, before allocation.
pub trait OcrDecoderPort: Send + Sync {
    /// Decode a QR symbol from the source, if present.
    fn qr_payload(
        &self,
        bytes: &UntrustedData<Vec<u8>>,
        limits: &SandboxQuota,
    ) -> Result<Option<String>, ProblemDetails>;
    /// Decode displayed RGB pages and PDF display-list text with effective paint attributes.
    fn pages(
        &self,
        bytes: &UntrustedData<Vec<u8>>,
        limits: &SandboxQuota,
    ) -> Result<Vec<DecodedPage>, ProblemDetails>;
}

/// Append a tenant-scoped security event without recording the hidden instructions.
pub trait OcrAuditPort: Send + Sync {
    /// Record the suppressed span count before exposing the page to extraction.
    fn record(
        &self,
        request: &OcrExtractionRequest,
        flag: OcrSecurityFlag,
        count: usize,
    ) -> Result<(), ProblemDetails>;
}
