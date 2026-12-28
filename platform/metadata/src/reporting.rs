//! Declarative analytical reports and printable artifact template specifications.

use erp_sdk_core::AccessRequirement;
use serde::{Deserialize, Serialize};

use crate::schema::FieldType;

/// Supported report measure aggregation functions.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ReportAggregate {
    /// Exact checked sum (money / qty / integer).
    Sum,
    /// Row count.
    Count,
    /// Minimum value.
    Min,
    /// Maximum value.
    Max,
}

/// Measure column inside a [`ReportSpec`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReportMeasureSpec {
    /// Source resource or column key.
    pub key: String,
    /// Display title.
    pub label: String,
    /// Aggregation function.
    pub aggregate: ReportAggregate,
}

/// Parameter/filter declaration for a [`ReportSpec`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReportFilterSpec {
    /// Parameter key.
    pub key: String,
    /// Human-readable label.
    pub label: String,
    /// Strict data type.
    pub field_type: FieldType,
    /// Whether the filter must be supplied before execution.
    pub required: bool,
}

/// Declarative SKD-style analytical report definition.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReportSpec {
    /// Unique dotted report key.
    pub key: String,
    /// Display title.
    pub title: String,
    /// Source register, catalog, or semantic query key.
    pub source_key: String,
    /// Grouping dimension keys.
    pub dimensions: Vec<String>,
    /// Aggregated measures.
    pub measures: Vec<ReportMeasureSpec>,
    /// User-configurable filters.
    pub filters: Vec<ReportFilterSpec>,
    /// Supported export format tokens (e.g. `["json", "xlsx", "pdf"]`).
    pub formats: Vec<String>,
    /// Access guard enforced before running the report.
    pub access: AccessRequirement,
}

/// Supported printable document artifact formats.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PrintOutputFormat {
    /// Archival PDF/A-2u.
    PdfA2u,
    /// Archival PDF/A-3u (supports embedded structured payloads).
    PdfA3u,
    /// Streaming Excel workbook.
    Xlsx,
}

/// Declarative printable form template bound to one or more document kinds.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PrintTemplateSpec {
    /// Unique dotted template key.
    pub template_key: String,
    /// Operator-facing label.
    pub title: String,
    /// Document kind keys supported by this template.
    pub doc_kinds: Vec<String>,
    /// Supported output formats.
    pub formats: Vec<PrintOutputFormat>,
    /// Logical template source reference (e.g. `"typst:receipt_v1"`).
    pub template_source_ref: String,
    /// Required parameter keys supplied at render time.
    pub required_params: Vec<String>,
    /// Access requirement enforced prior to rendering.
    pub access: AccessRequirement,
}
