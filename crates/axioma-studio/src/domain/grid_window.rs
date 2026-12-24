//! Bounded row windows and sparse seek anchors for a virtualized grid.
use std::cmp::Ordering;
use std::collections::BTreeMap;
use std::ops::Deref;

use axioma_core::{
    CurrencyCode, MoneyError, PrefixedUlid, QtyScaled11, RoundingMode, WireMoney, div_rounded,
};
use axioma_ports::QueryPage;
use serde::{
    Deserialize, Deserializer, Serialize,
    de::{self, IgnoredAny, SeqAccess, Visitor},
};
use std::{fmt, marker::PhantomData};

/// Maximum server window, independent of the total number of rows.
pub const MAX_WINDOW_ROWS: usize = 512;
/// UiSchemaV2 AfDataGrid column limit.
pub const MAX_GRID_COLUMNS: usize = 200;
/// Current version of the null-vs-empty string encoding inside `GridCursor.sort_key`.
pub const SORT_KEY_ENCODING_V1: u8 = 1;

const SORT_KEY_V1_NULL: &str = "v1:n";
const SORT_KEY_V1_PRESENT_PREFIX: &str = "v1:p:";

/// Value sort direction. Tie-breaking by `ulid` is always ascending.
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SortDirection {
    /// Ascending sort values.
    #[default]
    Asc,
    /// Descending sort values.
    Desc,
}

/// Explicit placement of missing (`NULL`) sort values.
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum NullsPlacement {
    /// Missing values sort before present values.
    First,
    /// Missing values sort after present values.
    #[default]
    Last,
}

/// Distinguishes an absent (`NULL`) sort value from an empty string (`""`).
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", tag = "kind", content = "value")]
pub enum GridSortValue {
    /// Value is absent (`NULL`).
    Null,
    /// Value is present; `Present("")` is distinct from `Null`.
    Present(String),
}

impl GridSortValue {
    /// Encode with version 1 tags (`"v1:n"` for null, `"v1:p:<value>"` for present).
    pub fn encode_v1(&self) -> String {
        match self {
            Self::Null => SORT_KEY_V1_NULL.to_owned(),
            Self::Present(value) => format!("{SORT_KEY_V1_PRESENT_PREFIX}{value}"),
        }
    }

    /// Decode a version 1 sort key token without confusing null and empty string.
    pub fn decode_v1(raw: &str) -> Result<Self, &'static str> {
        if raw == SORT_KEY_V1_NULL {
            Ok(Self::Null)
        } else if let Some(value) = raw.strip_prefix(SORT_KEY_V1_PRESENT_PREFIX) {
            Ok(Self::Present(value.to_owned()))
        } else {
            Err("unsupported sort key encoding")
        }
    }

    /// Encode with an explicit encoding version.
    pub fn encode(&self, version: u8) -> Result<String, &'static str> {
        match version {
            SORT_KEY_ENCODING_V1 => Ok(self.encode_v1()),
            _ => Err("unsupported sort key encoding version"),
        }
    }

    /// Decode with an explicit encoding version.
    pub fn decode(version: u8, raw: &str) -> Result<Self, &'static str> {
        match version {
            SORT_KEY_ENCODING_V1 => Self::decode_v1(raw),
            _ => Err("unsupported sort key encoding version"),
        }
    }
}

/// Versioned ordering rule for a grid snapshot.
/// Server normalization defines the bytewise order of present values; ties break by `ulid ASC`.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct GridSortSpec {
    /// Sort value direction.
    pub direction: SortDirection,
    /// Explicit placement of missing (`NULL`) sort values.
    pub nulls: NullsPlacement,
    /// Sort-key encoding version used inside `GridCursor.sort_key`.
    pub encoding_version: u8,
}

impl Default for GridSortSpec {
    fn default() -> Self {
        Self::asc_nulls_last()
    }
}

impl GridSortSpec {
    /// Ascending values with missing values last and `ulid` ascending.
    pub const fn asc_nulls_last() -> Self {
        Self {
            direction: SortDirection::Asc,
            nulls: NullsPlacement::Last,
            encoding_version: SORT_KEY_ENCODING_V1,
        }
    }

    /// Descending values with missing values last and `ulid` ascending.
    pub const fn desc_nulls_last() -> Self {
        Self {
            direction: SortDirection::Desc,
            nulls: NullsPlacement::Last,
            encoding_version: SORT_KEY_ENCODING_V1,
        }
    }

    /// Compare two decoded sort values under this direction and null placement.
    pub fn cmp_sort_values(&self, left: &GridSortValue, right: &GridSortValue) -> Ordering {
        match (left, right) {
            (GridSortValue::Null, GridSortValue::Null) => Ordering::Equal,
            (GridSortValue::Null, GridSortValue::Present(_)) => match self.nulls {
                NullsPlacement::First => Ordering::Less,
                NullsPlacement::Last => Ordering::Greater,
            },
            (GridSortValue::Present(_), GridSortValue::Null) => match self.nulls {
                NullsPlacement::First => Ordering::Greater,
                NullsPlacement::Last => Ordering::Less,
            },
            (GridSortValue::Present(a), GridSortValue::Present(b)) => match self.direction {
                SortDirection::Asc => a.cmp(b),
                SortDirection::Desc => b.cmp(a),
            },
        }
    }

    /// Compare two cursors under this spec, decoding versioned sort keys first.
    pub fn cmp_cursors(
        &self,
        left: &GridCursor,
        right: &GridCursor,
    ) -> Result<Ordering, &'static str> {
        let lv = GridSortValue::decode(self.encoding_version, &left.sort_key)?;
        let rv = GridSortValue::decode(self.encoding_version, &right.sort_key)?;
        Ok(self
            .cmp_sort_values(&lv, &rv)
            .then_with(|| left.ulid.cmp(&right.ulid)))
    }

    /// Validate bounds, versioned sort keys, strict ordering, and exclusive continuation cursor.
    pub fn validate_fields(
        &self,
        fields: &GridWindowFields,
        after: Option<&GridCursor>,
    ) -> Result<(), &'static str> {
        validate_window_bounds(fields)?;
        if fields.snapshot.pinned_watermark < 0 {
            return Err("invalid snapshot or keyset order");
        }
        if let Some(prev) = after {
            GridSortValue::decode(self.encoding_version, &prev.sort_key)?;
        }
        for row in &fields.rows {
            GridSortValue::decode(self.encoding_version, &row.key.sort_key)?;
        }
        if let (Some(prev), Some(first)) = (after, fields.rows.first())
            && self.cmp_cursors(prev, &first.key)? != Ordering::Less
        {
            return Err("window overlaps continuation cursor");
        }
        for pair in fields.rows.windows(2) {
            if self.cmp_cursors(&pair[0].key, &pair[1].key)? != Ordering::Less {
                return Err("invalid snapshot or keyset order");
            }
        }
        if fields
            .cursor
            .as_ref()
            .is_some_and(|c| Some(c) != fields.rows.last().map(|r| &r.key))
        {
            return Err("invalid snapshot or keyset order");
        }
        Ok(())
    }
}

/// Composite row order, including a stable tie breaker.
#[derive(Clone, Debug, Eq, Ord, PartialEq, PartialOrd, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct GridCursor {
    /// Bytewise sort value.
    pub sort_key: String,
    /// Stable row identifier.
    pub ulid: PrefixedUlid,
}

/// Scalar cell values that preserve exact money and primary-document quantities.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum GridCell {
    /// Unformatted text.
    Text(String),
    /// Exact primary-document quantity.
    Quantity(QtyScaled11),
    /// A money cell carries its canonical currency/minor object directly.
    #[serde(untagged)]
    Money(WireMoney),
}

/// One visible data row.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct GridRow {
    /// Row position and identity in the active query.
    pub key: GridCursor,
    /// Visible columns, keyed by their schema names.
    pub cells: BTreeMap<String, GridCell>,
}

/// Identifies the query revision and its pinned read snapshot.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct GridSnapshot {
    /// Changes when the filter, order or query changes.
    pub query_epoch: u32,
    /// Read revision pinned across pages.
    #[serde(with = "axioma_core::money::decimal_i64")]
    pub pinned_watermark: i64,
}

/// Input fields checked together by the grid window constructor and wire decoder.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct GridWindowFields {
    /// Query revision and read watermark shared by the visible rows and footer.
    #[serde(flatten)]
    pub snapshot: GridSnapshot,
    /// Ordered visible rows.
    #[serde(deserialize_with = "bounded_rows")]
    pub rows: Vec<GridRow>,
    /// Exclusive lower bound for the next window, absent at end of data.
    pub cursor: Option<GridCursor>,
    /// Up to two footer rows outside the scrolling portion of the window.
    #[serde(deserialize_with = "bounded_footer")]
    pub pinned_footer_rows: Vec<BTreeMap<String, GridCell>>,
}

// Stop accepting rows as soon as the bounded viewport is full.
fn bounded_rows<'de, D: Deserializer<'de>>(d: D) -> Result<Vec<GridRow>, D::Error> {
    bounded_sequence::<_, _, MAX_WINDOW_ROWS>(d)
}

fn bounded_footer<'de, D: Deserializer<'de>>(
    d: D,
) -> Result<Vec<BTreeMap<String, GridCell>>, D::Error> {
    bounded_sequence::<_, _, 2>(d)
}

fn bounded_sequence<'de, D: Deserializer<'de>, T: Deserialize<'de>, const MAX: usize>(
    d: D,
) -> Result<Vec<T>, D::Error> {
    struct Bounded<T, const MAX: usize>(PhantomData<T>);
    impl<'de, T: Deserialize<'de>, const MAX: usize> Visitor<'de> for Bounded<T, MAX> {
        type Value = Vec<T>;
        fn expecting(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
            write!(f, "a sequence of at most {MAX} rows")
        }
        fn visit_seq<A: SeqAccess<'de>>(self, mut seq: A) -> Result<Vec<T>, A::Error> {
            let mut rows = Vec::with_capacity(seq.size_hint().unwrap_or(0).min(MAX));
            while rows.len() < MAX {
                let Some(row) = seq.next_element()? else {
                    return Ok(rows);
                };
                rows.push(row);
            }
            if seq.next_element::<IgnoredAny>()?.is_some() {
                return Err(de::Error::invalid_length(MAX + 1, &self));
            }
            Ok(rows)
        }
    }
    d.deserialize_seq(Bounded::<T, MAX>(PhantomData))
}

fn validate_window_bounds(fields: &GridWindowFields) -> Result<(), &'static str> {
    if fields.rows.len() > MAX_WINDOW_ROWS
        || fields.pinned_footer_rows.len() > 2
        || fields
            .rows
            .iter()
            .map(|r| &r.cells)
            .chain(&fields.pinned_footer_rows)
            .any(|cells| cells.len() > MAX_GRID_COLUMNS)
    {
        return Err("grid window exceeds its row or column bound");
    }
    Ok(())
}

fn parse_cursor_token(token: &str) -> Result<GridCursor, &'static str> {
    let (value, id) = token.rsplit_once('|').ok_or("invalid query cursor")?;
    Ok(GridCursor {
        sort_key: value.to_owned(),
        ulid: PrefixedUlid::parse(id).map_err(|_| "invalid row identifier")?,
    })
}

/// Validated window. Construction and deserialization enforce identical limits.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(try_from = "GridWindowFields")]
pub struct GridWindowDto(GridWindowFields);

impl TryFrom<GridWindowFields> for GridWindowDto {
    type Error = &'static str;

    fn try_from(fields: GridWindowFields) -> Result<Self, Self::Error> {
        validate_window_bounds(&fields)?;
        if fields.snapshot.pinned_watermark < 0
            || fields.rows.windows(2).any(|p| p[0].key >= p[1].key)
            || fields
                .cursor
                .as_ref()
                .is_some_and(|c| Some(c) != fields.rows.last().map(|r| &r.key))
        {
            return Err("invalid snapshot or keyset order");
        }
        Ok(Self(fields))
    }
}

impl GridWindowDto {
    /// Bind an ordered SemanticQuery page to a pinned viewport. Split the analytics
    /// token at its last delimiter so a sort value may contain literal pipes.
    pub fn from_query_page(
        snapshot: GridSnapshot,
        page: QueryPage,
        pinned_footer_rows: Vec<BTreeMap<String, GridCell>>,
    ) -> Result<Self, &'static str> {
        if page
            .data
            .as_array()
            .is_none_or(|rows| rows.len() > MAX_WINDOW_ROWS)
        {
            return Err("invalid query page size");
        }
        let cursor = page
            .next_cursor
            .as_deref()
            .map(parse_cursor_token)
            .transpose()?;
        GridWindowFields {
            snapshot,
            rows: serde_json::from_value(page.data).map_err(|_| "invalid grid row")?,
            cursor,
            pinned_footer_rows,
        }
        .try_into()
    }
}

impl Deref for GridWindowDto {
    type Target = GridWindowFields;
    fn deref(&self) -> &Self::Target {
        &self.0
    }
}

/// Validated window bound to an explicit sort direction, null placement, and key encoding version.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct OrderedGridWindow {
    sort: GridSortSpec,
    fields: GridWindowFields,
}

impl OrderedGridWindow {
    /// Validate raw window fields against an explicit sort spec and optional exclusive cursor.
    pub fn try_new(
        sort: GridSortSpec,
        fields: GridWindowFields,
        after: Option<&GridCursor>,
    ) -> Result<Self, &'static str> {
        sort.validate_fields(&fields, after)?;
        Ok(Self { sort, fields })
    }

    /// Bind a SemanticQuery page to a pinned snapshot and explicit sort spec.
    pub fn from_query_page(
        snapshot: GridSnapshot,
        sort: GridSortSpec,
        after: Option<&GridCursor>,
        page: QueryPage,
        pinned_footer_rows: Vec<BTreeMap<String, GridCell>>,
    ) -> Result<Self, &'static str> {
        if page
            .data
            .as_array()
            .is_none_or(|rows| rows.len() > MAX_WINDOW_ROWS)
        {
            return Err("invalid query page size");
        }
        let cursor = page
            .next_cursor
            .as_deref()
            .map(parse_cursor_token)
            .transpose()?;
        Self::try_new(
            sort,
            GridWindowFields {
                snapshot,
                rows: serde_json::from_value(page.data).map_err(|_| "invalid grid row")?,
                cursor,
                pinned_footer_rows,
            },
            after,
        )
    }

    /// Decode wire JSON and validate against the caller's sort spec and continuation cursor.
    pub fn decode_json(
        bytes: &[u8],
        sort: GridSortSpec,
        after: Option<&GridCursor>,
    ) -> Result<Self, &'static str> {
        let fields: GridWindowFields =
            serde_json::from_slice(bytes).map_err(|_| "invalid grid window json")?;
        Self::try_new(sort, fields, after)
    }

    /// Active sort specification for this window.
    pub const fn sort(&self) -> GridSortSpec {
        self.sort
    }

    /// Consume into raw fields.
    pub fn into_fields(self) -> GridWindowFields {
        self.fields
    }

    /// Convert to the legacy bytewise-ascending DTO when the rows satisfy its invariant.
    pub fn to_legacy_dto(self) -> Result<GridWindowDto, &'static str> {
        self.fields.try_into()
    }
}

impl Deref for OrderedGridWindow {
    type Target = GridWindowFields;
    fn deref(&self) -> &Self::Target {
        &self.fields
    }
}

/// Plan for reaching a 0-based target row offset within a bounded window budget.
#[derive(Clone, Debug, Eq, PartialEq)]
pub enum SeekPlan {
    /// Target is directly reachable forward from `start_offset` within `budget`.
    Forward {
        /// 0-based offset immediately after `after` (or `0` when `after` is `None`).
        start_offset: u32,
        /// Exclusive lower cursor anchor, if starting past row 0.
        after: Option<GridCursor>,
        /// Zero-based steps from `start_offset` to `target_offset` (`steps < budget`).
        steps: u32,
    },
    /// Forward distance exceeds `budget`, so step backward from an upper anchor within `budget`.
    Backward {
        /// 0-based offset of `before`.
        upper_offset: u32,
        /// Exclusive upper cursor anchor.
        before: GridCursor,
        /// Rows to step backward from `upper_offset` to `target_offset` (`1..=budget`).
        steps: u32,
    },
    /// Forward distance exceeds `budget` and no closer upper anchor exists:
    /// fetch one bounded hop to build an intermediate anchor.
    IntermediateHop {
        /// 0-based offset immediately after `after` (or `0` when `after` is `None`).
        start_offset: u32,
        /// Exclusive lower cursor anchor, if starting past row 0.
        after: Option<GridCursor>,
        /// Rows to fetch in this hop (`1..=budget`).
        hop_rows: u32,
    },
}

/// Progress snapshot reported during sequential fallback when a seek index is unavailable.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct ScanProgress {
    /// Total rows traversed so far during fallback.
    pub scanned_rows: u32,
    /// Target 0-based offset being sought.
    pub target_offset: u32,
    /// Whether the target row has been reached.
    pub reached: bool,
}

/// Sparse row-offset to exclusive keyset anchors for a single query snapshot.
pub struct SeekIndex {
    snapshot: GridSnapshot,
    sort: Option<GridSortSpec>,
    disabled: bool,
    anchors: BTreeMap<u32, GridCursor>,
}

impl SeekIndex {
    /// Start indexing an empty snapshot using legacy bytewise ascending order.
    pub fn new(snapshot: GridSnapshot) -> Self {
        Self {
            snapshot,
            sort: None,
            disabled: false,
            anchors: BTreeMap::new(),
        }
    }

    /// Start indexing an empty snapshot bound to an explicit sort specification.
    pub fn new_ordered(snapshot: GridSnapshot, sort: GridSortSpec) -> Self {
        Self {
            snapshot,
            sort: Some(sort),
            disabled: false,
            anchors: BTreeMap::new(),
        }
    }

    /// Disable the index after a gap or ordering error and drop cached anchors.
    pub fn disable(&mut self) {
        self.disabled = true;
        self.anchors.clear();
    }

    /// Whether the index has been disabled and callers must fall back to cursor traversal.
    pub const fn is_disabled(&self) -> bool {
        self.disabled
    }

    /// Number of currently cached anchors.
    pub fn anchor_count(&self) -> usize {
        self.anchors.len()
    }

    /// Estimated heap memory consumed by cached anchor entries in bytes.
    pub fn approximate_memory_bytes(&self) -> usize {
        self.anchors
            .values()
            .map(|c| {
                std::mem::size_of::<(u32, GridCursor)>()
                    + c.sort_key.capacity()
                    + c.ulid.as_str().len()
            })
            .sum()
    }

    /// Drop all anchors and rebind the index to a new snapshot and sort specification.
    /// Returns the number of evicted anchors.
    pub fn invalidate(&mut self, snapshot: GridSnapshot, sort: GridSortSpec) -> usize {
        let evicted = self.anchors.len();
        self.anchors.clear();
        self.snapshot = snapshot;
        self.sort = Some(sort);
        self.disabled = false;
        evicted
    }

    fn insert_anchor(
        &mut self,
        start: u32,
        row_len: usize,
        cursor: Option<&GridCursor>,
    ) -> Result<(), &'static str> {
        if let Some(cursor) = cursor {
            let end = start
                .checked_add(u32::try_from(row_len).map_err(|_| "invalid row count")?)
                .ok_or("row offset overflow")?;
            self.anchors.insert(end, cursor.clone());
        }
        Ok(())
    }

    /// Record a known anchor at an explicit 0-based offset after verifying snapshot, sort, and key version.
    pub fn record_anchor_ordered(
        &mut self,
        snapshot: GridSnapshot,
        sort: GridSortSpec,
        offset: u32,
        cursor: GridCursor,
    ) -> Result<(), &'static str> {
        if self.disabled {
            return Err("seek index disabled");
        }
        if snapshot != self.snapshot {
            return Err("stale grid window");
        }
        if self.sort != Some(sort) {
            return Err("sort order mismatch");
        }
        GridSortValue::decode(sort.encoding_version, &cursor.sort_key)?;
        self.anchors.insert(offset, cursor);
        Ok(())
    }

    /// Cache the next page's position after this window.
    pub fn record(&mut self, start: u32, window: &GridWindowDto) -> Result<(), &'static str> {
        if self.disabled {
            return Err("seek index disabled");
        }
        if self.sort.is_some() {
            return Err("sort order mismatch");
        }
        if window.snapshot != self.snapshot {
            return Err("stale grid window");
        }
        self.insert_anchor(start, window.rows.len(), window.cursor.as_ref())
    }

    /// Cache the next page's position after an explicitly ordered window.
    pub fn record_ordered(
        &mut self,
        start: u32,
        window: &OrderedGridWindow,
    ) -> Result<(), &'static str> {
        if self.disabled {
            return Err("seek index disabled");
        }
        if window.snapshot != self.snapshot {
            return Err("stale grid window");
        }
        if self.sort != Some(window.sort) {
            return Err("sort order mismatch");
        }
        self.insert_anchor(start, window.rows.len(), window.cursor.as_ref())
    }

    /// Closest cached starting point at or before the requested offset.
    pub fn at_or_before(&self, snapshot: GridSnapshot, offset: u32) -> Option<(u32, &GridCursor)> {
        if self.disabled || self.sort.is_some() || snapshot != self.snapshot {
            return None;
        }
        self.anchors
            .range(..=offset)
            .next_back()
            .map(|(pos, cursor)| (*pos, cursor))
    }

    /// Closest cached starting point at or before `offset` for the matching snapshot and sort.
    pub fn at_or_before_ordered(
        &self,
        snapshot: GridSnapshot,
        sort: GridSortSpec,
        offset: u32,
    ) -> Option<(u32, &GridCursor)> {
        if self.disabled || self.sort != Some(sort) || snapshot != self.snapshot {
            return None;
        }
        self.anchors
            .range(..=offset)
            .next_back()
            .map(|(pos, cursor)| (*pos, cursor))
    }

    /// Closest cached anchor strictly after `offset` for the matching snapshot and sort.
    pub fn nearest_after_ordered(
        &self,
        snapshot: GridSnapshot,
        sort: GridSortSpec,
        offset: u32,
    ) -> Option<(u32, &GridCursor)> {
        if self.disabled || self.sort != Some(sort) || snapshot != self.snapshot {
            return None;
        }
        let next_start = offset.checked_add(1)?;
        self.anchors
            .range(next_start..)
            .next()
            .map(|(pos, cursor)| (*pos, cursor))
    }

    /// Compute the next bounded seek step toward `target_offset` without clamping offsets to zero.
    /// When the index is disabled or does not match `(snapshot, sort)`, plans from offset `0`.
    pub fn plan_seek(
        &self,
        snapshot: GridSnapshot,
        sort: GridSortSpec,
        target_offset: u32,
        budget: u32,
    ) -> Result<SeekPlan, &'static str> {
        let max_budget = u32::try_from(MAX_WINDOW_ROWS).map_err(|_| "invalid seek budget")?;
        if budget == 0 || budget > max_budget {
            return Err("invalid seek budget");
        }
        let (start_offset, after) = match self.at_or_before_ordered(snapshot, sort, target_offset) {
            Some((pos, cursor)) => (pos, Some(cursor.clone())),
            None => (0, None),
        };
        let forward_steps = target_offset
            .checked_sub(start_offset)
            .ok_or("seek offset underflow")?;
        if forward_steps < budget {
            return Ok(SeekPlan::Forward {
                start_offset,
                after,
                steps: forward_steps,
            });
        }
        if let Some((upper_offset, upper_cursor)) =
            self.nearest_after_ordered(snapshot, sort, target_offset)
        {
            let backward_steps = upper_offset
                .checked_sub(target_offset)
                .ok_or("seek offset underflow")?;
            if backward_steps <= budget && backward_steps <= forward_steps {
                return Ok(SeekPlan::Backward {
                    upper_offset,
                    before: upper_cursor.clone(),
                    steps: backward_steps,
                });
            }
        }
        Ok(SeekPlan::IntermediateHop {
            start_offset,
            after,
            hop_rows: budget,
        })
    }
}

/// Currency-consistent totals of the selected monetary cells.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct SelectionSummaryDto {
    /// Number of selected amounts.
    pub count: u32,
    /// Exact sum.
    pub sum: WireMoney,
    /// Arithmetic mean rounded to a minor unit. Absent for an empty selection.
    pub average: Option<WireMoney>,
    /// Smallest selected amount.
    pub min: Option<WireMoney>,
    /// Largest selected amount.
    pub max: Option<WireMoney>,
}

impl SelectionSummaryDto {
    /// Aggregate with i128 intermediate precision before narrowing to the wire range.
    pub fn calculate(
        currency: CurrencyCode,
        values: impl IntoIterator<Item = WireMoney>,
    ) -> Result<Self, MoneyError> {
        let (mut count, mut total) = (0_u32, 0_i128);
        let (mut min, mut max) = (None::<i64>, None::<i64>);
        for value in values {
            let n = value.minor_in(currency)?;
            count = count.checked_add(1).ok_or(MoneyError::Overflow)?;
            total += i128::from(n);
            min = Some(min.map_or(n, |v| v.min(n)));
            max = Some(max.map_or(n, |v| v.max(n)));
        }
        let money = |n| WireMoney::new(n, currency);
        let wire = |n| {
            i64::try_from(n)
                .map(money)
                .map_err(|_| MoneyError::Overflow)
        };
        let average = if count > 0 {
            Some(wire(div_rounded(
                total,
                i128::from(count),
                RoundingMode::HalfUp,
            )?)?)
        } else {
            None
        };
        Ok(Self {
            count,
            sum: wire(total)?,
            average,
            min: min.map(money),
            max: max.map(money),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::BTreeSet;

    fn row_ulid(n: u64) -> PrefixedUlid {
        PrefixedUlid::from_parts("row", 0, 0, n).expect("valid row ulid")
    }

    fn key_label(n: u64) -> String {
        format!("{n:05}")
    }

    fn o16_rows() -> Vec<GridRow> {
        (1_u64..=10_000)
            .map(|i| {
                let value = if i <= 81 {
                    GridSortValue::Present("1".to_owned())
                } else if i <= 9_998 {
                    GridSortValue::Present("2".to_owned())
                } else {
                    GridSortValue::Null
                };
                GridRow {
                    key: GridCursor {
                        sort_key: value.encode_v1(),
                        ulid: row_ulid(i),
                    },
                    cells: BTreeMap::from([("label".to_owned(), GridCell::Text(key_label(i)))]),
                }
            })
            .collect()
    }

    fn paginate_sorted(
        mut dataset: Vec<GridRow>,
        snapshot: GridSnapshot,
        sort: GridSortSpec,
        page_size: usize,
    ) -> Result<Vec<String>, &'static str> {
        dataset.sort_by(|a, b| sort.cmp_cursors(&a.key, &b.key).expect("valid sort keys"));
        let mut collected = Vec::with_capacity(dataset.len());
        let mut seen = BTreeSet::new();
        let mut after: Option<GridCursor> = None;
        let mut offset: u32 = 0;
        let mut seek = SeekIndex::new_ordered(snapshot, sort);

        loop {
            let start = match &after {
                None => 0,
                Some(prev) => dataset
                    .iter()
                    .position(|r| sort.cmp_cursors(prev, &r.key).expect("valid") == Ordering::Less)
                    .unwrap_or(dataset.len()),
            };
            let end = (start + page_size).min(dataset.len());
            let slice = dataset[start..end].to_vec();
            let next_cursor = if end < dataset.len() {
                slice
                    .last()
                    .map(|r| format!("{}|{}", r.key.sort_key, r.key.ulid))
            } else {
                None
            };
            let page = QueryPage {
                data: serde_json::to_value(&slice).expect("serialize slice"),
                next_cursor,
            };
            let window =
                OrderedGridWindow::from_query_page(snapshot, sort, after.as_ref(), page, vec![])?;
            seek.record_ordered(offset, &window)?;
            for row in &window.rows {
                assert!(
                    seen.insert(row.key.ulid.clone()),
                    "duplicate row on boundary"
                );
                let Some(GridCell::Text(label)) = row.cells.get("label") else {
                    panic!("missing label cell");
                };
                collected.push(label.clone());
            }
            offset = offset
                .checked_add(window.rows.len() as u32)
                .expect("offset");
            let Some(next) = window.cursor.clone() else {
                break;
            };
            after = Some(next);
        }

        assert_eq!(seen.len(), dataset.len());
        assert_eq!(collected.len(), dataset.len());
        Ok(collected)
    }

    #[test]
    fn t12a_o16_asc_and_desc_boundaries_80_81_8001_9999_10000() {
        let snapshot = GridSnapshot {
            query_epoch: 1,
            pinned_watermark: 100,
        };
        let dataset = o16_rows();

        let asc = paginate_sorted(
            dataset.clone(),
            snapshot,
            GridSortSpec::asc_nulls_last(),
            80,
        )
        .expect("asc pagination");
        for pos in [1usize, 80, 81, 8001, 9998, 9999, 10_000] {
            assert_eq!(asc[pos - 1], key_label(pos as u64), "asc pos {pos}");
        }

        let desc = paginate_sorted(dataset, snapshot, GridSortSpec::desc_nulls_last(), 80)
            .expect("desc pagination");
        assert_eq!(desc[0], "00082");
        assert_eq!(desc[79], "00161");
        assert_eq!(desc[80], "00162");
        assert_eq!(desc[9916], "09998");
        assert_eq!(desc[9917], "00001");
        assert_eq!(desc[9997], "00081");
        assert_eq!(desc[9998], "09999");
        assert_eq!(desc[9999], "10000");
    }

    #[test]
    fn t12a_distinguishes_empty_string_from_null_and_rejects_bad_version() {
        let null_val = GridSortValue::Null;
        let empty_val = GridSortValue::Present(String::new());
        let pipe_val = GridSortValue::Present("a|b".to_owned());

        assert_ne!(null_val.encode_v1(), empty_val.encode_v1());
        assert_eq!(
            GridSortValue::decode_v1(&null_val.encode_v1()),
            Ok(null_val.clone())
        );
        assert_eq!(
            GridSortValue::decode_v1(&empty_val.encode_v1()),
            Ok(empty_val.clone())
        );
        assert_eq!(
            GridSortValue::decode_v1(&pipe_val.encode_v1()),
            Ok(pipe_val.clone())
        );
        assert!(GridSortValue::decode_v1("1").is_err());
        assert!(GridSortValue::decode_v1("v2:p:1").is_err());
        assert!(null_val.encode(2).is_err());
        assert!(GridSortValue::decode(2, "v1:n").is_err());

        let token = format!("{}|{}", pipe_val.encode_v1(), row_ulid(7));
        let parsed = parse_cursor_token(&token).expect("pipe token");
        assert_eq!(
            GridSortValue::decode_v1(&parsed.sort_key),
            Ok(GridSortValue::Present("a|b".to_owned()))
        );

        let one = GridSortValue::Present("1".to_owned());
        let last = GridSortSpec::asc_nulls_last();
        assert_eq!(last.cmp_sort_values(&empty_val, &one), Ordering::Less);
        assert_eq!(last.cmp_sort_values(&one, &null_val), Ordering::Less);

        let first = GridSortSpec {
            nulls: NullsPlacement::First,
            ..last
        };
        assert_eq!(first.cmp_sort_values(&null_val, &empty_val), Ordering::Less);
        assert_eq!(first.cmp_sort_values(&empty_val, &one), Ordering::Less);

        let snapshot = GridSnapshot {
            query_epoch: 2,
            pinned_watermark: 10,
        };
        let bad_single = QueryPage {
            data: serde_json::to_value([GridRow {
                key: GridCursor {
                    sort_key: "raw-unversioned".to_owned(),
                    ulid: row_ulid(1),
                },
                cells: BTreeMap::new(),
            }])
            .expect("json"),
            next_cursor: None,
        };
        assert!(
            OrderedGridWindow::from_query_page(snapshot, last, None, bad_single, vec![]).is_err()
        );

        let bad_after = GridCursor {
            sort_key: "v2:n".to_owned(),
            ulid: row_ulid(1),
        };
        let empty_page = QueryPage {
            data: serde_json::json!([]),
            next_cursor: None,
        };
        assert!(
            OrderedGridWindow::from_query_page(
                snapshot,
                last,
                Some(&bad_after),
                empty_page,
                vec![]
            )
            .is_err()
        );
    }

    #[test]
    fn t12a_two_docs_boundary_rejection_fallback_and_legacy_adapter() {
        let snapshot = GridSnapshot {
            query_epoch: 3,
            pinned_watermark: 55,
        };
        let make_row = |id: u64, val: GridSortValue| GridRow {
            key: GridCursor {
                sort_key: val.encode_v1(),
                ulid: row_ulid(id),
            },
            cells: BTreeMap::from([("doc".to_owned(), GridCell::Text(key_label(id)))]),
        };
        let doc_a = make_row(101, GridSortValue::Present("1".to_owned()));
        let doc_b = make_row(202, GridSortValue::Present("2".to_owned()));

        let asc = GridSortSpec::asc_nulls_last();
        let desc = GridSortSpec::desc_nulls_last();

        let asc_win = OrderedGridWindow::try_new(
            asc,
            GridWindowFields {
                snapshot,
                rows: vec![doc_a.clone(), doc_b.clone()],
                cursor: Some(doc_b.key.clone()),
                pinned_footer_rows: vec![],
            },
            None,
        )
        .expect("asc window");
        assert_eq!(
            asc_win.rows.iter().map(|r| &r.key.ulid).collect::<Vec<_>>(),
            vec![&doc_a.key.ulid, &doc_b.key.ulid]
        );

        let desc_win = OrderedGridWindow::try_new(
            desc,
            GridWindowFields {
                snapshot,
                rows: vec![doc_b.clone(), doc_a.clone()],
                cursor: Some(doc_a.key.clone()),
                pinned_footer_rows: vec![],
            },
            None,
        )
        .expect("desc window");
        assert_eq!(
            desc_win
                .rows
                .iter()
                .map(|r| &r.key.ulid)
                .collect::<Vec<_>>(),
            vec![&doc_b.key.ulid, &doc_a.key.ulid]
        );
        assert!(desc_win.clone().to_legacy_dto().is_err());

        // Overlapping continuation cursor (duplicate boundary row) must fail.
        let overlap = OrderedGridWindow::try_new(
            asc,
            GridWindowFields {
                snapshot,
                rows: vec![doc_a.clone(), doc_b.clone()],
                cursor: None,
                pinned_footer_rows: vec![],
            },
            Some(&doc_a.key),
        );
        assert_eq!(overlap.err(), Some("window overlaps continuation cursor"));

        // Legacy adapter compatibility check on identical ascending input.
        let legacy = GridWindowDto::from_query_page(
            snapshot,
            QueryPage {
                data: serde_json::to_value([doc_a.clone(), doc_b.clone()]).expect("json"),
                next_cursor: Some(format!("{}|{}", doc_b.key.sort_key, doc_b.key.ulid)),
            },
            vec![],
        )
        .expect("legacy dto");
        assert_eq!(asc_win.to_legacy_dto().expect("convert to legacy"), legacy);

        // Direction change invalidates SeekIndex; gap disables index and forces cursor retry.
        let mut seek = SeekIndex::new_ordered(snapshot, asc);
        assert!(seek.record_ordered(0, &desc_win).is_err());
        assert_eq!(seek.at_or_before_ordered(snapshot, desc, 10), None);
        let first_win = OrderedGridWindow::try_new(
            asc,
            GridWindowFields {
                snapshot,
                rows: vec![doc_a.clone()],
                cursor: Some(doc_a.key.clone()),
                pinned_footer_rows: vec![],
            },
            None,
        )
        .expect("first win");
        seek.record_ordered(0, &first_win).expect("record");
        assert_eq!(
            seek.at_or_before_ordered(snapshot, asc, 1),
            Some((1, &doc_a.key))
        );

        // Simulate detected gap: disable index and repeat strictly by cursor on the same snapshot.
        seek.disable();
        assert!(seek.is_disabled());
        assert_eq!(seek.at_or_before_ordered(snapshot, asc, 1), None);
        assert!(seek.record_ordered(1, &first_win).is_err());

        let retry = OrderedGridWindow::try_new(
            asc,
            GridWindowFields {
                snapshot,
                rows: vec![doc_b.clone()],
                cursor: None,
                pinned_footer_rows: vec![],
            },
            Some(&doc_a.key),
        )
        .expect("retry by cursor");
        assert_eq!(retry.rows, vec![doc_b]);
    }

    fn million_key(idx: u32) -> GridCursor {
        GridCursor {
            sort_key: GridSortValue::Present("1".to_owned()).encode_v1(),
            ulid: row_ulid(u64::from(idx) + 1),
        }
    }

    fn million_label(idx: u32) -> String {
        format!("{:07}", idx + 1)
    }

    fn sequential_scan_to(
        total_rows: u32,
        target_offset: u32,
        budget: u32,
        after: Option<GridCursor>,
        start_offset: u32,
    ) -> (GridCursor, Vec<ScanProgress>) {
        let mut cursor = after;
        let mut pos = start_offset;
        let mut scanned = 0_u32;
        let mut progress = Vec::new();
        while pos <= target_offset && pos < total_rows {
            let remaining = (target_offset - pos).saturating_add(1);
            let step = remaining.min(budget).min(total_rows - pos);
            let end_idx = pos + step - 1;
            let row_cursor = million_key(end_idx);
            if let Some(prev) = &cursor {
                assert_eq!(
                    GridSortSpec::asc_nulls_last()
                        .cmp_cursors(prev, &row_cursor)
                        .expect("valid cursors"),
                    Ordering::Less
                );
            }
            cursor = Some(row_cursor);
            pos += step;
            scanned += step;
            progress.push(ScanProgress {
                scanned_rows: scanned,
                target_offset,
                reached: pos > target_offset,
            });
        }
        (cursor.expect("reached target"), progress)
    }

    #[test]
    fn t12b_o17_million_equal_keys_seek_701_and_last() {
        const TOTAL: u32 = 1_000_000;
        const BUDGET: u32 = MAX_WINDOW_ROWS as u32;
        let snapshot = GridSnapshot {
            query_epoch: 10,
            pinned_watermark: 777,
        };
        let sort = GridSortSpec::asc_nulls_last();

        // Reference sequential scan to position 701 (0-based 700) and position 1_000_000 (0-based 999_999).
        let (ref_701, seq_progress_701) = sequential_scan_to(TOTAL, 700, BUDGET, None, 0);
        let (ref_last, seq_progress_last) = sequential_scan_to(TOTAL, TOTAL - 1, BUDGET, None, 0);
        assert_eq!(ref_701.ulid, row_ulid(701));
        assert_eq!(million_label(700), "0000701");
        assert_eq!(ref_last.ulid, row_ulid(1_000_000));
        assert_eq!(million_label(TOTAL - 1), "1000000");
        assert!(seq_progress_701.last().is_some_and(|p| p.reached));
        assert!(seq_progress_last.last().is_some_and(|p| p.reached));

        // Anchors at position 1 (exclusive offset 0 = None) and position 979 (0-based 978).
        let mut seek = SeekIndex::new_ordered(snapshot, sort);
        seek.record_anchor_ordered(snapshot, sort, 978, million_key(978))
            .expect("record upper anchor");
        assert_eq!(seek.anchor_count(), 1);
        assert!(seek.approximate_memory_bytes() > 0);

        // Distance from lower (0) is 700 > 512; distance from upper (978) is 278 <= 512 -> Backward.
        let plan = seek
            .plan_seek(snapshot, sort, 700, BUDGET)
            .expect("plan backward");
        assert_eq!(
            plan,
            SeekPlan::Backward {
                upper_offset: 978,
                before: million_key(978),
                steps: 278,
            }
        );
        // Step backward 278 rows from index 978 -> index 700 ("0000701").
        let SeekPlan::Backward {
            upper_offset,
            steps,
            ..
        } = plan
        else {
            panic!("expected backward plan");
        };
        let resolved_idx = upper_offset.checked_sub(steps).expect("no underflow");
        assert_eq!(million_key(resolved_idx), ref_701);
        assert_eq!(million_label(resolved_idx), "0000701");

        // Without upper anchor: IntermediateHop(512) -> record anchor 512 -> Forward(188) -> "0000701".
        let mut hop_seek = SeekIndex::new_ordered(snapshot, sort);
        let hop1 = hop_seek
            .plan_seek(snapshot, sort, 700, BUDGET)
            .expect("hop 1");
        assert_eq!(
            hop1,
            SeekPlan::IntermediateHop {
                start_offset: 0,
                after: None,
                hop_rows: 512,
            }
        );
        // Anchor at exclusive offset 512 holds row 512 (0-based 511), so next read begins at 0-based 512.
        hop_seek
            .record_anchor_ordered(snapshot, sort, 512, million_key(511))
            .expect("record mid anchor");
        let hop2 = hop_seek
            .plan_seek(snapshot, sort, 700, BUDGET)
            .expect("hop 2");
        assert_eq!(
            hop2,
            SeekPlan::Forward {
                start_offset: 512,
                after: Some(million_key(511)),
                steps: 188,
            }
        );
        let (hop_resolved, _) = sequential_scan_to(TOTAL, 700, BUDGET, Some(million_key(511)), 512);
        assert_eq!(hop_resolved, ref_701);

        // Seek last row using an anchor near the end.
        hop_seek
            .record_anchor_ordered(snapshot, sort, TOTAL - 10, million_key(TOTAL - 11))
            .expect("record tail anchor");
        let tail_plan = hop_seek
            .plan_seek(snapshot, sort, TOTAL - 1, BUDGET)
            .expect("tail plan");
        assert_eq!(
            tail_plan,
            SeekPlan::Forward {
                start_offset: TOTAL - 10,
                after: Some(million_key(TOTAL - 11)),
                steps: 9,
            }
        );
        let (tail_resolved, _) = sequential_scan_to(
            TOTAL,
            TOTAL - 1,
            BUDGET,
            Some(million_key(TOTAL - 11)),
            TOTAL - 10,
        );
        assert_eq!(tail_resolved, ref_last);

        // Unavailable/disabled index falls back to sequential scan with visible progress.
        hop_seek.disable();
        assert!(hop_seek.is_disabled());
        assert_eq!(hop_seek.anchor_count(), 0);
        let fallback_plan = hop_seek
            .plan_seek(snapshot, sort, 700, BUDGET)
            .expect("fallback plan");
        assert_eq!(
            fallback_plan,
            SeekPlan::IntermediateHop {
                start_offset: 0,
                after: None,
                hop_rows: BUDGET,
            }
        );
        let (fallback_701, fallback_progress) = sequential_scan_to(TOTAL, 700, BUDGET, None, 0);
        assert_eq!(fallback_701, ref_701);
        assert_eq!(fallback_progress.len(), 2);
        assert_eq!(fallback_progress[0].scanned_rows, 512);
        assert!(!fallback_progress[0].reached);
        assert_eq!(fallback_progress[1].scanned_rows, 701);
        assert!(fallback_progress[1].reached);
    }

    #[test]
    fn t12b_rejects_stale_snapshot_sort_mismatch_bad_version_and_invalidates() {
        let snap1 = GridSnapshot {
            query_epoch: 1,
            pinned_watermark: 100,
        };
        let snap2 = GridSnapshot {
            query_epoch: 2,
            pinned_watermark: 100,
        };
        let asc = GridSortSpec::asc_nulls_last();
        let desc = GridSortSpec::desc_nulls_last();

        let mut seek = SeekIndex::new_ordered(snap1, asc);
        seek.record_anchor_ordered(snap1, asc, 500, million_key(499))
            .expect("record valid");

        // Reject stale snapshot, sort direction change, bad encoding version, and invalid budgets.
        assert_eq!(
            seek.record_anchor_ordered(snap2, asc, 600, million_key(599)),
            Err("stale grid window")
        );
        assert_eq!(
            seek.record_anchor_ordered(snap1, desc, 600, million_key(599)),
            Err("sort order mismatch")
        );
        assert_eq!(
            seek.record_anchor_ordered(
                snap1,
                asc,
                600,
                GridCursor {
                    sort_key: "v2:p:1".to_owned(),
                    ulid: row_ulid(600),
                },
            ),
            Err("unsupported sort key encoding")
        );
        assert_eq!(
            seek.plan_seek(snap1, asc, 700, 0),
            Err("invalid seek budget")
        );
        assert_eq!(
            seek.plan_seek(snap1, asc, 700, (MAX_WINDOW_ROWS + 1) as u32),
            Err("invalid seek budget")
        );

        // Stale snapshot or changed direction must never reuse old anchors.
        assert_eq!(seek.at_or_before_ordered(snap2, asc, 700), None);
        assert_eq!(seek.at_or_before_ordered(snap1, desc, 700), None);
        assert_eq!(seek.nearest_after_ordered(snap2, asc, 100), None);
        assert_eq!(seek.nearest_after_ordered(snap1, desc, 100), None);
        assert_eq!(
            seek.plan_seek(snap2, asc, 700, 512).expect("stale plan"),
            SeekPlan::IntermediateHop {
                start_offset: 0,
                after: None,
                hop_rows: 512,
            }
        );

        // u32::MAX must not overflow in nearest_after_ordered.
        assert_eq!(seek.nearest_after_ordered(snap1, asc, u32::MAX), None);

        // Invalidate cleanly drops previous anchors and rebinds to snap2 + desc.
        let evicted = seek.invalidate(snap2, desc);
        assert_eq!(evicted, 1);
        assert_eq!(seek.anchor_count(), 0);
        assert!(!seek.is_disabled());
        assert_eq!(seek.at_or_before_ordered(snap1, asc, 700), None);
        seek.record_anchor_ordered(snap2, desc, 100, million_key(99))
            .expect("record on new snapshot");
        assert_eq!(
            seek.at_or_before_ordered(snap2, desc, 100),
            Some((100, &million_key(99)))
        );

        // Legacy compatibility: SeekIndex::new remains isolated from ordered methods.
        let mut legacy = SeekIndex::new(snap1);
        assert!(
            legacy
                .record_anchor_ordered(snap1, asc, 10, million_key(9))
                .is_err()
        );
        let doc_a = GridWindowDto::from_query_page(
            snap1,
            QueryPage {
                data: serde_json::to_value([GridRow {
                    key: million_key(0),
                    cells: BTreeMap::new(),
                }])
                .expect("json"),
                next_cursor: Some(format!(
                    "{}|{}",
                    million_key(0).sort_key,
                    million_key(0).ulid
                )),
            },
            vec![],
        )
        .expect("legacy win");
        legacy.record(0, &doc_a).expect("legacy record");
        assert_eq!(legacy.at_or_before(snap1, 1), Some((1, &million_key(0))));
    }
}
