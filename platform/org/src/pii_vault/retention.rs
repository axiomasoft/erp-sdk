//! Pure retention calendar math (`jiff`), monotonic deadline extension,
//! and midnight-UTC boundary eligibility.

use jiff::civil::Date;
use jiff::{Timestamp, ToSpan};

use crate::pii_vault::profile::PiiVaultProfile;
use crate::pii_vault::records::{RetentionHoldRecord, SubjectRecord};
use crate::pii_vault::types::PiiVaultError;

/// Parses a strict `YYYY-MM-DD` ISO calendar date via `jiff`.
pub fn parse_iso_date(iso: &str) -> Result<Date, PiiVaultError> {
    if iso.len() != 10 {
        return Err(PiiVaultError::InvalidIdentifier(format!(
            "ISO date must be YYYY-MM-DD, got '{iso}'"
        )));
    }
    iso.parse::<Date>()
        .map_err(|e| PiiVaultError::InvalidIdentifier(format!("invalid ISO date '{iso}': {e}")))
}

/// Formats UTC epoch seconds as `YYYY-MM-DD`.
#[must_use]
pub fn utc_date_from_epoch_secs(epoch_secs: i64) -> String {
    let ts = Timestamp::from_second(epoch_secs).unwrap_or(Timestamp::UNIX_EPOCH);
    ts.to_zoned(jiff::tz::TimeZone::UTC).date().to_string()
}

/// Computes `January 1` of `release_year + 1 + retain_years_after_release`.
pub fn compute_release_retain_until(
    release_year: i16,
    retain_years_after_release: u16,
) -> Result<String, PiiVaultError> {
    if retain_years_after_release > 75 {
        return Err(PiiVaultError::InvalidIdentifier(
            "retain_years_after_release must be 0..=75".to_owned(),
        ));
    }
    let target_year = release_year
        .checked_add(1)
        .and_then(|y| y.checked_add(i16::try_from(retain_years_after_release).ok()?))
        .ok_or_else(|| PiiVaultError::InvalidIdentifier("retention year overflow".to_owned()))?;
    let date = Date::new(target_year, 1, 1)
        .map_err(|e| PiiVaultError::InvalidIdentifier(format!("invalid target date: {e}")))?;
    Ok(date.to_string())
}

/// Monotonic retention extension: preserves the greatest applicable deadline (never shortens).
pub fn extend_retention_deadline(
    current: Option<&str>,
    candidate: &str,
) -> Result<String, PiiVaultError> {
    let cand_date = parse_iso_date(candidate)?;
    match current {
        None => Ok(cand_date.to_string()),
        Some(curr) => {
            let curr_date = parse_iso_date(curr)?;
            Ok(curr_date.max(cand_date).to_string())
        }
    }
}

/// Computes the 30-day retention deadline for rejected candidates (`created_date + 30 days`).
pub fn compute_candidate_30d_deadline(created_date_iso: &str) -> Result<String, PiiVaultError> {
    let d = parse_iso_date(created_date_iso)?;
    let end = d
        .checked_add(30.days())
        .map_err(|e| PiiVaultError::InvalidIdentifier(format!("candidate 30d overflow: {e}")))?;
    Ok(end.to_string())
}

/// Computes minimum destruction-act retention date (`>= destruction_date + 3 years`).
pub fn compute_act_retain_until(destruction_date_iso: &str) -> Result<String, PiiVaultError> {
    let d = parse_iso_date(destruction_date_iso)?;
    let target_year = d.year().checked_add(3).ok_or_else(|| {
        PiiVaultError::InvalidIdentifier("act retention year overflow".to_owned())
    })?;
    let end = if d.month() == 2 && d.day() == 29 {
        Date::new(target_year, 3, 1)
    } else {
        Date::new(target_year, d.month(), d.day())
    }
    .map_err(|e| PiiVaultError::InvalidIdentifier(format!("act retain date invalid: {e}")))?;
    Ok(end.to_string())
}

/// Computes quarterly retention bucket ID `KEK_org_ret_<YYYYQn>` from an ISO date.
pub fn retention_bucket_for_iso_date(iso_date: &str) -> Result<String, PiiVaultError> {
    let d = parse_iso_date(iso_date)?;
    let quarter = ((d.month() - 1) / 3) + 1;
    Ok(format!("KEK_org_ret_{:04}Q{quarter}", d.year()))
}

/// Checks full `ALL_SUBJECT_KEYS` shredding eligibility using raw flags and dates.
pub fn check_full_shred_eligibility_raw(
    subject_id: &str,
    statutory_hold: bool,
    litigation_hold: bool,
    effective_retain_until: Option<&str>,
    open_hold_count: usize,
    today_utc_iso: &str,
) -> Result<(), PiiVaultError> {
    let today = parse_iso_date(today_utc_iso)?;
    if statutory_hold {
        return Err(PiiVaultError::LegalHoldLocked(format!(
            "subject {subject_id} is protected by statutory hold"
        )));
    }
    if litigation_hold {
        return Err(PiiVaultError::LegalHoldLocked(format!(
            "subject {subject_id} is protected by litigation_hold"
        )));
    }
    if open_hold_count > 0 {
        return Err(PiiVaultError::LegalHoldLocked(format!(
            "subject {subject_id} has {open_hold_count} open pii_vault_retention_hold row(s)"
        )));
    }
    let Some(retain_until_str) = effective_retain_until else {
        return Err(PiiVaultError::LegalHoldLocked(format!(
            "subject {subject_id} has unknown/open-ended effective_retain_until"
        )));
    };
    let retain_until = parse_iso_date(retain_until_str)?;
    if today <= retain_until {
        return Err(PiiVaultError::LegalHoldLocked(format!(
            "subject {subject_id} statutory retention runs through {retain_until} (today_utc={today})"
        )));
    }
    Ok(())
}

/// Checks full `ALL_SUBJECT_KEYS` shredding eligibility on a [`SubjectRecord`].
pub fn check_full_shred_eligibility<P: PiiVaultProfile>(
    subject: &SubjectRecord<P>,
    open_hold_count: usize,
    today_utc_iso: &str,
) -> Result<(), PiiVaultError> {
    check_full_shred_eligibility_raw(
        &subject.id,
        subject.active_statutory_hold,
        subject.litigation_hold,
        subject.effective_retain_until.as_deref(),
        open_hold_count,
        today_utc_iso,
    )
}

/// Enforces hold-release vs shred separation of duties (`SOD-10`).
pub fn check_sod10_litigation_release_vs_shred<P: PiiVaultProfile>(
    holds: &[RetentionHoldRecord<P>],
    shred_actor_id: &str,
) -> Result<(), PiiVaultError> {
    for h in holds {
        if P::is_litigation_hold(h.hold_basis)
            && h.released_at.is_some()
            && h.released_by_actor_id.as_deref() == Some(shred_actor_id)
        {
            return Err(PiiVaultError::Sod10Violation(format!(
                "SOD-10 forbids actor '{}' from shredding subject '{}' after releasing litigation hold '{}'",
                shred_actor_id, h.subject_id, h.id
            )));
        }
    }
    Ok(())
}
