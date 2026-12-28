//! Bounded row windows and sparse seek anchors for a virtualized grid.
use std::cmp::Ordering;
use std::collections::{BTreeMap, BTreeSet};
use std::ops::Deref;

use erp_sdk_core::{
    CurrencyCode, MoneyError, PrefixedUlid, QtyScaled11, RoundingMode, WireMoney, div_rounded,
};
use erp_sdk_ports::QueryPage;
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
    #[serde(with = "erp_sdk_core::money::decimal_i64")]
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
        /// Exclusive upper anchor offset (`before` is the row at 0-based index `upper_offset - 1`).
        upper_offset: u32,
        /// Exclusive upper cursor anchor (row at 0-based index `upper_offset - 1`).
        before: GridCursor,
        /// Rows strictly before `before` to read (`0` when `before` itself is the target, else `1..=budget`).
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

/// Outcome of checking an ordered window against an authoritative key sequence
/// and recovering via cursor-only traversal when a gap is detected.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct GapRecoveryOutcome {
    /// Whether one or more expected keys were missing from the initial window.
    pub gap_detected: bool,
    /// Keys expected in the snapshot sequence that were skipped by the initial window.
    pub missing_keys: Vec<GridCursor>,
    /// Whether the seek index is disabled after gap detection.
    pub index_disabled: bool,
    /// Final validated rows without duplicates or gaps.
    pub recovered_rows: Vec<GridRow>,
    /// Number of duplicate keys observed during recovery (`0` on valid recovery).
    pub duplicate_count: usize,
}

/// Compare `actual_rows` keys against the leading slice of `expected_keys` for the same snapshot.
/// Returns all expected keys skipped before or between rows present in `actual_rows`.
pub fn detect_window_gaps(
    expected_keys: &[GridCursor],
    actual_rows: &[GridRow],
) -> Vec<GridCursor> {
    if actual_rows.is_empty() && !expected_keys.is_empty() {
        return expected_keys.to_vec();
    }
    let mut missing = Vec::new();
    let mut exp_idx = 0_usize;
    for row in actual_rows {
        if let Some(pos) = expected_keys[exp_idx..].iter().position(|k| k == &row.key) {
            missing.extend(expected_keys[exp_idx..exp_idx + pos].iter().cloned());
            exp_idx += pos + 1;
        }
    }
    missing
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

/// Direction and exclusive cursor bound for a single bounded seek read.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum SeekRead<'a> {
    /// Read up to `limit` rows strictly after `after` (or from row 0 if `None`).
    Forward {
        /// Exclusive lower cursor bound.
        after: Option<&'a GridCursor>,
        /// Maximum rows to return.
        limit: u32,
    },
    /// Read up to `limit` rows strictly before `before`, ordered closest-to-`before` first.
    Backward {
        /// Exclusive upper cursor bound.
        before: &'a GridCursor,
        /// Maximum rows to return.
        limit: u32,
    },
}

/// Result of executing a seek plan through cursor-based forward and backward readers.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct SeekExecutionResult {
    /// Resolved cursor at `target_offset`.
    pub cursor: GridCursor,
    /// Total rows read across all forward/backward requests.
    pub rows_read: u32,
    /// Number of bounded cursor requests issued.
    pub requests: u32,
    /// Monotonic progress updates emitted while traversing toward `target_offset`.
    pub progress: Vec<ScanProgress>,
}

/// Sparse row-offset to exclusive keyset anchors for a single query snapshot.
///
/// Unified anchor invariant: every stored `(offset, cursor)` has `offset >= 1`,
/// where `cursor` is the row at 0-based index `offset - 1` (equivalently, the
/// exclusive lower bound immediately before 0-based index `offset`).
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

    /// Check an ordered window against `expected_keys` (independent reference for the same
    /// snapshot right after `initial_after`). If any authorized key is skipped, automatically
    /// disable this index and replay strictly by cursor via `fetch_by_cursor` on the same
    /// snapshot until end-of-data or exhaustion of `expected_keys`.
    pub fn recover_if_gap<F>(
        &mut self,
        page_size: usize,
        initial_after: Option<&GridCursor>,
        first_attempt: &OrderedGridWindow,
        expected_keys: &[GridCursor],
        mut fetch_by_cursor: F,
    ) -> Result<GapRecoveryOutcome, &'static str>
    where
        F: FnMut(Option<&GridCursor>, usize) -> Result<OrderedGridWindow, &'static str>,
    {
        let snapshot = first_attempt.snapshot;
        let sort = first_attempt.sort();
        if self.snapshot != snapshot {
            return Err("stale grid window");
        }
        if self.sort != Some(sort) {
            return Err("sort order mismatch");
        }
        let mut missing_keys = detect_window_gaps(expected_keys, &first_attempt.rows);
        if first_attempt.cursor.is_none()
            && missing_keys.is_empty()
            && let Some(last_actual) = first_attempt.rows.last()
            && let Some(pos) = expected_keys.iter().position(|k| k == &last_actual.key)
            && pos + 1 < expected_keys.len()
        {
            missing_keys.extend(expected_keys[pos + 1..].iter().cloned());
        }
        if missing_keys.is_empty() {
            return Ok(GapRecoveryOutcome {
                gap_detected: false,
                missing_keys,
                index_disabled: self.disabled,
                recovered_rows: first_attempt.rows.clone(),
                duplicate_count: 0,
            });
        }

        // Gap detected: disable seek index immediately and replay strictly by cursor.
        self.disable();
        let mut cursor = initial_after.cloned();
        let mut recovered_rows = Vec::new();
        let mut seen = BTreeSet::new();

        while recovered_rows.len() < expected_keys.len() {
            let window = fetch_by_cursor(cursor.as_ref(), page_size)?;
            if window.snapshot != snapshot {
                return Err("stale grid window");
            }
            if window.sort() != sort {
                return Err("sort order mismatch");
            }
            let fields = window.into_fields();
            if fields.rows.is_empty() {
                break;
            }
            for row in fields.rows {
                if !seen.insert(row.key.ulid.clone()) {
                    return Err("duplicate row during cursor recovery");
                }
                recovered_rows.push(row);
            }
            match fields.cursor {
                Some(next) => cursor = Some(next),
                None => break,
            }
        }

        let remaining_gaps = detect_window_gaps(expected_keys, &recovered_rows);
        if !remaining_gaps.is_empty() || recovered_rows.len() != expected_keys.len() {
            return Err("cursor recovery incomplete");
        }

        Ok(GapRecoveryOutcome {
            gap_detected: true,
            missing_keys,
            index_disabled: self.disabled,
            recovered_rows,
            duplicate_count: 0,
        })
    }

    /// Record a known anchor at an explicit exclusive offset (`offset >= 1`, where `cursor` is
    /// the row at 0-based index `offset - 1`) after verifying snapshot, sort, and key version.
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
        if offset == 0 {
            return Err("anchor offset must be >= 1");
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

    /// Compute the next bounded seek step toward `target_offset` from an optional in-flight
    /// traversal cursor `(current_offset, current_after)`. When the index is disabled, always
    /// continues forward from `(current_offset, current_after)` without restarting at offset `0`.
    pub fn next_step_from(
        &self,
        snapshot: GridSnapshot,
        sort: GridSortSpec,
        target_offset: u32,
        budget: u32,
        current_offset: u32,
        current_after: Option<&GridCursor>,
    ) -> Result<SeekPlan, &'static str> {
        let max_budget = u32::try_from(MAX_WINDOW_ROWS).map_err(|_| "invalid seek budget")?;
        if budget == 0 || budget > max_budget {
            return Err("invalid seek budget");
        }
        let (mut start_offset, mut after) = if current_offset <= target_offset {
            (current_offset, current_after.cloned())
        } else {
            (0, None)
        };
        if let Some((pos, cursor)) = self.at_or_before_ordered(snapshot, sort, target_offset)
            && pos >= start_offset
        {
            start_offset = pos;
            after = Some(cursor.clone());
        }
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
            // Unified invariant: upper_cursor is the row at 0-based index `upper_offset - 1`.
            let anchor_row_offset = upper_offset.checked_sub(1).ok_or("seek offset underflow")?;
            let backward_steps = anchor_row_offset
                .checked_sub(target_offset)
                .ok_or("seek offset underflow")?;
            if backward_steps <= budget && backward_steps <= forward_steps.saturating_add(1) {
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

    /// Compute the next bounded seek step toward `target_offset` without clamping offsets to zero.
    /// When the index is disabled or does not match `(snapshot, sort)`, plans from offset `0`.
    pub fn plan_seek(
        &self,
        snapshot: GridSnapshot,
        sort: GridSortSpec,
        target_offset: u32,
        budget: u32,
    ) -> Result<SeekPlan, &'static str> {
        self.next_step_from(snapshot, sort, target_offset, budget, 0, None)
    }

    /// Execute bounded seek steps through a cursor-only reader until `target_offset` is
    /// reached. Verifies strict keyset ordering on every returned row and advances
    /// monotonically without repeating the first chunk when disabled.
    pub fn execute_seek<F>(
        &mut self,
        snapshot: GridSnapshot,
        sort: GridSortSpec,
        target_offset: u32,
        budget: u32,
        mut read: F,
    ) -> Result<SeekExecutionResult, &'static str>
    where
        F: FnMut(SeekRead<'_>) -> Result<Vec<GridCursor>, &'static str>,
    {
        let mut current_offset = 0_u32;
        let mut current_after: Option<GridCursor> = None;
        let mut rows_read = 0_u32;
        let mut requests = 0_u32;
        let mut progress = Vec::new();

        loop {
            let plan = self.next_step_from(
                snapshot,
                sort,
                target_offset,
                budget,
                current_offset,
                current_after.as_ref(),
            )?;
            match plan {
                SeekPlan::Backward { before, steps, .. } => {
                    if steps == 0 {
                        progress.push(ScanProgress {
                            scanned_rows: rows_read,
                            target_offset,
                            reached: true,
                        });
                        return Ok(SeekExecutionResult {
                            cursor: before,
                            rows_read,
                            requests,
                            progress,
                        });
                    }
                    let chunk = read(SeekRead::Backward {
                        before: &before,
                        limit: steps,
                    })?;
                    let chunk_len = u32::try_from(chunk.len()).map_err(|_| "invalid row count")?;
                    if chunk_len != steps {
                        return Err("backward seek returned unexpected row count");
                    }
                    let mut prev = before;
                    for item in &chunk {
                        if sort.cmp_cursors(item, &prev)? != Ordering::Less {
                            return Err("backward seek violated cursor order");
                        }
                        prev = item.clone();
                    }
                    requests = requests.saturating_add(1);
                    rows_read = rows_read.saturating_add(chunk_len);
                    progress.push(ScanProgress {
                        scanned_rows: rows_read,
                        target_offset,
                        reached: true,
                    });
                    return Ok(SeekExecutionResult {
                        cursor: chunk.last().cloned().ok_or("empty backward seek")?,
                        rows_read,
                        requests,
                        progress,
                    });
                }
                SeekPlan::Forward { after, steps, .. } => {
                    let limit = steps.checked_add(1).ok_or("seek offset overflow")?;
                    let chunk = read(SeekRead::Forward {
                        after: after.as_ref(),
                        limit,
                    })?;
                    let chunk_len = u32::try_from(chunk.len()).map_err(|_| "invalid row count")?;
                    if chunk_len != limit {
                        return Err("forward seek returned unexpected row count");
                    }
                    let mut prev = after;
                    for item in &chunk {
                        if let Some(p) = &prev
                            && sort.cmp_cursors(p, item)? != Ordering::Less
                        {
                            return Err("forward seek violated cursor order");
                        }
                        prev = Some(item.clone());
                    }
                    requests = requests.saturating_add(1);
                    rows_read = rows_read.saturating_add(chunk_len);
                    progress.push(ScanProgress {
                        scanned_rows: rows_read,
                        target_offset,
                        reached: true,
                    });
                    return Ok(SeekExecutionResult {
                        cursor: chunk.last().cloned().ok_or("empty forward seek")?,
                        rows_read,
                        requests,
                        progress,
                    });
                }
                SeekPlan::IntermediateHop {
                    start_offset,
                    after,
                    hop_rows,
                } => {
                    let chunk = read(SeekRead::Forward {
                        after: after.as_ref(),
                        limit: hop_rows,
                    })?;
                    let chunk_len = u32::try_from(chunk.len()).map_err(|_| "invalid row count")?;
                    if chunk.is_empty() {
                        return Err("intermediate hop returned empty page");
                    }
                    let mut prev = after;
                    for item in &chunk {
                        if let Some(p) = &prev
                            && sort.cmp_cursors(p, item)? != Ordering::Less
                        {
                            return Err("intermediate hop violated cursor order");
                        }
                        prev = Some(item.clone());
                    }
                    let new_offset = start_offset
                        .checked_add(chunk_len)
                        .ok_or("row offset overflow")?;
                    let last_cursor = chunk.last().cloned().ok_or("empty hop")?;
                    if !self.disabled && self.snapshot == snapshot && self.sort == Some(sort) {
                        self.record_anchor_ordered(
                            snapshot,
                            sort,
                            new_offset,
                            last_cursor.clone(),
                        )?;
                    }
                    current_offset = new_offset;
                    current_after = Some(last_cursor);
                    requests = requests.saturating_add(1);
                    rows_read = rows_read.saturating_add(chunk_len);
                    progress.push(ScanProgress {
                        scanned_rows: rows_read,
                        target_offset,
                        reached: false,
                    });
                }
            }
        }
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

/// Logical scope bound to a summary total so clients never confuse page, selection, and export.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", tag = "kind")]
pub enum SummaryScope {
    /// Explicitly selected row keys.
    SelectedKeys {
        /// Expected number of selected amounts.
        expected_count: u32,
    },
    /// Currently visible page window.
    CurrentPage {
        /// Expected number of rows in the active page.
        expected_count: u32,
    },
    /// All rows matching the active filter on a pinned snapshot, minus explicit exclusions.
    FilteredSnapshot {
        /// Pinned snapshot bound to the filter.
        snapshot: GridSnapshot,
        /// Expected number of included amounts after exclusions.
        expected_count: u32,
        /// Row keys excluded from the "all matching filter" selection.
        excluded_keys: Vec<PrefixedUlid>,
    },
    /// Complete authorized export assembled on one pinned snapshot.
    AuthorizedExport {
        /// Pinned snapshot validated across every export chunk.
        snapshot: GridSnapshot,
        /// Expected number of authorized exported rows.
        expected_count: u32,
    },
}

impl SummaryScope {
    /// Control count declared for this scope.
    pub const fn expected_count(&self) -> u32 {
        match self {
            Self::SelectedKeys { expected_count }
            | Self::CurrentPage { expected_count }
            | Self::FilteredSnapshot { expected_count, .. }
            | Self::AuthorizedExport { expected_count, .. } => *expected_count,
        }
    }

    /// Snapshot pinned by this scope, when required.
    pub const fn pinned_snapshot(&self) -> Option<GridSnapshot> {
        match self {
            Self::SelectedKeys { .. } | Self::CurrentPage { .. } => None,
            Self::FilteredSnapshot { snapshot, .. } | Self::AuthorizedExport { snapshot, .. } => {
                Some(*snapshot)
            }
        }
    }
}

/// Scoped, snapshot-bound monetary summary with explicit rounding and empty-vs-zero flag.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ScopedSummaryDto {
    /// Scope describing which rows contributed to `summary`.
    pub scope: SummaryScope,
    /// Snapshot at which the summary was computed.
    pub snapshot: GridSnapshot,
    /// Currency of every included amount.
    pub currency: CurrencyCode,
    /// Declared rounding rule used for `summary.average`.
    pub rounding: RoundingMode,
    /// `false` for an empty set (no data); `true` even when `summary.sum` is zero.
    pub has_data: bool,
    /// Underlying exact numeric summary (`i128` accumulator, `i64` report wire range).
    pub summary: SelectionSummaryDto,
}

impl ScopedSummaryDto {
    /// Compute and verify a scoped summary against `snapshot` and `scope.expected_count()`.
    pub fn calculate(
        scope: SummaryScope,
        snapshot: GridSnapshot,
        currency: CurrencyCode,
        values: impl IntoIterator<Item = WireMoney>,
    ) -> Result<Self, &'static str> {
        if let Some(pinned) = scope.pinned_snapshot()
            && pinned != snapshot
        {
            return Err("summary snapshot mismatch");
        }
        let summary = SelectionSummaryDto::calculate(currency, values).map_err(|e| match e {
            MoneyError::Overflow => "summary overflow",
            MoneyError::CurrencyMismatch { .. } => "summary currency mismatch",
            _ => "summary calculation error",
        })?;
        if summary.count != scope.expected_count() {
            return Err("summary count mismatch");
        }
        Ok(Self {
            scope,
            snapshot,
            currency,
            rounding: RoundingMode::HalfUp,
            has_data: summary.count > 0,
            summary,
        })
    }

    /// Compute and verify a scoped summary bound to an authoritative keyset on `snapshot`.
    /// Rejects duplicate keys, keys outside `authorized`, snapshot mismatches, and count mismatches.
    pub fn calculate_keyed(
        scope: SummaryScope,
        snapshot: GridSnapshot,
        currency: CurrencyCode,
        rows: impl IntoIterator<Item = (PrefixedUlid, WireMoney)>,
        authorized: &AuthoritativeKeySet,
    ) -> Result<(Self, BTreeSet<PrefixedUlid>), &'static str> {
        if authorized.snapshot() != snapshot {
            return Err("summary snapshot mismatch");
        }
        let mut seen = BTreeSet::new();
        let mut values = Vec::new();
        for (key, amount) in rows {
            if !authorized.contains(&key) {
                return Err("summary unauthorized row key");
            }
            if !seen.insert(key) {
                return Err("summary duplicate row key");
            }
            values.push(amount);
        }
        let dto = Self::calculate(scope, snapshot, currency, values)?;
        Ok((dto, seen))
    }

    /// Compute separate summaries per currency code so mixed currencies are never summed together.
    pub fn calculate_by_currency(
        snapshot: GridSnapshot,
        values: impl IntoIterator<Item = WireMoney>,
    ) -> Result<BTreeMap<CurrencyCode, Self>, &'static str> {
        let mut grouped: BTreeMap<CurrencyCode, Vec<WireMoney>> = BTreeMap::new();
        for amount in values {
            grouped.entry(amount.currency).or_default().push(amount);
        }
        let mut out = BTreeMap::new();
        for (currency, items) in grouped {
            let expected_count = u32::try_from(items.len()).map_err(|_| "summary overflow")?;
            let dto = Self::calculate(
                SummaryScope::SelectedKeys { expected_count },
                snapshot,
                currency,
                items,
            )?;
            out.insert(currency, dto);
        }
        Ok(out)
    }
}

/// "All matching filter" selection pinned to one snapshot with explicit excluded keys.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct FilteredSelection {
    snapshot: GridSnapshot,
    excluded_keys: BTreeSet<PrefixedUlid>,
}

impl FilteredSelection {
    /// Pin a filtered selection to `snapshot` and excluded row keys.
    pub fn new(
        snapshot: GridSnapshot,
        excluded_keys: impl IntoIterator<Item = PrefixedUlid>,
    ) -> Self {
        Self {
            snapshot,
            excluded_keys: excluded_keys.into_iter().collect(),
        }
    }

    /// Whether a snapshot or filter change requires explicit user reconfirmation.
    pub fn requires_reconfirmation(&self, active_snapshot: GridSnapshot) -> bool {
        self.snapshot != active_snapshot
    }

    /// Whether `key` belongs to the active selection.
    pub fn includes(&self, key: &PrefixedUlid) -> bool {
        !self.excluded_keys.contains(key)
    }
}

/// Authoritative set of row keys permitted on a single snapshot.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct AuthoritativeKeySet {
    snapshot: GridSnapshot,
    allowed_keys: BTreeSet<PrefixedUlid>,
}

impl AuthoritativeKeySet {
    /// Bind an authoritative list of permitted keys to `snapshot`.
    pub fn new(snapshot: GridSnapshot, keys: impl IntoIterator<Item = PrefixedUlid>) -> Self {
        Self {
            snapshot,
            allowed_keys: keys.into_iter().collect(),
        }
    }

    /// Snapshot to which this keyset belongs.
    pub const fn snapshot(&self) -> GridSnapshot {
        self.snapshot
    }

    /// Permitted row keys for this snapshot.
    pub const fn allowed_keys(&self) -> &BTreeSet<PrefixedUlid> {
        &self.allowed_keys
    }

    /// Number of permitted row keys.
    pub fn len(&self) -> usize {
        self.allowed_keys.len()
    }

    /// Whether the keyset contains no permitted rows.
    pub fn is_empty(&self) -> bool {
        self.allowed_keys.is_empty()
    }

    /// Whether `key` is authorized on this snapshot.
    pub fn contains(&self, key: &PrefixedUlid) -> bool {
        self.allowed_keys.contains(key)
    }

    /// Apply explicit exclusions from a snapshot-pinned [`FilteredSelection`].
    pub fn with_exclusions(&self, selection: &FilteredSelection) -> Result<Self, &'static str> {
        if selection.requires_reconfirmation(self.snapshot) {
            return Err("filtered selection snapshot mismatch");
        }
        let allowed_keys = self
            .allowed_keys
            .iter()
            .filter(|k| selection.includes(k))
            .cloned()
            .collect();
        Ok(Self {
            snapshot: self.snapshot,
            allowed_keys,
        })
    }
}

/// Errors returned while verifying chunked authorized exports.
#[derive(Clone, Debug, Eq, PartialEq)]
pub enum ExportError {
    /// Caller lacks permission to start, continue, or finalize the export.
    AccessRevoked,
    /// Snapshot changed during export; partial data was dropped and full rebuild is required.
    SnapshotExpired {
        /// Original snapshot bound to the export.
        expected: GridSnapshot,
        /// Newly observed snapshot.
        actual: GridSnapshot,
    },
    /// Chunk contained a row key absent from the snapshot's authoritative permitted keyset.
    UnauthorizedKey {
        /// Rejected row key.
        key: PrefixedUlid,
    },
    /// Final exported keyset did not match the snapshot's authoritative permitted keyset.
    KeySetMismatch {
        /// Number of permitted keys missing from the export.
        missing_count: usize,
        /// Number of unexpected keys present in the export.
        unexpected_count: usize,
    },
    /// Scope or session lifecycle violation.
    InvalidScope(&'static str),
    /// Finalization attempted before reaching the expected authorized row count.
    IncompleteExport {
        /// Rows received so far.
        exported_count: u32,
        /// Expected authorized rows.
        expected_count: u32,
    },
    /// Final summary check failed.
    SummaryMismatch(&'static str),
    /// Currency or arithmetic error.
    Money(MoneyError),
}

/// Observable lifecycle state of an [`AuthorizedExportSession`].
#[derive(Clone, Debug, Eq, PartialEq)]
pub enum ExportStatus {
    /// Receiving validated chunks on the pinned snapshot.
    InProgress {
        /// Accepted unique row count so far.
        exported_count: u32,
    },
    /// Complete export validated against snapshot, authorization, and control count.
    Completed {
        /// Final scoped summary of exported rows.
        summary: ScopedSummaryDto,
    },
    /// Export closed after authorization loss; partial rows and prior totals were cleared.
    ClosedRevoked {
        /// Number of chunks accepted before revocation.
        revoked_at_chunk: u32,
        /// `true` when a previously completed summary existed and was wiped; `false` if only partial state was cleared.
        previous_summary_cleared: bool,
    },
    /// Snapshot changed mid-export; caller must rebuild on `new_snapshot`.
    RestartRequired {
        /// Expired snapshot.
        old_snapshot: GridSnapshot,
        /// Current snapshot observed on the rejected chunk.
        new_snapshot: GridSnapshot,
    },
}

/// Chunked export accumulator that checks authorization, snapshot version, and authoritative
/// keyset membership atomically before committing each chunk.
pub struct AuthorizedExportSession {
    snapshot: GridSnapshot,
    currency: CurrencyCode,
    expected_count: u32,
    expected_keys: Option<BTreeSet<PrefixedUlid>>,
    seen_keys: BTreeSet<PrefixedUlid>,
    values: Vec<WireMoney>,
    chunks_accepted: u32,
    closed: bool,
    finalized: bool,
    status: ExportStatus,
}

impl AuthorizedExportSession {
    /// Start an export session after checking initial authorization.
    pub fn start(
        snapshot: GridSnapshot,
        currency: CurrencyCode,
        expected_count: u32,
        authorized: bool,
    ) -> Result<Self, ExportError> {
        if !authorized {
            return Err(ExportError::AccessRevoked);
        }
        Ok(Self {
            snapshot,
            currency,
            expected_count,
            expected_keys: None,
            seen_keys: BTreeSet::new(),
            values: Vec::new(),
            chunks_accepted: 0,
            closed: false,
            finalized: false,
            status: ExportStatus::InProgress { exported_count: 0 },
        })
    }

    /// Start an export session bound to the authoritative permitted keyset of a snapshot.
    pub fn start_for_keyset(
        keyset: AuthoritativeKeySet,
        currency: CurrencyCode,
        authorized: bool,
    ) -> Result<Self, ExportError> {
        if !authorized {
            return Err(ExportError::AccessRevoked);
        }
        let expected_count =
            u32::try_from(keyset.len()).map_err(|_| ExportError::Money(MoneyError::Overflow))?;
        Ok(Self {
            snapshot: keyset.snapshot,
            currency,
            expected_count,
            expected_keys: Some(keyset.allowed_keys),
            seen_keys: BTreeSet::new(),
            values: Vec::new(),
            chunks_accepted: 0,
            closed: false,
            finalized: false,
            status: ExportStatus::InProgress { exported_count: 0 },
        })
    }

    fn closed_error(&self) -> ExportError {
        if let ExportStatus::RestartRequired {
            old_snapshot,
            new_snapshot,
        } = self.status
        {
            ExportError::SnapshotExpired {
                expected: old_snapshot,
                actual: new_snapshot,
            }
        } else {
            ExportError::AccessRevoked
        }
    }

    fn revoke_and_clear(&mut self) {
        let had_completed_summary = matches!(self.status, ExportStatus::Completed { .. });
        self.seen_keys.clear();
        self.values.clear();
        self.closed = true;
        self.finalized = false;
        self.status = ExportStatus::ClosedRevoked {
            revoked_at_chunk: self.chunks_accepted,
            previous_summary_cleared: had_completed_summary,
        };
    }

    fn expire_and_clear(&mut self, actual: GridSnapshot) {
        self.seen_keys.clear();
        self.values.clear();
        self.closed = true;
        self.finalized = false;
        self.status = ExportStatus::RestartRequired {
            old_snapshot: self.snapshot,
            new_snapshot: actual,
        };
    }

    /// Explicitly revoke access to an in-progress or completed session, clearing keys and totals.
    pub fn revoke_access(&mut self) {
        if !self.closed {
            self.revoke_and_clear();
        }
    }

    /// Validate access, snapshot, authoritative key membership, currency, uniqueness, and count
    /// atomically before mutating session state. A rejected chunk leaves the session unchanged.
    pub fn push_chunk(
        &mut self,
        chunk_snapshot: GridSnapshot,
        authorized: bool,
        rows: impl IntoIterator<Item = (PrefixedUlid, WireMoney)>,
    ) -> Result<(), ExportError> {
        if self.closed {
            return Err(self.closed_error());
        }
        if !authorized {
            self.revoke_and_clear();
            return Err(ExportError::AccessRevoked);
        }
        if chunk_snapshot != self.snapshot {
            self.expire_and_clear(chunk_snapshot);
            return Err(ExportError::SnapshotExpired {
                expected: self.snapshot,
                actual: chunk_snapshot,
            });
        }
        if self.finalized {
            return Err(ExportError::InvalidScope("export already finalized"));
        }

        let mut staged_keys = BTreeSet::new();
        let mut staged_values = Vec::new();
        for (ulid, amount) in rows {
            amount.minor_in(self.currency).map_err(ExportError::Money)?;
            if let Some(allowed) = &self.expected_keys
                && !allowed.contains(&ulid)
            {
                return Err(ExportError::UnauthorizedKey { key: ulid });
            }
            if self.seen_keys.contains(&ulid) || !staged_keys.insert(ulid) {
                return Err(ExportError::InvalidScope("duplicate row key in export"));
            }
            let next_len = self
                .values
                .len()
                .checked_add(staged_values.len())
                .and_then(|n| n.checked_add(1))
                .ok_or(ExportError::Money(MoneyError::Overflow))?;
            if next_len > self.expected_count as usize {
                return Err(ExportError::InvalidScope("export exceeds expected count"));
            }
            staged_values.push(amount);
        }

        // Commit only after every row in the chunk passed all validations.
        self.seen_keys.extend(staged_keys);
        self.values.extend(staged_values);
        self.chunks_accepted = self.chunks_accepted.saturating_add(1);
        let exported_count = u32::try_from(self.values.len())
            .map_err(|_| ExportError::Money(MoneyError::Overflow))?;
        self.status = ExportStatus::InProgress { exported_count };
        Ok(())
    }

    /// Finalize the export only when authorized, on the pinned snapshot, complete, and matching
    /// the authoritative permitted keyset (when provided).
    pub fn finish(
        &mut self,
        authorized: bool,
        current_snapshot: GridSnapshot,
    ) -> Result<ScopedSummaryDto, ExportError> {
        if self.closed {
            return Err(self.closed_error());
        }
        if !authorized {
            self.revoke_and_clear();
            return Err(ExportError::AccessRevoked);
        }
        if current_snapshot != self.snapshot {
            self.expire_and_clear(current_snapshot);
            return Err(ExportError::SnapshotExpired {
                expected: self.snapshot,
                actual: current_snapshot,
            });
        }
        if self.finalized {
            return Err(ExportError::InvalidScope("export already finalized"));
        }
        let exported_count = u32::try_from(self.values.len())
            .map_err(|_| ExportError::Money(MoneyError::Overflow))?;
        if exported_count != self.expected_count {
            return Err(ExportError::IncompleteExport {
                exported_count,
                expected_count: self.expected_count,
            });
        }
        if let Some(allowed) = &self.expected_keys
            && self.seen_keys != *allowed
        {
            let missing_count = allowed.difference(&self.seen_keys).count();
            let unexpected_count = self.seen_keys.difference(allowed).count();
            return Err(ExportError::KeySetMismatch {
                missing_count,
                unexpected_count,
            });
        }
        let summary = ScopedSummaryDto::calculate(
            SummaryScope::AuthorizedExport {
                snapshot: self.snapshot,
                expected_count: self.expected_count,
            },
            self.snapshot,
            self.currency,
            self.values.iter().copied(),
        )
        .map_err(ExportError::SummaryMismatch)?;
        self.finalized = true;
        self.status = ExportStatus::Completed {
            summary: summary.clone(),
        };
        Ok(summary)
    }

    /// Authorized read path for the completed summary. Revocation or snapshot expiration
    /// immediately clears stored totals and keys and denies access.
    pub fn read_completed_summary(
        &mut self,
        authorized: bool,
        current_snapshot: GridSnapshot,
    ) -> Result<&ScopedSummaryDto, ExportError> {
        if self.closed {
            return Err(self.closed_error());
        }
        if !authorized {
            self.revoke_and_clear();
            return Err(ExportError::AccessRevoked);
        }
        if current_snapshot != self.snapshot {
            self.expire_and_clear(current_snapshot);
            return Err(ExportError::SnapshotExpired {
                expected: self.snapshot,
                actual: current_snapshot,
            });
        }
        match &self.status {
            ExportStatus::Completed { summary } => Ok(summary),
            _ => Err(ExportError::IncompleteExport {
                exported_count: u32::try_from(self.values.len())
                    .map_err(|_| ExportError::Money(MoneyError::Overflow))?,
                expected_count: self.expected_count,
            }),
        }
    }

    /// Authorized read path for retained row keys. Revocation or snapshot expiration
    /// immediately clears stored totals and keys and denies access.
    pub fn read_exported_keys(
        &mut self,
        authorized: bool,
        current_snapshot: GridSnapshot,
    ) -> Result<&BTreeSet<PrefixedUlid>, ExportError> {
        if self.closed {
            return Err(self.closed_error());
        }
        if !authorized {
            self.revoke_and_clear();
            return Err(ExportError::AccessRevoked);
        }
        if current_snapshot != self.snapshot {
            self.expire_and_clear(current_snapshot);
            return Err(ExportError::SnapshotExpired {
                expected: self.snapshot,
                actual: current_snapshot,
            });
        }
        Ok(&self.seen_keys)
    }

    /// Start a fresh export session on a newer snapshot after expiration.
    pub fn restart_on_snapshot(
        new_snapshot: GridSnapshot,
        currency: CurrencyCode,
        new_expected_count: u32,
        authorized: bool,
    ) -> Result<Self, ExportError> {
        Self::start(new_snapshot, currency, new_expected_count, authorized)
    }

    /// Start a fresh export session bound to an updated authoritative keyset after revocation or expiry.
    pub fn restart_for_keyset(
        new_keyset: AuthoritativeKeySet,
        currency: CurrencyCode,
        authorized: bool,
    ) -> Result<Self, ExportError> {
        Self::start_for_keyset(new_keyset, currency, authorized)
    }

    /// Current export status.
    pub const fn status(&self) -> &ExportStatus {
        &self.status
    }

    /// Number of currently retained unique rows (`0` after revocation or expiry).
    pub fn exported_count(&self) -> usize {
        self.values.len()
    }

    /// Exported row keys retained by this session (`empty` after revocation or expiry).
    pub fn exported_keys(&self) -> &BTreeSet<PrefixedUlid> {
        &self.seen_keys
    }

    /// Whether the export reached validated completion.
    pub const fn is_completed(&self) -> bool {
        self.finalized && !self.closed
    }
}

#[cfg(test)]
mod tests {
    use super::*;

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

    #[test]
    fn t12a_detects_missing_equal_value_row_disables_index_and_recovers_by_cursor() {
        let snapshot = GridSnapshot {
            query_epoch: 4,
            pinned_watermark: 100,
        };
        let asc = GridSortSpec::asc_nulls_last();
        let make_row = |id: u64, sort_val: &str| GridRow {
            key: GridCursor {
                sort_key: GridSortValue::Present(sort_val.to_owned()).encode_v1(),
                ulid: row_ulid(id),
            },
            cells: BTreeMap::from([("label".to_owned(), GridCell::Text(key_label(id)))]),
        };

        // Authorized snapshot sequence with equal sort value "1" across boundary 80 -> 81, then "2" at 82.
        let r80 = make_row(80, "1");
        let r81 = make_row(81, "1");
        let r82 = make_row(82, "2");
        let r83 = make_row(83, "2");
        let all_rows = [r80.clone(), r81.clone(), r82.clone(), r83.clone()];
        let expected_after_80 = vec![r81.key.clone(), r82.key.clone(), r83.key.clone()];

        // Window 1 ended at 00080. Faulty index returns [00082, 00083], skipping 00081.
        // Keyset ordering validation alone accepts 00080 < 00082 < 00083.
        let faulty_window = OrderedGridWindow::try_new(
            asc,
            GridWindowFields {
                snapshot,
                rows: vec![r82.clone(), r83.clone()],
                cursor: Some(r83.key.clone()),
                pinned_footer_rows: vec![],
            },
            Some(&r80.key),
        )
        .expect("keyset check alone does not see omitted 00081");

        let mut seek = SeekIndex::new_ordered(snapshot, asc);
        seek.record_anchor_ordered(snapshot, asc, 80, r80.key.clone())
            .expect("record anchor");
        assert!(!seek.is_disabled());
        assert_eq!(seek.anchor_count(), 1);

        // Clean window triggers no gap and keeps index enabled.
        let clean_window = OrderedGridWindow::try_new(
            asc,
            GridWindowFields {
                snapshot,
                rows: vec![r81.clone(), r82.clone()],
                cursor: Some(r82.key.clone()),
                pinned_footer_rows: vec![],
            },
            Some(&r80.key),
        )
        .expect("clean window");
        let clean_outcome = seek
            .recover_if_gap(
                2,
                Some(&r80.key),
                &clean_window,
                &expected_after_80,
                |_, _| panic!("must not replay when there is no gap"),
            )
            .expect("clean check");
        assert!(!clean_outcome.gap_detected);
        assert!(clean_outcome.missing_keys.is_empty());
        assert!(!seek.is_disabled());
        assert_eq!(seek.anchor_count(), 1);

        // Real cursor reader over the immutable snapshot used during automatic recovery.
        let mut recovery_calls = 0_usize;
        let outcome = seek
            .recover_if_gap(
                2,
                Some(&r80.key),
                &faulty_window,
                &expected_after_80,
                |after, limit| {
                    recovery_calls += 1;
                    let start = match after {
                        None => 0,
                        Some(prev) => all_rows
                            .iter()
                            .position(|r| {
                                asc.cmp_cursors(prev, &r.key).expect("valid") == Ordering::Less
                            })
                            .unwrap_or(all_rows.len()),
                    };
                    let end = (start + limit).min(all_rows.len());
                    let slice = all_rows[start..end].to_vec();
                    let next_cursor = if end < all_rows.len() {
                        slice
                            .last()
                            .map(|r| format!("{}|{}", r.key.sort_key, r.key.ulid))
                    } else {
                        None
                    };
                    OrderedGridWindow::from_query_page(
                        snapshot,
                        asc,
                        after,
                        QueryPage {
                            data: serde_json::to_value(&slice).expect("json"),
                            next_cursor,
                        },
                        vec![],
                    )
                },
            )
            .expect("gap detected and recovered");

        assert!(outcome.gap_detected);
        assert_eq!(outcome.missing_keys, vec![r81.key.clone()]);
        assert!(outcome.index_disabled);
        assert!(seek.is_disabled());
        assert_eq!(seek.anchor_count(), 0);
        assert_eq!(outcome.duplicate_count, 0);
        assert_eq!(recovery_calls, 2);
        assert_eq!(
            outcome
                .recovered_rows
                .iter()
                .map(|r| &r.key)
                .collect::<Vec<_>>(),
            vec![&r81.key, &r82.key, &r83.key]
        );

        // Mid-window gap (00080 -> 00082 inside one window) is also detected.
        let mid_gap = OrderedGridWindow::try_new(
            asc,
            GridWindowFields {
                snapshot,
                rows: vec![r80.clone(), r82.clone()],
                cursor: Some(r82.key.clone()),
                pinned_footer_rows: vec![],
            },
            None,
        )
        .expect("mid-window keyset valid");
        let mid_missing = detect_window_gaps(
            &[r80.key.clone(), r81.key.clone(), r82.key.clone()],
            &mid_gap.rows,
        );
        assert_eq!(mid_missing, vec![r81.key]);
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

    /// Cursor-backed synthetic source for O17: resolves `after`/`before` strictly by
    /// comparing `GridCursor` values (`sort.cmp_cursors`), never accepting numeric offsets.
    struct CursorBackedSource {
        total_rows: u32,
        sort: GridSortSpec,
        forward_calls: Vec<Option<GridCursor>>,
        backward_calls: Vec<(GridCursor, u32)>,
    }

    impl CursorBackedSource {
        fn new(total_rows: u32, sort: GridSortSpec) -> Self {
            Self {
                total_rows,
                sort,
                forward_calls: Vec::new(),
                backward_calls: Vec::new(),
            }
        }

        fn locate_by_cursor(&self, needle: &GridCursor) -> Result<u32, &'static str> {
            let mut low = 0_u32;
            let mut high = self.total_rows;
            while low < high {
                let mid = low + (high - low) / 2;
                match self.sort.cmp_cursors(&million_key(mid), needle)? {
                    Ordering::Less => low = mid + 1,
                    Ordering::Greater => high = mid,
                    Ordering::Equal => return Ok(mid),
                }
            }
            Err("cursor not found in source")
        }

        fn read(&mut self, req: SeekRead<'_>) -> Result<Vec<GridCursor>, &'static str> {
            match req {
                SeekRead::Forward { after, limit } => self.read_forward(after, limit),
                SeekRead::Backward { before, limit } => self.read_backward(before, limit),
            }
        }

        fn read_forward(
            &mut self,
            after: Option<&GridCursor>,
            limit: u32,
        ) -> Result<Vec<GridCursor>, &'static str> {
            self.forward_calls.push(after.cloned());
            let start = match after {
                None => 0,
                Some(prev) => self
                    .locate_by_cursor(prev)?
                    .checked_add(1)
                    .ok_or("offset overflow")?,
            };
            let end = start.saturating_add(limit).min(self.total_rows);
            Ok((start..end).map(million_key).collect())
        }

        fn read_backward(
            &mut self,
            before: &GridCursor,
            limit: u32,
        ) -> Result<Vec<GridCursor>, &'static str> {
            self.backward_calls.push((before.clone(), limit));
            let pos = self.locate_by_cursor(before)?;
            let mut out = Vec::with_capacity(limit.min(pos) as usize);
            let mut idx = pos;
            for _ in 0..limit {
                if idx == 0 {
                    break;
                }
                idx -= 1;
                out.push(million_key(idx));
            }
            Ok(out)
        }
    }

    fn sequential_cursor_baseline(
        source: &mut CursorBackedSource,
        target_offset: u32,
        budget: u32,
    ) -> SeekExecutionResult {
        let mut after: Option<GridCursor> = None;
        let mut rows_read = 0_u32;
        let mut requests = 0_u32;
        let mut progress = Vec::new();
        loop {
            let remaining = (target_offset + 1).saturating_sub(rows_read);
            let limit = remaining.min(budget);
            let chunk = source
                .read_forward(after.as_ref(), limit)
                .expect("baseline read");
            let len = chunk.len() as u32;
            requests += 1;
            rows_read += len;
            let last = chunk.last().cloned().expect("non-empty chunk");
            let reached = rows_read > target_offset;
            progress.push(ScanProgress {
                scanned_rows: rows_read,
                target_offset,
                reached,
            });
            if reached {
                return SeekExecutionResult {
                    cursor: last,
                    rows_read,
                    requests,
                    progress,
                };
            }
            after = Some(last);
        }
    }

    fn make_ordered_single_row_window(
        snapshot: GridSnapshot,
        sort: GridSortSpec,
        key: GridCursor,
    ) -> OrderedGridWindow {
        OrderedGridWindow::try_new(
            sort,
            GridWindowFields {
                snapshot,
                rows: vec![GridRow {
                    key: key.clone(),
                    cells: BTreeMap::new(),
                }],
                cursor: Some(key),
                pinned_footer_rows: vec![],
            },
            None,
        )
        .expect("single row window")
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

        // Independent sequential cursor baseline to 701 (0-based 700) and 1_000_000 (0-based 999_999).
        let mut base_src = CursorBackedSource::new(TOTAL, sort);
        let base_701 = sequential_cursor_baseline(&mut base_src, 700, BUDGET);
        assert_eq!(base_701.cursor.ulid, row_ulid(701));
        assert_eq!(million_label(700), "0000701");

        let mut base_last_src = CursorBackedSource::new(TOTAL, sort);
        let base_last = sequential_cursor_baseline(&mut base_last_src, TOTAL - 1, BUDGET);
        assert_eq!(base_last.cursor.ulid, row_ulid(u64::from(TOTAL)));
        assert_eq!(million_label(TOTAL - 1), "1000000");

        // 1) Anchor created strictly via record_ordered() at offset 978 (row index 977, label "0000978"):
        // exclusive backward read must fetch 277 rows (< 0000978) to land on 0000701, NOT 0000700.
        let mut seek_978 = SeekIndex::new_ordered(snapshot, sort);
        let win_978 = make_ordered_single_row_window(snapshot, sort, million_key(977));
        seek_978
            .record_ordered(977, &win_978)
            .expect("record 978 via record_ordered");
        assert_eq!(
            seek_978
                .plan_seek(snapshot, sort, 700, BUDGET)
                .expect("plan"),
            SeekPlan::Backward {
                upper_offset: 978,
                before: million_key(977),
                steps: 277,
            }
        );
        let mut src_978 = CursorBackedSource::new(TOTAL, sort);
        let res_978 = seek_978
            .execute_seek(snapshot, sort, 700, BUDGET, |r| src_978.read(r))
            .expect("exec backward from 978");
        assert_eq!(res_978.cursor, base_701.cursor);
        assert_eq!(src_978.backward_calls, vec![(million_key(977), 277)]);
        assert_eq!(res_978.rows_read, 277);
        assert_eq!(res_978.requests, 1);

        // Exact hit on upper anchor row (target index 977 == row 0000978) needs 0 reads.
        let exact_hit = seek_978
            .execute_seek(snapshot, sort, 977, BUDGET, |r| src_978.read(r))
            .expect("exact hit");
        assert_eq!(exact_hit.cursor, million_key(977));
        assert_eq!(exact_hit.rows_read, 0);
        assert_eq!(exact_hit.requests, 0);

        // Neighboring positions around 701 (699 -> 0000700, 701 -> 0000702).
        let n_before = seek_978
            .execute_seek(snapshot, sort, 699, BUDGET, |r| src_978.read(r))
            .expect("pos 700");
        assert_eq!(n_before.cursor, million_key(699));
        let n_after = seek_978
            .execute_seek(snapshot, sort, 701, BUDGET, |r| src_978.read(r))
            .expect("pos 702");
        assert_eq!(n_after.cursor, million_key(701));

        // 2) O17 scenario: anchors at position 1 (row 0 -> offset 1) and 979 (row 978 -> offset 979)
        // created strictly via record_ordered().
        let mut seek_979 = SeekIndex::new_ordered(snapshot, sort);
        seek_979
            .record_ordered(
                0,
                &make_ordered_single_row_window(snapshot, sort, million_key(0)),
            )
            .expect("record row 1");
        seek_979
            .record_ordered(
                978,
                &make_ordered_single_row_window(snapshot, sort, million_key(978)),
            )
            .expect("record row 979");
        assert_eq!(
            seek_979
                .plan_seek(snapshot, sort, 700, BUDGET)
                .expect("plan"),
            SeekPlan::Backward {
                upper_offset: 979,
                before: million_key(978),
                steps: 278,
            }
        );
        let mut src_979 = CursorBackedSource::new(TOTAL, sort);
        let res_979 = seek_979
            .execute_seek(snapshot, sort, 700, BUDGET, |r| src_979.read(r))
            .expect("exec backward from 979");
        assert_eq!(res_979.cursor, base_701.cursor);
        assert_eq!(src_979.backward_calls, vec![(million_key(978), 278)]);

        // Backward budget boundary: anchor at offset 1500 (row 1499).
        let mut budget_seek = SeekIndex::new_ordered(snapshot, sort);
        budget_seek
            .record_ordered(
                1499,
                &make_ordered_single_row_window(snapshot, sort, million_key(1499)),
            )
            .expect("record 1500");
        assert_eq!(
            budget_seek
                .plan_seek(snapshot, sort, 987, BUDGET)
                .expect("at budget"),
            SeekPlan::Backward {
                upper_offset: 1500,
                before: million_key(1499),
                steps: 512,
            }
        );
        assert_eq!(
            budget_seek
                .plan_seek(snapshot, sort, 986, BUDGET)
                .expect("over budget"),
            SeekPlan::IntermediateHop {
                start_offset: 0,
                after: None,
                hop_rows: BUDGET,
            }
        );

        // 3) Without upper anchor: IntermediateHop(512) -> records anchor 512 -> Forward(188) -> 0000701.
        let mut hop_seek = SeekIndex::new_ordered(snapshot, sort);
        let mut hop_src = CursorBackedSource::new(TOTAL, sort);
        let hop_res = hop_seek
            .execute_seek(snapshot, sort, 700, BUDGET, |r| hop_src.read(r))
            .expect("exec hop seek");
        assert_eq!(hop_res.cursor, base_701.cursor);
        assert_eq!(hop_res.requests, 2);
        assert_eq!(hop_res.rows_read, 701);
        assert_eq!(hop_src.forward_calls, vec![None, Some(million_key(511))]);
        assert_eq!(
            hop_seek.at_or_before_ordered(snapshot, sort, 512),
            Some((512, &million_key(511)))
        );

        // Tail seek to 1_000_000 using anchor at TOTAL - 10 (row TOTAL - 11).
        hop_seek
            .record_ordered(
                TOTAL - 11,
                &make_ordered_single_row_window(snapshot, sort, million_key(TOTAL - 11)),
            )
            .expect("record tail");
        let mut tail_src = CursorBackedSource::new(TOTAL, sort);
        let tail_res = hop_seek
            .execute_seek(snapshot, sort, TOTAL - 1, BUDGET, |r| tail_src.read(r))
            .expect("exec tail seek");
        assert_eq!(tail_res.cursor, base_last.cursor);
        assert_eq!(tail_res.rows_read, 10);
        assert_eq!(tail_res.requests, 1);

        // 4) Disabled index falls back via execute_seek without repeating the first chunk.
        hop_seek.disable();
        assert!(hop_seek.is_disabled());
        assert_eq!(hop_seek.anchor_count(), 0);
        let mut fallback_src = CursorBackedSource::new(TOTAL, sort);
        let fallback_res = hop_seek
            .execute_seek(snapshot, sort, 700, BUDGET, |r| fallback_src.read(r))
            .expect("exec disabled fallback");
        assert_eq!(fallback_res.cursor, base_701.cursor);
        assert_eq!(fallback_res.requests, 2);
        assert_eq!(fallback_res.rows_read, 701);
        assert_eq!(
            fallback_src.forward_calls,
            vec![None, Some(million_key(511))]
        );
        assert!(fallback_src.backward_calls.is_empty());
        assert_eq!(
            fallback_res.progress,
            vec![
                ScanProgress {
                    scanned_rows: 512,
                    target_offset: 700,
                    reached: false,
                },
                ScanProgress {
                    scanned_rows: 701,
                    target_offset: 700,
                    reached: true,
                },
            ]
        );

        // 5) Separate index build / invalidation / memory measurements per specs/window.md.
        let mut bench_seek = SeekIndex::new_ordered(snapshot, sort);
        let build_start = std::time::Instant::now();
        for i in 1_u32..=100 {
            let offset = i * BUDGET;
            bench_seek
                .record_anchor_ordered(snapshot, sort, offset, million_key(offset - 1))
                .expect("bench anchor");
        }
        let build_ns = build_start.elapsed().as_nanos();
        let mem_100 = bench_seek.approximate_memory_bytes();
        let snap_next = GridSnapshot {
            query_epoch: 11,
            pinned_watermark: 778,
        };
        let inv_start = std::time::Instant::now();
        let evicted = bench_seek.invalidate(snap_next, sort);
        let inv_ns = inv_start.elapsed().as_nanos();
        let mem_after_inv = bench_seek.approximate_memory_bytes();
        assert_eq!(evicted, 100);
        assert_eq!(mem_after_inv, 0);
        assert!(mem_100 > 0);
        println!(
            "O17_METRICS {{\"total_rows\":{TOTAL},\"budget\":{BUDGET},\"baseline_701_requests\":{},\"baseline_701_rows\":{},\"baseline_last_requests\":{},\"baseline_last_rows\":{},\"backward_978_requests\":{},\"backward_978_rows\":{},\"backward_979_requests\":{},\"backward_979_rows\":{},\"hop_701_requests\":{},\"hop_701_rows\":{},\"fallback_701_requests\":{},\"fallback_701_rows\":{},\"build_100_anchors_ns\":{build_ns},\"invalidate_100_anchors_ns\":{inv_ns},\"evicted_anchors\":{evicted},\"memory_100_anchors_bytes\":{mem_100},\"memory_after_invalidate_bytes\":{mem_after_inv}}}",
            base_701.requests,
            base_701.rows_read,
            base_last.requests,
            base_last.rows_read,
            res_978.requests,
            res_978.rows_read,
            res_979.requests,
            res_979.rows_read,
            hop_res.requests,
            hop_res.rows_read,
            fallback_res.requests,
            fallback_res.rows_read,
        );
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

        // Reject stale snapshot, sort direction change, bad encoding version, offset 0, and invalid budgets.
        assert_eq!(
            seek.record_anchor_ordered(snap1, asc, 0, million_key(0)),
            Err("anchor offset must be >= 1")
        );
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

    #[test]
    fn t14_o19_selection_page_export_and_mid_export_revocation() {
        let rub = CurrencyCode::RUB;
        let one_rub = WireMoney::new(100, rub);
        let snap1 = GridSnapshot {
            query_epoch: 1,
            pinned_watermark: 1000,
        };
        let snap2 = GridSnapshot {
            query_epoch: 2,
            pinned_watermark: 1001,
        };

        // O19: from O16's 10,000 rows (1 RUB each), row 00001 is hidden by permissions.
        let authorized_rows: Vec<(PrefixedUlid, WireMoney)> =
            (2_u64..=10_000).map(|id| (row_ulid(id), one_rub)).collect();
        assert_eq!(authorized_rows.len(), 9_999);
        let hidden_key = row_ulid(1);
        let keyset_snap1 =
            AuthoritativeKeySet::new(snap1, authorized_rows.iter().map(|(k, _)| k.clone()));

        // Selected pair 00080 and 00081 verified by actual row keys -> 2 RUB.
        let (selected_summary, selected_keys) = ScopedSummaryDto::calculate_keyed(
            SummaryScope::SelectedKeys { expected_count: 2 },
            snap1,
            rub,
            [(row_ulid(80), one_rub), (row_ulid(81), one_rub)],
            &keyset_snap1,
        )
        .expect("pair summary");
        assert_eq!(selected_keys, BTreeSet::from([row_ulid(80), row_ulid(81)]));
        assert_eq!(selected_summary.summary.count, 2);
        assert_eq!(selected_summary.summary.sum, WireMoney::new(200, rub));
        assert_eq!(selected_summary.summary.average, Some(one_rub));
        assert_eq!(selected_summary.summary.min, Some(one_rub));
        assert_eq!(selected_summary.summary.max, Some(one_rub));
        assert_eq!(selected_summary.rounding, RoundingMode::HalfUp);
        assert!(selected_summary.has_data);

        // Unauthorized row inside selected pair must fail.
        assert_eq!(
            ScopedSummaryDto::calculate_keyed(
                SummaryScope::SelectedKeys { expected_count: 2 },
                snap1,
                rub,
                [(hidden_key.clone(), one_rub), (row_ulid(81), one_rub)],
                &keyset_snap1,
            ),
            Err("summary unauthorized row key")
        );

        // First full authorized page of 80 rows (00002..=00081) -> 80 RUB.
        let (page_summary, page_keys) = ScopedSummaryDto::calculate_keyed(
            SummaryScope::CurrentPage { expected_count: 80 },
            snap1,
            rub,
            authorized_rows[..80].iter().cloned(),
            &keyset_snap1,
        )
        .expect("page summary");
        assert_eq!(page_keys.len(), 80);
        assert!(!page_keys.contains(&hidden_key));
        assert_eq!(page_keys.first(), Some(&row_ulid(2)));
        assert_eq!(page_keys.last(), Some(&row_ulid(81)));
        assert_eq!(page_summary.summary.count, 80);
        assert_eq!(page_summary.summary.sum, WireMoney::new(8_000, rub));

        // Full authorized export of 9,999 rows in chunks of 80 -> 9,999 RUB, excluding 00001.
        let mut export = AuthorizedExportSession::start_for_keyset(keyset_snap1.clone(), rub, true)
            .expect("start export");
        for chunk in authorized_rows.chunks(80) {
            export
                .push_chunk(snap1, true, chunk.iter().cloned())
                .expect("push chunk");
        }
        assert!(!export.exported_keys().contains(&hidden_key));
        let export_summary = export.finish(true, snap1).expect("finish export");
        assert!(export.is_completed());
        assert_eq!(export_summary.summary.count, 9_999);
        assert_eq!(export_summary.summary.sum, WireMoney::new(999_900, rub));
        assert_eq!(
            export
                .read_completed_summary(true, snap1)
                .expect("authorized read")
                .summary
                .sum,
            WireMoney::new(999_900, rub)
        );

        // T14-01: swapping allowed 00002 with hidden 00001 at identical count, currency, sum, and
        // snapshot MUST be rejected!
        let mut tampered_rows = authorized_rows.clone();
        tampered_rows[0] = (hidden_key.clone(), one_rub);
        assert_eq!(tampered_rows.len(), 9_999);
        let mut tampered_export =
            AuthorizedExportSession::start_for_keyset(keyset_snap1.clone(), rub, true)
                .expect("start tampered");
        assert_eq!(
            tampered_export.push_chunk(snap1, true, tampered_rows[..80].iter().cloned()),
            Err(ExportError::UnauthorizedKey {
                key: hidden_key.clone()
            })
        );
        assert_eq!(tampered_export.exported_count(), 0);
        assert!(tampered_export.exported_keys().is_empty());

        // T14-01: missing key (9,998 rows) must not finalize.
        let mut missing_key_export =
            AuthorizedExportSession::start_for_keyset(keyset_snap1.clone(), rub, true)
                .expect("start missing");
        for chunk in authorized_rows[1..].chunks(80) {
            missing_key_export
                .push_chunk(snap1, true, chunk.iter().cloned())
                .expect("push chunk");
        }
        assert_eq!(
            missing_key_export.finish(true, snap1),
            Err(ExportError::IncompleteExport {
                exported_count: 9_998,
                expected_count: 9_999,
            })
        );

        // T14-01: FilteredSelection exclusions remove excluded key from authoritative export keyset.
        let excl_selection = FilteredSelection::new(snap1, [row_ulid(50)]);
        let excl_keyset = keyset_snap1
            .with_exclusions(&excl_selection)
            .expect("apply exclusions");
        assert_eq!(excl_keyset.len(), 9_998);
        let mut excl_export = AuthorizedExportSession::start_for_keyset(excl_keyset, rub, true)
            .expect("start excl export");
        assert_eq!(
            excl_export.push_chunk(snap1, true, [(row_ulid(50), one_rub)]),
            Err(ExportError::UnauthorizedKey { key: row_ulid(50) })
        );

        // Access denied before start leaks nothing.
        assert_eq!(
            AuthorizedExportSession::start_for_keyset(keyset_snap1.clone(), rub, false).err(),
            Some(ExportError::AccessRevoked)
        );

        // Revocation mid-export (in-progress) clears partial rows and blocks continuation.
        let mut revoked_export =
            AuthorizedExportSession::start_for_keyset(keyset_snap1.clone(), rub, true)
                .expect("start second export");
        revoked_export
            .push_chunk(snap1, true, authorized_rows[..80].iter().cloned())
            .expect("first chunk");
        assert_eq!(revoked_export.exported_count(), 80);
        assert_eq!(
            revoked_export.push_chunk(snap1, false, authorized_rows[80..160].iter().cloned()),
            Err(ExportError::AccessRevoked)
        );
        assert!(!revoked_export.is_completed());
        assert_eq!(revoked_export.exported_count(), 0);
        assert!(revoked_export.exported_keys().is_empty());
        assert_eq!(
            revoked_export.status(),
            &ExportStatus::ClosedRevoked {
                revoked_at_chunk: 1,
                previous_summary_cleared: false,
            }
        );
        assert_eq!(
            revoked_export.finish(true, snap1),
            Err(ExportError::AccessRevoked)
        );

        // T14-03: Revocation AFTER completion clears old summary and keys through actual read path.
        assert_eq!(
            export.read_completed_summary(false, snap1),
            Err(ExportError::AccessRevoked)
        );
        assert!(!export.is_completed());
        assert_eq!(export.exported_count(), 0);
        assert!(export.exported_keys().is_empty());
        assert!(matches!(
            export.status(),
            ExportStatus::ClosedRevoked {
                previous_summary_cleared: true,
                ..
            }
        ));
        assert_eq!(
            export.read_completed_summary(true, snap1),
            Err(ExportError::AccessRevoked)
        );
        assert_eq!(
            export.read_exported_keys(true, snap1),
            Err(ExportError::AccessRevoked)
        );

        // Also check finish(false, snap1) on a separate completed session revokes before finalized guard.
        let mut completed_then_revoked =
            AuthorizedExportSession::start_for_keyset(keyset_snap1, rub, true)
                .expect("start completed_then_revoked");
        for chunk in authorized_rows.chunks(80) {
            completed_then_revoked
                .push_chunk(snap1, true, chunk.iter().cloned())
                .expect("push");
        }
        completed_then_revoked.finish(true, snap1).expect("finish");
        assert_eq!(
            completed_then_revoked.finish(false, snap1),
            Err(ExportError::AccessRevoked)
        );
        assert!(matches!(
            completed_then_revoked.status(),
            ExportStatus::ClosedRevoked {
                previous_summary_cleared: true,
                ..
            }
        ));
        assert!(completed_then_revoked.exported_keys().is_empty());

        // T14-03: Rebuild after revocation with changed permitted set (00002 also hidden -> 9,998 rows).
        let reduced_rows: Vec<(PrefixedUlid, WireMoney)> =
            (3_u64..=10_000).map(|id| (row_ulid(id), one_rub)).collect();
        let reduced_keyset =
            AuthoritativeKeySet::new(snap1, reduced_rows.iter().map(|(k, _)| k.clone()));
        let mut rebuilt_after_revoke =
            AuthorizedExportSession::restart_for_keyset(reduced_keyset, rub, true)
                .expect("rebuild after revoke");
        for chunk in reduced_rows.chunks(80) {
            rebuilt_after_revoke
                .push_chunk(snap1, true, chunk.iter().cloned())
                .expect("rebuilt chunk");
        }
        let rebuilt_summary = rebuilt_after_revoke
            .finish(true, snap1)
            .expect("finish rebuilt after revoke");
        assert_eq!(rebuilt_summary.summary.count, 9_998);
        assert_eq!(rebuilt_summary.summary.sum, WireMoney::new(999_800, rub));
        assert!(!rebuilt_after_revoke.exported_keys().contains(&row_ulid(2)));
        assert_eq!(
            rebuilt_after_revoke.exported_keys().first(),
            Some(&row_ulid(3))
        );
        assert_eq!(
            rebuilt_after_revoke.exported_keys().last(),
            Some(&row_ulid(10_000))
        );

        // Separately verify snapshot expiry mid-export requires full rebuild on snap2.
        let mut expired =
            AuthorizedExportSession::start(snap1, rub, 2, true).expect("start expiring export");
        expired
            .push_chunk(snap1, true, authorized_rows[..1].iter().cloned())
            .expect("chunk 1");
        assert_eq!(
            expired.push_chunk(snap2, true, authorized_rows[1..2].iter().cloned()),
            Err(ExportError::SnapshotExpired {
                expected: snap1,
                actual: snap2,
            })
        );
        assert_eq!(expired.exported_count(), 0);
        assert_eq!(
            expired.status(),
            &ExportStatus::RestartRequired {
                old_snapshot: snap1,
                new_snapshot: snap2,
            }
        );
        // Completed session reading under expired snapshot must also return SnapshotExpired, not stale Completed.
        assert_eq!(
            rebuilt_after_revoke.read_completed_summary(true, snap2),
            Err(ExportError::SnapshotExpired {
                expected: snap1,
                actual: snap2,
            })
        );
        assert_eq!(
            rebuilt_after_revoke.read_exported_keys(true, snap2),
            Err(ExportError::SnapshotExpired {
                expected: snap1,
                actual: snap2,
            })
        );
        let mut rebuilt =
            AuthorizedExportSession::restart_on_snapshot(snap2, rub, 2, true).expect("restart");
        rebuilt
            .push_chunk(snap2, true, authorized_rows[..2].iter().cloned())
            .expect("rebuilt chunk");
        let rebuilt_exp_summary = rebuilt.finish(true, snap2).expect("finish rebuilt");
        assert_eq!(rebuilt_exp_summary.summary.sum, WireMoney::new(200, rub));
    }

    #[test]
    fn t14_empty_vs_zero_wide_report_multi_currency_exclusions_and_negatives() {
        let rub = CurrencyCode::RUB;
        let eur = CurrencyCode::EUR;
        let snap1 = GridSnapshot {
            query_epoch: 5,
            pinned_watermark: 200,
        };
        let snap2 = GridSnapshot {
            query_epoch: 6,
            pinned_watermark: 201,
        };

        // Empty selection vs real zero amount.
        let empty = ScopedSummaryDto::calculate(
            SummaryScope::SelectedKeys { expected_count: 0 },
            snap1,
            rub,
            [],
        )
        .expect("empty summary");
        assert!(!empty.has_data);
        assert_eq!(empty.summary.count, 0);
        assert_eq!(empty.summary.sum, WireMoney::new(0, rub));
        assert_eq!(empty.summary.average, None);
        assert_eq!(empty.summary.min, None);
        assert_eq!(empty.summary.max, None);

        let real_zero = ScopedSummaryDto::calculate(
            SummaryScope::SelectedKeys { expected_count: 1 },
            snap1,
            rub,
            [WireMoney::new(0, rub)],
        )
        .expect("real zero summary");
        assert!(real_zero.has_data);
        assert_eq!(real_zero.summary.average, Some(WireMoney::new(0, rub)));
        assert_eq!(real_zero.summary.min, Some(WireMoney::new(0, rub)));
        assert_eq!(real_zero.summary.max, Some(WireMoney::new(0, rub)));

        // Wide report sum exceeding per-operation Money ceiling (2 * 600_000_000_000_000).
        let big = WireMoney::new(600_000_000_000_000, rub);
        let wide = ScopedSummaryDto::calculate(
            SummaryScope::FilteredSnapshot {
                snapshot: snap1,
                expected_count: 2,
                excluded_keys: vec![row_ulid(99)],
            },
            snap1,
            rub,
            [big, big],
        )
        .expect("wide report total");
        assert_eq!(wide.summary.sum.minor, 1_200_000_000_000_000);

        // Overflow beyond i64::MAX is explicitly rejected.
        assert_eq!(
            ScopedSummaryDto::calculate(
                SummaryScope::SelectedKeys { expected_count: 2 },
                snap1,
                rub,
                [WireMoney::new(i64::MAX, rub), WireMoney::new(1, rub)],
            ),
            Err("summary overflow")
        );

        // Per-currency separation and mixed-currency rejection.
        let by_ccy = ScopedSummaryDto::calculate_by_currency(
            snap1,
            [WireMoney::new(100, rub), WireMoney::new(250, eur)],
        )
        .expect("by currency");
        assert_eq!(by_ccy[&rub].summary.sum, WireMoney::new(100, rub));
        assert_eq!(by_ccy[&eur].summary.sum, WireMoney::new(250, eur));
        assert_eq!(
            ScopedSummaryDto::calculate(
                SummaryScope::SelectedKeys { expected_count: 2 },
                snap1,
                rub,
                [WireMoney::new(100, rub), WireMoney::new(250, eur)],
            ),
            Err("summary currency mismatch")
        );

        // "All matching filter" pinned to snapshot with exclusions.
        let excluded = row_ulid(42);
        let selection = FilteredSelection::new(snap1, [excluded.clone()]);
        assert!(!selection.includes(&excluded));
        assert!(selection.includes(&row_ulid(43)));
        assert!(!selection.requires_reconfirmation(snap1));
        assert!(selection.requires_reconfirmation(snap2));

        // Negative checks: count mismatch, duplicate key, incomplete finish, legacy parity.
        assert_eq!(
            ScopedSummaryDto::calculate(
                SummaryScope::SelectedKeys { expected_count: 3 },
                snap1,
                rub,
                [WireMoney::new(100, rub), WireMoney::new(100, rub)],
            ),
            Err("summary count mismatch")
        );
        let legacy = SelectionSummaryDto::calculate(
            rub,
            [WireMoney::new(100, rub), WireMoney::new(200, rub)],
        )
        .expect("legacy");
        let scoped = ScopedSummaryDto::calculate(
            SummaryScope::SelectedKeys { expected_count: 2 },
            snap1,
            rub,
            [WireMoney::new(100, rub), WireMoney::new(200, rub)],
        )
        .expect("scoped");
        assert_eq!(scoped.summary, legacy);

        let mut dup_export =
            AuthorizedExportSession::start(snap1, rub, 2, true).expect("dup export");
        dup_export
            .push_chunk(snap1, true, [(row_ulid(10), WireMoney::new(100, rub))])
            .expect("first row");
        assert_eq!(
            dup_export.finish(true, snap1),
            Err(ExportError::IncompleteExport {
                exported_count: 1,
                expected_count: 2,
            })
        );
        assert!(!dup_export.is_completed());
        // T14-02: exact reviewer scenario — [B, A] fails on duplicate A and MUST NOT retain B.
        assert_eq!(
            dup_export.push_chunk(
                snap1,
                true,
                [
                    (row_ulid(11), WireMoney::new(100, rub)),
                    (row_ulid(10), WireMoney::new(100, rub)),
                ],
            ),
            Err(ExportError::InvalidScope("duplicate row key in export"))
        );
        assert_eq!(dup_export.exported_count(), 1);
        assert_eq!(dup_export.exported_keys(), &BTreeSet::from([row_ulid(10)]));
        assert_eq!(
            dup_export.finish(true, snap1),
            Err(ExportError::IncompleteExport {
                exported_count: 1,
                expected_count: 2,
            })
        );
        // Currency error mid-chunk MUST NOT retain preceding valid row.
        assert_eq!(
            dup_export.push_chunk(
                snap1,
                true,
                [
                    (row_ulid(11), WireMoney::new(100, rub)),
                    (row_ulid(12), WireMoney::new(100, eur)),
                ],
            ),
            Err(ExportError::Money(MoneyError::CurrencyMismatch {
                left: eur,
                right: rub,
            }))
        );
        assert_eq!(dup_export.exported_count(), 1);
        assert_eq!(dup_export.exported_keys(), &BTreeSet::from([row_ulid(10)]));
        // Count overflow mid-chunk MUST NOT retain preceding valid row.
        assert_eq!(
            dup_export.push_chunk(
                snap1,
                true,
                [
                    (row_ulid(11), WireMoney::new(100, rub)),
                    (row_ulid(12), WireMoney::new(100, rub)),
                ],
            ),
            Err(ExportError::InvalidScope("export exceeds expected count"))
        );
        assert_eq!(dup_export.exported_count(), 1);
        assert_eq!(dup_export.exported_keys(), &BTreeSet::from([row_ulid(10)]));
        // Clean retry with [B] now succeeds and completes accurately.
        dup_export
            .push_chunk(snap1, true, [(row_ulid(11), WireMoney::new(100, rub))])
            .expect("retry valid row");
        let done = dup_export.finish(true, snap1).expect("finish after retry");
        assert_eq!(done.summary.count, 2);
        assert_eq!(done.summary.sum, WireMoney::new(200, rub));
        assert_eq!(
            dup_export.exported_keys(),
            &BTreeSet::from([row_ulid(10), row_ulid(11)])
        );
    }
}
