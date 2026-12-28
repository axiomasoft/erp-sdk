//! Typed analytical Query DSL AST (strictly zero raw SQL strings, zero floating-point literals).

use std::collections::BTreeSet;

use erp_sdk_core::{BusinessDate, ProblemDetails};
use serde::{Deserialize, Serialize};

use crate::schema::validate_dotted_key;

/// Virtual table mode exposed by accumulation and periodic information registers.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum VirtualTableKind {
    /// Physical base table rows.
    Base,
    /// Point-in-time running balances (`Balances(as_of)`).
    Balances,
    /// Period turnovers (`Turnovers(from, to)`).
    Turnovers,
    /// Combined opening balance, turnovers, and closing balance.
    BalancesAndTurnovers,
    /// Latest effective row per dimension key (`SliceLast(as_of)`).
    SliceLast,
    /// Earliest effective row per dimension key (`SliceFirst(as_of)`).
    SliceFirst,
}

/// Primary or joined data source inside a [`QueryDslSpec`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct QuerySourceSpec {
    /// Unique query alias (`[a-z][a-z0-9_]*`).
    pub alias: String,
    /// Metadata entity or register key.
    pub entity_key: String,
    /// Virtual table selector.
    #[serde(default = "default_base_table")]
    pub virtual_table: VirtualTableKind,
    /// Optional start date parameter name for turnover ranges.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub from_param: Option<String>,
    /// Optional end / as-of date parameter name.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub as_of_param: Option<String>,
}

const fn default_base_table() -> VirtualTableKind {
    VirtualTableKind::Base
}

/// Join cardinality / semantics.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum JoinKind {
    /// Inner join.
    Inner,
    /// Left outer join.
    Left,
}

/// Typed field reference (`alias.field`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FieldRef {
    /// Source alias declared in [`QueryDslSpec`].
    pub alias: String,
    /// Field, dimension, or resource key.
    pub field: String,
}

/// Declarative equality join between two declared aliases.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct JoinSpec {
    /// Join type.
    pub kind: JoinKind,
    /// Joined source specification.
    pub source: QuerySourceSpec,
    /// Equality pairs `(left_field, right_field)`.
    pub on: Vec<(FieldRef, FieldRef)>,
}

/// Scalar literal permitted inside [`FilterExpr`] (strictly zero floats).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", content = "value", rename_all = "snake_case")]
pub enum FilterValue {
    /// UTF-8 string value.
    Text(String),
    /// Exact integer value (including minor-unit money / micro-qty).
    Int64(i64),
    /// Boolean literal.
    Bool(bool),
    /// Business date (`YYYY-MM-DD`).
    Date(BusinessDate),
    /// Named query parameter binding.
    Param(String),
    /// Null literal.
    Null,
}

/// Comparison operator for [`FilterExpr`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CompareOp {
    /// Equal (`=`).
    Eq,
    /// Not equal (`!=`).
    Ne,
    /// Less than (`<`).
    Lt,
    /// Less than or equal (`<=`).
    Lte,
    /// Greater than (`>`).
    Gt,
    /// Greater than or equal (`>=`).
    Gte,
    /// Case-insensitive substring match (`ILIKE %v%` parameterized).
    Contains,
    /// Set membership (`IN (...)`).
    In,
    /// Null check (`IS NULL`).
    IsNull,
    /// Not-null check (`IS NOT NULL`).
    IsNotNull,
}

/// Composable filter AST (no raw SQL strings permitted).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum FilterExpr {
    /// Field comparison against a literal or parameter.
    Compare {
        /// Left-hand field reference.
        field: FieldRef,
        /// Comparison operator.
        cmp: CompareOp,
        /// Right-hand value (ignored for `IsNull`/`IsNotNull`).
        #[serde(default)]
        values: Vec<FilterValue>,
    },
    /// Logical conjunction (`AND`).
    And {
        /// Child predicates.
        items: Vec<FilterExpr>,
    },
    /// Logical disjunction (`OR`).
    Or {
        /// Child predicates.
        items: Vec<FilterExpr>,
    },
    /// Logical negation (`NOT`).
    Not {
        /// Negated predicate.
        item: Box<FilterExpr>,
    },
}

/// Aggregation operator for analytical queries.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum QueryAggregateOp {
    /// Exact checked sum.
    Sum,
    /// Minimum value.
    Min,
    /// Maximum value.
    Max,
    /// Row count.
    Count,
}

/// Projected aggregate column specification.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AggregateSpec {
    /// Output column key.
    pub output_key: String,
    /// Aggregation operator.
    pub op: QueryAggregateOp,
    /// Source field reference.
    pub field: FieldRef,
}

/// Sort direction.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SortDirection {
    /// Ascending order.
    Asc,
    /// Descending order.
    Desc,
}

/// Sort term referencing either a projected field or aggregate output key.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OrderBySpec {
    /// Field or output key.
    pub key: String,
    /// Sort direction.
    pub direction: SortDirection,
}

/// Drilldown target metadata emitted with analytical query schemas.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DrilldownTarget {
    /// Target entity key (e.g. `"docs.sales_invoice"`).
    pub target_entity: String,
    /// Output key carrying the target record ID.
    pub id_column: String,
    /// Optional report key for secondary report expansion.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub target_report: Option<String>,
}

/// Validated, parameterized analytical query specification.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct QueryDslSpec {
    /// Stable dotted query key (e.g. `"trade.stock_summary"`).
    pub query_key: String,
    /// Primary data source.
    pub primary: QuerySourceSpec,
    /// Optional joins against additional sources.
    #[serde(default)]
    pub joins: Vec<JoinSpec>,
    /// Optional filter AST.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub filter: Option<FilterExpr>,
    /// Dimension fields selected and grouped by.
    #[serde(default)]
    pub group_by: Vec<FieldRef>,
    /// Projected aggregate measures.
    #[serde(default)]
    pub aggregates: Vec<AggregateSpec>,
    /// Deterministic ordering terms.
    #[serde(default)]
    pub order_by: Vec<OrderBySpec>,
    /// Hard maximum row limit (must be `1..=10_000`).
    #[serde(default = "default_limit")]
    pub max_rows: u32,
    /// Optional scope attribute filters propagated from `TenantCtx`.
    #[serde(default)]
    pub enforce_scope_attrs: Vec<String>,
    /// Optional drilldown link target.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub drilldown: Option<DrilldownTarget>,
}

const fn default_limit() -> u32 {
    500
}

fn validate_ident(label: &str, ident: &str) -> Result<(), ProblemDetails> {
    let mut chars = ident.chars();
    let Some(first) = chars.next() else {
        return Err(invalid(format!("{label} identifier must not be empty")));
    };
    if !first.is_ascii_lowercase()
        || !chars.all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '_')
        || ident.len() > 64
    {
        return Err(invalid(format!(
            "invalid {label} identifier `{ident}` (expected lowercase ASCII snake_case <= 64 chars)"
        )));
    }
    Ok(())
}

fn invalid(detail: impl Into<String>) -> ProblemDetails {
    ProblemDetails::from_code("axioma.validation.invalid_payload", detail.into()).with_status(400)
}

fn validate_field_ref(f: &FieldRef, aliases: &BTreeSet<&str>) -> Result<(), ProblemDetails> {
    if !aliases.contains(f.alias.as_str()) {
        return Err(invalid(format!(
            "query field reference `{}.{}` uses unknown alias `{}`",
            f.alias, f.field, f.alias
        )));
    }
    validate_ident("field", &f.field)
}

fn validate_filter(expr: &FilterExpr, aliases: &BTreeSet<&str>) -> Result<(), ProblemDetails> {
    match expr {
        FilterExpr::Compare { field, cmp, values } => {
            validate_field_ref(field, aliases)?;
            match cmp {
                CompareOp::IsNull | CompareOp::IsNotNull => {}
                CompareOp::In if values.is_empty() => {
                    return Err(invalid("IN filter requires at least one value"));
                }
                CompareOp::In => {}
                _ if values.len() != 1 => {
                    return Err(invalid(
                        "scalar comparison filter requires exactly one value",
                    ));
                }
                _ => {}
            }
            for v in values {
                if let FilterValue::Param(name) = v {
                    validate_ident("param", name)?;
                }
            }
            Ok(())
        }
        FilterExpr::And { items } | FilterExpr::Or { items } => {
            for item in items {
                validate_filter(item, aliases)?;
            }
            Ok(())
        }
        FilterExpr::Not { item } => validate_filter(item, aliases),
    }
}

impl QueryDslSpec {
    /// Validates identifiers, aliases, virtual-table params, joins, filters, and row limits.
    pub fn validate(&self) -> Result<(), ProblemDetails> {
        validate_dotted_key(&self.query_key)?;
        if self.max_rows == 0 || self.max_rows > 10_000 {
            return Err(invalid("query max_rows must be within 1..=10_000"));
        }
        let mut aliases: BTreeSet<&str> = BTreeSet::new();
        self.validate_source(&self.primary, &mut aliases)?;
        for join in &self.joins {
            self.validate_source(&join.source, &mut aliases)?;
            if join.on.is_empty() {
                return Err(invalid(format!(
                    "join to `{}` requires at least one equality predicate",
                    join.source.alias
                )));
            }
            for (left, right) in &join.on {
                validate_field_ref(left, &aliases)?;
                validate_field_ref(right, &aliases)?;
            }
        }
        if let Some(filter) = &self.filter {
            validate_filter(filter, &aliases)?;
        }
        for grp in &self.group_by {
            validate_field_ref(grp, &aliases)?;
        }
        let mut out_keys = BTreeSet::new();
        for agg in &self.aggregates {
            validate_ident("aggregate output", &agg.output_key)?;
            if !out_keys.insert(agg.output_key.as_str()) {
                return Err(invalid(format!(
                    "duplicate aggregate output key `{}`",
                    agg.output_key
                )));
            }
            validate_field_ref(&agg.field, &aliases)?;
        }
        for ord in &self.order_by {
            validate_ident("order_by", &ord.key)?;
        }
        for attr in &self.enforce_scope_attrs {
            validate_ident("scope_attr", attr)?;
        }
        if let Some(dd) = &self.drilldown {
            validate_dotted_key(&dd.target_entity)?;
            validate_ident("drilldown id_column", &dd.id_column)?;
            if let Some(rep) = &dd.target_report {
                validate_dotted_key(rep)?;
            }
        }
        Ok(())
    }

    fn validate_source<'a>(
        &'a self,
        src: &'a QuerySourceSpec,
        aliases: &mut BTreeSet<&'a str>,
    ) -> Result<(), ProblemDetails> {
        validate_ident("alias", &src.alias)?;
        validate_dotted_key(&src.entity_key)?;
        if !aliases.insert(src.alias.as_str()) {
            return Err(invalid(format!("duplicate query alias `{}`", src.alias)));
        }
        if let Some(p) = &src.from_param {
            validate_ident("from_param", p)?;
        }
        if let Some(p) = &src.as_of_param {
            validate_ident("as_of_param", p)?;
        }
        if matches!(
            src.virtual_table,
            VirtualTableKind::Turnovers | VirtualTableKind::BalancesAndTurnovers
        ) && (src.from_param.is_none() || src.as_of_param.is_none())
        {
            return Err(invalid(format!(
                "virtual table `{:?}` on `{}` requires both from_param and as_of_param",
                src.virtual_table, src.entity_key
            )));
        }
        Ok(())
    }
}
