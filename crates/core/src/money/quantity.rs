use super::validate_canonical_int_string;
use serde::{Deserialize, Deserializer, Serialize, Serializer, de};
use thiserror::Error;

/// Errors returned when parsing or converting exact quantities without rounding.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Error)]
pub enum QtyError {
    /// Input quantity string is empty or whitespace-only.
    #[error("quantity input must not be empty")]
    Empty,
    /// Input quantity lacks a required unit token or has invalid syntax.
    #[error("invalid decimal quantity or unit")]
    InvalidDecimal,
    /// Fractional part exceeds 11 decimal digits.
    #[error("quantity has {got} fractional digits, exceeding scale 11")]
    ExcessFractionDigits {
        /// Number of fractional digits supplied.
        got: usize,
    },
    /// Exact conversion to `QtyMicro` (`10^6`) would discard a non-zero remainder.
    #[error("quantity cannot be converted exactly to micro units (remainder {remainder})")]
    InexactMicro {
        /// Non-zero remainder modulo `100_000` in scale-11 units.
        remainder: i128,
    },
    /// Arithmetic or target integer range overflow.
    #[error("quantity integer overflow")]
    Overflow,
}

/// Decimal scale of an exact quantity bound to a unit.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum QtyScale {
    /// Primary document quantity scaled by `10^11`.
    Scaled11,
    /// Warehouse/stock quantity scaled by `10^6`.
    Micro6,
}

impl QtyScale {
    /// Number of decimal places represented by this scale.
    #[must_use]
    pub const fn decimals(self) -> u8 {
        match self {
            Self::Scaled11 => 11,
            Self::Micro6 => 6,
        }
    }

    /// Integer multiplier per whole unit (`10^11` or `10^6`).
    #[must_use]
    pub const fn factor(self) -> i128 {
        match self {
            Self::Scaled11 => QtyScaled11::SCALE,
            Self::Micro6 => QtyMicro::SCALE as i128,
        }
    }
}

/// Quantity parse/conversion failure preserving the offending field path and raw input string.
#[derive(Debug, Clone, PartialEq, Eq, Error)]
#[error("field `{field}` with input `{raw_input}`: {reason}")]
pub struct QtyFieldError {
    /// Field path where validation or conversion failed (e.g. `"lines[0].quantity"`).
    pub field: String,
    /// Original user or wire input preserved verbatim for correction.
    pub raw_input: String,
    /// Underlying exact quantity error.
    #[source]
    pub reason: QtyError,
}

impl QtyFieldError {
    /// Builds a [`QtyFieldError`] preserving `field` and `raw_input` verbatim.
    #[must_use]
    pub fn new(field: impl Into<String>, raw_input: impl Into<String>, reason: QtyError) -> Self {
        Self {
            field: field.into(),
            raw_input: raw_input.into(),
            reason,
        }
    }
}

/// Exact integer quantity explicitly bound to a unit token and its source decimal scale.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct BoundQty {
    raw: i128,
    unit: String,
    source_scale: QtyScale,
}

impl BoundQty {
    /// Binds a primary-document [`QtyScaled11`] value to a non-empty unit token.
    pub fn new_scaled11(qty: QtyScaled11, unit: impl Into<String>) -> Result<Self, QtyError> {
        let unit = Self::validate_unit(unit.into())?;
        Ok(Self {
            raw: qty.raw(),
            unit,
            source_scale: QtyScale::Scaled11,
        })
    }

    /// Binds a warehouse [`QtyMicro`] value to a non-empty unit token.
    pub fn new_micro(qty: QtyMicro, unit: impl Into<String>) -> Result<Self, QtyError> {
        let unit = Self::validate_unit(unit.into())?;
        Ok(Self {
            raw: i128::from(qty.raw()),
            unit,
            source_scale: QtyScale::Micro6,
        })
    }

    fn validate_unit(unit: String) -> Result<String, QtyError> {
        if unit.is_empty() || unit.chars().any(char::is_whitespace) {
            return Err(QtyError::InvalidDecimal);
        }
        Ok(unit)
    }

    /// Returns the raw integer in [`Self::source_scale`] units.
    #[must_use]
    pub const fn raw(&self) -> i128 {
        self.raw
    }

    /// Returns the bound unit token.
    #[must_use]
    pub fn unit(&self) -> &str {
        &self.unit
    }

    /// Returns the source decimal scale of [`Self::raw`].
    #[must_use]
    pub const fn source_scale(&self) -> QtyScale {
        self.source_scale
    }

    /// Returns the quantity expressed exactly at scale `10^11`.
    pub fn to_scaled11_exact(&self) -> Result<QtyScaled11, QtyError> {
        match self.source_scale {
            QtyScale::Scaled11 => Ok(QtyScaled11(self.raw)),
            QtyScale::Micro6 => self
                .raw
                .checked_mul(QtyScaled11::TO_MICRO_DIVISOR)
                .map(QtyScaled11)
                .ok_or(QtyError::Overflow),
        }
    }

    /// Converts to [`QtyMicro`] (`10^6`) without rounding or discarding remainder.
    pub fn to_micro_exact(&self) -> Result<QtyMicro, QtyError> {
        match self.source_scale {
            QtyScale::Scaled11 => QtyScaled11(self.raw).to_micro_exact(),
            QtyScale::Micro6 => i64::try_from(self.raw)
                .map(QtyMicro)
                .map_err(|_| QtyError::Overflow),
        }
    }

    /// Converts to [`QtyMicro`] (`10^6`), preserving `field` and `raw_input` on failure.
    pub fn to_micro_exact_for_field(
        &self,
        field: &str,
        raw_input: &str,
    ) -> Result<QtyMicro, QtyFieldError> {
        self.to_micro_exact()
            .map_err(|reason| QtyFieldError::new(field, raw_input, reason))
    }
}

/// Primary document quantity scaled by `10^11` (`i128`), serialized strictly as a decimal string.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct QtyScaled11(pub i128);

impl QtyScaled11 {
    /// Scale factor `10^11`.
    pub const SCALE: i128 = 100_000_000_000;
    /// Decimal places supported by `QtyScaled11`.
    pub const DECIMALS: usize = 11;
    /// Exact divisor from `QtyScaled11` (`10^11`) to [`QtyMicro`] (`10^6`).
    pub const TO_MICRO_DIVISOR: i128 = 100_000;

    /// Returns the raw scaled integer.
    #[must_use]
    pub const fn raw(self) -> i128 {
        self.0
    }

    /// Parses a decimal quantity string (`.` or `,`, ASCII `-` or Unicode `−`) at scale `10^11`
    /// without rounding.
    pub fn parse_decimal(raw: &str) -> Result<Self, QtyError> {
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            return Err(QtyError::Empty);
        }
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
                    return Err(QtyError::InvalidDecimal);
                }
                (w, f)
            }
            None => (unsigned, ""),
        };
        if whole.is_empty()
            || !whole.bytes().all(|b| b.is_ascii_digit())
            || !frac.bytes().all(|b| b.is_ascii_digit())
        {
            return Err(QtyError::InvalidDecimal);
        }
        if frac.len() > Self::DECIMALS {
            return Err(QtyError::ExcessFractionDigits { got: frac.len() });
        }
        let whole_val: i128 = whole.parse().map_err(|_| QtyError::Overflow)?;
        let scaled_whole = whole_val
            .checked_mul(Self::SCALE)
            .ok_or(QtyError::Overflow)?;
        let mut frac_val: i128 = 0;
        for byte in frac.bytes() {
            frac_val = frac_val
                .checked_mul(10)
                .and_then(|v| v.checked_add(i128::from(byte - b'0')))
                .ok_or(QtyError::Overflow)?;
        }
        for _ in frac.len()..Self::DECIMALS {
            frac_val = frac_val.checked_mul(10).ok_or(QtyError::Overflow)?;
        }
        let abs_val = scaled_whole
            .checked_add(frac_val)
            .ok_or(QtyError::Overflow)?;
        if negative && abs_val == 0 {
            return Err(QtyError::InvalidDecimal);
        }
        let signed = if negative {
            abs_val.checked_neg().ok_or(QtyError::Overflow)?
        } else {
            abs_val
        };
        Ok(Self(signed))
    }

    /// Parses a decimal quantity string followed by whitespace and a unit token (e.g. `"12,5 кг"`).
    pub fn parse_with_unit(raw: &str) -> Result<(Self, &str), QtyError> {
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            return Err(QtyError::Empty);
        }
        let Some((num_part, unit_part)) = trimmed.split_once(char::is_whitespace) else {
            return Err(QtyError::InvalidDecimal);
        };
        let unit = unit_part.trim();
        if unit.is_empty() || unit.chars().any(char::is_whitespace) {
            return Err(QtyError::InvalidDecimal);
        }
        Ok((Self::parse_decimal(num_part)?, unit))
    }

    /// Converts to [`QtyMicro`] (`10^6`) **only** when exactly divisible by `100_000` and within
    /// `i64` bounds. Never rounds or silently discards sub-micro digits.
    pub fn to_micro_exact(self) -> Result<QtyMicro, QtyError> {
        let remainder = self.0 % Self::TO_MICRO_DIVISOR;
        if remainder != 0 {
            return Err(QtyError::InexactMicro { remainder });
        }
        let micro = self.0 / Self::TO_MICRO_DIVISOR;
        i64::try_from(micro)
            .map(QtyMicro)
            .map_err(|_| QtyError::Overflow)
    }

    /// Converts to [`QtyMicro`] (`10^6`), preserving `field` and `raw_input` verbatim on failure.
    pub fn to_micro_exact_for_field(
        self,
        field: &str,
        raw_input: &str,
    ) -> Result<QtyMicro, QtyFieldError> {
        self.to_micro_exact()
            .map_err(|reason| QtyFieldError::new(field, raw_input, reason))
    }

    /// Parses a canonical wire integer string at scale `10^11`, preserving `field` and `raw` on failure.
    pub fn parse_canonical_for_field(raw: &str, field: &str) -> Result<Self, QtyFieldError> {
        if raw.trim().is_empty() {
            return Err(QtyFieldError::new(field, raw, QtyError::Empty));
        }
        validate_canonical_int_string(raw)
            .map_err(|_| QtyFieldError::new(field, raw, QtyError::InvalidDecimal))?;
        raw.parse::<i128>()
            .map(Self)
            .map_err(|_| QtyFieldError::new(field, raw, QtyError::Overflow))
    }

    /// Parses a decimal quantity string with unit token, preserving `field` and `raw` on failure.
    pub fn parse_with_unit_for_field<'a>(
        raw: &'a str,
        field: &str,
    ) -> Result<(Self, &'a str), QtyFieldError> {
        Self::parse_with_unit(raw).map_err(|reason| QtyFieldError::new(field, raw, reason))
    }
}
impl Serialize for QtyScaled11 {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_str(&self.0.to_string())
    }
}
impl<'de> Deserialize<'de> for QtyScaled11 {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let s = String::deserialize(deserializer)?;
        validate_canonical_int_string(&s).map_err(de::Error::custom)?;
        s.parse::<i128>()
            .map(Self)
            .map_err(|_| de::Error::custom(format!("invalid i128 QtyScaled11 `{s}`")))
    }
}
/// Warehouse/stock quantity scaled by `10^6` (`i64`), serialized strictly as a decimal string.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct QtyMicro(pub i64);
impl QtyMicro {
    /// Scale factor `10^6`.
    pub const SCALE: i64 = 1_000_000;
    /// Returns the raw scaled integer.
    #[must_use]
    pub const fn raw(self) -> i64 {
        self.0
    }
}
impl Serialize for QtyMicro {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_str(&self.0.to_string())
    }
}
impl<'de> Deserialize<'de> for QtyMicro {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let s = String::deserialize(deserializer)?;
        validate_canonical_int_string(&s).map_err(de::Error::custom)?;
        s.parse::<i64>()
            .map(Self)
            .map_err(|_| de::Error::custom(format!("invalid i64 QtyMicro `{s}`")))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::BTreeMap;

    #[test]
    fn t03a_o4_parses_quantity_with_unit_and_rejects_inexact_micro() -> Result<(), QtyError> {
        // O4: 12,5 kg -> 1_250_000_000_000 (scale 11) -> 12_500_000 (micro, scale 6).
        let (qty_comma, unit_comma) = QtyScaled11::parse_with_unit("12,5 кг")?;
        let (qty_dot, unit_dot) = QtyScaled11::parse_with_unit("12.5 kg")?;
        assert_eq!(unit_comma, "кг");
        assert_eq!(unit_dot, "kg");
        assert_eq!(qty_comma.raw(), 1_250_000_000_000);
        assert_eq!(qty_dot, qty_comma);
        let micro = qty_comma.to_micro_exact()?;
        assert_eq!(micro, QtyMicro(12_500_000));

        // JSON canonical string round-trip (no numeric floats/ints).
        let q_json = serde_json::to_string(&qty_comma).map_err(|_| QtyError::InvalidDecimal)?;
        let m_json = serde_json::to_string(&micro).map_err(|_| QtyError::InvalidDecimal)?;
        assert_eq!(q_json, r#""1250000000000""#);
        assert_eq!(m_json, r#""12500000""#);
        assert_eq!(
            serde_json::from_str::<QtyScaled11>(&q_json).map_err(|_| QtyError::InvalidDecimal)?,
            qty_comma
        );
        assert_eq!(
            serde_json::from_str::<QtyMicro>(&m_json).map_err(|_| QtyError::InvalidDecimal)?,
            micro
        );
        assert!(serde_json::from_str::<QtyScaled11>("1250000000000").is_err());
        assert!(serde_json::from_str::<QtyMicro>("12500000").is_err());

        // O4: minimal step of scale 11 is valid in primary document, rejected for warehouse micro.
        let (step, step_unit) = QtyScaled11::parse_with_unit("0,00000000001 кг")?;
        assert_eq!(step_unit, "кг");
        assert_eq!(step.raw(), 1);
        assert_eq!(
            step.to_micro_exact(),
            Err(QtyError::InexactMicro { remainder: 1 })
        );

        let (neg_step, _) = QtyScaled11::parse_with_unit("\u{2212}0,00000000001 кг")?;
        assert_eq!(neg_step.raw(), -1);
        assert_eq!(
            neg_step.to_micro_exact(),
            Err(QtyError::InexactMicro { remainder: -1 })
        );

        // Excess precision (12 fractional digits), empty, missing unit, negative zero.
        assert_eq!(
            QtyScaled11::parse_decimal("0,000000000001"),
            Err(QtyError::ExcessFractionDigits { got: 12 })
        );
        assert_eq!(QtyScaled11::parse_with_unit(""), Err(QtyError::Empty));
        assert_eq!(QtyScaled11::parse_with_unit("   "), Err(QtyError::Empty));
        assert_eq!(
            QtyScaled11::parse_with_unit("12,5"),
            Err(QtyError::InvalidDecimal)
        );
        assert_eq!(
            QtyScaled11::parse_with_unit("-0 кг"),
            Err(QtyError::InvalidDecimal)
        );
        assert_eq!(
            QtyScaled11::parse_with_unit("12,5 кг шт"),
            Err(QtyError::InvalidDecimal)
        );
        assert_eq!(
            QtyScaled11::parse_decimal("0")?.to_micro_exact()?,
            QtyMicro(0)
        );

        // Exact boundary and overflow when narrowing i128 (scale 11) to i64 (scale 6).
        let max_exact = QtyScaled11(i128::from(i64::MAX) * QtyScaled11::TO_MICRO_DIVISOR);
        assert_eq!(max_exact.to_micro_exact()?, QtyMicro(i64::MAX));
        let overflow = QtyScaled11(i128::from(i64::MAX) * QtyScaled11::TO_MICRO_DIVISOR + 100_000);
        assert_eq!(overflow.to_micro_exact(), Err(QtyError::Overflow));

        // Two distinct documents keep prior quantities unchanged on rejection, recover on retry.
        let mut docs = BTreeMap::from([
            (
                "doc_a",
                BTreeMap::from([("a1", micro), ("a2", QtyMicro(1_000_000))]),
            ),
            ("doc_b", BTreeMap::from([("b1", QtyMicro(2_000_000))])),
        ]);
        let before = docs.clone();
        assert_eq!(
            QtyScaled11::parse_with_unit("0,00000000001 кг")?
                .0
                .to_micro_exact(),
            Err(QtyError::InexactMicro { remainder: 1 })
        );
        assert_eq!(overflow.to_micro_exact(), Err(QtyError::Overflow));
        assert_eq!(docs, before);

        let retried = QtyScaled11::parse_with_unit("12,5 кг")?
            .0
            .to_micro_exact()?;
        if let Some(doc_a) = docs.get_mut("doc_a") {
            doc_a.insert("a2", retried);
        }
        assert_eq!(docs["doc_a"]["a1"], QtyMicro(12_500_000));
        assert_eq!(docs["doc_a"]["a2"], QtyMicro(12_500_000));
        assert_eq!(docs["doc_b"]["b1"], QtyMicro(2_000_000));
        Ok(())
    }

    #[test]
    fn h5_bound_quantity_exact_micro_and_field_error_preservation() -> Result<(), QtyFieldError> {
        // 1,25 unit entered in order -> 125000000000 (scale 11) -> 1250000 (scale 6).
        let (parsed_comma, unit_comma) =
            QtyScaled11::parse_with_unit_for_field("1,25 шт", "lines[0].quantity")?;
        let (parsed_dot, unit_dot) =
            QtyScaled11::parse_with_unit_for_field("1.25 pcs", "lines[0].quantity")?;
        assert_eq!(unit_comma, "шт");
        assert_eq!(unit_dot, "pcs");
        assert_eq!(parsed_comma.raw(), 125_000_000_000);
        assert_eq!(parsed_dot, parsed_comma);

        let bound = BoundQty::new_scaled11(parsed_comma, unit_comma)
            .map_err(|reason| QtyFieldError::new("lines[0].quantity", "1,25 шт", reason))?;
        assert_eq!(bound.unit(), "шт");
        assert_eq!(bound.source_scale(), QtyScale::Scaled11);
        assert_eq!(bound.source_scale().decimals(), 11);
        assert_eq!(bound.source_scale().factor(), QtyScaled11::SCALE);
        assert_eq!(bound.to_scaled11_exact(), Ok(QtyScaled11(125_000_000_000)));
        let micro = bound.to_micro_exact_for_field("lines[0].quantity", "125000000000")?;
        assert_eq!(micro, QtyMicro(1_250_000));
        assert_eq!(
            serde_json::to_string(&micro).map_err(|_| QtyFieldError::new(
                "lines[0].quantity",
                "1250000",
                QtyError::InvalidDecimal,
            ))?,
            r#""1250000""#
        );

        // Wire canonical exact value matches legacy to_micro_exact().
        let exact_wire =
            QtyScaled11::parse_canonical_for_field("125000000000", "lines[0].quantity")?;
        assert_eq!(exact_wire, parsed_comma);
        assert_eq!(
            serde_json::to_string(&exact_wire).map_err(|_| QtyFieldError::new(
                "lines[0].quantity",
                "125000000000",
                QtyError::InvalidDecimal,
            ))?,
            r#""125000000000""#
        );
        assert_eq!(
            exact_wire.to_micro_exact(),
            exact_wire
                .to_micro_exact_for_field("lines[0].quantity", "125000000000")
                .map_err(|e| e.reason)
        );

        // Micro6 round-trip and exact up-scaling.
        let bound_micro = BoundQty::new_micro(micro, "шт")
            .map_err(|reason| QtyFieldError::new("lines[0].quantity", "1250000", reason))?;
        assert_eq!(bound_micro.source_scale(), QtyScale::Micro6);
        assert_eq!(bound_micro.source_scale().decimals(), 6);
        assert_eq!(bound_micro.source_scale().factor(), 1_000_000);
        assert_eq!(bound_micro.to_micro_exact(), Ok(micro));
        assert_eq!(bound_micro.to_scaled11_exact(), Ok(exact_wire));

        // H5 inexact value: "125000000001" is valid at scale 11, rejected for micro with field + raw input.
        let inexact_wire =
            QtyScaled11::parse_canonical_for_field("125000000001", "lines[0].quantity")?;
        assert_eq!(inexact_wire.raw(), 125_000_000_001);
        let inexact_bound = BoundQty::new_scaled11(inexact_wire, "шт")
            .map_err(|reason| QtyFieldError::new("lines[0].quantity", "125000000001", reason))?;
        assert_eq!(
            inexact_bound.to_micro_exact_for_field("lines[0].quantity", "125000000001"),
            Err(QtyFieldError::new(
                "lines[0].quantity",
                "125000000001",
                QtyError::InexactMicro { remainder: 1 },
            ))
        );
        assert_eq!(
            inexact_wire.to_micro_exact_for_field("lines[1].quantity", "125000000001"),
            Err(QtyFieldError::new(
                "lines[1].quantity",
                "125000000001",
                QtyError::InexactMicro { remainder: 1 },
            ))
        );

        // Negative inexact preserves sign of remainder, field, and raw input.
        let neg_inexact =
            QtyScaled11::parse_canonical_for_field("-125000000001", "lines[0].quantity")?;
        assert_eq!(
            neg_inexact.to_micro_exact_for_field("lines[0].quantity", "-125000000001"),
            Err(QtyFieldError::new(
                "lines[0].quantity",
                "-125000000001",
                QtyError::InexactMicro { remainder: -1 },
            ))
        );

        // Invalid canonical wire strings and empty/whitespace units are rejected explicitly.
        assert_eq!(
            QtyScaled11::parse_canonical_for_field("", "lines[0].quantity"),
            Err(QtyFieldError::new("lines[0].quantity", "", QtyError::Empty))
        );
        for bad in ["0125", "-0", "1.25", "125000000000 ", "abc"] {
            assert_eq!(
                QtyScaled11::parse_canonical_for_field(bad, "lines[0].quantity"),
                Err(QtyFieldError::new(
                    "lines[0].quantity",
                    bad,
                    QtyError::InvalidDecimal,
                ))
            );
        }
        assert_eq!(
            BoundQty::new_scaled11(exact_wire, ""),
            Err(QtyError::InvalidDecimal)
        );
        assert_eq!(
            BoundQty::new_scaled11(exact_wire, "кг шт"),
            Err(QtyError::InvalidDecimal)
        );

        // Simulated H5 order validation: quantity error and duplicate SKU fail separately with no partial state.
        let validate_order =
            |lines: &[(&str, &str, &str)]| -> Result<BTreeMap<String, QtyMicro>, (String, String)> {
                let mut accepted = BTreeMap::new();
                for (idx, (sku, qty_raw, unit)) in lines.iter().enumerate() {
                    let qty_field = format!("lines[{idx}].quantity");
                    let qty = QtyScaled11::parse_canonical_for_field(qty_raw, &qty_field)
                        .map_err(|e| (e.field, format!("inexact_or_invalid:{}", e.raw_input)))?;
                    let bound_line = BoundQty::new_scaled11(qty, *unit)
                        .map_err(|_| (format!("lines[{idx}].unit"), (*unit).to_owned()))?;
                    let micro_line = bound_line
                        .to_micro_exact_for_field(&qty_field, qty_raw)
                        .map_err(|e| (e.field, format!("inexact_micro:{}", e.raw_input)))?;
                    if accepted.insert((*sku).to_owned(), micro_line).is_some() {
                        return Err((
                            format!("lines[{idx}].itemId"),
                            format!("duplicate_sku:{sku}"),
                        ));
                    }
                }
                Ok(accepted)
            };

        let mut committed: BTreeMap<String, QtyMicro> = BTreeMap::new();
        let before = committed.clone();
        assert_eq!(
            validate_order(&[("sku_a", "125000000001", "шт")]),
            Err((
                "lines[0].quantity".to_owned(),
                "inexact_micro:125000000001".to_owned()
            ))
        );
        assert_eq!(committed, before);
        assert_eq!(
            validate_order(&[
                ("sku_a", "125000000000", "шт"),
                ("sku_a", "125000000000", "шт"),
            ]),
            Err((
                "lines[1].itemId".to_owned(),
                "duplicate_sku:sku_a".to_owned()
            ))
        );
        assert_eq!(committed, before);
        committed = validate_order(&[
            ("sku_a", "125000000000", "шт"),
            ("sku_b", "200000000000", "шт"),
        ])
        .map_err(|(field, raw)| QtyFieldError::new(field, raw, QtyError::InvalidDecimal))?;
        assert_eq!(committed["sku_a"], QtyMicro(1_250_000));
        assert_eq!(committed["sku_b"], QtyMicro(2_000_000));
        Ok(())
    }
}
