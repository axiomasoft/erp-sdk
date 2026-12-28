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
    #[deprecated(
        since = "0.2.0",
        note = "legacy fallback to CurrencyScale::Two for unknown codes; use CurrencyScale::try_for_currency"
    )]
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

    /// Constructs an explicit rounding policy targeting the strict ISO 4217 scale of `currency`.
    ///
    /// Rejects unknown currency codes with [`MoneyError::UnknownCurrencyScale`] instead of
    /// defaulting to two decimal places.
    pub const fn try_for_currency(
        mode: RoundingMode,
        currency: CurrencyCode,
    ) -> Result<Self, MoneyError> {
        match CurrencyScale::lookup_in_catalog(currency) {
            Some(target_scale) => Ok(Self { mode, target_scale }),
            None => Err(MoneyError::UnknownCurrencyScale(currency)),
        }
    }

    /// Legacy non-fallible constructor targeting the ISO 4217 scale of `currency`.
    #[deprecated(
        since = "0.2.0",
        note = "legacy fallback to CurrencyScale::Two for unknown codes; use RoundingPolicy::try_for_currency"
    )]
    #[must_use]
    pub const fn for_currency(mode: RoundingMode, currency: CurrencyCode) -> Self {
        #[allow(deprecated)]
        let target_scale = CurrencyScale::for_currency(currency);
        Self { mode, target_scale }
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
        }
        assert_eq!(CurrencyScale::Three.minor_units_per_major(), 1_000);
        assert_eq!(CurrencyScale::Three.minor_units_per_major_i64(), 1_000);

        for raw in ["CLF", "UYW"] {
            let code = CurrencyCode::parse(raw)?;
            assert_eq!(code.try_scale()?, CurrencyScale::Four);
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
            RoundingPolicy::try_for_currency(RoundingMode::HalfUp, zzz),
            Err(MoneyError::UnknownCurrencyScale(zzz))
        );
        assert_eq!(
            RoundingPolicy::try_for_currency(RoundingMode::HalfUp, xts),
            Err(MoneyError::UnknownCurrencyScale(xts))
        );
        assert_eq!(
            CurrencyScale::try_for_code("rub"),
            Err(MoneyError::InvalidCurrency("rub".to_owned()))
        );
        Ok(())
    }

    #[test]
    #[allow(deprecated)]
    fn g02a_legacy_shims_match_known_catalog_and_strict_paths_reject_unknown()
    -> Result<(), MoneyError> {
        use crate::money::{FxRate, Money, RationalRate, WireMoney};

        // Known catalog codes match between legacy shims and strict lookups, including UYI/CLF/UYW.
        for (raw, expected_scale) in [
            ("JPY", CurrencyScale::Zero),
            ("UYI", CurrencyScale::Zero),
            ("RUB", CurrencyScale::Two),
            ("KWD", CurrencyScale::Three),
            ("CLF", CurrencyScale::Four),
            ("UYW", CurrencyScale::Four),
        ] {
            let ccy = CurrencyCode::parse(raw)?;
            assert_eq!(ccy.try_scale()?, expected_scale);
            assert_eq!(ccy.scale(), expected_scale);
            assert_eq!(CurrencyScale::for_currency(ccy), expected_scale);
            assert_eq!(
                RoundingPolicy::try_for_currency(RoundingMode::HalfUp, ccy)?,
                RoundingPolicy::for_currency(RoundingMode::HalfUp, ccy)
            );
            // WireMoney preserves exact minor units across old and new readers.
            let wire = WireMoney::parse_minor_str("12345", ccy)?;
            let json = serde_json::to_string(&wire)
                .map_err(|e| MoneyError::InvalidIntegerString(e.to_string()))?;
            let decoded: WireMoney = serde_json::from_str(&json)
                .map_err(|e| MoneyError::InvalidIntegerString(e.to_string()))?;
            assert_eq!(decoded.minor, 12_345);
            assert_eq!(decoded.currency, ccy);
        }

        // Strict monetary calculations reject unknown source, target, and both-unknown currencies.
        let zzz = CurrencyCode::parse("ZZZ")?;
        let xts = CurrencyCode::parse("XTS")?;
        let rub = Money::new(10_000, CurrencyCode::RUB)?;
        let zzz_money = Money::new(10_000, zzz)?;
        assert_eq!(
            rub.convert_fx(zzz, FxRate::ONE, RoundingMode::HalfUp),
            Err(MoneyError::UnknownCurrencyScale(zzz))
        );
        assert_eq!(
            zzz_money.convert_fx(CurrencyCode::RUB, FxRate::ONE, RoundingMode::HalfUp),
            Err(MoneyError::UnknownCurrencyScale(zzz))
        );
        assert_eq!(
            zzz_money.convert_fx(xts, FxRate::ONE, RoundingMode::HalfUp),
            Err(MoneyError::UnknownCurrencyScale(zzz))
        );
        assert_eq!(
            zzz_money.apply_rate(RationalRate::new(20, 100)?, RoundingMode::HalfUp),
            Err(MoneyError::UnknownCurrencyScale(zzz))
        );
        assert_eq!(
            RoundingPolicy::try_for_currency(RoundingMode::HalfUp, zzz),
            Err(MoneyError::UnknownCurrencyScale(zzz))
        );

        // Retrying with corrected valid currency succeeds cleanly.
        assert_eq!(
            rub.convert_fx(CurrencyCode::KWD, FxRate::ONE, RoundingMode::HalfUp)?
                .minor,
            100_000
        );
        assert_eq!(
            rub.apply_rate(RationalRate::new(20, 100)?, RoundingMode::HalfUp)?
                .minor,
            2_000
        );
        // Synthetic 3-letter wire codes still deserialize for transport compatibility.
        let transport: WireMoney = serde_json::from_str(r#"{"currency":"XTS","minor":"100"}"#)
            .map_err(|e| MoneyError::InvalidIntegerString(e.to_string()))?;
        assert_eq!(transport.currency, xts);
        assert_eq!(transport.minor, 100);
        Ok(())
    }

    #[test]
    fn t02_o2_normalizes_major_input_signs_empty_precision_and_retry() -> Result<(), MoneyError> {
        use crate::money::{Money, WireMoney};

        // O2: "100" and "100,00" in RUB -> 10_000 minor units and "100,00" formatted.
        let from_int = Money::parse_major("100", CurrencyCode::RUB)?;
        let from_comma = Money::parse_major("100,00", CurrencyCode::RUB)?;
        let from_dot = Money::parse_major("100.00", CurrencyCode::RUB)?;
        assert_eq!(from_int, from_comma);
        assert_eq!(from_int, from_dot);
        assert_eq!(from_int.minor, 10_000);
        assert_eq!(from_int.format_major(',')?, "100,00");

        // O2: Unicode minus U+2212 ("−1,25") and ASCII minus ("-1,25") both yield -125 minor units.
        let neg_unicode = Money::parse_major("\u{2212}1,25", CurrencyCode::RUB)?;
        let neg_ascii = Money::parse_major("-1,25", CurrencyCode::RUB)?;
        assert_eq!(neg_unicode, neg_ascii);
        assert_eq!(neg_unicode.minor, -125);
        assert_eq!(neg_unicode.format_major(',')?, "-1,25");

        // O2: zero vs empty vs optional empty.
        assert_eq!(Money::parse_major("0", CurrencyCode::RUB)?.minor, 0);
        assert_eq!(
            Money::parse_major_optional("0", CurrencyCode::RUB)?,
            Some(Money::zero(CurrencyCode::RUB))
        );
        assert_eq!(
            Money::parse_major("", CurrencyCode::RUB),
            Err(MoneyError::EmptyAmount)
        );
        assert_eq!(
            Money::parse_major("   ", CurrencyCode::RUB),
            Err(MoneyError::EmptyAmount)
        );
        assert_eq!(Money::parse_major_optional("", CurrencyCode::RUB)?, None);

        // O2: excess fractional digits ("1,005" in RUB) rejected without rounding; retry succeeds.
        let raw_bad = "1,005";
        assert_eq!(
            Money::parse_major(raw_bad, CurrencyCode::RUB),
            Err(MoneyError::ExcessFractionDigits {
                raw: raw_bad.to_owned(),
                currency: CurrencyCode::RUB,
                scale: 2,
                got: 3,
            })
        );
        let retried = Money::parse_major("1,00", CurrencyCode::RUB)?;
        assert_eq!(retried.minor, 100);

        // O2: extra/duplicate signs and negative zero rejected.
        for bad in [
            "--1,25",
            "\u{2212}-1,25",
            "-\u{2212}1,25",
            "\u{2212}\u{2212}1,25",
            "++1,25",
            "+-1,25",
            "-+1,25",
            "-0",
            "\u{2212}0",
            "\u{2212}0,00",
        ] {
            assert_eq!(
                Money::parse_major(bad, CurrencyCode::RUB),
                Err(MoneyError::InvalidDecimalAmount(bad.to_owned())),
                "must reject `{bad}`"
            );
        }

        // O2: service field carries minor units explicitly (100 kopeks = 1,00 RUB).
        let service = Money::parse_minor_str("100", CurrencyCode::RUB)?;
        assert_eq!(service.minor, 100);
        assert_eq!(service.format_major(',')?, "1,00");
        assert_eq!(WireMoney::from(service).format_major(',')?, "1,00");
        Ok(())
    }

    #[test]
    fn t02_o3_rejects_unknown_and_missing_currency_without_eur_fallback() -> Result<(), MoneyError>
    {
        use crate::money::{FxRate, Money, RationalRate, WireMoney};

        // O3: supported scales from closed catalog iso4217.finbridge.v0.3.0.
        assert_eq!(Money::parse_major("100", CurrencyCode::JPY)?.minor, 100);
        assert_eq!(Money::parse_major("1,234", CurrencyCode::KWD)?.minor, 1_234);

        // O3: CLF, UYW (scale 4) and UYI (scale 0) match iso4217.finbridge.v0.3.0
        // (values.tsv marks them blocked pending legacy 4f8a044b08d4 scale-2 agreement).
        let clf = CurrencyCode::parse("CLF")?;
        let uyw = CurrencyCode::parse("UYW")?;
        let uyi = CurrencyCode::parse("UYI")?;
        assert_eq!(Money::parse_major("1,2345", clf)?.minor, 12_345);
        assert_eq!(Money::parse_major("1,2345", uyw)?.minor, 12_345);
        assert_eq!(Money::parse_major("12345", uyi)?.minor, 12_345);
        assert_eq!(clf.try_scale()?, CurrencyScale::Four);
        assert_eq!(uyw.try_scale()?, CurrencyScale::Four);
        assert_eq!(uyi.try_scale()?, CurrencyScale::Zero);

        // O3: missing/empty currency fails without EUR fallback.
        assert_eq!(
            CurrencyScale::try_for_code(""),
            Err(MoneyError::InvalidCurrency(String::new()))
        );
        assert_eq!(
            CurrencyCode::parse(""),
            Err(MoneyError::InvalidCurrency(String::new()))
        );

        // O3: unknown ZZZ fails across parsing, formatting, FX conversion and rate application.
        let zzz = CurrencyCode::parse("ZZZ")?;
        assert_eq!(
            Money::parse_major("100", zzz),
            Err(MoneyError::UnknownCurrencyScale(zzz))
        );
        assert_eq!(
            Money::parse_minor_str("100", zzz),
            Err(MoneyError::UnknownCurrencyScale(zzz))
        );
        assert_eq!(
            WireMoney::new(100, zzz).format_major(','),
            Err(MoneyError::UnknownCurrencyScale(zzz))
        );
        let rub = Money::new(10_000, CurrencyCode::RUB)?;
        let bad_ccy = Money::new(10_000, zzz)?;
        assert_eq!(
            rub.convert_fx(zzz, FxRate::ONE, RoundingMode::HalfUp),
            Err(MoneyError::UnknownCurrencyScale(zzz))
        );
        assert_eq!(
            bad_ccy.convert_fx(CurrencyCode::RUB, FxRate::ONE, RoundingMode::HalfUp),
            Err(MoneyError::UnknownCurrencyScale(zzz))
        );
        assert_eq!(
            bad_ccy.apply_rate(RationalRate::new(20, 100)?, RoundingMode::HalfUp),
            Err(MoneyError::UnknownCurrencyScale(zzz))
        );

        // Retry with valid currency succeeds without substituting EUR.
        let recovered = rub.convert_fx(CurrencyCode::KWD, FxRate::ONE, RoundingMode::HalfUp)?;
        assert_eq!(recovered.currency, CurrencyCode::KWD);
        assert_eq!(recovered.minor, 100_000);
        assert_eq!(recovered.format_major(',')?, "100,000");

        // Two distinct documents (A and B) with stable line IDs remain isolated across rejected
        // edit and successful retry after JSON round-trip.
        let mut docs = std::collections::BTreeMap::from([
            (
                "doc_a",
                std::collections::BTreeMap::from([
                    (
                        "a1",
                        WireMoney::from(Money::parse_major("100", CurrencyCode::RUB)?),
                    ),
                    (
                        "a2",
                        WireMoney::from(Money::parse_major("240", CurrencyCode::RUB)?),
                    ),
                ]),
            ),
            (
                "doc_b",
                std::collections::BTreeMap::from([
                    (
                        "b1",
                        WireMoney::from(Money::parse_major("7", CurrencyCode::RUB)?),
                    ),
                    (
                        "b2",
                        WireMoney::from(Money::parse_major("8", CurrencyCode::RUB)?),
                    ),
                ]),
            ),
        ]);
        let before = serde_json::to_string(&docs)
            .map_err(|e| MoneyError::InvalidDecimalAmount(e.to_string()))?;
        assert!(Money::parse_major("1,005", CurrencyCode::RUB).is_err());
        assert!(Money::parse_major("100", zzz).is_err());
        assert_eq!(
            serde_json::to_string(&docs)
                .map_err(|e| MoneyError::InvalidDecimalAmount(e.to_string()))?,
            before
        );
        if let Some(doc_a) = docs.get_mut("doc_a") {
            doc_a.insert(
                "a2",
                WireMoney::from(Money::parse_major("100,00", CurrencyCode::RUB)?),
            );
        }
        let round_tripped: std::collections::BTreeMap<
            String,
            std::collections::BTreeMap<String, WireMoney>,
        > = serde_json::from_str(
            &serde_json::to_string(&docs)
                .map_err(|e| MoneyError::InvalidDecimalAmount(e.to_string()))?,
        )
        .map_err(|e| MoneyError::InvalidDecimalAmount(e.to_string()))?;
        assert_eq!(round_tripped["doc_a"]["a1"].minor, 10_000);
        assert_eq!(round_tripped["doc_a"]["a2"].minor, 10_000);
        assert_eq!(round_tripped["doc_b"]["b1"].minor, 700);
        assert_eq!(round_tripped["doc_b"]["b2"].minor, 800);
        Ok(())
    }
}
