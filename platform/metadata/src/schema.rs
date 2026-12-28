//! Declarative ERP metadata object specifications (catalogs, documents, registers, links).

use std::collections::{BTreeMap, BTreeSet};

use erp_sdk_core::{AccessRequirement, ProblemDetails, jcs_sha256_hex};
use serde::{Deserialize, Serialize};

use crate::permissions::ObjectPermissionSpec;

/// Canonical metadata object categories in the platform object model.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MetadataKind {
    /// Master-data directory (e.g. counterparties, items, warehouses, projects).
    Catalog,
    /// Transactional business document supporting lifecycle and posting.
    BusinessDocument,
    /// Append-only signed balance or turnover register.
    AccumulationRegister,
    /// Effective-dated / bitemporal fact register.
    BitemporalInfoRegister,
    /// Period-based calculation register with displacement rules.
    CalculationRegister,
    /// Analytical query/report definition.
    Report,
    /// Printable artifact template specification.
    PrintTemplate,
    /// Scheduled or manual background job definition.
    ScheduledJob,
}

/// Strict domain field types (zero floating-point types).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum FieldType {
    /// Bounded UTF-8 text string.
    Text {
        /// Maximum Unicode scalar length.
        max_len: u32,
    },
    /// Exact integer minor-unit money with ISO-4217 currency code.
    Money,
    /// Fixed-scale quantity (`10^-6`).
    QtyMicro,
    /// High-precision quantity or unit price (`10^-11`).
    QtyScaled11,
    /// Timezone-independent calendar business date (`YYYY-MM-DD`).
    BusinessDate,
    /// Unix epoch milliseconds timestamp.
    TimestampMs,
    /// Exact signed 64-bit integer.
    Int64,
    /// Boolean flag.
    Bool,
    /// Closed string enumeration.
    Enum {
        /// Non-empty unique allowed variant identifiers.
        variants: Vec<String>,
    },
    /// Typed reference pointing at another catalog or document entity key.
    Reference {
        /// Target dotted entity key (e.g. `"core.party"`, `"enterprise.project"`).
        target_entity: String,
    },
    /// Boundary-free JSON object payload.
    JsonObject,
}

/// Field descriptor shared by catalogs, documents, tabular sections, and registers.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FieldSpec {
    /// Stable field identifier (snake_case or lower ASCII).
    pub key: String,
    /// Human-readable label.
    pub label: String,
    /// Strict field data type.
    pub field_type: FieldType,
    /// Whether the field must be provided.
    pub required: bool,
    /// Whether the storage engine should maintain a secondary index.
    pub indexed: bool,
    /// Whether the field must be unique within org scope.
    pub unique: bool,
    /// Whether UI renderers should treat the field as read-only by default.
    pub readonly: bool,
    /// Whether the field carries sensitive or PII-classified values.
    pub sensitive: bool,
}

/// Nested row collection belonging to a catalog or document.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TabularSectionSpec {
    /// Section identifier (e.g. `"lines"`).
    pub key: String,
    /// Display title.
    pub label: String,
    /// Column definitions.
    pub fields: Vec<FieldSpec>,
    /// Minimum required row count.
    pub min_rows: u32,
    /// Optional maximum allowed row count.
    pub max_rows: Option<u32>,
}

/// Period reset cadence for document/catalog numbering series.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum NumberResetScope {
    /// Sequence never resets.
    Never,
    /// Sequence resets at the start of each fiscal/calendar year.
    Yearly,
    /// Sequence resets at the start of each month.
    Monthly,
}

/// Hierarchy mode for master-data catalogs.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CatalogHierarchyMode {
    /// Flat catalog with no parent/child relationship.
    #[default]
    None,
    /// Folders (groups) and leaf items coexist in a tree.
    GroupsAndItems,
    /// Every element may act as parent of other elements.
    ItemsOnly,
}

/// Referential delete policy enforced by host storage and CRUD endpoints.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DeleteBehavior {
    /// Reject deletion while referencing rows exist.
    #[default]
    Restrict,
    /// Clear the nullable reference column when target is removed.
    SetNull,
    /// Cascade delete strictly within the same owning parent entity.
    CascadeWithinOwner,
}

/// Extended reference descriptor supporting delete semantics and owner scoping.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReferenceSpec {
    /// Target dotted entity key.
    pub target_entity: String,
    /// Referential integrity behavior on target deletion.
    #[serde(default)]
    pub on_delete: DeleteBehavior,
    /// Optional owning catalog filter field key (for subordinate catalogs).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub owner_field: Option<String>,
}

/// Collision handling policy for automatic document/catalog numbering.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum NumberCollisionPolicy {
    /// Reject duplicate numbers with `409 Conflict`.
    #[default]
    Reject,
    /// Retry allocation using next sequence counter atomically.
    RetryNext,
}

/// Numbering rule supporting gapless legal sequences and org/unit scoping.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NumberingSeriesSpec {
    /// Human-readable prefix (e.g. `"GR-"`, `"SO-"`).
    pub prefix: String,
    /// Whether gaps in committed numbers are forbidden.
    pub gapless: bool,
    /// Reset policy.
    pub reset_scope: NumberResetScope,
    /// Minimum zero-padded digit width.
    pub min_width: u8,
    /// Whether numbering sequences are isolated per organization (`true` by default).
    #[serde(default = "default_true_bool")]
    pub per_org_scope: bool,
    /// Policy on concurrent number collisions.
    #[serde(default)]
    pub collision_policy: NumberCollisionPolicy,
}

const fn default_true_bool() -> bool {
    true
}

/// Declarative movement declaration tying a document to registers and ledger posting.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DocumentMovementsSpec {
    /// Accumulation register keys updated when the document is posted.
    #[serde(default)]
    pub accumulation_registers: Vec<String>,
    /// Information register keys updated when the document is posted.
    #[serde(default)]
    pub info_registers: Vec<String>,
    /// Calculation register keys updated when the document is posted.
    #[serde(default)]
    pub calculation_registers: Vec<String>,
    /// Whether double-entry ledger journal legs are emitted.
    #[serde(default)]
    pub emits_ledger_entries: bool,
    /// Default negative-balance enforcement mode during posting.
    #[serde(default = "default_forbid_negative")]
    pub balance_guard: BalanceGuardMode,
}

const fn default_forbid_negative() -> BalanceGuardMode {
    BalanceGuardMode::ForbidNegative
}

/// Master-data directory specification.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CatalogSpec {
    /// Unique dotted entity key (e.g. `"enterprise.project"`).
    pub key: String,
    /// Display label.
    pub label: String,
    /// Supports parent/child folder hierarchy.
    pub hierarchical: bool,
    /// Detailed hierarchy mode (`GroupsAndItems`, `ItemsOnly`, or `None`).
    #[serde(default)]
    pub hierarchy_mode: CatalogHierarchyMode,
    /// Optional parent owning catalog key (subordinate catalog, e.g. variants owned by items).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub owner_catalog: Option<String>,
    /// Max code length in characters.
    pub code_length: u8,
    /// Header attributes.
    pub fields: Vec<FieldSpec>,
    /// Optional nested tabular sections.
    pub tabular_sections: Vec<TabularSectionSpec>,
    /// Optional automatic numbering rule.
    pub numbering: Option<NumberingSeriesSpec>,
    /// Default access requirement for reads.
    pub access: AccessRequirement,
}

/// Transactional business document specification.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DocumentSpec {
    /// Unique dotted entity key (e.g. `"procurement.goods_receipt"`).
    pub key: String,
    /// Display label.
    pub label: String,
    /// Automatic numbering configuration.
    pub numbering: Option<NumberingSeriesSpec>,
    /// Header fields.
    pub header_fields: Vec<FieldSpec>,
    /// Nested tabular sections (e.g. `"lines"`, `"taxes"`).
    pub tabular_sections: Vec<TabularSectionSpec>,
    /// Whether posting emits double-entry ledger legs.
    pub posts_to_ledger: bool,
    /// Keys of accumulation or info registers updated on post.
    pub target_registers: Vec<String>,
    /// Optional structured movement specification overriding `target_registers`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub movements: Option<DocumentMovementsSpec>,
    /// Optional module capability required to create new instances (historical reads remain allowed).
    pub required_capability: Option<String>,
    /// Registered print template keys attached to this document.
    pub print_templates: Vec<String>,
    /// Default access requirement.
    pub access: AccessRequirement,
}

/// Accumulation register aggregation semantics.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AccumulationKind {
    /// Tracks signed receipts/expenses and point-in-time running balances.
    Balances,
    /// Tracks period turnovers without running balances.
    Turnovers,
}

/// Negative-balance enforcement mode for balance accumulation registers.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum BalanceGuardMode {
    /// Fail closed with conflict if any resource drops below zero.
    #[default]
    ForbidNegative,
    /// Permit temporary negative balance (must be reconciled separately).
    AllowNegative,
}

/// Accumulation register specification (stock, mutual settlements, orders backlog, etc.).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AccumulationRegisterSpec {
    /// Unique dotted register key.
    pub key: String,
    /// Display label.
    pub label: String,
    /// Balances or turnovers mode.
    pub kind: AccumulationKind,
    /// Negative-balance guard policy.
    pub balance_guard: BalanceGuardMode,
    /// Grouping dimensions (e.g. warehouse, item, party).
    pub dimensions: Vec<FieldSpec>,
    /// Additive resources (must be Money, QtyMicro, QtyScaled11, or Int64).
    pub resources: Vec<FieldSpec>,
}

/// Information register specification (optionally bitemporal valid-time + known-time).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InfoRegisterSpec {
    /// Unique dotted register key.
    pub key: String,
    /// Display label.
    pub label: String,
    /// Tracks effective date (`valid_from`) and recording time (`known_at`).
    pub bitemporal: bool,
    /// Key dimensions identifying a slice row.
    pub dimensions: Vec<FieldSpec>,
    /// Stored values / attributes per slice key.
    pub attributes: Vec<FieldSpec>,
}

/// Period-based calculation register specification supporting displacement chains.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CalculationRegisterSpec {
    /// Unique dotted register key.
    pub key: String,
    /// Display label.
    pub label: String,
    /// Period granularity identifier (e.g. `"month"`, `"day"`).
    pub period_granularity: String,
    /// Key dimensions.
    pub dimensions: Vec<FieldSpec>,
    /// Computed numeric/money resources.
    pub resources: Vec<FieldSpec>,
    /// Keys of calculation kinds displaced by entries in this register.
    pub displaces: Vec<String>,
}

/// Typed additive relation connecting two metadata entities (`module_link`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ModuleLinkSpec {
    /// Relation name unique per source entity.
    pub name: String,
    /// Source entity dotted key.
    pub source_entity: String,
    /// Target entity dotted key.
    pub target_entity: String,
    /// Whether the link must be present before posting/committing.
    pub required: bool,
}

/// Validated collection of metadata objects forming a module or full host configuration.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MetadataBundle {
    /// Catalog definitions.
    pub catalogs: Vec<CatalogSpec>,
    /// Document definitions.
    pub documents: Vec<DocumentSpec>,
    /// Accumulation register definitions.
    pub accumulation_registers: Vec<AccumulationRegisterSpec>,
    /// Information register definitions.
    pub info_registers: Vec<InfoRegisterSpec>,
    /// Calculation register definitions.
    pub calculation_registers: Vec<CalculationRegisterSpec>,
    /// Cross-entity module links.
    pub module_links: Vec<ModuleLinkSpec>,
    /// Declared external entity/register keys supplied by other modules (validated at host merge).
    #[serde(default)]
    pub external_refs: Vec<String>,
    /// Declarative object & field-level permission policies.
    #[serde(default)]
    pub permissions: Vec<ObjectPermissionSpec>,
    /// Declarative referential delete policies keyed by `"<owner>.<field>"`.
    #[serde(default)]
    pub reference_specs: BTreeMap<String, ReferenceSpec>,
}

/// Validates a canonical dotted metadata key (`[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+`).
pub fn validate_dotted_key(key: &str) -> Result<(), ProblemDetails> {
    let parts: Vec<&str> = key.split('.').collect();
    if parts.len() < 2 || key.len() > 128 {
        return Err(invalid(format!(
            "metadata key `{key}` must contain at least two dot-separated segments (<= 128 chars)"
        )));
    }
    for part in parts {
        let mut chars = part.chars();
        let Some(first) = chars.next() else {
            return Err(invalid(format!(
                "metadata key `{key}` has an empty segment"
            )));
        };
        if !first.is_ascii_lowercase() {
            return Err(invalid(format!(
                "metadata key segment `{part}` in `{key}` must start with ASCII lowercase letter"
            )));
        }
        if !chars.all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '_') {
            return Err(invalid(format!(
                "metadata key segment `{part}` in `{key}` contains invalid characters"
            )));
        }
    }
    Ok(())
}

fn validate_field_key(owner: &str, key: &str) -> Result<(), ProblemDetails> {
    let mut chars = key.chars();
    let Some(first) = chars.next() else {
        return Err(invalid(format!("empty field key in `{owner}`")));
    };
    if !first.is_ascii_lowercase()
        || !chars.all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '_')
        || key.len() > 64
    {
        return Err(invalid(format!(
            "invalid field key `{key}` in `{owner}` (expected lowercase ASCII snake_case <= 64 chars)"
        )));
    }
    Ok(())
}

fn invalid(detail: impl Into<String>) -> ProblemDetails {
    ProblemDetails::from_code("axioma.validation.invalid_payload", detail.into()).with_status(400)
}

fn is_external_core_ref(entity: &str) -> bool {
    entity.starts_with("core.")
}

fn validate_fields(
    owner: &str,
    fields: &[FieldSpec],
    refs_to_check: &mut Vec<(String, String)>,
) -> Result<(), ProblemDetails> {
    let mut seen = BTreeSet::new();
    for field in fields {
        validate_field_key(owner, &field.key)?;
        if !seen.insert(field.key.as_str()) {
            return Err(invalid(format!(
                "duplicate field `{}` in `{owner}`",
                field.key
            )));
        }
        if field.label.trim().is_empty() {
            return Err(invalid(format!(
                "field `{}` in `{owner}` must have a non-empty label",
                field.key
            )));
        }
        match &field.field_type {
            FieldType::Text { max_len } if *max_len == 0 => {
                return Err(invalid(format!(
                    "text field `{}` in `{owner}` must have max_len > 0",
                    field.key
                )));
            }
            FieldType::Enum { variants } => {
                if variants.is_empty() {
                    return Err(invalid(format!(
                        "enum field `{}` in `{owner}` must declare at least one variant",
                        field.key
                    )));
                }
                let mut vs = BTreeSet::new();
                for v in variants {
                    if v.trim().is_empty() || !vs.insert(v.as_str()) {
                        return Err(invalid(format!(
                            "enum field `{}` in `{owner}` has empty or duplicate variant `{v}`",
                            field.key
                        )));
                    }
                }
            }
            FieldType::Reference { target_entity } => {
                validate_dotted_key(target_entity)?;
                refs_to_check.push((format!("{owner}.{}", field.key), target_entity.clone()));
            }
            _ => {}
        }
    }
    Ok(())
}

fn validate_tabular_sections(
    owner: &str,
    sections: &[TabularSectionSpec],
    refs_to_check: &mut Vec<(String, String)>,
) -> Result<(), ProblemDetails> {
    let mut seen = BTreeSet::new();
    for sec in sections {
        validate_field_key(owner, &sec.key)?;
        if !seen.insert(sec.key.as_str()) {
            return Err(invalid(format!(
                "duplicate tabular section `{}` in `{owner}`",
                sec.key
            )));
        }
        if let Some(max_rows) = sec.max_rows
            && max_rows < sec.min_rows
        {
            return Err(invalid(format!(
                "tabular section `{}.{}` has max_rows < min_rows",
                owner, sec.key
            )));
        }
        validate_fields(&format!("{owner}.{}", sec.key), &sec.fields, refs_to_check)?;
    }
    Ok(())
}

fn validate_resource_types(owner: &str, resources: &[FieldSpec]) -> Result<(), ProblemDetails> {
    for field in resources {
        if !matches!(
            field.field_type,
            FieldType::Money | FieldType::QtyMicro | FieldType::QtyScaled11 | FieldType::Int64
        ) {
            return Err(invalid(format!(
                "register resource `{}.{}` must be Money, QtyMicro, QtyScaled11, or Int64",
                owner, field.key
            )));
        }
    }
    Ok(())
}

fn validate_numbering(
    owner: &str,
    numbering: &Option<NumberingSeriesSpec>,
) -> Result<(), ProblemDetails> {
    if let Some(n) = numbering {
        if n.prefix.trim().is_empty() || n.prefix.len() > 24 {
            return Err(invalid(format!(
                "numbering prefix on `{owner}` must be 1..=24 characters"
            )));
        }
        if n.min_width == 0 || n.min_width > 18 {
            return Err(invalid(format!(
                "numbering min_width on `{owner}` must be within 1..=18"
            )));
        }
    }
    Ok(())
}

fn validate_owner_cycles(catalogs: &[CatalogSpec]) -> Result<(), ProblemDetails> {
    let owners: BTreeMap<&str, &str> = catalogs
        .iter()
        .filter_map(|c| c.owner_catalog.as_deref().map(|o| (c.key.as_str(), o)))
        .collect();
    for start in owners.keys().copied() {
        let mut cur = start;
        let mut visited = BTreeSet::new();
        visited.insert(cur);
        while let Some(next) = owners.get(cur).copied() {
            if !visited.insert(next) {
                return Err(invalid(format!(
                    "cyclic owner_catalog relationship detected involving `{start}` and `{next}`"
                )));
            }
            cur = next;
        }
    }
    Ok(())
}

impl MetadataBundle {
    /// Validates uniqueness, field specs, register resources, references, owner cycles,
    /// numbering, permissions, and links, returning a deterministic RFC 8785 JCS SHA-256 digest.
    pub fn validate(&self) -> Result<String, ProblemDetails> {
        let mut entities = BTreeSet::new();
        let mut registers = BTreeSet::new();
        let mut refs_to_check: Vec<(String, String)> = Vec::new();
        let declared_external: BTreeSet<&str> =
            self.external_refs.iter().map(String::as_str).collect();
        for ext in &declared_external {
            validate_dotted_key(ext)?;
        }

        for cat in &self.catalogs {
            validate_dotted_key(&cat.key)?;
            if !entities.insert(cat.key.as_str()) {
                return Err(invalid(format!("duplicate metadata entity `{}`", cat.key)));
            }
            if cat.code_length == 0 || cat.code_length > 64 {
                return Err(invalid(format!(
                    "catalog `{}` code_length must be within 1..=64",
                    cat.key
                )));
            }
            validate_numbering(&cat.key, &cat.numbering)?;
            if let Some(owner) = &cat.owner_catalog {
                validate_dotted_key(owner)?;
                if owner == &cat.key {
                    return Err(invalid(format!(
                        "catalog `{}` cannot be its own owner_catalog",
                        cat.key
                    )));
                }
                refs_to_check.push((format!("{}.owner_catalog", cat.key), owner.clone()));
            }
            validate_fields(&cat.key, &cat.fields, &mut refs_to_check)?;
            validate_tabular_sections(&cat.key, &cat.tabular_sections, &mut refs_to_check)?;
        }
        validate_owner_cycles(&self.catalogs)?;

        for doc in &self.documents {
            validate_dotted_key(&doc.key)?;
            if !entities.insert(doc.key.as_str()) {
                return Err(invalid(format!("duplicate metadata entity `{}`", doc.key)));
            }
            validate_numbering(&doc.key, &doc.numbering)?;
            validate_fields(&doc.key, &doc.header_fields, &mut refs_to_check)?;
            validate_tabular_sections(&doc.key, &doc.tabular_sections, &mut refs_to_check)?;
        }

        for reg in &self.accumulation_registers {
            validate_dotted_key(&reg.key)?;
            if !registers.insert(reg.key.as_str()) {
                return Err(invalid(format!("duplicate register `{}`", reg.key)));
            }
            validate_fields(&reg.key, &reg.dimensions, &mut refs_to_check)?;
            validate_fields(&reg.key, &reg.resources, &mut refs_to_check)?;
            validate_resource_types(&reg.key, &reg.resources)?;
        }

        for reg in &self.info_registers {
            validate_dotted_key(&reg.key)?;
            if !registers.insert(reg.key.as_str()) {
                return Err(invalid(format!("duplicate register `{}`", reg.key)));
            }
            validate_fields(&reg.key, &reg.dimensions, &mut refs_to_check)?;
            validate_fields(&reg.key, &reg.attributes, &mut refs_to_check)?;
        }

        for reg in &self.calculation_registers {
            validate_dotted_key(&reg.key)?;
            if !registers.insert(reg.key.as_str()) {
                return Err(invalid(format!("duplicate register `{}`", reg.key)));
            }
            if reg.period_granularity.trim().is_empty() {
                return Err(invalid(format!(
                    "calculation register `{}` requires period_granularity",
                    reg.key
                )));
            }
            validate_fields(&reg.key, &reg.dimensions, &mut refs_to_check)?;
            validate_fields(&reg.key, &reg.resources, &mut refs_to_check)?;
            validate_resource_types(&reg.key, &reg.resources)?;
        }

        for doc in &self.documents {
            let mut doc_regs: Vec<&str> = doc.target_registers.iter().map(String::as_str).collect();
            if let Some(m) = &doc.movements {
                doc_regs.extend(m.accumulation_registers.iter().map(String::as_str));
                doc_regs.extend(m.info_registers.iter().map(String::as_str));
                doc_regs.extend(m.calculation_registers.iter().map(String::as_str));
            }
            for target_reg in doc_regs {
                if !registers.contains(target_reg)
                    && !is_external_core_ref(target_reg)
                    && !declared_external.contains(target_reg)
                {
                    return Err(invalid(format!(
                        "document `{}` targets unknown register `{target_reg}`",
                        doc.key
                    )));
                }
            }
        }

        let mut seen_links = BTreeSet::new();
        for link in &self.module_links {
            validate_field_key("module_link", &link.name)?;
            validate_dotted_key(&link.source_entity)?;
            validate_dotted_key(&link.target_entity)?;
            if !seen_links.insert((link.source_entity.as_str(), link.name.as_str())) {
                return Err(invalid(format!(
                    "duplicate module link `{}.{}`",
                    link.source_entity, link.name
                )));
            }
            if !entities.contains(link.source_entity.as_str())
                && !is_external_core_ref(&link.source_entity)
                && !declared_external.contains(link.source_entity.as_str())
            {
                return Err(invalid(format!(
                    "module link `{}` references unknown source `{}`",
                    link.name, link.source_entity
                )));
            }
            if !entities.contains(link.target_entity.as_str())
                && !is_external_core_ref(&link.target_entity)
                && !declared_external.contains(link.target_entity.as_str())
            {
                return Err(invalid(format!(
                    "module link `{}` references unknown target `{}`",
                    link.name, link.target_entity
                )));
            }
        }

        for (field_path, target) in refs_to_check {
            if !entities.contains(target.as_str())
                && !is_external_core_ref(&target)
                && !declared_external.contains(target.as_str())
            {
                return Err(invalid(format!(
                    "reference field `{field_path}` targets unknown entity `{target}`"
                )));
            }
        }

        for (key, rspec) in &self.reference_specs {
            validate_dotted_key(key)?;
            validate_dotted_key(&rspec.target_entity)?;
        }

        for perm in &self.permissions {
            perm.validate()?;
        }

        let value = serde_json::to_value(self)
            .map_err(|e| invalid(format!("failed to serialize metadata bundle: {e}")))?;
        jcs_sha256_hex(&value)
            .map_err(|e| invalid(format!("failed to compute metadata bundle digest: {e}")))
    }

    /// Merges all entries from `other` into `self`.
    pub fn extend_from(&mut self, other: Self) {
        self.catalogs.extend(other.catalogs);
        self.documents.extend(other.documents);
        self.accumulation_registers
            .extend(other.accumulation_registers);
        self.info_registers.extend(other.info_registers);
        self.calculation_registers
            .extend(other.calculation_registers);
        self.module_links.extend(other.module_links);
        self.external_refs.extend(other.external_refs);
        self.permissions.extend(other.permissions);
        self.reference_specs.extend(other.reference_specs);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn money_field(key: &str, label: &str) -> FieldSpec {
        FieldSpec {
            key: key.to_owned(),
            label: label.to_owned(),
            field_type: FieldType::Money,
            required: true,
            indexed: false,
            unique: false,
            readonly: false,
            sensitive: false,
        }
    }

    #[test]
    fn validates_complete_metadata_bundle_deterministically()
    -> Result<(), Box<dyn std::error::Error>> {
        let bundle = MetadataBundle {
            catalogs: vec![CatalogSpec {
                key: "trade.project".to_owned(),
                label: "Project".to_owned(),
                hierarchical: true,
                hierarchy_mode: CatalogHierarchyMode::GroupsAndItems,
                owner_catalog: None,
                code_length: 16,
                fields: vec![FieldSpec {
                    key: "title".to_owned(),
                    label: "Title".to_owned(),
                    field_type: FieldType::Text { max_len: 120 },
                    required: true,
                    indexed: true,
                    unique: false,
                    readonly: false,
                    sensitive: false,
                }],
                tabular_sections: vec![],
                numbering: None,
                access: AccessRequirement::authenticated(),
            }],
            documents: vec![DocumentSpec {
                key: "trade.receipt".to_owned(),
                label: "Goods Receipt".to_owned(),
                numbering: Some(NumberingSeriesSpec {
                    prefix: "GR-".to_owned(),
                    gapless: true,
                    reset_scope: NumberResetScope::Yearly,
                    min_width: 6,
                    per_org_scope: true,
                    collision_policy: NumberCollisionPolicy::Reject,
                }),
                header_fields: vec![
                    FieldSpec {
                        key: "party".to_owned(),
                        label: "Supplier".to_owned(),
                        field_type: FieldType::Reference {
                            target_entity: "core.party".to_owned(),
                        },
                        required: true,
                        indexed: true,
                        unique: false,
                        readonly: false,
                        sensitive: false,
                    },
                    FieldSpec {
                        key: "project".to_owned(),
                        label: "Project".to_owned(),
                        field_type: FieldType::Reference {
                            target_entity: "trade.project".to_owned(),
                        },
                        required: false,
                        indexed: true,
                        unique: false,
                        readonly: false,
                        sensitive: false,
                    },
                ],
                tabular_sections: vec![TabularSectionSpec {
                    key: "lines".to_owned(),
                    label: "Items".to_owned(),
                    fields: vec![money_field("amount", "Amount")],
                    min_rows: 1,
                    max_rows: Some(500),
                }],
                posts_to_ledger: true,
                target_registers: vec!["trade.stock_balance".to_owned()],
                movements: Some(DocumentMovementsSpec {
                    accumulation_registers: vec!["trade.stock_balance".to_owned()],
                    info_registers: vec![],
                    calculation_registers: vec![],
                    emits_ledger_entries: true,
                    balance_guard: BalanceGuardMode::ForbidNegative,
                }),
                required_capability: Some("trade.receipts".to_owned()),
                print_templates: vec!["trade.receipt_pdf".to_owned()],
                access: AccessRequirement::require_ability("doc.primary.draft"),
            }],
            accumulation_registers: vec![AccumulationRegisterSpec {
                key: "trade.stock_balance".to_owned(),
                label: "Stock Balances".to_owned(),
                kind: AccumulationKind::Balances,
                balance_guard: BalanceGuardMode::ForbidNegative,
                dimensions: vec![FieldSpec {
                    key: "item".to_owned(),
                    label: "Item".to_owned(),
                    field_type: FieldType::Reference {
                        target_entity: "core.stock_item".to_owned(),
                    },
                    required: true,
                    indexed: true,
                    unique: false,
                    readonly: false,
                    sensitive: false,
                }],
                resources: vec![money_field("cost", "Carrying Cost")],
            }],
            info_registers: vec![],
            calculation_registers: vec![],
            module_links: vec![ModuleLinkSpec {
                name: "origin_order".to_owned(),
                source_entity: "trade.receipt".to_owned(),
                target_entity: "core.document".to_owned(),
                required: false,
            }],
            external_refs: vec![],
            permissions: vec![],
            reference_specs: BTreeMap::new(),
        };

        let digest_a = bundle.validate()?;
        let digest_b = bundle.validate()?;
        assert_eq!(digest_a, digest_b);
        assert_eq!(digest_a.len(), 64);
        Ok(())
    }

    #[test]
    fn rejects_dangling_reference_and_duplicate_entities() {
        let bad = MetadataBundle {
            catalogs: vec![CatalogSpec {
                key: "bad.cat".to_owned(),
                label: "Bad".to_owned(),
                hierarchical: false,
                hierarchy_mode: CatalogHierarchyMode::None,
                owner_catalog: None,
                code_length: 8,
                fields: vec![FieldSpec {
                    key: "missing".to_owned(),
                    label: "Missing".to_owned(),
                    field_type: FieldType::Reference {
                        target_entity: "other.unknown".to_owned(),
                    },
                    required: false,
                    indexed: false,
                    unique: false,
                    readonly: false,
                    sensitive: false,
                }],
                tabular_sections: vec![],
                numbering: None,
                access: AccessRequirement::authenticated(),
            }],
            ..MetadataBundle::default()
        };
        assert!(bad.validate().is_err());

        let dup = MetadataBundle {
            catalogs: vec![
                CatalogSpec {
                    key: "dup.item".to_owned(),
                    label: "One".to_owned(),
                    hierarchical: false,
                    hierarchy_mode: CatalogHierarchyMode::None,
                    owner_catalog: None,
                    code_length: 8,
                    fields: vec![],
                    tabular_sections: vec![],
                    numbering: None,
                    access: AccessRequirement::authenticated(),
                },
                CatalogSpec {
                    key: "dup.item".to_owned(),
                    label: "Two".to_owned(),
                    hierarchical: false,
                    hierarchy_mode: CatalogHierarchyMode::None,
                    owner_catalog: None,
                    code_length: 8,
                    fields: vec![],
                    tabular_sections: vec![],
                    numbering: None,
                    access: AccessRequirement::authenticated(),
                },
            ],
            ..MetadataBundle::default()
        };
        assert!(dup.validate().is_err());
    }
}
