//! Signature policy guard and vector BlueEsigStamp generator.
//!
//! Enforces ст. 169 НК РФ & ст. 9 402-ФЗ: `StampMode::Facsimile` is strictly forbidden on all
//! statutory and primary accounting documents and permitted exclusively on `DocKind::InvoiceToPay`.

use serde::{Deserialize, Serialize};

use crate::RenderError;

/// Document kind classification for signature policy enforcement.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum DocKind {
    /// Universal Transfer Document (УПД 5.03).
    Upd,
    /// Universal Correction Document (УКД 5.02).
    Ukd,
    /// VAT Invoice (Счёт-фактура).
    InvoiceVat,
    /// Act of completed works / services (Акт).
    Act,
    /// Consignment note (ТОРГ-12).
    Torg12,
    /// Cash receipt order (ПКО).
    Pko,
    /// Cash disbursement order (РКО).
    Rko,
    /// Generic cash order alias (`CashOrder`).
    CashOrder,
    /// Construction acceptance act (КС-2).
    Ks2,
    /// Construction cost certificate (КС-3).
    Ks3,
    /// Regulated financial statements.
    Bfo,
    /// Income and expense ledger.
    IncomeExpenseLedger,
    /// Trial balance.
    Osv,
    /// Reconciliation act.
    ReconAct,
    /// Commercial invoice to pay (`INVOICE`) — the ONLY document kind allowing facsimile.
    #[serde(alias = "INVOICE")]
    InvoiceToPay,
}

impl DocKind {
    /// Returns `true` if `StampMode::Facsimile` is legally permitted on this document kind.
    #[must_use]
    pub const fn allows_facsimile(self) -> bool {
        matches!(self, Self::InvoiceToPay)
    }

    /// Canonical uppercase tag used in deterministic BLAKE3 document identity derivation.
    #[must_use]
    pub const fn canonical_tag(self) -> &'static str {
        match self {
            Self::Upd => "UPD",
            Self::Ukd => "UKD",
            Self::InvoiceVat => "INVOICE_VAT",
            Self::Act => "ACT",
            Self::Torg12 => "TORG12",
            Self::Pko => "PKO",
            Self::Rko => "RKO",
            Self::CashOrder => "CASH_ORDER",
            Self::Ks2 => "KS2",
            Self::Ks3 => "KS3",
            Self::Bfo => "BFO",
            Self::IncomeExpenseLedger => "INCOME_EXPENSE_LEDGER",
            Self::Osv => "OSV",
            Self::ReconAct => "RECON_ACT",
            Self::InvoiceToPay => "INVOICE",
        }
    }
}

/// Qualified electronic signature visual stamp payload (`BlueEsigStamp`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BlueEsigStamp {
    /// Certificate serial number in hexadecimal.
    pub cert_serial_hex: String,
    /// Signer full name.
    pub signer_fio: String,
    /// Signer job title.
    pub signer_title: String,
    /// Qualified TSP timestamp in UTC ISO-8601 (`YYYY-MM-DDTHH:MM:SSZ`).
    pub tsp_utc: String,
    /// Optional 36-character GUID of Machine-Readable Power of Attorney / delegation mandate.
    pub mandate_guid: Option<String>,
}

/// Visual signature/stamp rendering mode.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "mode", rename_all = "snake_case")]
pub enum StampMode {
    /// No signature stamp rendered.
    None,
    /// Graphic facsimile signature (permitted ONLY on `DocKind::InvoiceToPay`).
    Facsimile {
        /// Display name of signer.
        signer_name: String,
        /// Job title of signer.
        signer_title: String,
    },
    /// Vector blue qualified electronic signature stamp (`BlueEsigStamp` + optional mandate GUID).
    BlueEsigStamp(BlueEsigStamp),
}

impl StampMode {
    /// Canonical stable string representation for deterministic BLAKE3 hashing.
    #[must_use]
    pub fn canonical_fingerprint(&self) -> String {
        match self {
            Self::None => "NONE".to_owned(),
            Self::Facsimile {
                signer_name,
                signer_title,
            } => format!("FACSIMILE|{signer_name}|{signer_title}"),
            Self::BlueEsigStamp(stamp) => format!(
                "BLUE_ESIG|{}|{}|{}|{}|{}",
                stamp.cert_serial_hex,
                stamp.signer_fio,
                stamp.signer_title,
                stamp.tsp_utc,
                stamp.mandate_guid.as_deref().unwrap_or("")
            ),
        }
    }
}

/// Type- and runtime-level guard enforcing statutory signature policy on printed forms.
#[derive(Debug, Clone, Copy, Default)]
pub struct RenderSignaturePolicyGuard;

impl RenderSignaturePolicyGuard {
    /// Validates that `stamp_mode` is legal for `doc_kind` and well-formed.
    pub fn validate(doc_kind: DocKind, stamp_mode: &StampMode) -> Result<(), RenderError> {
        match stamp_mode {
            StampMode::None => Ok(()),
            StampMode::Facsimile {
                signer_name,
                signer_title,
            } => {
                if !doc_kind.allows_facsimile() {
                    return Err(RenderError::FacsimileForbiddenOnStatutoryDoc { doc_kind });
                }
                if signer_name.trim().is_empty() || signer_title.trim().is_empty() {
                    return Err(RenderError::InvalidStampMetadata(
                        "facsimile signer_name and signer_title must be non-empty".to_owned(),
                    ));
                }
                Ok(())
            }
            StampMode::BlueEsigStamp(stamp) => validate_blue_esig_stamp(stamp),
        }
    }
}

fn validate_blue_esig_stamp(stamp: &BlueEsigStamp) -> Result<(), RenderError> {
    if stamp.cert_serial_hex.trim().is_empty() {
        return Err(RenderError::InvalidStampMetadata(
            "cert_serial_hex must be non-empty".to_owned(),
        ));
    }
    if stamp.signer_fio.trim().is_empty() {
        return Err(RenderError::InvalidStampMetadata(
            "signer_fio must be non-empty".to_owned(),
        ));
    }
    if stamp.tsp_utc.trim().is_empty() {
        return Err(RenderError::InvalidStampMetadata(
            "tsp_utc must be non-empty".to_owned(),
        ));
    }
    if let Some(guid) = &stamp.mandate_guid
        && !is_valid_guid_36(guid)
    {
        return Err(RenderError::InvalidStampMetadata(format!(
            "mandate_guid must be a 36-char GUID (8-4-4-4-12), got '{guid}'"
        )));
    }
    Ok(())
}

fn is_valid_guid_36(guid: &str) -> bool {
    if guid.len() != 36 {
        return false;
    }
    let bytes = guid.as_bytes();
    for (idx, &b) in bytes.iter().enumerate() {
        if idx == 8 || idx == 13 || idx == 18 || idx == 23 {
            if b != b'-' {
                return false;
            }
        } else if !b.is_ascii_hexdigit() {
            return false;
        }
    }
    true
}

/// Localized text labels used by [`render_blue_esig_stamp_svg_with_labels`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct BlueEsigStampLabels<'a> {
    /// Header text (e.g. `"DIGITALLY SIGNED DOCUMENT"`).
    pub header: &'a str,
    /// Label prefix before certificate serial hex.
    pub cert_prefix: &'a str,
    /// Label prefix before signer name and title.
    pub signer_prefix: &'a str,
    /// Label prefix before TSP UTC timestamp.
    pub timestamp_prefix: &'a str,
    /// Label prefix before optional delegation mandate GUID.
    pub mandate_prefix: &'a str,
}

impl Default for BlueEsigStampLabels<'static> {
    fn default() -> Self {
        Self {
            header: "DIGITALLY SIGNED DOCUMENT",
            cert_prefix: "Certificate",
            signer_prefix: "Signer",
            timestamp_prefix: "TSP Timestamp (UTC)",
            mandate_prefix: "Mandate",
        }
    }
}

/// Renders a deterministic vector SVG `BlueEsigStamp` badge (including mandate GUID if present)
/// using default English labels.
#[must_use]
pub fn render_blue_esig_stamp_svg(stamp: &BlueEsigStamp) -> String {
    render_blue_esig_stamp_svg_with_labels(stamp, &BlueEsigStampLabels::default())
}

/// Renders a deterministic vector SVG `BlueEsigStamp` badge with caller-supplied localized labels.
#[must_use]
pub fn render_blue_esig_stamp_svg_with_labels(
    stamp: &BlueEsigStamp,
    labels: &BlueEsigStampLabels<'_>,
) -> String {
    let cert = escape_xml_text(&stamp.cert_serial_hex);
    let fio = escape_xml_text(&stamp.signer_fio);
    let title = escape_xml_text(&stamp.signer_title);
    let tsp = escape_xml_text(&stamp.tsp_utc);
    let header = escape_xml_text(labels.header);
    let cert_prefix = escape_xml_text(labels.cert_prefix);
    let signer_prefix = escape_xml_text(labels.signer_prefix);
    let timestamp_prefix = escape_xml_text(labels.timestamp_prefix);
    let mandate_prefix = escape_xml_text(labels.mandate_prefix);
    let mandate_line = match &stamp.mandate_guid {
        Some(guid) => format!(
            r##"<text x="12" y="88" font-size="8.5" fill="#1D4ED8">{mandate_prefix}: {}</text>"##,
            escape_xml_text(guid)
        ),
        None => String::new(),
    };

    format!(
        concat!(
            r##"<svg xmlns="http://www.w3.org/2000/svg" width="320" height="102" viewBox="0 0 320 102">"##,
            r##"<rect x="1.5" y="1.5" width="317" height="99" rx="6" ry="6" fill="#EFF6FF" stroke="#1D4ED8" stroke-width="2"/>"##,
            r##"<text x="12" y="20" font-size="10" font-weight="bold" fill="#1D4ED8">{header}</text>"##,
            r##"<text x="12" y="37" font-size="9" fill="#1E3A8A">{cert_prefix}: {cert}</text>"##,
            r##"<text x="12" y="52" font-size="9" fill="#1E3A8A">{signer_prefix}: {fio} ({title})</text>"##,
            r##"<text x="12" y="67" font-size="9" fill="#1E3A8A">{timestamp_prefix}: {tsp}</text>"##,
            "{mandate_line}",
            r##"</svg>"##
        ),
        header = header,
        cert_prefix = cert_prefix,
        signer_prefix = signer_prefix,
        timestamp_prefix = timestamp_prefix,
        cert = cert,
        fio = fio,
        title = title,
        tsp = tsp,
        mandate_line = mandate_line
    )
}

pub(crate) fn escape_xml_text(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for ch in input.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&apos;"),
            c => out.push(c),
        }
    }
    out
}
