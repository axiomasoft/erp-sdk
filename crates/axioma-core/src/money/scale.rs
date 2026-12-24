//! ISO 4217 [`CurrencyScale`] and explicit [`RoundingPolicy`] (no `Default` impl).

use serde::{Deserialize, Serialize};

use super::{CurrencyCode, MoneyError, RoundingMode};

/// ISO 4217 minor-unit decimal scale for a currency (0, 2, 3, or 4 decimal places).
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[repr(u8)]
pub enum CurrencyScale {
    /// Zero decimal places (`10^0 = 1`, e.g. `JPY`, `KRW`, `UYI`, `VND`).
    Zero = 0,
    /// Two decimal places (`10^2 = 100`, e.g. `RUB`, `USD`, `EUR`, `AED`, `KZT`, `BYN`, `CNY`).
    Two = 2,
    /// Three decimal places (`10^3 = 1_000`, e.g. `BHD`, `KWD`, `OMR`, `JOD`, `TND`, `IQD`, `LYD`).
    Three = 3,
    /// Four decimal places (`10^4 = 10_000`, e.g. `CLF`, `UYW`).
    Four = 4,
}

impl CurrencyScale {
    /// Version tag of the closed ISO 4217 currency scale catalog.
    ///
    /// Matches the pinned FinBridge currency catalog (`specs 0.3.0`) used by web/Dart clients.
    pub const CATALOG_VERSION: &'static str = "iso4217.finbridge.v0.3.0";

    /// Parses a raw decimal count (`0`, `2`, `3`, or `4`) into a [`CurrencyScale`].
    pub const fn from_decimals(decimals: u8) -> Result<Self, MoneyError> {
        match decimals {
            0 => Ok(Self::Zero),
            2 => Ok(Self::Two),
            3 => Ok(Self::Three),
            4 => Ok(Self::Four),
            other => Err(MoneyError::InvalidCurrencyScale(other)),
        }
    }

    /// Resolves the ISO 4217 minor-unit scale strictly from the closed catalog.
    ///
    /// Rejects unknown currency codes with [`MoneyError::UnknownCurrencyScale`] instead of
    /// defaulting to two decimal places.
    pub const fn try_for_currency(currency: CurrencyCode) -> Result<Self, MoneyError> {
        match Self::lookup_in_catalog(currency) {
            Some(scale) => Ok(scale),
            None => Err(MoneyError::UnknownCurrencyScale(currency)),
        }
    }

    const fn lookup_in_catalog(currency: CurrencyCode) -> Option<Self> {
        match currency.as_bytes() {
            b"BIF" | b"CLP" | b"DJF" | b"GNF" | b"ISK" | b"JPY" | b"KMF" | b"KRW" | b"PYG"
            | b"RWF" | b"UGX" | b"UYI" | b"VND" | b"VUV" | b"XAF" | b"XOF" | b"XPF" => {
                Some(Self::Zero)
            }
            b"AED" | b"AFN" | b"ALL" | b"AMD" | b"AOA" | b"ARS" | b"AUD" | b"AWG" | b"AZN"
            | b"BAM" | b"BBD" | b"BDT" | b"BMD" | b"BND" | b"BOB" | b"BOV" | b"BRL" | b"BSD"
            | b"BTN" | b"BWP" | b"BYN" | b"BZD" | b"CAD" | b"CDF" | b"CHE" | b"CHF" | b"CHW"
            | b"CNY" | b"COP" | b"COU" | b"CRC" | b"CUP" | b"CVE" | b"CZK" | b"DKK" | b"DOP"
            | b"DZD" | b"EGP" | b"ERN" | b"ETB" | b"EUR" | b"FJD" | b"FKP" | b"GBP" | b"GEL"
            | b"GHS" | b"GIP" | b"GMD" | b"GTQ" | b"GYD" | b"HKD" | b"HNL" | b"HTG" | b"HUF"
            | b"IDR" | b"ILS" | b"INR" | b"IRR" | b"JMD" | b"KES" | b"KGS" | b"KHR" | b"KPW"
            | b"KYD" | b"KZT" | b"LAK" | b"LBP" | b"LKR" | b"LRD" | b"LSL" | b"MAD" | b"MDL"
            | b"MGA" | b"MKD" | b"MMK" | b"MNT" | b"MOP" | b"MRU" | b"MUR" | b"MVR" | b"MWK"
            | b"MXN" | b"MXV" | b"MYR" | b"MZN" | b"NAD" | b"NGN" | b"NIO" | b"NOK" | b"NPR"
            | b"NZD" | b"PAB" | b"PEN" | b"PGK" | b"PHP" | b"PKR" | b"PLN" | b"QAR" | b"RON"
            | b"RSD" | b"RUB" | b"SAR" | b"SBD" | b"SCR" | b"SDG" | b"SEK" | b"SGD" | b"SHP"
            | b"SLE" | b"SOS" | b"SRD" | b"SSP" | b"STN" | b"SVC" | b"SYP" | b"SZL" | b"THB"
            | b"TJS" | b"TMT" | b"TOP" | b"TRY" | b"TTD" | b"TWD" | b"TZS" | b"UAH" | b"USD"
            | b"USN" | b"UYU" | b"UZS" | b"VED" | b"VES" | b"WST" | b"XAD" | b"XCD" | b"XCG"
            | b"YER" | b"ZAR" | b"ZMW" | b"ZWG" => Some(Self::Two),
            b"BHD" | b"IQD" | b"JOD" | b"KWD" | b"LYD" | b"OMR" | b"TND" => Some(Self::Three),
            b"CLF" | b"UYW" => Some(Self::Four),
            _ => None,
        }
    }

    /// Parses a 3-letter ISO 4217 code and resolves its scale strictly from the closed catalog.
    pub fn try_for_code(raw: &str) -> Result<Self, MoneyError> {
        Self::try_for_currency(CurrencyCode::parse(raw)?)
    }

    /// Legacy non-fallible scale lookup kept for backward-compatible `const fn` callers.
    ///
    /// Resolves `UYI` to [`CurrencyScale::Zero`] and `CLF`/`UYW` to [`CurrencyScale::Four`].
    /// For unknown codes it falls back to [`CurrencyScale::Two`]; new validation and parsing
    /// paths must use [`Self::try_for_currency`] so unknown codes are rejected explicitly.
    #[must_use]
    pub const fn for_currency(currency: CurrencyCode) -> Self {
        match Self::lookup_in_catalog(currency) {
            Some(scale) => scale,
            None => Self::Two,
        }
    }

    /// Number of decimal places (`0`, `2`, `3`, or `4`).
    #[must_use]
    pub const fn decimals(self) -> u8 {
        self as u8
    }

    /// Number of minor units in one major currency unit (`1`, `100`, `1_000`, or `10_000`).
    #[must_use]
    pub const fn minor_units_per_major(self) -> i128 {
        match self {
            Self::Zero => 1,
            Self::Two => 100,
            Self::Three => 1_000,
            Self::Four => 10_000,
        }
    }

    /// Number of minor units in one major currency unit as `i64`.
    #[must_use]
    pub const fn minor_units_per_major_i64(self) -> i64 {
        match self {
            Self::Zero => 1,
            Self::Two => 100,
            Self::Three => 1_000,
            Self::Four => 10_000,
        }
    }
}

/// Explicit rounding policy required by FX and monetary quantization operations (NO `Default` impl).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RoundingPolicy {
    /// Explicit rounding mode (`HalfUp`, `HalfEven`, `Floor`, `Ceil`, or `WholeUnitHalfUp`).
    pub mode: RoundingMode,
    /// Target ISO 4217 minor-unit scale.
    pub target_scale: CurrencyScale,
}

impl RoundingPolicy {
    /// Constructs an explicit rounding policy.
    #[must_use]
    pub const fn new(mode: RoundingMode, target_scale: CurrencyScale) -> Self {
        Self { mode, target_scale }
    }

    /// Constructs an explicit rounding policy targeting the ISO 4217 scale of `currency`.
    #[must_use]
    pub const fn for_currency(mode: RoundingMode, currency: CurrencyCode) -> Self {
        Self {
            mode,
            target_scale: CurrencyScale::for_currency(currency),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn currency_scales_cover_zero_two_three_and_four_decimal_currencies() -> Result<(), MoneyError>
    {
        assert_eq!(CurrencyScale::CATALOG_VERSION, "iso4217.finbridge.v0.3.0");
        assert_eq!(CurrencyCode::JPY.try_scale()?, CurrencyScale::Zero);
        assert_eq!(CurrencyCode::KRW.try_scale()?, CurrencyScale::Zero);
        assert_eq!(
            CurrencyCode::parse("UYI")?.try_scale()?,
            CurrencyScale::Zero
        );
        assert_eq!(CurrencyCode::parse("UYI")?.scale(), CurrencyScale::Zero);
        assert_eq!(CurrencyScale::Zero.minor_units_per_major(), 1);
        assert_eq!(CurrencyScale::Zero.minor_units_per_major_i64(), 1);

        for code in [
            CurrencyCode::RUB,
            CurrencyCode::USD,
            CurrencyCode::EUR,
            CurrencyCode::AED,
            CurrencyCode::KZT,
            CurrencyCode::BYN,
            CurrencyCode::CNY,
        ] {
            assert_eq!(code.try_scale()?, CurrencyScale::Two);
            assert_eq!(code.scale(), CurrencyScale::Two);
        }
        assert_eq!(CurrencyScale::Two.minor_units_per_major(), 100);
        assert_eq!(CurrencyScale::Two.minor_units_per_major_i64(), 100);

        for code in [
            CurrencyCode::BHD,
            CurrencyCode::KWD,
            CurrencyCode::OMR,
            CurrencyCode::JOD,
            CurrencyCode::TND,
        ] {
            assert_eq!(code.try_scale()?, CurrencyScale::Three);
            assert_eq!(code.scale(), CurrencyScale::Three);
        }
        assert_eq!(CurrencyScale::Three.minor_units_per_major(), 1_000);
        assert_eq!(CurrencyScale::Three.minor_units_per_major_i64(), 1_000);

        for raw in ["CLF", "UYW"] {
            let code = CurrencyCode::parse(raw)?;
            assert_eq!(code.try_scale()?, CurrencyScale::Four);
            assert_eq!(code.scale(), CurrencyScale::Four);
        }
        assert_eq!(CurrencyScale::Four.minor_units_per_major(), 10_000);
        assert_eq!(CurrencyScale::Four.minor_units_per_major_i64(), 10_000);

        assert_eq!(CurrencyScale::from_decimals(0)?, CurrencyScale::Zero);
        assert_eq!(CurrencyScale::from_decimals(2)?, CurrencyScale::Two);
        assert_eq!(CurrencyScale::from_decimals(3)?, CurrencyScale::Three);
        assert_eq!(CurrencyScale::from_decimals(4)?, CurrencyScale::Four);
        assert_eq!(
            CurrencyScale::from_decimals(1),
            Err(MoneyError::InvalidCurrencyScale(1))
        );
        assert_eq!(
            CurrencyScale::from_decimals(5),
            Err(MoneyError::InvalidCurrencyScale(5))
        );

        let zzz = CurrencyCode::parse("ZZZ")?;
        let xts = CurrencyCode::parse("XTS")?;
        assert_eq!(
            CurrencyScale::try_for_currency(zzz),
            Err(MoneyError::UnknownCurrencyScale(zzz))
        );
        assert_eq!(
            CurrencyScale::try_for_code("XTS"),
            Err(MoneyError::UnknownCurrencyScale(xts))
        );
        assert_eq!(
            CurrencyScale::try_for_code("rub"),
            Err(MoneyError::InvalidCurrency("rub".to_owned()))
        );
        Ok(())
    }
}
