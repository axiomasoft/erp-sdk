//! Merchant of Record billing engine: per-`vendor_tax_id` 0%/15% cumulative zero-drift commission,
//! agency-only VAT, LIFO `reghub_fee_layer` unwind, cross-quarter `AgentFeeCorrection` (`5.02`),
//! 14-day holdbacks, and signed negative clawback settlement.

use std::collections::{BTreeMap, BTreeSet};

use erp_sdk_core::{BusinessDate, Money, OrgId, PrefixedUlid, RationalRate, RoundingMode};

use crate::domain::mor_billing::{
    AgencyFiscalTags, AgentFeeCorrection, CumulativeFeePlanner, FeeLayerRecord, HoldbackStatus,
    MoRBillingError, MoRPolicyConfig, PayoutHoldbackRecord, VendorSettlementBalance,
    VendorTaxProfile, add, fiscal_quarter_of, sub,
};
use crate::ports::{RegHubStoreError, TaxCommissionPort};

/// Production [`TaxCommissionPort`] computing VAT strictly on agency commission via `erp_sdk_core`.
#[derive(Debug, Default, Clone, Copy)]
pub struct RationalTaxCommissionAdapter;

impl TaxCommissionPort for RationalTaxCommissionAdapter {
    fn compute_commission_vat(
        &self,
        commission: Money,
        rate: RationalRate,
        rounding: RoundingMode,
    ) -> Result<Money, RegHubStoreError> {
        commission
            .apply_rate(rate, rounding)
            .map_err(|e| RegHubStoreError::ConstraintViolation(e.to_string()))
    }
}

/// Incoming settled order request for MoR billing.
#[derive(Debug, Clone)]
pub struct MoROrderRequest {
    /// Order ULID.
    pub order_id: PrefixedUlid,
    /// Account organization ULID (threshold pools strictly by `vendor_tax_id`).
    pub org_id: OrgId,
    /// Vendor ULID.
    pub vendor_id: PrefixedUlid,
    /// Unique vendor tax identifier.
    pub vendor_tax_id: String,
    /// Agency fee UPD ULID.
    pub agent_upd_id: PrefixedUlid,
    /// Gross order amount.
    pub gross: Money,
    /// Settlement business date.
    pub order_date: BusinessDate,
    /// Optional receipt UUID bound to `order_id`.
    pub receipt_uuid: Option<String>,
}

/// Immutable posted order record per quarter (`0` mutations on cross-quarter refund).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SettledOrderEntry {
    /// Order ULID.
    pub order_id: PrefixedUlid,
    /// `(gross_minor, fee_minor, vat_minor)`.
    pub amounts: (i64, i64, i64),
}

/// Output of [`RegHubMoRBillingEngine::record_sale`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MoROrderSettlement {
    /// Order ULID.
    pub order_id: PrefixedUlid,
    /// Agency commission delta.
    pub fee: Money,
    /// VAT strictly on `fee`.
    pub commission_vat: Money,
    /// Reserved 14-day holdback.
    pub holdback: Money,
    /// Net vendor payout after fee, holdback, and debt auto-offset.
    pub net_payout: Money,
    /// Preserved agency fiscal tags.
    pub agency_tags: AgencyFiscalTags,
}

/// Refund request unwinding fee layers in LIFO order.
#[derive(Debug, Clone)]
pub struct MoRRefundRequest {
    /// Refund ULID.
    pub refund_id: PrefixedUlid,
    /// Optional order ULID whose holdback absorbs first.
    pub order_id: Option<PrefixedUlid>,
    /// Vendor tax identifier.
    pub vendor_tax_id: String,
    /// Gross refund amount.
    pub refund_gross: Money,
    /// Refund business date (`economic_date` on cross-quarter corrections).
    pub refund_date: BusinessDate,
}

/// Output of [`RegHubMoRBillingEngine::record_refund`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MoRRefundOutcome {
    /// Total `(fee_unwound_minor, vat_unwound_minor)`.
    pub unwound_totals: (i64, i64),
    /// Ordered `(layer_seq, unwound_delta)` pairs in LIFO (`layer_seq DESC`) order.
    pub unwound_layers: Vec<(i64, i64)>,
    /// Cross-quarter `AgentFeeCorrection` documents (`5.02`, op `18`).
    pub corrections: Vec<AgentFeeCorrection>,
    /// `(holdback_absorbed, clawback, settlement_balance_after)`.
    pub clawback: (i64, i64, i64),
}

/// Stateful Merchant of Record billing engine (`INV-MOR-FEE`, `INV-MOR-UKD`).
pub struct RegHubMoRBillingEngine {
    policy: MoRPolicyConfig,
    profiles: BTreeMap<String, VendorTaxProfile>,
    layers: BTreeMap<String, Vec<FeeLayerRecord>>,
    settlements: BTreeMap<String, VendorSettlementBalance>,
    holdbacks: BTreeMap<PrefixedUlid, (String, PayoutHoldbackRecord)>,
    refunds: BTreeSet<PrefixedUlid>,
    quarter_ledgers: BTreeMap<String, Vec<SettledOrderEntry>>,
    closed_quarters: BTreeSet<String>,
    next_seq: i64,
}

impl RegHubMoRBillingEngine {
    /// Creates an engine configured by `policy`.
    #[must_use]
    pub fn new(policy: MoRPolicyConfig) -> Self {
        Self {
            policy,
            profiles: BTreeMap::new(),
            layers: BTreeMap::new(),
            settlements: BTreeMap::new(),
            holdbacks: BTreeMap::new(),
            quarter_ledgers: BTreeMap::new(),
            closed_quarters: BTreeSet::new(),
            next_seq: 1,
            refunds: BTreeSet::new(),
        }
    }

    /// Seals a fiscal quarter so refunds emit cross-quarter corrections.
    pub fn close_quarter(&mut self, quarter: impl Into<String>) {
        self.closed_quarters.insert(quarter.into());
    }

    /// Returns immutable settled order entries recorded in `quarter`.
    #[must_use]
    pub fn quarter_ledger(&self, quarter: &str) -> &[SettledOrderEntry] {
        self.quarter_ledgers.get(quarter).map_or(&[], Vec::as_slice)
    }

    /// Returns the vendor tax profile for `vendor_tax_id`.
    #[must_use]
    pub fn profile(&self, vendor_tax_id: &str) -> Option<&VendorTaxProfile> {
        self.profiles.get(vendor_tax_id)
    }

    /// Returns mutable settlement balance for overdue accrual or direct payout offset.
    pub fn settlement_balance_mut(&mut self, tax_id: &str) -> Option<&mut VendorSettlementBalance> {
        self.settlements.get_mut(tax_id)
    }

    /// Releases all `Held` holdbacks whose `release_on <= as_of`.
    pub fn release_mature_holdbacks(&mut self, as_of: BusinessDate) -> Vec<PrefixedUlid> {
        self.holdbacks
            .iter_mut()
            .filter_map(|(oid, (_, hb))| {
                (hb.status == HoldbackStatus::Held && as_of >= hb.release_on).then(|| {
                    hb.status = HoldbackStatus::Released;
                    oid.clone()
                })
            })
            .collect()
    }

    fn vat_on(&self, minor: i64, tax: &dyn TaxCommissionPort) -> Result<Money, MoRBillingError> {
        let m = Money::new(minor, self.policy.currency)?;
        let result = tax.compute_commission_vat(
            m,
            self.policy.commission_vat.0,
            self.policy.commission_vat.1,
        )?;
        if result.currency != m.currency {
            return Err(MoRBillingError::CurrencyMismatch(
                m.currency,
                result.currency,
            ));
        }
        if result.minor < 0 || (minor == 0 && result.minor != 0) {
            return Err(MoRBillingError::InvalidInput(
                "inconsistent commission amount".into(),
            ));
        }
        Ok(result)
    }

    /// Settles one order under `vendor_tax_id` cumulative threshold and agency-only VAT.
    pub fn record_sale(
        &mut self,
        req: MoROrderRequest,
        tax: &dyn TaxCommissionPort,
    ) -> Result<MoROrderSettlement, MoRBillingError> {
        let qtr = fiscal_quarter_of(req.order_date);
        if self.closed_quarters.contains(&qtr) || self.holdbacks.contains_key(&req.order_id) {
            return Err(MoRBillingError::InvalidInput(
                "closed period or duplicate order".into(),
            ));
        }
        let release_on = req.order_date.checked_add_days(self.policy.holdback.2)?;
        if req.vendor_tax_id.trim().is_empty() {
            return Err(MoRBillingError::InvalidInput("empty vendor_tax_id".into()));
        }
        if req.gross.currency != self.policy.currency {
            return Err(MoRBillingError::CurrencyMismatch(
                self.policy.currency,
                req.gross.currency,
            ));
        }
        let (prev_ytd, prev_cum) = self
            .profiles
            .get(&req.vendor_tax_id)
            .map_or((0, 0), |p| (p.ytd_gross_minor, p.fee_charged_cum_minor));
        let (ytd, cum, fee_d) =
            CumulativeFeePlanner::step(prev_ytd, prev_cum, req.gross.minor, false, &self.policy)?;
        let (fee, vat) = (
            Money::new(fee_d, self.policy.currency)?,
            self.vat_on(fee_d, tax)?,
        );
        let net_pre = sub(req.gross.minor, fee_d)?;
        let hb_m = req
            .gross
            .apply_rate(self.policy.holdback.0, self.policy.holdback.1)?
            .minor
            .min(net_pre);
        if fee_d < 0 || hb_m < 0 {
            return Err(MoRBillingError::InvalidInput(
                "negative fee or holdback".into(),
            ));
        }
        let mut settle =
            self.settlements
                .get(&req.vendor_tax_id)
                .cloned()
                .unwrap_or(VendorSettlementBalance {
                    balance_minor: 0,
                    doubtful_debt_minor: 0,
                    negative_since: None,
                });
        let (_, net_pay, _) = settle.apply_payout_with_auto_offset(sub(net_pre, hb_m)?)?;
        let holdback = Money::new(hb_m, self.policy.currency)?;
        let net_payout = Money::new(net_pay, self.policy.currency)?;
        let next_seq = add(self.next_seq, i64::from(fee_d > 0))?;

        // All fallible calculations precede the in-memory commit.
        self.settlements.insert(req.vendor_tax_id.clone(), settle);
        let prof = self
            .profiles
            .entry(req.vendor_tax_id.clone())
            .or_insert_with(|| VendorTaxProfile {
                vendor_id: req.vendor_id.clone(),
                vendor_tax_id: req.vendor_tax_id.clone(),
                ytd_gross_minor: 0,
                fee_charged_cum_minor: 0,
            });
        (prof.ytd_gross_minor, prof.fee_charged_cum_minor) = (ytd, cum);
        if fee_d > 0 {
            let seq = self.next_seq;
            self.next_seq = next_seq;
            self.layers
                .entry(req.vendor_tax_id.clone())
                .or_default()
                .push(FeeLayerRecord {
                    ids: (req.order_id.clone(), req.agent_upd_id),
                    layer_seq: seq,
                    amounts: (fee_d, vat.minor, 0),
                    unwound_vat_minor: 0,
                    fiscal_quarter: qtr.clone(),
                });
        }
        self.holdbacks.insert(
            req.order_id.clone(),
            (
                req.vendor_tax_id.clone(),
                PayoutHoldbackRecord {
                    order_id: req.order_id.clone(),
                    holdback_minor: hb_m,
                    release_on,
                    receipt_uuid: req.receipt_uuid,
                    refund_link_id: None,
                    status: HoldbackStatus::Held,
                },
            ),
        );
        self.quarter_ledgers
            .entry(qtr)
            .or_default()
            .push(SettledOrderEntry {
                order_id: req.order_id.clone(),
                amounts: (req.gross.minor, fee_d, vat.minor),
            });
        Ok(MoROrderSettlement {
            order_id: req.order_id,
            fee,
            commission_vat: vat,
            holdback,
            net_payout,
            agency_tags: self.policy.agency_tags.clone(),
        })
    }

    /// Refunds an order: unwinds 15% tranche first (`layer_seq DESC` LIFO), emits Q2
    /// `AgentFeeCorrection` (`5.02`, op `18`) without mutating Q1, and applies clawback.
    pub fn record_refund(
        &mut self,
        req: MoRRefundRequest,
        tax: &dyn TaxCommissionPort,
    ) -> Result<MoRRefundOutcome, MoRBillingError> {
        if req.refund_gross.currency != self.policy.currency {
            return Err(MoRBillingError::CurrencyMismatch(
                self.policy.currency,
                req.refund_gross.currency,
            ));
        }
        if self.refunds.contains(&req.refund_id) {
            return Err(MoRBillingError::InvalidInput("duplicate refund".into()));
        }
        let ref_qtr = fiscal_quarter_of(req.refund_date);
        if self.closed_quarters.contains(&ref_qtr) {
            return Err(MoRBillingError::InvalidInput("closed refund period".into()));
        }
        let holdback = match &req.order_id {
            None => None,
            Some(id) => {
                let (_, hb) = self
                    .holdbacks
                    .get_mut(id)
                    .filter(|(owner, _)| owner == &req.vendor_tax_id)
                    .ok_or_else(|| {
                        MoRBillingError::InvalidInput("unknown order for vendor".into())
                    })?;
                (hb.status == HoldbackStatus::Held).then_some(hb)
            }
        };
        let prof = self
            .profiles
            .get_mut(&req.vendor_tax_id)
            .ok_or_else(|| MoRBillingError::UnknownVendor(req.vendor_tax_id.clone()))?;
        let (ytd, cum, fee_u) = CumulativeFeePlanner::step(
            prof.ytd_gross_minor,
            prof.fee_charged_cum_minor,
            req.refund_gross.minor,
            true,
            &self.policy,
        )?;
        let mut pending = Vec::new();
        let (mut rem, mut vat_tot) = (fee_u, 0i64);
        let (mut unwound_layers, mut corrections) = (Vec::new(), Vec::new());
        let (closed, meta, cur, vrate) = (
            &self.closed_quarters,
            &self.policy.correction_meta,
            self.policy.currency,
            self.policy.commission_vat,
        );
        if let Some(v_layers) = self.layers.get_mut(&req.vendor_tax_id) {
            // Layers are appended in sequence order. Stage only the touched suffix.
            for l in v_layers
                .iter_mut()
                .rev()
                .filter(|l| l.remaining_fee_minor() > 0)
            {
                if rem == 0 {
                    break;
                }
                let d = rem.min(l.remaining_fee_minor());
                let cumulative = add(l.amounts.2, d)?;
                // Round the cumulative amount, then take the delta. Closing a
                // layer releases the exact remaining amount, including rounding.
                let target = if cumulative == l.amounts.0 {
                    l.amounts.1
                } else {
                    let calculated =
                        tax.compute_commission_vat(Money::new(cumulative, cur)?, vrate.0, vrate.1)?;
                    if calculated.currency != cur {
                        return Err(MoRBillingError::CurrencyMismatch(cur, calculated.currency));
                    }
                    calculated.minor
                };
                if !(l.unwound_vat_minor..=l.amounts.1).contains(&target) {
                    return Err(MoRBillingError::InvalidInput(
                        "inconsistent cumulative amount".into(),
                    ));
                }
                let vd = sub(target, l.unwound_vat_minor)?;
                rem -= d;
                vat_tot = add(vat_tot, vd)?;
                unwound_layers.push((l.layer_seq, d));
                if l.fiscal_quarter != ref_qtr || closed.contains(&l.fiscal_quarter) {
                    let cid = PrefixedUlid::generate("doc").map_err(|e| {
                        MoRBillingError::Store(RegHubStoreError::Backend(e.to_string()))
                    })?;
                    corrections.push(AgentFeeCorrection {
                        ids: (cid, l.ids.1.clone()),
                        layer_seq: l.layer_seq,
                        quarters: (l.fiscal_quarter.clone(), ref_qtr.clone()),
                        economic_date: req.refund_date,
                        meta: meta.clone(),
                        reductions: (d, vd),
                    });
                }
                pending.push((l, cumulative, target));
            }
        }
        if rem != 0 {
            return Err(MoRBillingError::InvalidInput("missing fee layers".into()));
        }
        let owed = sub(req.refund_gross.minor, fee_u)?;
        if owed < 0 {
            return Err(MoRBillingError::InvalidInput("negative refund".into()));
        }
        let hb_abs = holdback
            .as_ref()
            .map_or(0, |hb| hb.holdback_minor.min(owed));
        let claw = sub(owed, hb_abs)?;
        let settle = self
            .settlements
            .get_mut(&req.vendor_tax_id)
            .ok_or_else(|| MoRBillingError::UnknownVendor(req.vendor_tax_id.clone()))?;
        settle.apply_clawback(claw, req.refund_date)?;
        (prof.ytd_gross_minor, prof.fee_charged_cum_minor) = (ytd, cum);
        for (layer, fee, total) in pending {
            layer.amounts.2 = fee;
            layer.unwound_vat_minor = total;
        }
        if let Some(hb) = holdback {
            hb.holdback_minor -= hb_abs;
            hb.refund_link_id = Some(req.refund_id.clone());
            if hb.holdback_minor == 0 {
                hb.status = HoldbackStatus::ClawedBack;
            }
        }
        self.refunds.insert(req.refund_id);
        Ok(MoRRefundOutcome {
            unwound_totals: (fee_u, vat_tot),
            unwound_layers,
            corrections,
            clawback: (hb_abs, claw, settle.balance_minor),
        })
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use erp_sdk_core::{CurrencyCode, div_rounded};

    pub(crate) fn default_policy() -> Result<MoRPolicyConfig, Box<dyn std::error::Error>> {
        Ok(MoRPolicyConfig {
            currency: CurrencyCode::RUB,
            free_threshold_minor: 100_000_000,
            excess_fee: (RationalRate::new(1500, 10_000)?, RoundingMode::HalfUp),
            commission_vat: (RationalRate::new(20, 100)?, RoundingMode::HalfUp),
            holdback: (RationalRate::new(10, 100)?, RoundingMode::HalfUp, 14),
            doubtful_debt_sla_days: 30,
            agency_tags: AgencyFiscalTags("1222".into(), "1224".into(), "1226".into()),
            correction_meta: ("5.02".into(), "18".into()),
        })
    }

    pub(crate) fn order(
        id: u64,
        org: u64,
        vendor: u64,
        tax_id: &str,
        minor: i64,
        date: BusinessDate,
    ) -> Result<MoROrderRequest, Box<dyn std::error::Error>> {
        Ok(MoROrderRequest {
            order_id: PrefixedUlid::from_parts("doc", 1, 0, id)?,
            org_id: OrgId::from_parts(1, 0, org),
            vendor_id: PrefixedUlid::from_parts("pty", 1, 0, vendor)?,
            vendor_tax_id: tax_id.into(),
            agent_upd_id: PrefixedUlid::from_parts("doc", 2, 0, id)?,
            gross: Money::new(minor, CurrencyCode::RUB)?,
            order_date: date,
            receipt_uuid: None,
        })
    }

    #[test]
    fn mor_1m_threshold_10k_zero_drift_and_agency_vat() -> Result<(), Box<dyn std::error::Error>> {
        let (tax, d1) = (
            RationalTaxCommissionAdapter,
            BusinessDate::new(2026, 2, 10)?,
        );
        let mut eng = RegHubMoRBillingEngine::new(default_policy()?);
        let s1 = eng.record_sale(order(1, 1, 1, "7701234567", 60_000_000, d1)?, &tax)?;
        let s2 = eng.record_sale(order(2, 2, 2, "7701234567", 60_000_000, d1)?, &tax)?;
        assert_eq!(
            (
                s1.fee.minor,
                s1.commission_vat.minor,
                s2.fee.minor,
                s2.commission_vat.minor
            ),
            (0, 0, 3_000_000, 600_000)
        );
        assert_eq!(
            s2.agency_tags,
            AgencyFiscalTags("1222".into(), "1224".into(), "1226".into())
        );
        eng.record_sale(order(10, 3, 3, "7709998887", 100_000_000, d1)?, &tax)?;
        let mut sum_fee = 0i64;
        for i in 1..=10_000u64 {
            sum_fee += eng
                .record_sale(order(100 + i, 3, 3, "7709998887", 1_003, d1)?, &tax)?
                .fee
                .minor;
        }
        let exp = i64::try_from(div_rounded(
            i128::from(10_000i64 * 1_003i64) * 1500,
            10_000,
            RoundingMode::HalfUp,
        )?)?;
        let prof = eng.profile("7709998887").ok_or("missing profile")?;
        assert_eq!((prof.fee_charged_cum_minor, sum_fee), (exp, exp));
        Ok(())
    }

    #[test]
    fn repeated_partial_refunds_do_not_unwind_more_vat_than_charged()
    -> Result<(), Box<dyn std::error::Error>> {
        let (tax, day) = (RationalTaxCommissionAdapter, BusinessDate::new(2026, 6, 1)?);
        let mut eng = RegHubMoRBillingEngine::new(default_policy()?);
        eng.record_sale(order(1, 1, 1, "7700000001", 100_000_000, day)?, &tax)?;
        let sale = eng.record_sale(order(2, 1, 1, "7700000001", 40, day)?, &tax)?;
        assert_eq!((sale.fee.minor, sale.commission_vat.minor), (6, 1));
        let mut vat_unwound = 0i64;
        for id in [3u64, 4] {
            vat_unwound += eng
                .record_refund(
                    MoRRefundRequest {
                        refund_id: PrefixedUlid::from_parts("doc", 9, 0, id)?,
                        order_id: None,
                        vendor_tax_id: "7700000001".into(),
                        refund_gross: Money::new(20, CurrencyCode::RUB)?,
                        refund_date: day,
                    },
                    &tax,
                )?
                .unwound_totals
                .1;
        }
        let charged = sale.commission_vat.minor;
        assert!(
            vat_unwound <= charged,
            "unwound VAT {vat_unwound} exceeds charged VAT {charged}"
        );
        assert_eq!(vat_unwound, charged);
        Ok(())
    }

    #[test]
    fn commission_vat_rounds_whole_units_at_the_commission_currency_scale()
    -> Result<(), Box<dyn std::error::Error>> {
        let vat = RationalTaxCommissionAdapter.compute_commission_vat(
            Money::new(1_234, CurrencyCode::JPY)?,
            RationalRate::new(10, 100)?,
            RoundingMode::WholeUnitHalfUp,
        )?;
        assert_eq!(vat, Money::new(123, CurrencyCode::JPY)?);

        let mut policy = default_policy()?;
        policy.currency = CurrencyCode::JPY;
        policy.free_threshold_minor = 0;
        policy.excess_fee = (RationalRate::new(15, 100)?, RoundingMode::WholeUnitHalfUp);
        policy.commission_vat = (RationalRate::new(10, 100)?, RoundingMode::WholeUnitHalfUp);
        policy.holdback = (
            RationalRate::new(10, 100)?,
            RoundingMode::WholeUnitHalfUp,
            14,
        );
        let mut engine = RegHubMoRBillingEngine::new(policy);
        let req = MoROrderRequest {
            order_id: PrefixedUlid::from_parts("doc", 1, 0, 77)?,
            org_id: OrgId::from_parts(1, 0, 1),
            vendor_id: PrefixedUlid::from_parts("vnd", 1, 0, 1)?,
            vendor_tax_id: "JP-001".into(),
            agent_upd_id: PrefixedUlid::from_parts("doc", 2, 0, 77)?,
            gross: Money::new(1_234, CurrencyCode::JPY)?,
            order_date: BusinessDate::new(2026, 6, 1)?,
            receipt_uuid: None,
        };
        let settled = engine.record_sale(req, &RationalTaxCommissionAdapter)?;
        // 15% of 1234 JPY = 185.1 -> 185 JPY (not 200 JPY); 10% VAT = 18.5 -> 19 JPY; 10% holdback = 123.4 -> 123 JPY.
        assert_eq!(settled.fee, Money::new(185, CurrencyCode::JPY)?);
        assert_eq!(settled.commission_vat, Money::new(19, CurrencyCode::JPY)?);
        assert_eq!(settled.holdback, Money::new(123, CurrencyCode::JPY)?);
        Ok(())
    }

    #[test]
    fn small_refunds_reconcile_exactly_and_failed_operations_are_atomic()
    -> Result<(), Box<dyn std::error::Error>> {
        let day = BusinessDate::new(2026, 6, 1)?;
        let mut policy = default_policy()?;
        policy.free_threshold_minor = 0;
        let mut engine = RegHubMoRBillingEngine::new(policy);
        let tax = RationalTaxCommissionAdapter;
        let sale = order(1, 1, 1, "vendor", 40, day)?;
        let posted = engine.record_sale(sale.clone(), &tax)?;
        assert!(engine.record_sale(sale, &tax).is_err());
        let request = |id| -> Result<_, Box<dyn std::error::Error>> {
            Ok(MoRRefundRequest {
                refund_id: PrefixedUlid::from_parts("doc", 9, 0, id)?,
                order_id: Some(posted.order_id.clone()),
                vendor_tax_id: "vendor".into(),
                refund_gross: Money::new(10, CurrencyCode::RUB)?,
                refund_date: day,
            })
        };
        let before = engine.profile("vendor").cloned();
        engine
            .settlement_balance_mut("vendor")
            .ok_or("balance")?
            .balance_minor = i64::MIN;
        assert!(engine.record_refund(request(1)?, &tax).is_err());
        assert_eq!(engine.profile("vendor"), before.as_ref());
        engine
            .settlement_balance_mut("vendor")
            .ok_or("balance")?
            .balance_minor = 0;
        let mut sums = (0, 0, 0);
        for id in 1..=4 {
            let result = engine.record_refund(request(id)?, &tax)?;
            sums.0 += result.unwound_totals.0;
            sums.1 += result.unwound_totals.1;
            sums.2 += result.clawback.0;
            assert!(engine.record_refund(request(id)?, &tax).is_err());
        }
        assert_eq!(
            sums,
            (
                posted.fee.minor,
                posted.commission_vat.minor,
                posted.holdback.minor
            )
        );
        Ok(())
    }
}
