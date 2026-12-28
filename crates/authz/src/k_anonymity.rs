//! `k >= 3` and `<= 50%` single-contributor dominance guard for sensitive cohort summaries.

use std::collections::{BTreeMap, BTreeSet};

use erp_sdk_core::{OrgId, ProblemDetails};

pub use crate::spi::{DefaultKAnonymityGuard, KAnonymityGuard, KAnonymityVerdict, MIN_K_ANONYMITY};

/// Single subject contribution into a cohort aggregation bucket.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CohortContribution {
    /// Owning organization identifier.
    pub org_id: OrgId,
    /// Reporting year (sticky rollup state resets only at fiscal year boundary).
    pub fiscal_year: i32,
    /// Optional subgroup/direction identifier (`None` = company-wide overhead pool).
    pub direction_id: Option<String>,
    /// Secondary grouping key (e.g. cost center / category code).
    pub group_key: String,
    /// Unique subject identifier.
    pub subject_id: String,
    /// Contribution amount in exact minor units.
    pub amount_minor: i64,
    /// `true` when this subject is flagged as an executive secret requiring unconditional rollup.
    pub is_executive_secret: bool,
}

/// Aggregated cohort bucket returned after applying `k`-anonymity and sticky rollup.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CohortBucketSummary {
    /// Subgroup/direction (`None` when rolled up into the company-wide pool).
    pub direction_id: Option<String>,
    /// Secondary grouping key.
    pub group_key: String,
    /// Sum of minor units in this bucket.
    pub total_minor: i128,
    /// Number of distinct subjects in this bucket.
    pub distinct_subjects: usize,
    /// `true` if this bucket was rolled up into the anonymized pool.
    pub rolled_up: bool,
}

/// Sticky per-year cohort router enforcing `k >= 3` and `2 * max <= total` dominance protection.
#[derive(Debug, Default)]
pub struct StickyCohortRouter {
    sticky_rolled_up: BTreeSet<(i32, Option<String>, String)>,
}

impl StickyCohortRouter {
    /// Evaluates `inputs` and returns `(summaries, pool_safe)` where `pool_safe` is `false`
    /// if the rolled-up company-wide pool itself remains identifiable.
    pub fn summary_for_egress(
        &mut self,
        inputs: &[CohortContribution],
    ) -> (Vec<CohortBucketSummary>, bool) {
        let guard = DefaultKAnonymityGuard::default();
        let mut by_bucket: BTreeMap<(i32, Option<String>, String), BTreeMap<String, i128>> =
            BTreeMap::new();
        let mut secret_keys: BTreeSet<(i32, Option<String>, String)> = BTreeSet::new();

        for row in inputs {
            let key = (
                row.fiscal_year,
                row.direction_id.clone(),
                row.group_key.clone(),
            );
            if row.is_executive_secret {
                secret_keys.insert(key.clone());
            }
            *by_bucket
                .entry(key)
                .or_default()
                .entry(row.subject_id.clone())
                .or_insert(0) += i128::from(row.amount_minor);
        }

        let mut pool_subjects: BTreeMap<String, i128> = BTreeMap::new();
        let mut out = Vec::new();

        for (key, subjects) in by_bucket {
            let total: i128 = subjects.values().copied().sum();
            let max_single: i128 = subjects
                .values()
                .map(|v| v.saturating_abs())
                .max()
                .unwrap_or(0);
            let verdict = guard.evaluate_group(subjects.len(), max_single, total);
            let must_rollup = self.sticky_rolled_up.contains(&key)
                || secret_keys.contains(&key)
                || !verdict.is_allowed();
            if must_rollup {
                self.sticky_rolled_up.insert(key);
                for (subj, amt) in subjects {
                    *pool_subjects.entry(subj).or_insert(0) += amt;
                }
            } else {
                out.push(CohortBucketSummary {
                    direction_id: key.1,
                    group_key: key.2,
                    total_minor: total,
                    distinct_subjects: subjects.len(),
                    rolled_up: false,
                });
            }
        }

        let mut pool_safe = true;
        if !pool_subjects.is_empty() {
            let pool_total: i128 = pool_subjects.values().copied().sum();
            let pool_max: i128 = pool_subjects
                .values()
                .map(|v| v.saturating_abs())
                .max()
                .unwrap_or(0);
            pool_safe = guard
                .evaluate_group(pool_subjects.len(), pool_max, pool_total)
                .is_allowed();
            out.push(CohortBucketSummary {
                direction_id: None,
                group_key: "OVERHEAD_POOL".to_owned(),
                total_minor: pool_total,
                distinct_subjects: pool_subjects.len(),
                rolled_up: true,
            });
        }

        (out, pool_safe)
    }
}

/// Evaluated sticky cohort state for a target reporting period.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StickyCohortPlan {
    /// Non-rolled-up `(direction_id, group_key) -> distinct_subjects` buckets.
    pub unrolled: BTreeMap<(Option<String>, String), usize>,
    /// Distinct subject count in the rolled-up company-wide overhead pool.
    pub pool_k: usize,
}

/// Verifies that the configured `min_k_anonymity` matches [`MIN_K_ANONYMITY`] (`k >= 3`).
pub fn validate_min_k_anonymity(configured_k: usize) -> Result<(), ProblemDetails> {
    if configured_k != MIN_K_ANONYMITY {
        return Err(ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            "min_k_anonymity mismatch",
        )
        .with_status(422));
    }
    Ok(())
}

/// Evaluates `k >= 3` and `<= 50%` dominance across chronological periods up to `target_period`.
pub fn evaluate_sticky_cohort<P: Ord + PartialEq>(
    periods: impl IntoIterator<Item = (P, Vec<CohortContribution>)>,
    target_period: &P,
) -> Result<StickyCohortPlan, ProblemDetails> {
    let mut router = StickyCohortRouter::default();
    let mut target_buckets = Vec::new();
    let mut target_ok = true;

    for (period, inputs) in periods {
        let res = router.summary_for_egress(&inputs);
        if &period == target_period {
            (target_buckets, target_ok) = res;
        }
    }

    if !target_ok {
        return Err(ProblemDetails::from_code(
            "axioma.auth.summary_pool_identifiable",
            "identifiable cohort pool",
        )
        .with_status(403));
    }

    let mut unrolled = BTreeMap::new();
    let mut pool_k = 0usize;
    for bucket in target_buckets {
        if bucket.rolled_up && bucket.direction_id.is_none() {
            pool_k = bucket.distinct_subjects;
        } else {
            unrolled.insert(
                (bucket.direction_id, bucket.group_key),
                bucket.distinct_subjects,
            );
        }
    }
    Ok(StickyCohortPlan { unrolled, pool_k })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sticky_cohort_rejects_identifiable_pool_and_preserves_unrolled_buckets() {
        let org = OrgId::from_parts(0, 0, 1);
        let mk = |person: &str, amount: i64| CohortContribution {
            org_id: org.clone(),
            fiscal_year: 2026,
            direction_id: Some("dir_01".into()),
            group_key: "dept_a".into(),
            subject_id: person.into(),
            amount_minor: amount,
            is_executive_secret: false,
        };
        let period = "2026-01";
        let dominant = vec![mk("p1", 700), mk("p2", 200), mk("p3", 100)];
        assert!(evaluate_sticky_cohort([(period, dominant)], &period).is_err());

        let balanced = vec![mk("p1", 400), mk("p2", 300), mk("p3", 300)];
        let plan = evaluate_sticky_cohort([(period, balanced)], &period).expect("balanced");
        assert_eq!(
            plan.unrolled.get(&(Some("dir_01".into()), "dept_a".into())),
            Some(&3)
        );
    }
}
