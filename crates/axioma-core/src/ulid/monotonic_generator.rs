//! Process-wide monotonic ULID timestamp and entropy generation.

use std::sync::Mutex;
use std::time::{SystemTime, UNIX_EPOCH};

use super::{ULID_MAX_TIMESTAMP_MS, UlidError};

/// Shared monotonic clock and entropy counter for live and simulated ULIDs.
/// Use independent seeds for independent streams.
#[derive(Debug, Clone, Default)]
pub struct MonotonicUlidState {
    last_ms: Option<u64>,
    last_hi: u16,
    last_lo: u64,
}

impl MonotonicUlidState {
    const fn new() -> Self {
        Self {
            last_ms: None,
            last_hi: 0,
            last_lo: 0,
        }
    }

    /// Draws fresh entropy only for a new millisecond. A stalled or regressing
    /// clock increments the last 80-bit suffix. Errors leave the state intact.
    pub fn advance(
        &mut self,
        now_ms: u64,
        entropy: impl FnOnce() -> Result<(u16, u64), UlidError>,
    ) -> Result<(u64, u16, u64), UlidError> {
        if now_ms > ULID_MAX_TIMESTAMP_MS {
            return Err(UlidError::TimestampOverflow(now_ms));
        }
        if self.last_ms.is_none_or(|last| now_ms > last) {
            let (hi, lo) = entropy()?;
            // Keep the top bit clear so at least 2^79 monotonic increments fit in one millisecond.
            self.last_hi = hi & 0x7FFF;
            self.last_lo = lo;
            self.last_ms = Some(now_ms);
            return Ok((now_ms, self.last_hi, self.last_lo));
        }
        let timestamp = self.last_ms.ok_or(UlidError::TimestampOverflow(now_ms))?;
        let (next_lo, lo_carry) = self.last_lo.overflowing_add(1);
        let (next_hi, hi_carry) = if lo_carry {
            self.last_hi.overflowing_add(1)
        } else {
            (self.last_hi, false)
        };
        let next_ts = if hi_carry {
            match timestamp.checked_add(1) {
                Some(next) if next <= ULID_MAX_TIMESTAMP_MS => next,
                _ => return Err(UlidError::TimestampOverflow(timestamp)),
            }
        } else {
            timestamp
        };
        self.last_lo = next_lo;
        self.last_hi = next_hi;
        self.last_ms = Some(next_ts);
        Ok((next_ts, next_hi, next_lo))
    }
}

fn fresh_entropy() -> Result<(u16, u64), UlidError> {
    let mut buf = [0u8; 10];
    getrandom::fill(&mut buf).map_err(|_| UlidError::EntropyUnavailable)?;
    let [h0, h1, l0, l1, l2, l3, l4, l5, l6, l7] = buf;
    Ok((
        u16::from_le_bytes([h0, h1]),
        u64::from_le_bytes([l0, l1, l2, l3, l4, l5, l6, l7]),
    ))
}

static MONO_STATE: Mutex<MonotonicUlidState> = Mutex::new(MonotonicUlidState::new());

pub(super) fn next_parts() -> Result<(u64, u16, u64), UlidError> {
    let now_ms = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0u64, |d| u64::try_from(d.as_millis()).unwrap_or(u64::MAX));

    MONO_STATE
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
        .advance(now_ms, fresh_entropy)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn clock_overflow_does_not_consume_entropy_or_change_state() -> Result<(), UlidError> {
        let mut state = MonotonicUlidState::default();
        state.advance(7, || Ok((3, u64::MAX)))?;
        assert_eq!(
            state.advance(1 << 48, || panic!("invalid clock")),
            Err(UlidError::TimestampOverflow(1 << 48))
        );
        assert_eq!(state.advance(6, || panic!("regressed clock"))?, (7, 4, 0));
        Ok(())
    }

    #[test]
    fn entropy_overflow_does_not_wrap_the_48_bit_timestamp() {
        let mut state = MonotonicUlidState {
            last_ms: Some(0x0000_FFFF_FFFF_FFFF),
            last_hi: 0xFFFF,
            last_lo: u64::MAX,
        };
        assert!(
            state.advance(ULID_MAX_TIMESTAMP_MS, fresh_entropy).is_err(),
            "entropy overflow at the last 48-bit millisecond must not mint another id"
        );
        assert!(
            state.advance(ULID_MAX_TIMESTAMP_MS, fresh_entropy).is_err(),
            "a failed overflow must not reset the generator and reissue an old id"
        );
    }

    #[test]
    fn independent_generators_in_same_millisecond_do_not_collide() -> Result<(), UlidError> {
        // Two replicas with the same PID, start time and counter must still diverge.
        let now_ms = 1_767_225_600_000;
        let a = MonotonicUlidState::new().advance(now_ms, fresh_entropy)?;
        let b = MonotonicUlidState::new().advance(now_ms, fresh_entropy)?;
        assert_eq!(a.0, b.0);
        assert_ne!(
            (a.1, a.2),
            (b.1, b.2),
            "entropy must come from the OS CSPRNG"
        );
        assert!(a.1 <= 0x7FFF && b.1 <= 0x7FFF);
        Ok(())
    }
}
