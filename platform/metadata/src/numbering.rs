//! Runtime document/catalog number-series formatter, parser, and deterministic sequence tracker.

use std::collections::{BTreeMap, BTreeSet};

use erp_sdk_core::{BusinessDate, ProblemDetails};

use crate::schema::{NumberCollisionPolicy, NumberResetScope, NumberingSeriesSpec};

/// Returns the deterministic period bucket key governing sequence reset cadence.
#[must_use]
pub fn period_bucket_key(spec: &NumberingSeriesSpec, date: BusinessDate) -> String {
    match spec.reset_scope {
        NumberResetScope::Never => "all".to_owned(),
        NumberResetScope::Yearly => format!("{:04}", date.inner().year()),
        NumberResetScope::Monthly => format!("{:04}-{:02}", date.inner().year(), date.inner().month()),
    }
}

/// Formats a strictly positive sequence number according to `spec` and `date`.
pub fn format_series_number(
    spec: &NumberingSeriesSpec,
    date: BusinessDate,
    seq: u64,
) -> Result<String, ProblemDetails> {
    if seq == 0 {
        return Err(ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            "series sequence number must be >= 1",
        )
        .with_status(422));
    }
    let width = usize::from(spec.min_width);
    let formatted = match spec.reset_scope {
        NumberResetScope::Never => format!("{}{seq:0width$}", spec.prefix),
        NumberResetScope::Yearly => format!("{}{:04}-{seq:0width$}", spec.prefix, date.inner().year()),
        NumberResetScope::Monthly => {
            format!(
                "{}{:04}-{:02}-{seq:0width$}",
                spec.prefix,
                date.inner().year(),
                date.inner().month()
            )
        }
    };
    Ok(formatted)
}

/// Parses a formatted series number back into its strictly positive numeric sequence value.
pub fn parse_series_sequence(
    spec: &NumberingSeriesSpec,
    date: BusinessDate,
    formatted: &str,
) -> Result<u64, ProblemDetails> {
    let expected_head = match spec.reset_scope {
        NumberResetScope::Never => spec.prefix.clone(),
        NumberResetScope::Yearly => format!("{}{:04}-", spec.prefix, date.inner().year()),
        NumberResetScope::Monthly => {
            format!("{}{:04}-{:02}-", spec.prefix, date.inner().year(), date.inner().month())
        }
    };
    let digits = formatted.strip_prefix(&expected_head).ok_or_else(|| {
        ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            format!("number `{formatted}` does not match series prefix `{expected_head}`"),
        )
        .with_status(422)
    })?;
    if digits.is_empty() || !digits.bytes().all(|b| b.is_ascii_digit()) {
        return Err(ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            format!("number `{formatted}` has invalid numeric suffix"),
        )
        .with_status(422));
    }
    let seq = digits.parse::<u64>().map_err(|e| {
        ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            format!("invalid sequence integer: {e}"),
        )
        .with_status(422)
    })?;
    if seq == 0 {
        return Err(ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            "series sequence number must be >= 1",
        )
        .with_status(422));
    }
    Ok(seq)
}

/// Pure deterministic in-memory tracker allocating per-org/per-entity/per-period series numbers.
#[derive(Debug, Default, Clone)]
pub struct NumberSequenceTracker {
    next_seq: BTreeMap<(String, String, String), u64>,
    used_numbers: BTreeMap<(String, String, String), BTreeSet<String>>,
}

impl NumberSequenceTracker {
    /// Creates an empty sequence tracker.
    #[must_use]
    pub fn new() -> Self {
        Self::default()
    }

    fn bucket_key(
        org_id: &str,
        entity_key: &str,
        spec: &NumberingSeriesSpec,
        date: BusinessDate,
    ) -> (String, String, String) {
        let scope_org = if spec.per_org_scope { org_id } else { "*" };
        (
            scope_org.to_owned(),
            entity_key.to_owned(),
            period_bucket_key(spec, date),
        )
    }

    /// Allocates and formats the next available sequence number, honoring `collision_policy`.
    pub fn allocate_next(
        &mut self,
        org_id: &str,
        entity_key: &str,
        spec: &NumberingSeriesSpec,
        date: BusinessDate,
    ) -> Result<String, ProblemDetails> {
        let key = Self::bucket_key(org_id, entity_key, spec, date);
        let mut seq = self.next_seq.get(&key).copied().unwrap_or(1);
        let used = self.used_numbers.entry(key.clone()).or_default();
        loop {
            let candidate = format_series_number(spec, date, seq)?;
            if !used.contains(&candidate) {
                used.insert(candidate.clone());
                let next = seq.checked_add(1).ok_or_else(|| {
                    ProblemDetails::from_code(
                        "axioma.validation.invalid_payload",
                        "number series sequence overflow",
                    )
                    .with_status(422)
                })?;
                self.next_seq.insert(key, next);
                return Ok(candidate);
            }
            match spec.collision_policy {
                NumberCollisionPolicy::Reject => {
                    return Err(ProblemDetails::from_code(
                        "axioma.conflict.duplicate_number",
                        format!("document number `{candidate}` already allocated"),
                    )
                    .with_status(409));
                }
                NumberCollisionPolicy::RetryNext => {
                    seq = seq.checked_add(1).ok_or_else(|| {
                        ProblemDetails::from_code(
                            "axioma.validation.invalid_payload",
                            "number series sequence overflow",
                        )
                        .with_status(422)
                    })?;
                }
            }
        }
    }

    /// Reserves an explicitly supplied series number, returning `409` on collision.
    pub fn reserve_explicit(
        &mut self,
        org_id: &str,
        entity_key: &str,
        spec: &NumberingSeriesSpec,
        date: BusinessDate,
        formatted: &str,
    ) -> Result<u64, ProblemDetails> {
        let seq = parse_series_sequence(spec, date, formatted)?;
        let key = Self::bucket_key(org_id, entity_key, spec, date);
        let used = self.used_numbers.entry(key.clone()).or_default();
        if !used.insert(formatted.to_owned()) {
            return Err(ProblemDetails::from_code(
                "axioma.conflict.duplicate_number",
                format!("document number `{formatted}` is already in use"),
            )
            .with_status(409));
        }
        let next = self.next_seq.get(&key).copied().unwrap_or(1);
        if seq >= next {
            let bumped = seq.checked_add(1).ok_or_else(|| {
                ProblemDetails::from_code(
                    "axioma.validation.invalid_payload",
                    "number series sequence overflow",
                )
                .with_status(422)
            })?;
            self.next_seq.insert(key, bumped);
        }
        Ok(seq)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn spec(reset_scope: NumberResetScope, collision_policy: NumberCollisionPolicy) -> NumberingSeriesSpec {
        NumberingSeriesSpec {
            prefix: "DOC-".to_owned(),
            gapless: true,
            reset_scope,
            min_width: 5,
            per_org_scope: true,
            collision_policy,
        }
    }

    #[test]
    fn formats_parses_and_resets_across_scopes() -> Result<(), Box<dyn std::error::Error>> {
        let d_jan = BusinessDate::new(2026, 1, 10)?;
        let d_feb = BusinessDate::new(2026, 2, 1)?;
        let d_next_year = BusinessDate::new(2027, 1, 1)?;

        let never = spec(NumberResetScope::Never, NumberCollisionPolicy::RetryNext);
        assert_eq!(period_bucket_key(&never, d_jan), "all");
        let n1 = format_series_number(&never, d_jan, 7)?;
        assert_eq!(n1, "DOC-00007");
        assert_eq!(parse_series_sequence(&never, d_jan, &n1)?, 7);

        let yearly = spec(NumberResetScope::Yearly, NumberCollisionPolicy::RetryNext);
        assert_eq!(period_bucket_key(&yearly, d_jan), "2026");
        let y1 = format_series_number(&yearly, d_jan, 42)?;
        assert_eq!(y1, "DOC-2026-00042");
        assert_eq!(parse_series_sequence(&yearly, d_jan, &y1)?, 42);
        assert!(parse_series_sequence(&yearly, d_next_year, &y1).is_err());

        let monthly = spec(NumberResetScope::Monthly, NumberCollisionPolicy::Reject);
        assert_eq!(period_bucket_key(&monthly, d_feb), "2026-02");
        let m1 = format_series_number(&monthly, d_feb, 3)?;
        assert_eq!(m1, "DOC-2026-02-00003");
        assert_eq!(parse_series_sequence(&monthly, d_feb, &m1)?, 3);
        assert!(format_series_number(&monthly, d_feb, 0).is_err());
        Ok(())
    }

    #[test]
    fn tracker_handles_collision_policies_and_org_isolation() -> Result<(), Box<dyn std::error::Error>> {
        let d = BusinessDate::new(2026, 5, 1)?;
        let retry_spec = spec(NumberResetScope::Yearly, NumberCollisionPolicy::RetryNext);
        let mut tracker = NumberSequenceTracker::new();
        assert_eq!(tracker.reserve_explicit("org_a", "doc.in", &retry_spec, d, "DOC-2026-00001")?, 1);
        assert_eq!(
            tracker
                .reserve_explicit("org_a", "doc.in", &retry_spec, d, "DOC-2026-00001")
                .err()
                .map(|e| e.status),
            Some(409)
        );
        assert_eq!(tracker.allocate_next("org_a", "doc.in", &retry_spec, d)?, "DOC-2026-00002");
        // Separate org starts independently at 1.
        assert_eq!(tracker.allocate_next("org_b", "doc.in", &retry_spec, d)?, "DOC-2026-00001");

        // Reject policy fails if next sequence was already occupied via manual insert.
        let mut reject_tracker = NumberSequenceTracker::new();
        let reject_spec = spec(NumberResetScope::Yearly, NumberCollisionPolicy::Reject);
        reject_tracker.next_seq.insert(("org_a".to_owned(), "doc.out".to_owned(), "2026".to_owned()), 1);
        reject_tracker
            .used_numbers
            .entry(("org_a".to_owned(), "doc.out".to_owned(), "2026".to_owned()))
            .or_default()
            .insert("DOC-2026-00001".to_owned());
        assert_eq!(
            reject_tracker
                .allocate_next("org_a", "doc.out", &reject_spec, d)
                .err()
                .map(|e| e.status),
            Some(409)
        );
        Ok(())
    }
}
