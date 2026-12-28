//! Generic Headless OEM SDK Runtime Kernel (`uniffi = "=0.31.0"`).
//!
//! Provides product-neutral FFI error types, UniFFI custom types (`PrefixedUlid`,
//! `CurrencyCode`), canonical string-only `MoneyWire`, `RoundingModeWire`, and
//! `LocalUnitOfWork` transaction lifecycle tracking. Zero product or country tokens.

pub mod error;
pub mod uow;

pub use error::{OemFfiError, err422, problem};
pub use uow::{LocalUnitOfWork, UnitOfWorkCounters};

use erp_sdk_core::{
    CurrencyCode as CoreCurrency, PrefixedUlid as CoreUlid, RoundingMode, WireMoney,
    money::validate_canonical_int_string,
};

uniffi::setup_scaffolding!();

/// UniFFI custom type backed directly by `erp_sdk_core::PrefixedUlid`.
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct PrefixedUlid(CoreUlid);

impl PrefixedUlid {
    /// Parses a canonical prefixed ULID via `erp_sdk_core::PrefixedUlid::parse`.
    pub fn parse(raw: &str) -> Result<Self, OemFfiError> {
        let ep = "3-4 lowercase prefix + 26-char ULID".into();
        CoreUlid::parse(raw)
            .map(Self)
            .map_err(|_| OemFfiError::InvalidUlid {
                value: raw.into(),
                expected_prefix: ep,
            })
    }

    /// Wraps a core ULID.
    #[must_use]
    pub const fn from_core(inner: CoreUlid) -> Self {
        Self(inner)
    }

    /// Returns the raw string.
    #[must_use]
    pub fn as_str(&self) -> &str {
        self.0.as_str()
    }
}

uniffi::custom_type!(PrefixedUlid, String, {
    lower: |u| u.0.as_str().to_owned(),
    try_lift: |s| PrefixedUlid::parse(&s).map_err(Into::into),
});

/// UniFFI custom type backed directly by `erp_sdk_core::CurrencyCode`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct CurrencyCode(CoreCurrency);

impl CurrencyCode {
    /// Parses a 3-letter uppercase ISO 4217 code.
    pub fn parse(raw: &str) -> Result<Self, OemFfiError> {
        CoreCurrency::parse(raw)
            .map(Self)
            .map_err(|_| OemFfiError::InvalidCurrency { value: raw.into() })
    }

    /// Wraps a core currency code.
    #[must_use]
    pub const fn from_core(inner: CoreCurrency) -> Self {
        Self(inner)
    }

    /// Extracts the core currency code.
    #[must_use]
    pub const fn into_core(self) -> CoreCurrency {
        self.0
    }

    /// Returns the 3-letter ASCII code.
    #[must_use]
    pub fn as_str(&self) -> &str {
        self.0.as_str()
    }
}

uniffi::custom_type!(CurrencyCode, String, {
    lower: |c| c.0.as_str().to_owned(),
    try_lift: |s| CurrencyCode::parse(&s).map_err(Into::into),
});

/// String-only Money DTO across the UniFFI ABI (`0` `f32`/`f64`).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct MoneyWire {
    /// Decimal integer string of minor units.
    pub minor: String,
    /// 3-letter ISO 4217 currency code.
    pub currency: CurrencyCode,
}

impl MoneyWire {
    /// Validates and converts into [`WireMoney`].
    pub fn try_into_core(self) -> Result<WireMoney, OemFfiError> {
        validate_canonical_int_string(&self.minor)
            .map_err(|e| err422("axioma.money.invalid_minor", e.to_string()))?;
        let minor: i64 = self
            .minor
            .parse()
            .map_err(|_| err422("axioma.money.invalid_minor", "overflow"))?;
        Ok(WireMoney::new(minor, self.currency.into_core()))
    }

    /// Converts from [`WireMoney`].
    #[must_use]
    pub fn from_core(money: WireMoney) -> Self {
        Self {
            minor: money.minor.to_string(),
            currency: CurrencyCode::from_core(money.currency),
        }
    }
}

/// Explicit rounding mode required on every rational operation (`0` hidden defaults).
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum RoundingModeWire {
    /// Half away from zero.
    HalfUp,
    /// Banker's rounding.
    HalfEven,
    /// Floor toward negative infinity.
    Floor,
    /// Ceil toward positive infinity.
    Ceil,
    /// Whole currency unit half-away-from-zero.
    WholeUnitHalfUp,
}

impl From<RoundingModeWire> for RoundingMode {
    fn from(value: RoundingModeWire) -> Self {
        match value {
            RoundingModeWire::HalfUp => Self::HalfUp,
            RoundingModeWire::HalfEven => Self::HalfEven,
            RoundingModeWire::Floor => Self::Floor,
            RoundingModeWire::Ceil => Self::Ceil,
            RoundingModeWire::WholeUnitHalfUp => Self::WholeUnitHalfUp,
        }
    }
}

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-oem-runtime";
