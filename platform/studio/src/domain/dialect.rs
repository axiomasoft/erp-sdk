//! Dialect detection, lossless-preserving translation, and drift diagnostics for `UiSchemaV2`.
//!
//! Profile detection always precedes any transformation. The original input JSON is retained
//! verbatim in every report so incompatible or legacy documents can be reopened by their proven
//! reader without silent command loss or fabricated metadata/revisions.

use std::collections::{BTreeMap, BTreeSet};
use std::sync::OnceLock;

use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};

use super::catalog_guard::SCHEMA;

/// Bundled versioned dialect mapping contract alongside `ui-schema-v2.schema.json`.
pub const DIALECT_MAP_JSON: &str = include_str!(concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/schemas/ui-schema-v2-dialect-map.json"
));

const REQUIRED_ROOT_FIELDS: &[&str] = &[
    "schemaVersion",
    "schemaId",
    "revisionId",
    "title",
    "entityRef",
    "brandOklch",
    "root",
];

const ALLOWED_ROOT_FIELDS: &[&str] = &[
    "schemaVersion",
    "schemaId",
    "revisionId",
    "title",
    "entityRef",
    "brandOklch",
    "cognitiveBudget",
    "namedSlots",
    "root",
];

/// Canonical dialect descriptor from `ui-schema-v2-dialect-map.json`.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CanonicalDialect {
    /// Expected `schemaVersion` value (e.g. `"axioma.ui/v2"`).
    pub schema_version: String,
    /// Schema `$id` URI.
    pub schema_id: String,
    /// Canonical semantic-type extension annotation key.
    pub semantic_type_annotation: String,
    /// Allowed URI schemes on `AfWebViewSlot.resourceUri`.
    pub allowed_resource_schemes: Vec<String>,
    /// Canonical `AfWebViewSlot.resourceUri` regex pattern.
    pub resource_uri_pattern: String,
}

/// Disposition rule for a known incompatible or lossy legacy field.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IncompatibleFieldRule {
    /// Property name on the source document or node.
    pub field: String,
    /// Where the field may appear (`"root_document"`, `"AfField"`, `"any_node"`).
    pub scope: String,
    /// Action category (`"reject_unsupported_command"` or `"report_lossy_field"`).
    pub disposition: String,
    /// Human-readable reason explaining the incompatibility.
    pub reason: String,
    /// Guidance for safe rollback to the previous reader.
    pub rollback_rule: String,
}

/// Registered legacy dialect profile loaded from `ui-schema-v2-dialect-map.json`.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LegacyProfile {
    /// Stable profile identifier.
    pub profile_id: String,
    /// Source `schemaVersion` value.
    pub schema_version: String,
    /// Source schema `$id` URI.
    pub schema_id: String,
    /// Proven reader identifier used on rollback or incompatibility.
    pub fallback_reader: String,
    /// Schema annotation renames (`legacy -> canonical`).
    pub annotation_renames: BTreeMap<String, String>,
    /// Resource URI scheme map (`legacy -> canonical`), applied only when explicitly authorized.
    pub resource_uri_scheme_map: BTreeMap<String, String>,
    /// Known incompatible fields that must never be dropped silently.
    pub incompatible_fields: Vec<IncompatibleFieldRule>,
}

/// Child-count and edge rule for one node component in the catalog parity manifest.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NodeParityRule {
    /// Minimum child count (`None` for leaf nodes).
    pub min_items: Option<usize>,
    /// Maximum child count (`None` when unbounded or leaf).
    pub max_items: Option<usize>,
    /// Sorted list of permitted child component names.
    pub allowed_children: Vec<String>,
}

/// Shared 12-node / 31-edge catalog parity manifest.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CatalogParity {
    /// Expected number of components in the closed catalog.
    pub node_count: usize,
    /// Expected total number of permitted parent-to-child edges.
    pub edge_count: usize,
    /// Per-component child rules.
    pub nodes: BTreeMap<String, NodeParityRule>,
}

/// Loaded versioned dialect contract mapping legacy profiles to the canonical `UiSchemaV2` form.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DialectMap {
    /// Version of this dialect contract.
    pub contract_version: String,
    /// Canonical target dialect definition.
    pub canonical_dialect: CanonicalDialect,
    /// Registered legacy source dialects.
    pub legacy_profiles: Vec<LegacyProfile>,
    /// Closed component catalog parity specification.
    pub catalog_parity: CatalogParity,
    /// Rollback policy identifier.
    pub rollback_policy: String,
    /// Semantic checks enforced by the outer screen contract (not pure JSON structure).
    pub semantic_checks_deferred_to_envelope: Vec<String>,
}

/// Explicit host authorization options controlling dialect translation.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct TranslationOptions {
    /// Allow rewriting a profile-registered legacy resource URI scheme to the canonical scheme.
    /// Defaults to `false` so host resource schemes are never rewritten implicitly.
    pub rewrite_legacy_resource_scheme: bool,
}

/// Diagnostic classification for dialect detection and translation.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DiagnosticCategory {
    /// Unknown or missing `schemaVersion`.
    UnknownDialect,
    /// Structural schema violation (missing metadata, bad URI, missing `bind`, empty container).
    Structure,
    /// Legacy command table or action with no safe target mapping.
    UnsupportedCommand,
    /// Incompatible field that would be lost by conversion.
    LossyField,
}

/// Actionable diagnostic pointing at a specific JSON Pointer path in the original document.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DialectDiagnostic {
    /// Machine-readable diagnostic code.
    pub code: String,
    /// Category of incompatibility.
    pub category: DiagnosticCategory,
    /// RFC 6901 JSON Pointer inside the original document.
    pub path: String,
    /// Human-readable explanation.
    pub message: String,
    /// Expected value, pattern, or rule.
    pub expected: String,
    /// How the author can recover or reopen the original document.
    pub rollback_hint: String,
}

/// Result of inspecting and optionally translating a document before client rendering.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DialectReport {
    /// Version of the dialect mapping contract used.
    pub contract_version: String,
    /// Detected `schemaVersion` value before any conversion (or `"<missing>"`).
    pub detected_dialect: String,
    /// Verbatim copy of the input document; never mutated.
    pub original: Value,
    /// Canonical document produced only when zero incompatibilities remain.
    pub translated: Option<Value>,
    /// All incompatibilities found, with JSON Pointer paths.
    pub diagnostics: Vec<DialectDiagnostic>,
    /// Proven reader to reopen `original` on rejection or rollback.
    pub fallback_reader: Option<String>,
    /// Legacy command identifiers recorded so none disappear silently.
    pub preserved_commands: Vec<String>,
}

/// Comparison result between a legacy JSON Schema and the canonical JSON Schema.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SchemaPairReport {
    /// Whether both schemas match on the 12-node / 31-edge catalog and child bounds.
    pub catalog_matches: bool,
    /// Total node count in each schema.
    pub node_count: usize,
    /// Total edge count in each schema.
    pub edge_count: usize,
    /// Exact keyword/const/annotation differences discovered.
    pub differences: Vec<String>,
}

fn escape_pointer(segment: &str) -> String {
    segment.replace('~', "~0").replace('/', "~1")
}

fn join_pointer(base: &str, segment: &str) -> String {
    format!("{base}/{}", escape_pointer(segment))
}

fn extract_catalog(schema: &Value) -> Result<BTreeMap<String, NodeParityRule>, String> {
    let defs = schema
        .get("$defs")
        .and_then(Value::as_object)
        .ok_or_else(|| "missing $defs in schema".to_owned())?;
    let mut nodes = BTreeMap::new();
    for def in defs.values() {
        let props = &def["properties"];
        let Some(component) = props["component"]["const"].as_str() else {
            continue;
        };
        let children = props.get("children");
        let min_items = children
            .and_then(|c| c.get("minItems"))
            .and_then(Value::as_u64)
            .and_then(|n| usize::try_from(n).ok());
        let max_items = children
            .and_then(|c| c.get("maxItems"))
            .and_then(Value::as_u64)
            .and_then(|n| usize::try_from(n).ok());
        let mut allowed_children = Vec::new();
        if let Some(one_of) = children
            .and_then(|c| c.pointer("/items/oneOf"))
            .and_then(Value::as_array)
        {
            for item in one_of {
                let ref_ptr = item["$ref"]
                    .as_str()
                    .and_then(|r| r.strip_prefix('#'))
                    .ok_or_else(|| format!("non-local $ref on {component}"))?;
                let child_name = schema
                    .pointer(ref_ptr)
                    .and_then(|d| d.pointer("/properties/component/const"))
                    .and_then(Value::as_str)
                    .ok_or_else(|| format!("unresolved $ref {ref_ptr} on {component}"))?;
                allowed_children.push(child_name.to_owned());
            }
            allowed_children.sort();
        }
        nodes.insert(
            component.to_owned(),
            NodeParityRule {
                min_items,
                max_items,
                allowed_children,
            },
        );
    }
    Ok(nodes)
}

fn canonical_validator() -> Result<&'static jsonschema::Validator, String> {
    static VALIDATOR: OnceLock<Result<jsonschema::Validator, String>> = OnceLock::new();
    VALIDATOR
        .get_or_init(|| {
            let schema: Value = serde_json::from_str(SCHEMA).map_err(|e| e.to_string())?;
            jsonschema::draft202012::new(&schema).map_err(|e| e.to_string())
        })
        .as_ref()
        .map_err(Clone::clone)
}

impl DialectMap {
    /// Load the bundled dialect contract from `schemas/ui-schema-v2-dialect-map.json`.
    pub fn bundled() -> Result<Self, String> {
        let map: Self = serde_json::from_str(DIALECT_MAP_JSON).map_err(|e| e.to_string())?;
        let canonical: Value = serde_json::from_str(SCHEMA).map_err(|e| e.to_string())?;
        let extracted = extract_catalog(&canonical)?;
        let edge_count: usize = extracted.values().map(|r| r.allowed_children.len()).sum();
        if extracted != map.catalog_parity.nodes
            || extracted.len() != map.catalog_parity.node_count
            || edge_count != map.catalog_parity.edge_count
        {
            return Err("dialect map catalog parity drifted from ui-schema-v2.schema.json".into());
        }
        Ok(map)
    }

    /// Detect the document's `schemaVersion` before performing any conversion.
    pub fn detect_dialect<'a>(&self, doc: &'a Value) -> &'a str {
        doc.get("schemaVersion")
            .and_then(Value::as_str)
            .unwrap_or("<missing>")
    }

    /// Compare a legacy JSON Schema against the canonical JSON Schema across catalog and header rules.
    pub fn compare_schema_pair(
        &self,
        legacy_schema: &Value,
        canonical_schema: &Value,
    ) -> Result<SchemaPairReport, String> {
        let legacy_cat = extract_catalog(legacy_schema)?;
        let canon_cat = extract_catalog(canonical_schema)?;
        let mut differences = Vec::new();
        for ptr in [
            "/$id",
            "/properties/schemaVersion/const",
            "/$defs/AfWebViewSlotNode/properties/resourceUri/pattern",
        ] {
            let l = legacy_schema.pointer(ptr);
            let c = canonical_schema.pointer(ptr);
            if l != c {
                differences.push(format!("{ptr}: {l:?} -> {c:?}"));
            }
        }
        let legacy_ann = legacy_schema.pointer("/$defs/MoneyDto/properties/minor");
        let canon_ann = canonical_schema.pointer("/$defs/MoneyDto/properties/minor");
        if legacy_ann != canon_ann {
            differences.push(format!(
                "/$defs/MoneyDto/properties/minor: {legacy_ann:?} -> {canon_ann:?}"
            ));
        }
        let catalog_matches = legacy_cat == canon_cat
            && canon_cat.len() == self.catalog_parity.node_count
            && canon_cat
                .values()
                .map(|r| r.allowed_children.len())
                .sum::<usize>()
                == self.catalog_parity.edge_count;
        if !catalog_matches {
            differences.push("catalog nodes/edges/bounds differ".into());
        }
        Ok(SchemaPairReport {
            catalog_matches,
            node_count: canon_cat.len(),
            edge_count: canon_cat
                .values()
                .map(|r| r.allowed_children.len())
                .sum::<usize>(),
            differences,
        })
    }

    /// Inspect `doc`, preserve `original` verbatim, report every incompatibility with its JSON
    /// Pointer path, and produce `translated` only when zero incompatibilities remain.
    pub fn inspect_and_translate(&self, doc: &Value, opts: TranslationOptions) -> DialectReport {
        let original = doc.clone();
        let detected = self.detect_dialect(doc).to_owned();
        let mut diagnostics = Vec::new();
        let mut preserved_commands = Vec::new();

        let (profile, fallback_reader) = if detected == self.canonical_dialect.schema_version {
            (None, Some(self.canonical_dialect.schema_version.clone()))
        } else if let Some(p) = self
            .legacy_profiles
            .iter()
            .find(|p| p.schema_version == detected)
        {
            (Some(p), Some(p.fallback_reader.clone()))
        } else {
            let mut expected = vec![self.canonical_dialect.schema_version.clone()];
            expected.extend(
                self.legacy_profiles
                    .iter()
                    .map(|p| p.schema_version.clone()),
            );
            diagnostics.push(DialectDiagnostic {
                code: "axioma.studio.unknown_dialect".into(),
                category: DiagnosticCategory::UnknownDialect,
                path: "/schemaVersion".into(),
                message: format!("unsupported schemaVersion `{detected}`"),
                expected: expected.join(" | "),
                rollback_hint:
                    "Retain the original document and open it with its authoring reader.".into(),
            });
            return DialectReport {
                contract_version: self.contract_version.clone(),
                detected_dialect: detected,
                original,
                translated: None,
                diagnostics,
                fallback_reader: None,
                preserved_commands,
            };
        };

        let rollback_hint = fallback_reader.as_deref().map_or_else(
            || "Retain the original document and fix the reported path.".to_owned(),
            |r| format!("Keep original unchanged and reopen with reader `{r}`."),
        );

        let Some(root_obj) = doc.as_object() else {
            diagnostics.push(DialectDiagnostic {
                code: "axioma.studio.invalid_document".into(),
                category: DiagnosticCategory::Structure,
                path: "".into(),
                message: "document root must be a JSON object".into(),
                expected: "object".into(),
                rollback_hint,
            });
            return DialectReport {
                contract_version: self.contract_version.clone(),
                detected_dialect: detected,
                original,
                translated: None,
                diagnostics,
                fallback_reader,
                preserved_commands,
            };
        };

        self.check_top_level(
            root_obj,
            profile,
            &rollback_hint,
            &mut diagnostics,
            &mut preserved_commands,
        );

        let mut candidate = original.clone();
        if let Some(p) = profile
            && let Some(obj) = candidate.as_object_mut()
        {
            obj.insert(
                "schemaVersion".into(),
                Value::String(self.canonical_dialect.schema_version.clone()),
            );
            self.walk_and_check_node(
                obj.get_mut("root"),
                "/root",
                Some(p),
                opts,
                &rollback_hint,
                &mut diagnostics,
            );
        } else if let Some(obj) = candidate.as_object_mut() {
            self.walk_and_check_node(
                obj.get_mut("root"),
                "/root",
                None,
                opts,
                &rollback_hint,
                &mut diagnostics,
            );
        }

        if diagnostics.is_empty()
            && let Ok(validator) = canonical_validator()
        {
            for err in validator.iter_errors(&candidate) {
                let path = err.instance_path.to_string();
                diagnostics.push(DialectDiagnostic {
                    code: "axioma.studio.schema_violation".into(),
                    category: DiagnosticCategory::Structure,
                    path,
                    message: err.to_string(),
                    expected: format!("valid {}", self.canonical_dialect.schema_version),
                    rollback_hint: rollback_hint.clone(),
                });
            }
        }

        let translated = diagnostics.is_empty().then_some(candidate);
        DialectReport {
            contract_version: self.contract_version.clone(),
            detected_dialect: detected,
            original,
            translated,
            diagnostics,
            fallback_reader,
            preserved_commands,
        }
    }

    fn check_top_level(
        &self,
        root_obj: &Map<String, Value>,
        profile: Option<&LegacyProfile>,
        rollback_hint: &str,
        diagnostics: &mut Vec<DialectDiagnostic>,
        preserved_commands: &mut Vec<String>,
    ) {
        for &req in REQUIRED_ROOT_FIELDS {
            if !root_obj.contains_key(req) {
                diagnostics.push(DialectDiagnostic {
                    code: "axioma.studio.missing_metadata".into(),
                    category: DiagnosticCategory::Structure,
                    path: join_pointer("", req),
                    message: format!(
                        "required field `{req}` is missing; metadata is never fabricated"
                    ),
                    expected: format!(
                        "present `{req}` matching {}",
                        self.canonical_dialect.schema_version
                    ),
                    rollback_hint: rollback_hint.to_owned(),
                });
            }
        }
        let allowed: BTreeSet<&str> = ALLOWED_ROOT_FIELDS.iter().copied().collect();
        for (key, value) in root_obj {
            if allowed.contains(key.as_str()) {
                continue;
            }
            if key == "operations" {
                diagnostics.push(DialectDiagnostic {
                    code: "axioma.studio.unsupported_command_table".into(),
                    category: DiagnosticCategory::UnsupportedCommand,
                    path: "/operations".into(),
                    message: "legacy `operations` table cannot be dropped silently or granted new privileges".into(),
                    expected: "explicit AfToolbar actions or outer screen contract action bindings".into(),
                    rollback_hint: rollback_hint.to_owned(),
                });
                if let Some(ops) = value.as_object() {
                    for (step, spec) in ops {
                        let cmd_key = spec
                            .get("key")
                            .and_then(Value::as_str)
                            .unwrap_or("<missing>");
                        preserved_commands.push(format!("{step}:{cmd_key}"));
                        diagnostics.push(DialectDiagnostic {
                            code: "axioma.studio.unsupported_command".into(),
                            category: DiagnosticCategory::UnsupportedCommand,
                            path: join_pointer("/operations", step),
                            message: format!(
                                "operation `{cmd_key}` on step `{step}` has no target in {}",
                                self.canonical_dialect.schema_version
                            ),
                            expected:
                                "mapped action with explicit authorization in screen contract"
                                    .into(),
                            rollback_hint: rollback_hint.to_owned(),
                        });
                    }
                }
                continue;
            }
            let rule = profile.and_then(|p| {
                p.incompatible_fields
                    .iter()
                    .find(|r| r.field == *key && r.scope == "root_document")
            });
            diagnostics.push(DialectDiagnostic {
                code: "axioma.studio.incompatible_field".into(),
                category: DiagnosticCategory::LossyField,
                path: join_pointer("", key),
                message: rule.map_or_else(
                    || format!("unexpected top-level field `{key}`"),
                    |r| r.reason.clone(),
                ),
                expected: "field omitted or migrated to outer screen contract".into(),
                rollback_hint: rule
                    .map_or_else(|| rollback_hint.to_owned(), |r| r.rollback_rule.clone()),
            });
        }
    }

    fn walk_and_check_node(
        &self,
        node: Option<&mut Value>,
        path: &str,
        profile: Option<&LegacyProfile>,
        opts: TranslationOptions,
        rollback_hint: &str,
        diagnostics: &mut Vec<DialectDiagnostic>,
    ) {
        let Some(map) = node.and_then(Value::as_object_mut) else {
            return;
        };
        let Some(component) = map
            .get("component")
            .and_then(Value::as_str)
            .map(str::to_owned)
        else {
            diagnostics.push(DialectDiagnostic {
                code: "axioma.studio.missing_component".into(),
                category: DiagnosticCategory::Structure,
                path: join_pointer(path, "component"),
                message: "node is missing `component`".into(),
                expected: "one of the 12 catalog components".into(),
                rollback_hint: rollback_hint.to_owned(),
            });
            return;
        };
        let Some(rule) = self.catalog_parity.nodes.get(&component) else {
            diagnostics.push(DialectDiagnostic {
                code: "axioma.studio.unknown_component".into(),
                category: DiagnosticCategory::Structure,
                path: join_pointer(path, "component"),
                message: format!("unknown component `{component}`"),
                expected: "one of the 12 catalog components".into(),
                rollback_hint: rollback_hint.to_owned(),
            });
            return;
        };

        if component == "AfField" {
            if !map
                .get("bind")
                .and_then(Value::as_str)
                .is_some_and(|s| !s.is_empty())
            {
                diagnostics.push(DialectDiagnostic {
                    code: "axioma.studio.missing_bind".into(),
                    category: DiagnosticCategory::Structure,
                    path: join_pointer(path, "bind"),
                    message: "AfField is missing required `bind` pointer".into(),
                    expected: "JSON Pointer matching ^/[a-zA-Z0-9_/-]+$".into(),
                    rollback_hint: rollback_hint.to_owned(),
                });
            }
            if map.contains_key("readOnly") {
                diagnostics.push(DialectDiagnostic {
                    code: "axioma.studio.lossy_readonly".into(),
                    category: DiagnosticCategory::LossyField,
                    path: join_pointer(path, "readOnly"),
                    message: "legacy `readOnly` is not part of closed AfField schema".into(),
                    expected: "explicit `readonlyIf` CEL expression".into(),
                    rollback_hint: rollback_hint.to_owned(),
                });
            }
        }

        if map.contains_key("disclosureLevel") {
            diagnostics.push(DialectDiagnostic {
                code: "axioma.studio.lossy_disclosure".into(),
                category: DiagnosticCategory::LossyField,
                path: join_pointer(path, "disclosureLevel"),
                message: "`disclosureLevel` is not defined in UiSchemaV2".into(),
                expected: "retain in outer host policy".into(),
                rollback_hint: rollback_hint.to_owned(),
            });
        }

        if component == "AfWebViewSlot"
            && let Some(uri) = map
                .get("resourceUri")
                .and_then(Value::as_str)
                .map(str::to_owned)
        {
            self.check_resource_uri(map, &uri, path, profile, opts, rollback_hint, diagnostics);
        }

        if rule.allowed_children.is_empty() {
            if map.contains_key("children") {
                diagnostics.push(DialectDiagnostic {
                    code: "axioma.studio.unexpected_children".into(),
                    category: DiagnosticCategory::Structure,
                    path: join_pointer(path, "children"),
                    message: format!("leaf component `{component}` must not have `children`"),
                    expected: "no `children` field".into(),
                    rollback_hint: rollback_hint.to_owned(),
                });
            }
            return;
        }

        let Some(children) = map.get_mut("children").and_then(Value::as_array_mut) else {
            diagnostics.push(DialectDiagnostic {
                code: "axioma.studio.missing_children".into(),
                category: DiagnosticCategory::Structure,
                path: join_pointer(path, "children"),
                message: format!("container `{component}` is missing `children` array"),
                expected: format!("array with minItems={}", rule.min_items.unwrap_or(1)),
                rollback_hint: rollback_hint.to_owned(),
            });
            return;
        };

        let min = rule.min_items.unwrap_or(0);
        if children.len() < min || rule.max_items.is_some_and(|max| children.len() > max) {
            diagnostics.push(DialectDiagnostic {
                code: "axioma.studio.invalid_child_count".into(),
                category: DiagnosticCategory::Structure,
                path: join_pointer(path, "children"),
                message: format!(
                    "container `{component}` has {} children, violating bounds",
                    children.len()
                ),
                expected: format!("min={min}, max={:?}", rule.max_items),
                rollback_hint: rollback_hint.to_owned(),
            });
        }

        for (idx, child) in children.iter_mut().enumerate() {
            let child_path = format!("{path}/children/{idx}");
            if let Some(child_name) = child.get("component").and_then(Value::as_str)
                && self.catalog_parity.nodes.contains_key(child_name)
                && !rule.allowed_children.iter().any(|a| a == child_name)
            {
                diagnostics.push(DialectDiagnostic {
                    code: "axioma.studio.unallowed_child".into(),
                    category: DiagnosticCategory::Structure,
                    path: child_path.clone(),
                    message: format!("`{child_name}` is not allowed inside `{component}`"),
                    expected: format!("one of: {}", rule.allowed_children.join(", ")),
                    rollback_hint: rollback_hint.to_owned(),
                });
            }
            self.walk_and_check_node(
                Some(child),
                &child_path,
                profile,
                opts,
                rollback_hint,
                diagnostics,
            );
        }
    }

    #[expect(
        clippy::too_many_arguments,
        reason = "keeps URI policy check cleanly separated from tree walk without speculative wrapper struct"
    )]
    fn check_resource_uri(
        &self,
        map: &mut Map<String, Value>,
        uri: &str,
        path: &str,
        profile: Option<&LegacyProfile>,
        opts: TranslationOptions,
        rollback_hint: &str,
        diagnostics: &mut Vec<DialectDiagnostic>,
    ) {
        let Some((scheme, rest)) = uri.split_once("://") else {
            diagnostics.push(DialectDiagnostic {
                code: "axioma.studio.unsupported_resource_uri".into(),
                category: DiagnosticCategory::Structure,
                path: join_pointer(path, "resourceUri"),
                message: format!("resourceUri `{uri}` is missing a supported scheme"),
                expected: self.canonical_dialect.resource_uri_pattern.clone(),
                rollback_hint: rollback_hint.to_owned(),
            });
            return;
        };
        if self
            .canonical_dialect
            .allowed_resource_schemes
            .iter()
            .any(|s| s == scheme)
        {
            return;
        }
        if opts.rewrite_legacy_resource_scheme
            && let Some(mapped) = profile.and_then(|p| p.resource_uri_scheme_map.get(scheme))
        {
            map.insert(
                "resourceUri".into(),
                Value::String(format!("{mapped}://{rest}")),
            );
            return;
        }
        diagnostics.push(DialectDiagnostic {
            code: "axioma.studio.unsupported_resource_uri".into(),
            category: DiagnosticCategory::Structure,
            path: join_pointer(path, "resourceUri"),
            message: format!("unsupported resourceUri scheme `{scheme}://`"),
            expected: self.canonical_dialect.resource_uri_pattern.clone(),
            rollback_hint: rollback_hint.to_owned(),
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn sample_legacy_card() -> Value {
        json!({
            "schemaVersion": "aifina.ui/v2",
            "schemaId": "ledger.manual_memo",
            "revisionId": "cst_01J9Z8K4M2N6P8Q0R2S4T6V8W0",
            "title": "Account card",
            "entityRef": "ledger.manual_memo",
            "brandOklch": ["0.62", "0.14", "245"],
            "root": {
                "id": "page_root",
                "component": "AfPage",
                "children": [{
                    "id": "main_form",
                    "component": "AfForm",
                    "children": [{
                        "id": "amount_field",
                        "component": "AfField",
                        "bind": "/amount",
                        "fieldKind": "money",
                        "label": "Draft amount"
                    }]
                }]
            }
        })
    }

    #[test]
    fn dialect_map_matches_bundled_catalog_12_nodes_31_edges() -> Result<(), String> {
        let map = DialectMap::bundled()?;
        assert_eq!(map.contract_version, "2.0.0");
        assert_eq!(map.catalog_parity.node_count, 12);
        assert_eq!(map.catalog_parity.edge_count, 31);
        let schema: Value = serde_json::from_str(SCHEMA).map_err(|e| e.to_string())?;
        let pair = map.compare_schema_pair(&schema, &schema)?;
        assert!(pair.catalog_matches);
        assert!(pair.differences.is_empty());
        Ok(())
    }

    #[test]
    fn z6_legacy_account_card_translates_while_preserving_original() -> Result<(), String> {
        let map = DialectMap::bundled()?;
        let input = sample_legacy_card();
        let report = map.inspect_and_translate(&input, TranslationOptions::default());
        assert_eq!(report.detected_dialect, "aifina.ui/v2");
        assert_eq!(report.original, input);
        assert!(report.diagnostics.is_empty(), "{:?}", report.diagnostics);
        let out = report.translated.ok_or("expected translated document")?;
        assert_eq!(out["schemaVersion"], "axioma.ui/v2");
        assert_eq!(report.original["schemaVersion"], "aifina.ui/v2");
        Ok(())
    }

    #[test]
    fn z6_wizard_with_operations_and_empty_sections_is_rejected_without_losing_commands()
    -> Result<(), String> {
        let map = DialectMap::bundled()?;
        let wizard = json!({
            "schemaVersion": "aifina.ui/v2",
            "schemaId": "migration.wizard",
            "revisionId": "cst_01J9Z8K4M2N6P8Q0R2S4T6V8W1",
            "entityRef": "migration.run",
            "title": "D73 migration",
            "brandOklch": ["0.62", "0.14", "245"],
            "root": {
                "id": "wizard",
                "component": "AfPage",
                "children": [
                    { "id": "batch", "component": "AfSection", "title": "Review" },
                    { "id": "confirm", "component": "AfSection", "title": "Confirm" }
                ]
            },
            "operations": {
                "batch": { "key": "migration.reconciliation", "path": "migration/reconciliation", "write": false },
                "confirm": { "key": "migration.confirm_mapping", "path": "migration/confirm", "write": true }
            }
        });
        let report = map.inspect_and_translate(&wizard, TranslationOptions::default());
        assert!(report.translated.is_none());
        assert_eq!(report.original, wizard);
        assert_eq!(
            report.fallback_reader.as_deref(),
            Some("legacy-aifina-ui-v2")
        );
        assert!(
            report
                .preserved_commands
                .contains(&"confirm:migration.confirm_mapping".to_owned())
        );
        assert!(
            report
                .preserved_commands
                .contains(&"batch:migration.reconciliation".to_owned())
        );
        assert!(report.diagnostics.iter().any(|d| d.path == "/operations"));
        assert!(
            report
                .diagnostics
                .iter()
                .any(|d| d.path == "/root/children/0/children")
        );
        assert!(
            report
                .diagnostics
                .iter()
                .any(|d| d.path == "/root/children/1/children")
        );
        // Repeat after rejection produces identical non-mutated result.
        let retry = map.inspect_and_translate(&report.original, TranslationOptions::default());
        assert_eq!(retry, report);
        Ok(())
    }

    #[test]
    fn z7_structural_rejections_cover_dialect_metadata_uri_and_bind() -> Result<(), String> {
        let map = DialectMap::bundled()?;

        // 1. Unknown dialect
        let mut d1 = sample_legacy_card();
        d1["schemaVersion"] = json!("vendor.ui/v9");
        let r1 = map.inspect_and_translate(&d1, TranslationOptions::default());
        assert!(r1.translated.is_none());
        assert_eq!(
            r1.diagnostics[0].category,
            DiagnosticCategory::UnknownDialect
        );
        assert_eq!(r1.diagnostics[0].path, "/schemaVersion");

        // 2. Missing metadata (no fabricated revisionId/entityRef/brandOklch)
        let mut d2 = sample_legacy_card();
        for key in ["revisionId", "entityRef", "brandOklch"] {
            d2.as_object_mut().ok_or("obj")?.remove(key);
        }
        let r2 = map.inspect_and_translate(&d2, TranslationOptions::default());
        assert!(r2.translated.is_none());
        for key in ["/revisionId", "/entityRef", "/brandOklch"] {
            assert!(
                r2.diagnostics.iter().any(|d| d.path == key),
                "missing {key}"
            );
        }

        // 3. Unsupported URI scheme (both https:// and legacy aifina-ext:// without opt-in)
        let mut d3 = sample_legacy_card();
        d3["root"]["children"]
            .as_array_mut()
            .ok_or("arr")?
            .push(json!({
                "id": "ext_slot",
                "component": "AfWebViewSlot",
                "extensionId": "ext_01J9Z8K4M2N6P8Q0R2S4T6V8W3",
                "resourceUri": "https://example.invalid/widget",
                "minHeightPx": 120
            }));
        let r3 = map.inspect_and_translate(&d3, TranslationOptions::default());
        assert!(r3.translated.is_none());
        assert!(
            r3.diagnostics
                .iter()
                .any(|d| d.path == "/root/children/1/resourceUri")
        );

        let mut d3_legacy = d3.clone();
        d3_legacy["root"]["children"][1]["resourceUri"] = json!("aifina-ext://widget/main");
        let r3_no_opt = map.inspect_and_translate(&d3_legacy, TranslationOptions::default());
        assert!(r3_no_opt.translated.is_none());
        let r3_opt = map.inspect_and_translate(
            &d3_legacy,
            TranslationOptions {
                rewrite_legacy_resource_scheme: true,
            },
        );
        assert_eq!(
            r3_opt.translated.ok_or("expected translated")?["root"]["children"][1]["resourceUri"],
            "axioma-ext://widget/main"
        );
        assert_eq!(
            r3_opt.original["root"]["children"][1]["resourceUri"],
            "aifina-ext://widget/main"
        );

        // 4. Missing bind on AfField (+ legacy readOnly reported as lossy)
        let mut d4 = sample_legacy_card();
        d4["root"]["children"][0]["children"][0]
            .as_object_mut()
            .ok_or("obj")?
            .remove("bind");
        d4["root"]["children"][0]["children"][0]["readOnly"] = json!(true);
        let r4 = map.inspect_and_translate(&d4, TranslationOptions::default());
        assert!(r4.translated.is_none());
        assert!(
            r4.diagnostics
                .iter()
                .any(|d| d.path == "/root/children/0/children/0/bind")
        );
        assert!(
            r4.diagnostics
                .iter()
                .any(|d| d.path == "/root/children/0/children/0/readOnly"
                    && d.category == DiagnosticCategory::LossyField)
        );
        Ok(())
    }
}
