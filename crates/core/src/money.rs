//! Zero-float monetary, quantity, rational tax rate, and calendar date primitives (`v2/01 §5`).

use std::fmt;
use std::str::FromStr;

mod calendar;
mod fx;
mod quantity;
mod rate;
mod scale;
mod wire;

pub use calendar::{BusinessDate, DateRange, OrgTimeZone};
pub use fx::{FX_RATE_MAX_SCALED, FX_RATE_SCALE, FxRate, convert_fx_i128, mul_ratio_i128};
pub use quantity::{BoundQty, QtyError, QtyFieldError, QtyMicro, QtyScale, QtyScaled11};
pub use rate::{
    RationalRate, RoundingMode, apply_rational_rate, apply_rational_rate_with_policy, div_rounded,
    div_rounded_with_policy,
};
pub use scale::{CurrencyScale, RoundingPolicy};
use serde::{Deserialize, Deserializer, Serialize, Serializer, de};
use thiserror::Error;
pub use wire::{WireMoney, decimal_i64};

/// Safe monetary invariant ceiling: `|minor| <= 999_999_999_999_999` (`10^15 - 1`, exact IEEE-754 safe).
pub const MAX_SAFE_MONEY_MINOR: i64 = 999_999_999_999_999;

/// Backward-compatible alias for [`MAX_SAFE_MONEY_MINOR`].
pub const MAX_GL_MINOR: i64 = MAX_SAFE_MONEY_MINOR;

/// Errors returned by monetary, rate, quantity, or date operations.
#[derive(Debug, Clone, PartialEq, Eq, Error)]
pub enum MoneyError {
    /// Currency code is not a 3-character uppercase ASCII ISO 4217 code.
    #[error("invalid ISO 4217 currency code `{0}`")]
    InvalidCurrency(String),
    /// Currency decimal scale is not a supported ISO 4217 scale (`0`, `2`, `3`, or `4`).
    #[error("unsupported ISO 4217 currency scale `{0}` (expected 0, 2, 3, or 4)")]
    InvalidCurrencyScale(u8),
    /// Currency code is absent from the closed ISO 4217 scale catalog.
    #[error("unknown ISO 4217 currency scale for code `{0}`")]
    UnknownCurrencyScale(CurrencyCode),
    /// User-entered amount string was empty or whitespace-only (distinct from `"0"`).
    #[error("monetary input must not be empty (distinct from zero)")]
    EmptyAmount,
    /// User-entered amount contains more fractional digits than the currency scale allows.
    #[error("amount `{raw}` has {got} fractional digits, exceeding {currency} scale {scale}")]
    ExcessFractionDigits {
        /// Original user input preserved for correction.
        raw: String,
        /// Target currency.
        currency: CurrencyCode,
        /// Maximum fractional digits allowed by the currency scale.
        scale: u8,
        /// Number of fractional digits supplied.
        got: usize,
    },
    /// User-entered decimal amount string failed syntax validation.
    #[error("invalid decimal monetary amount `{0}`")]
    InvalidDecimalAmount(String),
    /// Minor units exceed the safe monetary invariant ceiling `±999_999_999_999_999`.
    #[error("monetary minor units {0} exceed safe money ceiling ±{MAX_SAFE_MONEY_MINOR}")]
    AmountOutOfRange(i64),
    /// Wire decimal string for money/quantity failed canonical grammar check.
    #[error("invalid canonical integer string `{0}`")]
    InvalidIntegerString(String),
    /// Canonical fixed-scale FX rate string failed validation.
    #[error("invalid canonical FX rate string `{0}`")]
    InvalidFxRate(String),
    /// Currency mismatch on binary money operation.
    #[error("currency mismatch: `{left}` != `{right}`")]
    CurrencyMismatch {
        /// Left operand currency.
        left: CurrencyCode,
        /// Right operand currency.
        right: CurrencyCode,
    },
    /// Integer overflow during checked arithmetic.
    #[error("integer overflow in monetary arithmetic")]
    Overflow,
    /// Rational rate denominator must be strictly positive (`den > 0`).
    #[error("rational rate denominator must be > 0, got {0}")]
    NonPositiveDenominator(i64),
    /// Invalid ISO 8601 `YYYY-MM-DD` business date or inverted date range.
    #[error("invalid business date or range: {0}")]
    InvalidDate(String),
    /// Value is not a known IANA time zone name (e.g. `Europe/Moscow`).
    #[error("unknown IANA time zone `{0}`")]
    InvalidTimeZone(String),
}

/// 3-character uppercase ASCII ISO 4217 currency code (e.g. `RUB`, `KZT`, `AED`, `USD`, `EUR`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct CurrencyCode([u8; 3]);

impl CurrencyCode {
    /// Russian Ruble (`RUB`).
    pub const RUB: Self = Self(*b"RUB");
    /// US Dollar (`USD`).
    pub const USD: Self = Self(*b"USD");
    /// Euro (`EUR`).
    pub const EUR: Self = Self(*b"EUR");
    /// Kazakhstani Tenge (`KZT`).
    pub const KZT: Self = Self(*b"KZT");
    /// Belarusian Ruble (`BYN`).
    pub const BYN: Self = Self(*b"BYN");
    /// UAE Dirham (`AED`).
    pub const AED: Self = Self(*b"AED");
    /// Chinese Yuan (`CNY`).
    pub const CNY: Self = Self(*b"CNY");
    /// British Pound (`GBP`).
    pub const GBP: Self = Self(*b"GBP");
    /// Swiss Franc (`CHF`).
    pub const CHF: Self = Self(*b"CHF");
    /// Japanese Yen (`JPY`, 0 minor-unit decimals).
    pub const JPY: Self = Self(*b"JPY");
    /// South Korean Won (`KRW`, 0 minor-unit decimals).
    pub const KRW: Self = Self(*b"KRW");
    /// Bahraini Dinar (`BHD`, 3 minor-unit decimals).
    pub const BHD: Self = Self(*b"BHD");
    /// Kuwaiti Dinar (`KWD`, 3 minor-unit decimals).
    pub const KWD: Self = Self(*b"KWD");
    /// Omani Rial (`OMR`, 3 minor-unit decimals).
    pub const OMR: Self = Self(*b"OMR");
    /// Jordanian Dinar (`JOD`, 3 minor-unit decimals).
    pub const JOD: Self = Self(*b"JOD");
    /// Tunisian Dinar (`TND`, 3 minor-unit decimals).
    pub const TND: Self = Self(*b"TND");

    /// Parses a 3-letter uppercase ASCII ISO 4217 code.
    pub fn parse(raw: &str) -> Result<Self, MoneyError> {
        let bytes = raw.as_bytes();
        if bytes.len() != 3 || !bytes.iter().all(u8::is_ascii_uppercase) {
            return Err(MoneyError::InvalidCurrency(raw.to_owned()));
        }
        Ok(Self([bytes[0], bytes[1], bytes[2]]))
    }

    /// Returns the raw 3-byte ASCII representation.
    #[must_use]
    pub const fn as_bytes(&self) -> &[u8; 3] {
        &self.0
    }

    /// Returns the legacy ISO 4217 minor-unit decimal scale for this currency.
    #[deprecated(
        since = "0.2.0",
        note = "legacy fallback to CurrencyScale::Two for unknown codes; use CurrencyCode::try_scale"
    )]
    #[must_use]
    pub const fn scale(self) -> CurrencyScale {
        #[allow(deprecated)]
        CurrencyScale::for_currency(self)
    }

    /// Resolves the ISO 4217 minor-unit decimal scale strictly from the closed catalog.
    pub const fn try_scale(self) -> Result<CurrencyScale, MoneyError> {
        CurrencyScale::try_for_currency(self)
    }

    /// Returns the 3-character ASCII string slice.
    #[must_use]
    pub fn as_str(&self) -> &str {
        std::str::from_utf8(&self.0).unwrap_or("XXX")
    }
}

impl fmt::Display for CurrencyCode {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}
impl FromStr for CurrencyCode {
    type Err = MoneyError;
    fn from_str(s: &str) -> Result<Self, Self::Err> {
        Self::parse(s)
    }
}
impl Serialize for CurrencyCode {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_str(self.as_str())
    }
}
impl<'de> Deserialize<'de> for CurrencyCode {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        Self::parse(&String::deserialize(deserializer)?).map_err(de::Error::custom)
    }
}

/// Accepts exactly `0` or `-?[1-9][0-9]*`, independently of the destination integer's range.
pub fn validate_canonical_int_string(s: &str) -> Result<(), MoneyError> {
    if s.is_empty() {
        return Err(MoneyError::InvalidIntegerString(s.to_owned()));
    }
    let bytes = s.as_bytes();
    let digits = if bytes[0] == b'-' {
        if bytes.len() == 1 || bytes[1] == b'0' {
            return Err(MoneyError::InvalidIntegerString(s.to_owned()));
        }
        &bytes[1..]
    } else {
        if bytes.len() > 1 && bytes[0] == b'0' {
            return Err(MoneyError::InvalidIntegerString(s.to_owned()));
        }
        bytes
    };
    if !digits.iter().all(u8::is_ascii_digit) {
        return Err(MoneyError::InvalidIntegerString(s.to_owned()));
    }
    Ok(())
}

/// Exact monetary value in ISO 4217 minor units (`i64`) with canonical wire format
/// `{"currency":"RUB","minor":"1250050"}` (strictly decimal string on wire, zero floats).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(try_from = "WireMoney", into = "WireMoney")]
pub struct Money {
    /// Signed ISO 4217 minor units (`|minor| <= 999_999_999_999_999`).
    pub minor: i64,
    /// 3-character uppercase ISO 4217 currency code.
    pub currency: CurrencyCode,
}

impl Money {
    /// Creates a validated [`Money`] enforcing the safe money invariant ceiling.
    pub fn new(minor: i64, currency: CurrencyCode) -> Result<Self, MoneyError> {
        if !(-MAX_SAFE_MONEY_MINOR..=MAX_SAFE_MONEY_MINOR).contains(&minor) {
            return Err(MoneyError::AmountOutOfRange(minor));
        }
        Ok(Self { minor, currency })
    }
    /// Creates a zero amount in the given currency.
    #[must_use]
    pub const fn zero(currency: CurrencyCode) -> Self {
        Self { minor: 0, currency }
    }
    /// Checked same-currency addition enforcing the safe money ceiling.
    pub fn checked_add(self, rhs: Self) -> Result<Self, MoneyError> {
        if self.currency != rhs.currency {
            return Err(MoneyError::CurrencyMismatch {
                left: self.currency,
                right: rhs.currency,
            });
        }
        Self::new(
            self.minor
                .checked_add(rhs.minor)
                .ok_or(MoneyError::Overflow)?,
            self.currency,
        )
    }
    /// Checked same-currency subtraction enforcing the safe money ceiling.
    pub fn checked_sub(self, rhs: Self) -> Result<Self, MoneyError> {
        if self.currency != rhs.currency {
            return Err(MoneyError::CurrencyMismatch {
                left: self.currency,
                right: rhs.currency,
            });
        }
        Self::new(
            self.minor
                .checked_sub(rhs.minor)
                .ok_or(MoneyError::Overflow)?,
            self.currency,
        )
    }
    /// Checked negation enforcing the safe money ceiling.
    pub fn checked_neg(self) -> Result<Self, MoneyError> {
        Self::new(
            self.minor.checked_neg().ok_or(MoneyError::Overflow)?,
            self.currency,
        )
    }
    /// Checked scalar integer multiplication enforcing the safe money ceiling.
    pub fn checked_mul_i64(self, factor: i64) -> Result<Self, MoneyError> {
        Self::new(
            self.minor.checked_mul(factor).ok_or(MoneyError::Overflow)?,
            self.currency,
        )
    }
    /// Checked absolute value enforcing the safe money ceiling.
    pub fn abs_checked(self) -> Result<Self, MoneyError> {
        Self::new(
            self.minor.checked_abs().ok_or(MoneyError::Overflow)?,
            self.currency,
        )
    }
    /// Returns `true` when the minor-unit amount equals zero.
    #[must_use]
    pub const fn is_zero(self) -> bool {
        self.minor == 0
    }
    /// Returns `true` when the minor-unit amount is strictly positive.
    #[must_use]
    pub const fn is_positive(self) -> bool {
        self.minor > 0
    }
    /// Returns `true` when the minor-unit amount is strictly negative.
    #[must_use]
    pub const fn is_negative(self) -> bool {
        self.minor < 0
    }
    /// Sums an iterator of [`Money`] values with strict currency equality and checked arithmetic.
    pub fn checked_sum(
        currency: CurrencyCode,
        amounts: impl IntoIterator<Item = Self>,
    ) -> Result<Self, MoneyError> {
        let mut total = Self::zero(currency);
        for amount in amounts {
            total = total.checked_add(amount)?;
        }
        Ok(total)
    }
    /// Parses a user-entered amount in **major** currency units using `.` or `,` as the decimal
    /// separator and applying the currency's strict ISO 4217 scale without rounding.
    ///
    /// Rejects unknown currencies before parsing, distinguishes empty input
    /// ([`MoneyError::EmptyAmount`]) from zero (`"0"`), rejects excess fractional digits
    /// ([`MoneyError::ExcessFractionDigits`]), and enforces [`MAX_SAFE_MONEY_MINOR`].
    pub fn parse_major(raw: &str, currency: CurrencyCode) -> Result<Self, MoneyError> {
        let scale = CurrencyScale::try_for_currency(currency)?;
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            return Err(MoneyError::EmptyAmount);
        }
        let invalid = || MoneyError::InvalidDecimalAmount(raw.to_owned());
        let (negative, unsigned) = if let Some(rest) = trimmed.strip_prefix(['-', '\u{2212}']) {
            (true, rest)
        } else if let Some(rest) = trimmed.strip_prefix('+') {
            (false, rest)
        } else {
            (false, trimmed)
        };
        let (whole, frac) = match unsigned.split_once(['.', ',']) {
            Some((w, f)) => {
                if f.is_empty() || f.contains(['.', ',']) {
                    return Err(invalid());
                }
                (w, f)
            }
            None => (unsigned, ""),
        };
        if whole.is_empty()
            || !whole.bytes().all(|b| b.is_ascii_digit())
            || !frac.bytes().all(|b| b.is_ascii_digit())
        {
            return Err(invalid());
        }
        let decimals = usize::from(scale.decimals());
        if frac.len() > decimals {
            return Err(MoneyError::ExcessFractionDigits {
                raw: raw.to_owned(),
                currency,
                scale: scale.decimals(),
                got: frac.len(),
            });
        }
        let whole_val: i128 = whole.parse().map_err(|_| MoneyError::Overflow)?;
        let scaled_whole = whole_val
            .checked_mul(scale.minor_units_per_major())
            .ok_or(MoneyError::Overflow)?;
        let mut frac_val: i128 = 0;
        for byte in frac.bytes() {
            frac_val = frac_val
                .checked_mul(10)
                .and_then(|v| v.checked_add(i128::from(byte - b'0')))
                .ok_or(MoneyError::Overflow)?;
        }
        for _ in frac.len()..decimals {
            frac_val = frac_val.checked_mul(10).ok_or(MoneyError::Overflow)?;
        }
        let abs_minor = scaled_whole
            .checked_add(frac_val)
            .ok_or(MoneyError::Overflow)?;
        if negative && abs_minor == 0 {
            return Err(invalid());
        }
        let signed = if negative {
            abs_minor.checked_neg().ok_or(MoneyError::Overflow)?
        } else {
            abs_minor
        };
        let minor = i64::try_from(signed).map_err(|_| MoneyError::Overflow)?;
        Self::new(minor, currency)
    }

    /// Parses an optional user-entered major-unit amount, returning `Ok(None)` for empty or
    /// whitespace-only input and `Ok(Some(Money::zero(currency)))` for `"0"`.
    pub fn parse_major_optional(
        raw: &str,
        currency: CurrencyCode,
    ) -> Result<Option<Self>, MoneyError> {
        CurrencyScale::try_for_currency(currency)?;
        if raw.trim().is_empty() {
            return Ok(None);
        }
        Self::parse_major(raw, currency).map(Some)
    }

    /// Parses a canonical signed **minor**-unit integer string (`0` or `-?[1-9][0-9]*`),
    /// validating the currency against the closed scale catalog and enforcing
    /// [`MAX_SAFE_MONEY_MINOR`].
    pub fn parse_minor_str(raw: &str, currency: CurrencyCode) -> Result<Self, MoneyError> {
        Self::try_from(WireMoney::parse_minor_str(raw, currency)?)
    }

    /// Formats this amount in major currency units using the currency's strict ISO 4217 scale.
    pub fn format_major(self, decimal_sep: char) -> Result<String, MoneyError> {
        WireMoney::from(self).format_major(decimal_sep)
    }

    /// Converts this amount into `target_currency` using `rate` (`target major / source major`)
    /// and an explicit [`RoundingMode`], enforcing [`MAX_SAFE_MONEY_MINOR`] on the result.
    pub fn convert_fx(
        self,
        target_currency: CurrencyCode,
        rate: FxRate,
        mode: RoundingMode,
    ) -> Result<Self, MoneyError> {
        let source_scale = CurrencyScale::try_for_currency(self.currency)?;
        let target_scale = CurrencyScale::try_for_currency(target_currency)?;
        let policy = RoundingPolicy::new(mode, target_scale);
        let converted = convert_fx_i128(i128::from(self.minor), source_scale, rate, policy)?;
        let minor = i64::try_from(converted).map_err(|_| MoneyError::Overflow)?;
        Self::new(minor, target_currency)
    }

    /// Applies an exact [`RationalRate`] (e.g. a tax rate) and rounds at this currency's ISO 4217
    /// scale, so [`RoundingMode::WholeUnitHalfUp`] yields whole `JPY`, `USD` or `BHD` units.
    pub fn apply_rate(self, rate: RationalRate, mode: RoundingMode) -> Result<Self, MoneyError> {
        let scale = CurrencyScale::try_for_currency(self.currency)?;
        let policy = RoundingPolicy::new(mode, scale);
        let minor = apply_rational_rate_with_policy(self.minor, rate, policy)?;
        Self::new(minor, self.currency)
    }
}

impl WireMoney {
    /// Parses a canonical signed **minor**-unit integer string (`0` or `-?[1-9][0-9]*`) across
    /// the full `i64` range (for report totals), validating the currency against the closed scale
    /// catalog.
    pub fn parse_minor_str(raw: &str, currency: CurrencyCode) -> Result<Self, MoneyError> {
        CurrencyScale::try_for_currency(currency)?;
        validate_canonical_int_string(raw)?;
        let minor = raw.parse::<i64>().map_err(|_| MoneyError::Overflow)?;
        Ok(Self::new(minor, currency))
    }

    /// Formats exact minor units in major currency units using the currency's strict ISO 4217
    /// scale, rejecting unknown currency codes instead of defaulting to two decimals.
    pub fn format_major(self, decimal_sep: char) -> Result<String, MoneyError> {
        let scale = CurrencyScale::try_for_currency(self.currency)?;
        let decimals = usize::from(scale.decimals());
        let sign = if self.minor < 0 { "-" } else { "" };
        let abs_str = self.minor.unsigned_abs().to_string();
        if decimals == 0 {
            return Ok(format!("{sign}{abs_str}"));
        }
        if abs_str.len() <= decimals {
            Ok(format!("{sign}0{decimal_sep}{abs_str:0>decimals$}"))
        } else {
            let split = abs_str.len() - decimals;
            let (whole, frac) = abs_str.split_at(split);
            Ok(format!("{sign}{whole}{decimal_sep}{frac}"))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rate(num: i64, den: i64) -> Result<RationalRate, MoneyError> {
        RationalRate::new(num, den)
    }

    #[test]
    fn apply_rate_rounds_whole_units_at_currency_scale() -> Result<(), MoneyError> {
        let ten_percent = rate(10, 100)?;
        let whole = RoundingMode::WholeUnitHalfUp;
        // 123.4 JPY -> 123 JPY (the scale-free helper would round to 100 JPY).
        let jpy = Money::new(1_234, CurrencyCode::JPY)?.apply_rate(ten_percent, whole)?;
        assert_eq!(jpy, Money::new(123, CurrencyCode::JPY)?);
        assert_eq!(apply_rational_rate(1_234, ten_percent, whole)?, 100);
        // 12.345 USD -> 12.00 USD, the same as the two-decimal scale-free helper.
        let usd = Money::new(12_345, CurrencyCode::USD)?.apply_rate(ten_percent, whole)?;
        assert_eq!(usd.minor, apply_rational_rate(12_345, ten_percent, whole)?);
        assert_eq!(usd, Money::new(1_200, CurrencyCode::USD)?);
        // 1.2345 BHD -> 1.000 BHD; -1.5 BHD -> -2.000 BHD (half away from zero).
        let bhd = Money::new(12_345, CurrencyCode::BHD)?.apply_rate(rate(1, 10)?, whole)?;
        assert_eq!(bhd, Money::new(1_000, CurrencyCode::BHD)?);
        let neg = Money::new(-15_000, CurrencyCode::BHD)?.apply_rate(rate(1, 10)?, whole)?;
        assert_eq!(neg, Money::new(-2_000, CurrencyCode::BHD)?);
        Ok(())
    }

    #[test]
    fn apply_rate_matches_scale_free_modes_and_enforces_ceiling() -> Result<(), MoneyError> {
        let r = rate(1, 8)?;
        for mode in [
            RoundingMode::HalfUp,
            RoundingMode::HalfEven,
            RoundingMode::Floor,
            RoundingMode::Ceil,
        ] {
            for minor in [-1_005, -4, 0, 4, 1_005] {
                let applied = Money::new(minor, CurrencyCode::KWD)?.apply_rate(r, mode)?;
                assert_eq!(applied.minor, apply_rational_rate(minor, r, mode)?);
                assert_eq!(applied.currency, CurrencyCode::KWD);
            }
        }
        let max = Money::new(MAX_SAFE_MONEY_MINOR, CurrencyCode::EUR)?;
        assert_eq!(
            max.apply_rate(rate(2, 1)?, RoundingMode::HalfUp),
            Err(MoneyError::AmountOutOfRange(2 * MAX_SAFE_MONEY_MINOR))
        );
        assert_eq!(
            div_rounded_with_policy(
                100,
                0,
                RoundingPolicy::new(RoundingMode::WholeUnitHalfUp, CurrencyScale::Zero),
            ),
            Err(MoneyError::NonPositiveDenominator(0))
        );
        assert_eq!(
            div_rounded_with_policy(
                100,
                -5,
                RoundingPolicy::new(RoundingMode::WholeUnitHalfUp, CurrencyScale::Three),
            ),
            Err(MoneyError::NonPositiveDenominator(-5))
        );
        Ok(())
    }

    #[test]
    fn h2_separates_major_input_from_service_minor_and_empty_from_zero() -> Result<(), MoneyError> {
        let rub_100 = Money::parse_major("100", CurrencyCode::RUB)?;
        assert_eq!(rub_100, Money::new(10_000, CurrencyCode::RUB)?);
        let wire_json = serde_json::to_string(&rub_100)
            .map_err(|e| MoneyError::InvalidDecimalAmount(e.to_string()))?;
        assert_eq!(wire_json, r#"{"currency":"RUB","minor":"10000"}"#);

        assert_eq!(
            Money::parse_major("100,01", CurrencyCode::RUB)?,
            Money::new(10_001, CurrencyCode::RUB)?
        );
        assert_eq!(
            Money::parse_major("100.01", CurrencyCode::RUB)?,
            Money::new(10_001, CurrencyCode::RUB)?
        );

        let service_100 = Money::parse_minor_str("100", CurrencyCode::RUB)?;
        assert_eq!(service_100.minor, 100);
        assert_eq!(service_100.format_major(',')?, "1,00");

        assert_eq!(
            Money::parse_major("", CurrencyCode::RUB),
            Err(MoneyError::EmptyAmount)
        );
        assert_eq!(
            Money::parse_major("   ", CurrencyCode::RUB),
            Err(MoneyError::EmptyAmount)
        );
        assert_eq!(Money::parse_major_optional("", CurrencyCode::RUB)?, None);
        assert_eq!(
            Money::parse_major("0", CurrencyCode::RUB)?,
            Money::zero(CurrencyCode::RUB)
        );
        assert_eq!(
            Money::parse_major_optional("0", CurrencyCode::RUB)?,
            Some(Money::zero(CurrencyCode::RUB))
        );

        let unknown = CurrencyCode::parse("ZZZ")?;
        assert_eq!(
            Money::parse_major_optional("", unknown),
            Err(MoneyError::UnknownCurrencyScale(unknown))
        );

        assert_eq!(
            Money::parse_major("100,001", CurrencyCode::RUB),
            Err(MoneyError::ExcessFractionDigits {
                raw: "100,001".to_owned(),
                currency: CurrencyCode::RUB,
                scale: 2,
                got: 3,
            })
        );
        assert_eq!(
            Money::parse_major("100,5", CurrencyCode::JPY),
            Err(MoneyError::ExcessFractionDigits {
                raw: "100,5".to_owned(),
                currency: CurrencyCode::JPY,
                scale: 0,
                got: 1,
            })
        );
        for bad in ["1,2.3", "100,", ",5", "-", "+", "-0", "-0,00", "100 RUB"] {
            assert_eq!(
                Money::parse_major(bad, CurrencyCode::RUB),
                Err(MoneyError::InvalidDecimalAmount(bad.to_owned())),
                "must reject `{bad}`"
            );
        }
        Ok(())
    }

    #[test]
    fn h3_formats_closed_catalog_scales_and_rejects_unknown_number_and_neg_zero()
    -> Result<(), MoneyError> {
        let cases = [
            ("JPY", "12345"),
            ("UYI", "12345"),
            ("RUB", "123,45"),
            ("KWD", "12,345"),
            ("CLF", "1,2345"),
            ("UYW", "1,2345"),
        ];
        for (raw_ccy, expected) in cases {
            let ccy = CurrencyCode::parse(raw_ccy)?;
            let wire = WireMoney::parse_minor_str("12345", ccy)?;
            assert_eq!(wire.format_major(',')?, expected, "scale for {raw_ccy}");
        }
        assert_eq!(
            Money::parse_major("1,2345", CurrencyCode::parse("CLF")?)?.minor,
            12_345
        );
        assert_eq!(
            Money::parse_major("1,2345", CurrencyCode::parse("UYW")?)?.minor,
            12_345
        );

        let unknown = CurrencyCode::parse("ZZZ")?;
        assert_eq!(
            WireMoney::parse_minor_str("12345", unknown),
            Err(MoneyError::UnknownCurrencyScale(unknown))
        );
        assert_eq!(
            Money::parse_major("12345", unknown),
            Err(MoneyError::UnknownCurrencyScale(unknown))
        );
        assert_eq!(
            WireMoney::new(12_345, unknown).format_major(','),
            Err(MoneyError::UnknownCurrencyScale(unknown))
        );

        assert!(
            serde_json::from_str::<WireMoney>(r#"{"minor":12345,"currency":"RUB"}"#).is_err(),
            "JSON numeric minor must be rejected"
        );
        assert!(
            serde_json::from_str::<Money>(r#"{"minor":12345,"currency":"RUB"}"#).is_err(),
            "JSON numeric minor must be rejected for Money"
        );
        assert!(
            serde_json::from_str::<WireMoney>(r#"{"minor":"-0","currency":"RUB"}"#).is_err(),
            "negative zero string must be rejected on wire"
        );
        assert_eq!(
            WireMoney::parse_minor_str("-0", CurrencyCode::RUB),
            Err(MoneyError::InvalidIntegerString("-0".to_owned()))
        );
        assert_eq!(
            Money::parse_minor_str("-0", CurrencyCode::RUB),
            Err(MoneyError::InvalidIntegerString("-0".to_owned()))
        );
        Ok(())
    }

    #[test]
    fn h4_separates_report_i64_total_from_money_ceiling_and_balances_storno()
    -> Result<(), MoneyError> {
        use crate::domain::money_allocation::MoneyAllocation;

        let report_raw = "9007199254740993";
        let report_wire = WireMoney::parse_minor_str(report_raw, CurrencyCode::RUB)?;
        assert_eq!(report_wire.minor, 9_007_199_254_740_993);
        let json = serde_json::to_string(&report_wire)
            .map_err(|e| MoneyError::InvalidIntegerString(e.to_string()))?;
        assert_eq!(json, r#"{"currency":"RUB","minor":"9007199254740993"}"#);
        let decoded: WireMoney = serde_json::from_str(&json)
            .map_err(|e| MoneyError::InvalidIntegerString(e.to_string()))?;
        assert_eq!(decoded, report_wire);
        assert_eq!(decoded.format_major(',')?, "90071992547409,93");
        assert_eq!(
            Money::try_from(report_wire),
            Err(MoneyError::AmountOutOfRange(9_007_199_254_740_993))
        );

        // Canonical integer grammar is independent of i64 representability.
        validate_canonical_int_string("9223372036854775808")?;
        validate_canonical_int_string("-9223372036854775809")?;
        assert_eq!(
            WireMoney::parse_minor_str("9223372036854775808", CurrencyCode::RUB),
            Err(MoneyError::Overflow)
        );
        assert_eq!(
            WireMoney::parse_minor_str("-9223372036854775809", CurrencyCode::RUB),
            Err(MoneyError::Overflow)
        );
        assert_eq!(
            WireMoney::parse_minor_str("-9223372036854775808", CurrencyCode::RUB)?
                .format_major(',')?,
            "-92233720368547758,08"
        );

        // Money operation bounds ±999_999_999_999_999 and one unit beyond.
        assert_eq!(
            Money::parse_minor_str("999999999999999", CurrencyCode::RUB)?.minor,
            MAX_SAFE_MONEY_MINOR
        );
        assert_eq!(
            Money::parse_minor_str("-999999999999999", CurrencyCode::RUB)?.minor,
            -MAX_SAFE_MONEY_MINOR
        );
        assert_eq!(
            Money::parse_minor_str("1000000000000000", CurrencyCode::RUB),
            Err(MoneyError::AmountOutOfRange(1_000_000_000_000_000))
        );
        assert_eq!(
            Money::parse_minor_str("-1000000000000000", CurrencyCode::RUB),
            Err(MoneyError::AmountOutOfRange(-1_000_000_000_000_000))
        );
        assert_eq!(
            Money::parse_major("9999999999999,99", CurrencyCode::RUB)?.minor,
            MAX_SAFE_MONEY_MINOR
        );
        assert_eq!(
            Money::parse_major("-9999999999999,99", CurrencyCode::RUB)?.minor,
            -MAX_SAFE_MONEY_MINOR
        );
        assert_eq!(
            Money::parse_major("10000000000000,00", CurrencyCode::RUB),
            Err(MoneyError::AmountOutOfRange(1_000_000_000_000_000))
        );
        assert_eq!(
            Money::parse_major("-10000000000000,00", CurrencyCode::RUB),
            Err(MoneyError::AmountOutOfRange(-1_000_000_000_000_000))
        );

        // ±1 kopek across 3 equal buckets under every ordering permutation.
        let permutations = [
            [("line_a", 1), ("line_b", 1), ("line_c", 1)],
            [("line_a", 1), ("line_c", 1), ("line_b", 1)],
            [("line_b", 1), ("line_a", 1), ("line_c", 1)],
            [("line_b", 1), ("line_c", 1), ("line_a", 1)],
            [("line_c", 1), ("line_a", 1), ("line_b", 1)],
            [("line_c", 1), ("line_b", 1), ("line_a", 1)],
        ];
        for buckets in permutations {
            let pos = MoneyAllocation::allocate_keyed(Money::new(1, CurrencyCode::RUB)?, &buckets)
                .map_err(|e| MoneyError::InvalidDecimalAmount(e.to_string()))?;
            let neg = MoneyAllocation::allocate_keyed(Money::new(-1, CurrencyCode::RUB)?, &buckets)
                .map_err(|e| MoneyError::InvalidDecimalAmount(e.to_string()))?;
            assert_eq!(pos["line_a"].minor, 1);
            assert_eq!(pos["line_b"].minor, 0);
            assert_eq!(pos["line_c"].minor, 0);
            assert_eq!(neg["line_a"].minor, -1);
            assert_eq!(neg["line_b"].minor, 0);
            assert_eq!(neg["line_c"].minor, 0);
            assert_eq!(pos.values().map(|m| m.minor).sum::<i64>(), 1);
            assert_eq!(neg.values().map(|m| m.minor).sum::<i64>(), -1);
            for key in ["line_a", "line_b", "line_c"] {
                assert_eq!(pos[key].checked_add(neg[key])?.minor, 0);
            }
        }
        Ok(())
    }

    #[test]
    fn checked_neg_mul_abs_sign_and_sum_never_saturate() -> Result<(), MoneyError> {
        let rub = CurrencyCode::RUB;
        let a = Money::new(250, rub)?;
        let b = Money::new(-100, rub)?;
        assert_eq!(a.checked_neg()?, Money::new(-250, rub)?);
        assert_eq!(b.abs_checked()?, Money::new(100, rub)?);
        assert_eq!(a.checked_mul_i64(4)?, Money::new(1_000, rub)?);
        assert!(Money::zero(rub).is_zero());
        assert!(a.is_positive());
        assert!(b.is_negative());
        assert_eq!(Money::checked_sum(rub, [a, b])?, Money::new(150, rub)?);
        assert_eq!(
            Money::checked_sum(rub, [Money::new(10, CurrencyCode::USD)?]),
            Err(MoneyError::CurrencyMismatch {
                left: rub,
                right: CurrencyCode::USD,
            })
        );
        let max = Money::new(MAX_SAFE_MONEY_MINOR, rub)?;
        assert_eq!(
            max.checked_mul_i64(2),
            Err(MoneyError::Overflow)
                .or(Err(MoneyError::AmountOutOfRange(2 * MAX_SAFE_MONEY_MINOR)))
        );
        assert!(matches!(
            Money::checked_sum(rub, [max, Money::new(1, rub)?]),
            Err(MoneyError::AmountOutOfRange(_))
        ));
        Ok(())
    }
}
