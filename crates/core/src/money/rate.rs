use super::{CurrencyScale, MoneyError, RoundingPolicy};
use serde::{Deserialize, Serialize};

/// Exact rational tax/calculation rate (`num / den`, strictly `den > 0`).
///
/// Deserialization goes through [`RationalRate::new`]: callers compare rates by
/// cross-multiplication, which silently flips when a stored or wire `den` is not positive.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(try_from = "RationalRateWire")]
pub struct RationalRate {
    num: i64,
    den: i64,
}

impl RationalRate {
    /// Creates a validated rational rate enforcing `den > 0`.
    pub fn new(num: i64, den: i64) -> Result<Self, MoneyError> {
        if den <= 0 {
            return Err(MoneyError::NonPositiveDenominator(den));
        }
        Ok(Self { num, den })
    }

    /// Numerator (e.g. `22` for 22/100 or 22/122).
    #[must_use]
    pub const fn num(&self) -> i64 {
        self.num
    }

    /// Strictly positive denominator (`den > 0`).
    #[must_use]
    pub const fn den(&self) -> i64 {
        self.den
    }

    /// Returns an equivalent [`RationalRate`] reduced by `gcd(|num|, den)` with `den > 0`.
    ///
    /// Zero rates normalize to `0 / 1`.
    #[must_use]
    pub const fn reduced(self) -> Self {
        if self.num == 0 {
            return Self { num: 0, den: 1 };
        }
        let g = gcd_u128(self.num.unsigned_abs() as u128, self.den as u128);
        let reduced_den = (self.den as u128 / g) as i64;
        let reduced_num = if self.num == i64::MIN && g == 1 {
            i64::MIN
        } else if self.num < 0 {
            -((self.num.unsigned_abs() as u128 / g) as i64)
        } else {
            (self.num as u128 / g) as i64
        };
        Self {
            num: reduced_num,
            den: reduced_den,
        }
    }
}

const fn gcd_u128(mut a: u128, mut b: u128) -> u128 {
    while b != 0 {
        let rem = a % b;
        a = b;
        b = rem;
    }
    a
}

#[derive(Deserialize)]
struct RationalRateWire {
    num: i64,
    den: i64,
}

impl TryFrom<RationalRateWire> for RationalRate {
    type Error = MoneyError;

    fn try_from(raw: RationalRateWire) -> Result<Self, Self::Error> {
        Self::new(raw.num, raw.den)
    }
}

/// Explicit rounding mode required by every tax and finance calculation (NO `Default` impl!).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum RoundingMode {
    /// Half away from zero (standard statutory tax rounding).
    HalfUp,
    /// Banker's rounding to nearest even.
    HalfEven,
    /// Round toward negative infinity.
    Floor,
    /// Round toward positive infinity.
    Ceil,
    /// Whole currency unit half-away-from-zero rounding (e.g. statutory full major-unit rounding).
    ///
    /// Scale-free helpers ([`div_rounded`], [`apply_rational_rate`]) assume a two-decimal currency
    /// (multiples of `100` minor units); [`div_rounded_with_policy`],
    /// [`apply_rational_rate_with_policy`], [`Money::apply_rate`](super::Money::apply_rate) and FX
    /// conversion honor the currency's ISO 4217 scale.
    WholeUnitHalfUp,
}

/// Divides signed `num` by strictly positive `den` (`den > 0`) using an explicit [`RoundingPolicy`],
/// honoring `policy.target_scale` for [`RoundingMode::WholeUnitHalfUp`].
pub fn div_rounded_with_policy(
    num: i128,
    den: i128,
    policy: RoundingPolicy,
) -> Result<i128, MoneyError> {
    if den <= 0 {
        return Err(MoneyError::NonPositiveDenominator(
            i64::try_from(den).unwrap_or(i64::MIN),
        ));
    }
    match policy.mode {
        RoundingMode::WholeUnitHalfUp => {
            let major_unit = policy.target_scale.minor_units_per_major();
            let unit_den = den.checked_mul(major_unit).ok_or(MoneyError::Overflow)?;
            div_round_half(num, unit_den, false)?
                .checked_mul(major_unit)
                .ok_or(MoneyError::Overflow)
        }
        RoundingMode::HalfUp => div_round_half(num, den, false),
        RoundingMode::HalfEven => div_round_half(num, den, true),
        RoundingMode::Floor | RoundingMode::Ceil => {
            let (q, r) = (num / den, num % den);
            let adj = match policy.mode {
                RoundingMode::Floor if r < 0 => -1,
                RoundingMode::Ceil if r > 0 => 1,
                _ => 0,
            };
            q.checked_add(adj).ok_or(MoneyError::Overflow)
        }
    }
}

/// Divides signed `num` by strictly positive `den` (`den > 0`) using an explicit [`RoundingMode`].
///
/// Assumes a two-decimal currency for [`RoundingMode::WholeUnitHalfUp`]; prefer
/// [`div_rounded_with_policy`] when rounding currency amounts with an explicit [`CurrencyScale`].
pub fn div_rounded(num: i128, den: i128, rounding: RoundingMode) -> Result<i128, MoneyError> {
    div_rounded_with_policy(num, den, RoundingPolicy::new(rounding, CurrencyScale::Two))
}

/// Applies an exact [`RationalRate`] to signed minor units with an explicit [`RoundingPolicy`].
pub fn apply_rational_rate_with_policy(
    minor: i64,
    rate: RationalRate,
    policy: RoundingPolicy,
) -> Result<i64, MoneyError> {
    if rate.den <= 0 {
        return Err(MoneyError::NonPositiveDenominator(rate.den));
    }
    let num = i128::from(minor)
        .checked_mul(i128::from(rate.num))
        .ok_or(MoneyError::Overflow)?;
    i64::try_from(div_rounded_with_policy(num, i128::from(rate.den), policy)?)
        .map_err(|_| MoneyError::Overflow)
}

/// Applies an exact [`RationalRate`] to signed minor units with an explicit [`RoundingMode`].
///
/// Assumes a two-decimal currency for [`RoundingMode::WholeUnitHalfUp`]; prefer
/// [`Money::apply_rate`](super::Money::apply_rate) or [`apply_rational_rate_with_policy`] when
/// currency scale matters.
pub fn apply_rational_rate(
    minor: i64,
    rate: RationalRate,
    rounding: RoundingMode,
) -> Result<i64, MoneyError> {
    apply_rational_rate_with_policy(
        minor,
        rate,
        RoundingPolicy::new(rounding, CurrencyScale::Two),
    )
}

fn div_round_half(num: i128, den: i128, tie_to_even: bool) -> Result<i128, MoneyError> {
    let (q, r) = (num / den, num % den);
    let twice = r
        .unsigned_abs()
        .checked_mul(2)
        .ok_or(MoneyError::Overflow)?;
    let abs_den = den.unsigned_abs();
    let bump = if tie_to_even {
        twice > abs_den || (twice == abs_den && q % 2 != 0)
    } else {
        twice >= abs_den
    };
    let step = match (bump, num >= 0) {
        (false, _) => 0,
        (true, true) => 1,
        (true, false) => -1,
    };
    q.checked_add(step).ok_or(MoneyError::Overflow)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rational_rate_reduced_canonicalizes_fractions() -> Result<(), MoneyError> {
        let r = RationalRate::new(88, 100)?.reduced();
        assert_eq!((r.num(), r.den()), (22, 25));
        assert_eq!(r, RationalRate::new(22, 25)?.reduced());

        let zero = RationalRate::new(0, 100)?.reduced();
        assert_eq!((zero.num(), zero.den()), (0, 1));

        let neg = RationalRate::new(-88, 100)?.reduced();
        assert_eq!((neg.num(), neg.den()), (-22, 25));

        let min_even = RationalRate::new(i64::MIN, 2)?.reduced();
        assert_eq!((min_even.num(), min_even.den()), (i64::MIN / 2, 1));

        let min_coprime = RationalRate::new(i64::MIN, 3)?.reduced();
        assert_eq!((min_coprime.num(), min_coprime.den()), (i64::MIN, 3));
        Ok(())
    }
}
