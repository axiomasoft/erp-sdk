//! Product-agnostic [`erp_sdk_ports::DocumentRenderPort`] adapter backed by sandboxed
//! `Typst 0.15.1` (`compile_pdfa` -> `PDF/A-2u` / `PDF/A-3u`) and `rust_xlsxwriter`.

use std::collections::BTreeMap;
use std::sync::{Arc, RwLock};

use erp_sdk_core::ProblemDetails;
use erp_sdk_ports::{
    BoxFuture, DocumentRenderPort, PdfArtifact, PdfRenderRequest, TabularExportSpec,
};
use serde_json::Value;
use sha2::{Digest, Sha256};

use crate::pdfa_compiler::{
    EmbeddedXmlAttachment, PdfaProfile, RenderTypstPdfaRequest, TypstTemplateBundle, compile_pdfa,
};
use crate::signature_guard::{DocKind, StampMode};
use crate::xlsx_writer::{XlsxCell, write_xlsx_constant_memory};

const DEFAULT_DOCUMENT_TYPST_TEMPLATE: &str = r##"
#set page(paper: "a4", margin: 18mm)
#set text(font: "Liberation Sans", size: 10pt)
#let data = sys.inputs.at("payload_json", default: "{}")
= Axioma Document
#text(size: 8pt)[#data]
"##;

/// Production [`DocumentRenderPort`] backed by sandboxed `Typst 0.15.1` and streaming
/// `rust_xlsxwriter`, with pluggable template registration by key.
#[derive(Debug, Default, Clone)]
pub struct TypstDocumentRenderAdapter {
    templates: Arc<RwLock<BTreeMap<String, String>>>,
}

impl TypstDocumentRenderAdapter {
    /// Creates a new [`TypstDocumentRenderAdapter`] with default fallback template.
    #[must_use]
    pub fn new() -> Self {
        Self::default()
    }

    /// Registers a named Typst template source string under `template_key`.
    pub fn register_template(
        &mut self,
        template_key: impl Into<String>,
        typst_source: impl Into<String>,
    ) {
        self.register_template_shared(template_key, typst_source);
    }

    /// Thread-safe template registration via shared reference.
    pub fn register_template_shared(
        &self,
        template_key: impl Into<String>,
        typst_source: impl Into<String>,
    ) {
        let mut guard = self
            .templates
            .write()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        guard.insert(template_key.into(), typst_source.into());
    }

    /// Returns a cloned copy of a registered template source, if any.
    #[must_use]
    pub fn get_template(&self, template_key: &str) -> Option<String> {
        let guard = self
            .templates
            .read()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        guard.get(template_key).cloned()
    }
}

impl DocumentRenderPort<String> for TypstDocumentRenderAdapter {
    fn render_pdf<'a>(
        &'a self,
        request: &'a PdfRenderRequest<String>,
    ) -> BoxFuture<'a, Result<PdfArtifact, ProblemDetails>> {
        Box::pin(async move {
            let parsed_payload: Value = serde_json::from_str(&request.canonical_payload_jcs)
                .map_err(|e| {
                    ProblemDetails::from_code(
                        "axioma.validation.invalid_payload",
                        format!("invalid canonical_payload_jcs: {e}"),
                    )
                })?;

            let doc_id = parsed_payload
                .get("documentNumber")
                .or_else(|| parsed_payload.get("operationId"))
                .and_then(Value::as_str)
                .map_or_else(
                    || format!("{}:{}", request.org_id.as_str(), request.template),
                    ToOwned::to_owned,
                );

            let main_typst = self
                .get_template(&request.template)
                .unwrap_or_else(|| DEFAULT_DOCUMENT_TYPST_TEMPLATE.to_owned());

            let profile = if request.pdf_a3u_hybrid {
                PdfaProfile::Pdfa3uHybridXml
            } else {
                PdfaProfile::Pdfa2uArchival
            };
            let embedded_xml =
                request
                    .embedded_xml_bytes
                    .as_ref()
                    .map(|bytes| EmbeddedXmlAttachment {
                        filename: format!("{}.xml", request.template),
                        bytes: bytes.clone(),
                    });

            let render_req = RenderTypstPdfaRequest {
                doc_id,
                revision: 1,
                doc_kind: DocKind::Act,
                stamp_mode: StampMode::None,
                profile,
                template_bundle: TypstTemplateBundle {
                    main_typ: main_typst,
                    virtual_files: BTreeMap::new(),
                    custom_fonts: None,
                },
                inputs_jcs: request.canonical_payload_jcs.as_bytes().to_vec(),
                embedded_xml_win1251: embedded_xml,
            };

            let artifact = compile_pdfa(&render_req).map_err(|e| {
                ProblemDetails::from_code(
                    "axioma.render.failed",
                    format!("PDF/A render failed: {e}"),
                )
            })?;
            let sha256_hex = hex::encode(Sha256::digest(&artifact.pdf_bytes));
            Ok(PdfArtifact {
                pdf_bytes: artifact.pdf_bytes,
                sha256_hex,
                profile: profile.label().to_owned(),
                render_duration_ms: artifact.elapsed_micros / 1_000,
            })
        })
    }

    fn export_tabular_xlsx<'a>(
        &'a self,
        spec: &'a TabularExportSpec,
        rows: &'a [Vec<String>],
    ) -> BoxFuture<'a, Result<Vec<u8>, ProblemDetails>> {
        Box::pin(async move {
            let typed_rows: Vec<Vec<XlsxCell>> = rows
                .iter()
                .map(|r| {
                    r.iter()
                        .cloned()
                        .map(|value| XlsxCell::Text { value })
                        .collect()
                })
                .collect();
            let out = write_xlsx_constant_memory(
                &spec.sheet_title,
                &spec.column_headers,
                &typed_rows,
                None,
            )
            .map_err(|e| {
                ProblemDetails::from_code(
                    "axioma.render.failed",
                    format!("XLSX export failed: {e}"),
                )
            })?;
            Ok(out)
        })
    }
}
