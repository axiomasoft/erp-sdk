//! Component membership and nesting rules from the managed forms schema.
use std::collections::{BTreeMap, BTreeSet};

use super::invalid;
use erp_sdk_core::ProblemDetails;
use erp_sdk_ports::UiSchemaDocument;
use serde_json::Value;

pub(crate) const SCHEMA: &str = include_str!(concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/schemas/ui-schema-v2.schema.json"
));

/// Closed component catalog, including the permitted child counts per container.
pub struct CatalogGuard(BTreeMap<String, ChildRule>);

#[derive(Default)]
struct ChildRule {
    components: BTreeSet<String>,
    minimum: usize,
    maximum: Option<usize>,
}

/// A schema definition or UI node violated the component contract.
#[derive(Debug, PartialEq, Eq)]
pub enum CatalogError {
    /// The bundled schema has an inconsistent catalog.
    InvalidCatalog,
    /// The root of a form must be an AfPage.
    InvalidRoot,
    /// The component is absent from the closed catalog.
    UnknownComponent,
    /// The supplied parent cannot contain this child.
    IllegalEdge,
    /// A container or leaf has invalid children.
    InvalidChildren,
}

impl CatalogGuard {
    /// Validates section, widget, and primary-action counts against the UI cognitive budget.
    pub fn check_budget(
        sections: usize,
        widgets: usize,
        primaries: usize,
    ) -> Result<(), ProblemDetails> {
        if sections > 9 || widgets > 25 || primaries > 1 {
            return Err(invalid(
                "AXF screen exceeds its section, widget or primary action budget",
            ));
        }
        Ok(())
    }

    /// Extract the catalog directly from the canonical schema.
    pub fn from_schema() -> Result<Self, CatalogError> {
        let schema: Value =
            serde_json::from_str(SCHEMA).map_err(|_| CatalogError::InvalidCatalog)?;
        let defs = schema["$defs"]
            .as_object()
            .ok_or(CatalogError::InvalidCatalog)?;
        let mut rules = BTreeMap::new();
        for def in defs.values() {
            let properties = &def["properties"];
            let Some(name) = properties["component"]["const"].as_str() else {
                continue;
            };
            let mut rule = ChildRule::default();
            if let Some(children) = properties.get("children") {
                rule.minimum = children["minItems"]
                    .as_u64()
                    .and_then(|v| usize::try_from(v).ok())
                    .ok_or(CatalogError::InvalidCatalog)?;
                rule.maximum = children["maxItems"]
                    .as_u64()
                    .and_then(|v| usize::try_from(v).ok());
                for child in children["items"]["oneOf"]
                    .as_array()
                    .ok_or(CatalogError::InvalidCatalog)?
                {
                    let reference = child["$ref"]
                        .as_str()
                        .and_then(|s| s.strip_prefix('#'))
                        .and_then(|path| schema.pointer(path))
                        .ok_or(CatalogError::InvalidCatalog)?;
                    let name = reference["properties"]["component"]["const"]
                        .as_str()
                        .ok_or(CatalogError::InvalidCatalog)?;
                    rule.components.insert(name.to_owned());
                }
            }
            rules.insert(name.to_owned(), rule);
        }
        if rules.len() != 12 || rules.values().map(|r| r.components.len()).sum::<usize>() != 31 {
            return Err(CatalogError::InvalidCatalog);
        }
        Ok(Self(rules))
    }

    /// Check the root and every nesting edge of a resolved UI schema.
    pub fn validate_document(&self, document: &UiSchemaDocument) -> Result<(), CatalogError> {
        self.validate_root(
            &document.schema_json["root"],
            |e| e,
            |_, _| CatalogError::IllegalEdge,
        )
    }

    /// Check the renderer boundary and retain actionable RFC 9457 edge diagnostics.
    pub fn validate_renderer_document(
        &self,
        document: &UiSchemaDocument,
    ) -> Result<(), ProblemDetails> {
        let doc = &document.schema_json;
        reject_xpath(doc)?;
        for slot in doc["namedSlots"].as_array().into_iter().flatten() {
            validate_slot(slot.as_str().ok_or_else(|| invalid("Invalid slot"))?)?;
        }
        self.validate_root(
            &doc["root"],
            |e| invalid(format!("{e:?}")),
            |parent, child| self.child_problem(parent, child),
        )
    }

    /// Validate an outer screen envelope in two distinct phases (structure, then semantic links).
    pub fn validate_screen_envelope(
        &self,
        screen: &Value,
        draft_overlay: &BTreeMap<String, Value>,
        expected_draft_values: Option<&BTreeMap<String, Value>>,
    ) -> Result<
        super::screen_validator::ValidatedScreen,
        super::screen_validator::ScreenValidationError,
    > {
        super::screen_validator::validate_screen_envelope(
            self,
            screen,
            draft_overlay,
            expected_draft_values,
        )
    }

    /// Build an authorized, non-leaking accessible screen projection (Y07b).
    pub fn build_authorized_screen(
        &self,
        screen: &Value,
        policy: &super::authorized_screen::AccessPolicy,
        previous_ctx: Option<&super::authorized_screen::ScreenContextSnapshot>,
        requested_link_target: Option<&str>,
        draft_overlay: &BTreeMap<String, Value>,
    ) -> Result<
        super::authorized_screen::AuthorizedScreenView,
        super::screen_validator::ScreenValidationError,
    > {
        super::authorized_screen::build_authorized_screen(
            self,
            screen,
            policy,
            previous_ctx,
            requested_link_target,
            draft_overlay,
        )
    }

    fn validate_root<E>(
        &self,
        root: &Value,
        error: impl Fn(CatalogError) -> E,
        illegal_edge: impl Fn(&str, &str) -> E,
    ) -> Result<(), E> {
        if root["component"].as_str() != Some("AfPage") {
            return Err(error(CatalogError::InvalidRoot));
        }
        let mut pending = vec![root];
        while let Some(node) = pending.pop() {
            if smuggles_component(node) || has_ambiguous_actions(node) {
                return Err(error(CatalogError::IllegalEdge));
            }
            let parent = node["component"]
                .as_str()
                .ok_or_else(|| error(CatalogError::UnknownComponent))?;
            let rule = self
                .0
                .get(parent)
                .ok_or_else(|| error(CatalogError::UnknownComponent))?;
            match node.get("children") {
                None if rule.components.is_empty() => (),
                Some(Value::Array(children))
                    if !rule.components.is_empty()
                        && children.len() >= rule.minimum
                        && rule.maximum.is_none_or(|max| children.len() <= max) =>
                {
                    for child in children {
                        let name = child["component"]
                            .as_str()
                            .filter(|s| self.0.contains_key(*s))
                            .ok_or_else(|| error(CatalogError::UnknownComponent))?;
                        if !rule.components.contains(name) {
                            return Err(illegal_edge(parent, name));
                        }
                        pending.push(child);
                    }
                }
                _ => return Err(error(CatalogError::InvalidChildren)),
            }
        }
        Ok(())
    }
}

/// A `component` object outside the real `children` array bypasses parent/child edges.
fn smuggles_component(node: &Value) -> bool {
    let Some(map) = node.as_object() else {
        return false;
    };
    map.iter()
        .any(|(key, value)| key != "children" && key != "component" && hides_component(value))
}

fn hides_component(value: &Value) -> bool {
    let mut pending = vec![value];
    while let Some(item) = pending.pop() {
        match item {
            Value::Array(items) => pending.extend(items),
            Value::Object(map) if map.contains_key("component") => return true,
            Value::Object(map) => pending.extend(map.values()),
            _ => {}
        }
    }
    false
}

fn has_ambiguous_actions(node: &Value) -> bool {
    node.get("actions").is_some() && node["props"].get("actions").is_some()
}

fn problem(reason: &str, detail: String, hint: String) -> ProblemDetails {
    let mut error = invalid(detail).with_hint(hint).with_status(422);
    error.problem_type = format!("urn:axioma:problem:studio:{reason}");
    error.code = format!("axioma.studio.{reason}");
    error.title = "Invalid Studio composition".into();
    error
}

pub(crate) fn reject_xpath(node: &Value) -> Result<(), ProblemDetails> {
    match node {
        Value::Object(map) => {
            for (key, v) in map {
                if matches!(key.as_str(), "xpath" | "xpathPatch" | "xpath_patch") {
                    return Err(problem(
                        "xpath_patch_forbidden",
                        key.clone(),
                        "Use a registered semantic slot.".into(),
                    ));
                }
                if key == "slot"
                    && let Some(slot) = v.as_str()
                {
                    validate_slot(slot)?;
                }
                reject_xpath(v)?;
            }
        }
        Value::Array(values) => {
            for value in values {
                reject_xpath(value)?;
            }
        }
        _ => (),
    }
    Ok(())
}

/// Validate a semantic insertion point before looking it up in a particular form.
pub fn validate_slot(slot: &str) -> Result<(), ProblemDetails> {
    if slot.contains(['/', '[', ']', '@', '*']) || slot.contains("::") || slot.starts_with('.') {
        return Err(problem(
            "xpath_patch_forbidden",
            slot.into(),
            "Use a registered semantic slot.".into(),
        ));
    }
    if matches!(
        slot,
        "nav.sidebar.after" | "dashboard.top" | "header.actions" | "#ext_fields" | "#plugin_tabs"
    ) {
        return Ok(());
    }
    let parts: Vec<_> = slot.split('.').collect();
    let is_valid_seg = |s: &&str| {
        !s.is_empty()
            && s.as_bytes()[0].is_ascii_lowercase()
            && s.bytes()
                .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_')
    };
    if (3..=6).contains(&parts.len()) && parts.iter().all(is_valid_seg) {
        Ok(())
    } else {
        Err(invalid(format!("Unregistered semantic slot {slot}")))
    }
}

impl CatalogGuard {
    /// Diagnose a proposed parent using the child's inverse catalog edges.
    pub fn allowed_parent(&self, parent: &str, child: &str) -> Result<(), ProblemDetails> {
        if self
            .0
            .get(parent)
            .is_some_and(|rule| rule.components.contains(child))
        {
            return Ok(());
        }
        let allowed: Vec<_> = self
            .0
            .iter()
            .filter(|(_, r)| r.components.contains(child))
            .map(|(k, _)| k.as_str())
            .collect();
        Err(problem(
            "unallowed_parent",
            format!("{parent} cannot host {child}"),
            format!("allowedParents: {}", allowed.join(", ")),
        ))
    }

    /// Diagnose a proposed child using the parent's forward catalog edges.
    pub fn allowed_child(&self, parent: &str, child: &str) -> Result<(), ProblemDetails> {
        let allowed = self.0.get(parent).map(|r| &r.components);
        if allowed.is_some_and(|set| set.contains(child)) {
            return Ok(());
        }
        Err(self.child_problem(parent, child))
    }

    fn child_problem(&self, parent: &str, child: &str) -> ProblemDetails {
        let allowed = self.0.get(parent).map(|r| &r.components);
        let names = allowed
            .into_iter()
            .flatten()
            .map(String::as_str)
            .collect::<Vec<_>>();
        problem(
            "unallowed_child",
            format!("{child} cannot extend {parent}"),
            format!("allowedChildren: {}", names.join(", ")),
        )
    }

    /// Enforce actual depth, width and primary actions across the whole composed forest.
    pub(crate) fn composition(
        &self,
        roots: &[Value],
        parent: Option<&str>,
        depth_limit: usize,
        primary_limit: usize,
    ) -> Result<(), ProblemDetails> {
        let mut pending: Vec<_> = roots.iter().map(|n| (n, parent, 0)).collect();
        let (mut sections, mut widgets, mut primaries) = (0, 0, 0);
        let mut ids = BTreeSet::new();
        while let Some((node, parent, depth)) = pending.pop() {
            if smuggles_component(node) {
                return Err(invalid(
                    "Component nested outside the catalog children array",
                ));
            }
            let name = node["component"]
                .as_str()
                .ok_or_else(|| invalid("Missing component"))?;
            if let Some(parent) = parent {
                self.allowed_child(parent, name)?;
            } else if name != "AfPage" {
                self.allowed_parent("", name)?;
            }
            let rule = self
                .0
                .get(name)
                .ok_or_else(|| invalid("Unknown component"))?;
            if let Some(id) = node["id"].as_str()
                && !ids.insert(id)
            {
                return Err(invalid("Duplicate node id"));
            }
            let children = node
                .get("children")
                .map(|v| {
                    v.as_array()
                        .ok_or_else(|| invalid("Expected children array"))
                })
                .transpose()?;
            let count = children.map_or(0, Vec::len);
            if count < rule.minimum || rule.maximum.is_some_and(|max| count > max) {
                return Err(invalid("Invalid catalog child count"));
            }
            sections += usize::from(name == "AfSection");
            widgets += usize::from(!matches!(name, "AfPage" | "AfSection"));
            if has_ambiguous_actions(node) {
                return Err(invalid("Toolbar actions must be defined in one place"));
            }
            let actions = node.get("actions").or_else(|| node["props"].get("actions"));
            if let Some(actions) = actions {
                if name != "AfToolbar" {
                    return Err(invalid("Actions require a toolbar"));
                }
                for action in actions
                    .as_array()
                    .ok_or_else(|| invalid("Expected actions array"))?
                {
                    primaries += usize::from(action["emphasis"] == "primary");
                    if let Some(id) = action["actionId"].as_str()
                        && !ids.insert(id)
                    {
                        return Err(invalid("Duplicate action id"));
                    }
                }
            }
            Self::check_budget(sections, widgets, primaries)?;
            if depth > depth_limit || primaries > primary_limit {
                return Err(invalid("AXF composition exceeds screen budget"));
            }
            pending.extend(
                children
                    .into_iter()
                    .flatten()
                    .map(|child| (child, Some(name), depth + usize::from(name != "AfPage"))),
            );
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn props_cannot_smuggle_a_child_past_the_catalog() -> Result<(), String> {
        let guard = CatalogGuard::from_schema().map_err(|e| format!("{e:?}"))?;
        let legal = json!({
            "component": "AfPage",
            "children": [{
                "component": "AfKpi",
                "id": "kpi_balance",
                "props": {"label": "Balance", "metricKey": "balance"}
            }]
        });
        assert!(
            guard
                .composition(std::slice::from_ref(&legal), None, 2, 1)
                .is_ok()
        );
        let ambiguous = json!({
            "component": "AfPage",
            "children": [{
                "component": "AfToolbar",
                "actions": [],
                "props": {"actions": [{"emphasis": "primary"}, {"emphasis": "primary"}]}
            }]
        });
        let err = guard.composition(&[ambiguous], None, 2, 1).unwrap_err();
        assert!(err.detail.contains("one place"));
        let smuggled = json!({
            "component": "AfPage",
            "children": [{
                "component": "AfKpi",
                "id": "kpi_balance",
                "props": {
                    "children": [{"component": "AfPage", "children": []}]
                }
            }]
        });
        assert!(
            guard
                .composition(std::slice::from_ref(&smuggled), None, 2, 1)
                .is_err(),
            "a component nested under props must not bypass allowedChildren"
        );
        Ok(())
    }
}
