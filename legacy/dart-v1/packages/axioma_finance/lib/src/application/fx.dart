import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Explicit host policy, independent from a network rate provider.
final class FxPolicy {
  /// Requires a source/type and the supported integer rounding mode.
  const FxPolicy({
    required this.rateType,
    required this.source,
    required this.rounding,
  });

  /// Content reference rate kind.
  final String rateType;

  /// Named rate source.
  final String source;

  /// Single division rounding policy.
  final RoundingMode rounding;
}

/// Frozen conversion output used directly by the immutable leg.
final class FxConversion {
  /// Records exact stored FX identity and functional amount.
  const FxConversion(this.baseAmountMinor, this.rateId);

  /// Positive functional minor units.
  final int baseAmountMinor;

  /// Null only when transaction and functional currencies coincide.
  final String? rateId;
}

/// Checked integer FX converter; no hidden default rate or rounding policy.
final class FxConverter {
  /// Reads only the current Ledger transaction's local reference content.
  const FxConverter(this.storage, this.policy);

  /// Trusted local storage.
  final FinanceStorage storage;

  /// Required for conversions; absent is a controlled refusal.
  final FxPolicy? policy;

  /// Converts once and preserves the exact-date reference identity.
  Future<FxConversion> convert(
    Money amount,
    String functional,
    BusinessDate date,
  ) async {
    if (amount.amountMinor <= 0) throw ArgumentError('Positive money required');
    if (amount.currencyCode == functional) {
      return FxConversion(amount.amountMinor, null);
    }
    final p = policy;
    if (p == null || p.rateType.isEmpty || p.source.isEmpty) {
      throw ArgumentError('Explicit FX policy required');
    }
    final from = await storage.currency(amount.currencyCode);
    final to = await storage.currency(functional);
    final rate = await storage.exchangeRate(
      from: amount.currencyCode,
      to: functional,
      date: DateTime.utc(
        date.year,
        date.month,
        date.day,
      ).millisecondsSinceEpoch,
      type: p.rateType,
      source: p.source,
    );
    if (from == null || to == null || rate == null) {
      throw ArgumentError('Currency or exact-date FX reference absent');
    }
    final fe = from['minor_exponent']! as int;
    final te = to['minor_exponent']! as int;
    if (fe < 0 ||
        fe > 18 ||
        te < 0 ||
        te > 18 ||
        (rate['rate_nano']! as int) <= 0) {
      throw ArgumentError('Invalid currency/rate reference');
    }
    final converted = checkedToInt(
      divRounded(
        BigInt.from(amount.amountMinor) *
            BigInt.from(rate['rate_nano']! as int) *
            BigInt.from(10).pow(te),
        BigInt.from(1000000000) * BigInt.from(10).pow(fe),
        p.rounding,
      ),
    );
    if (converted <= 0) throw ArgumentError('FX rounded leg is not positive');
    return FxConversion(converted, rate['id']! as String);
  }
}

/// Five statutory foreign-currency revaluation modes (`ADR-023`).
enum FxRevalMode {
  /// Immediate spot revaluation in both BU and NU (e.g. currency cash/bank).
  monetarySpot('monetary_spot'),

  /// BU revalued at reporting date; NU deferred until partial/full settlement.
  monetaryDeferredTax('monetary_deferred_nu'),

  /// Contract-driven mode (e.g. conventional units / UE contracts): revalues
  /// payable/receivable in BU and realizes NU on settlement without revaluing
  /// seller's accrued VAT.
  contractDriven('contract_driven'),

  /// Foreign-currency difference posted to capital reserve (CTA / OCI channel).
  netForeignInvestment('net_foreign_investment'),

  /// Non-monetary items / advances carried at historical rate (`0` reval).
  nonMonetaryHistorical('non_monetary_historical');

  const FxRevalMode(this.wireName);

  /// Persisted wire value on `fin_account_version.fx_reval_mode`.
  final String wireName;

  /// Parses wire name back to [FxRevalMode].
  static FxRevalMode parse(String value) => switch (value) {
    'monetary_spot' => FxRevalMode.monetarySpot,
    'monetary_deferred_nu' => FxRevalMode.monetaryDeferredTax,
    'contract_driven' => FxRevalMode.contractDriven,
    'net_foreign_investment' => FxRevalMode.netForeignInvestment,
    'non_monetary_historical' => FxRevalMode.nonMonetaryHistorical,
    _ => throw ArgumentError.value(value, 'value', 'Unknown FX reval mode'),
  };
}

/// Valid unit scales for quoted FX rates (`1`, `10`, `100`, `1000`).
const Set<int> validFxUnitScales = {1, 10, 100, 1000};

/// Input monetary position lot for [FxRevaluation.evaluateLot].
final class FxRevalLot {
  /// Captures the signed foreign balance, current BU/NU functional carrying
  /// amounts, and rate parameters (`rateNano` per `unitScale`).
  const FxRevalLot({
    required this.lotId,
    required this.mode,
    required this.foreignBalanceMinor,
    required this.currentBuBaseMinor,
    required this.currentNuBaseMinor,
    required this.rateNano,
    this.unitScale = 1,
    this.foreignMinorExponent = 2,
    this.functionalMinorExponent = 2,
    this.isSettlementEvent = false,
    this.settledForeignMinor = 0,
    this.isTaxSystemNoFxNu = false,
    this.contractIsFixedRub = false,
    this.sellerVatAccruedMinor = 0,
    this.rounding = RoundingMode.halfUp,
  });

  /// Stable lot / open-item identifier.
  final String lotId;

  /// Revaluation mode.
  final FxRevalMode mode;

  /// Signed remaining foreign-currency balance in minor units (negative denotes
  /// a liability / credit balance; `0` denotes full payoff).
  final int foreignBalanceMinor;

  /// Current signed BU carrying amount in functional minor units.
  final int currentBuBaseMinor;

  /// Current signed NU carrying amount in functional minor units.
  final int currentNuBaseMinor;

  /// Positive exchange rate in nano units (`10^9`) per [unitScale] major units
  /// of the foreign currency.
  final int rateNano;

  /// Rate quotation scale (`1`, `10`, `100`, or `1000`).
  final int unitScale;

  /// Foreign currency minor exponent (e.g. `2` for cents).
  final int foreignMinorExponent;

  /// Functional currency minor exponent (e.g. `2` for kopecks).
  final int functionalMinorExponent;

  /// True when triggered by a partial or full settlement rather than a
  /// period-end reporting date.
  final bool isSettlementEvent;

  /// Signed foreign amount being settled in this event (same sign as the
  /// pre-settlement balance; used by deferred-NU / contract-driven modes).
  final int settledForeignMinor;

  /// True when the taxpayer's tax regime ignores FX revaluation in NU (e.g.
  /// simplified cash-basis tax regime).
  final bool isTaxSystemNoFxNu;

  /// For [FxRevalMode.contractDriven]: true when the contract fixes a static
  /// functional-currency exchange rate (no revaluation).
  final bool contractIsFixedRub;

  /// Seller's previously accrued VAT in functional currency; preserved
  /// untouched (`delta == 0`) under [FxRevalMode.contractDriven].
  final int sellerVatAccruedMinor;

  /// Exact integer rounding mode.
  final RoundingMode rounding;
}

/// Pure integer revaluation verdict for one [FxRevalLot].
final class FxRevalOutcome {
  /// All monetary outputs are exact `int` minor units (no floating point).
  const FxRevalOutcome({
    required this.lotId,
    required this.mode,
    required this.targetBuBaseMinor,
    required this.buDeltaMinor,
    required this.nuDeltaMinor,
    required this.deferredNuDeltaMinor,
    required this.vatAdjustmentMinor,
    required this.pbu18Origin,
    this.taxDiffCode,
  });

  /// Lot identifier.
  final String lotId;

  /// Revaluation mode applied.
  final FxRevalMode mode;

  /// Target signed BU functional carrying value after revaluation.
  final int targetBuBaseMinor;

  /// Signed BU FX difference (`targetBuBaseMinor - currentBuBaseMinor`).
  final int buDeltaMinor;

  /// Signed NU FX difference recognized immediately in tax accounting.
  final int nuDeltaMinor;

  /// Signed unrealized NU FX difference deferred until settlement (for
  /// [FxRevalMode.monetaryDeferredTax] / [FxRevalMode.contractDriven]).
  final int deferredNuDeltaMinor;

  /// Always `0` for seller's accrued VAT under [FxRevalMode.contractDriven].
  final int vatAdjustmentMinor;

  /// Target deferred-tax channel (`'pnl_99'` or `'oci_83'` for CTA).
  final String pbu18Origin;

  /// Optional tax-difference code (`'TEMP_CARRYING_DIFF'` when BU != NU).
  final String? taxDiffCode;
}

/// Exact integer foreign-currency revaluation engine (`BigInt` + `rate_nano` +
/// `unit_scale`, zero floating point) covering all 5 [FxRevalMode] profiles.
final class FxRevaluation {
  /// Creates a pure integer FX revaluation engine.
  const FxRevaluation();

  /// Converts a signed foreign minor-unit amount [foreignMinor] to signed
  /// functional minor units using `BigInt`, `rateNano` (`10^9`), and
  /// `unitScale` (`1 | 10 | 100 | 1000`):
  ///
  /// `B = divRounded(foreignMinor * rateNano * 10^e_func, `
  /// `unitScale * 10^(9 + e_fx), rounding)`.
  static int convertSigned({
    required int foreignMinor,
    required int rateNano,
    int unitScale = 1,
    int foreignMinorExponent = 2,
    int functionalMinorExponent = 2,
    RoundingMode rounding = RoundingMode.halfUp,
  }) {
    if (!validFxUnitScales.contains(unitScale)) {
      throw ArgumentError.value(
        unitScale,
        'unitScale',
        'Must be one of 1, 10, 100, 1000',
      );
    }
    if (rateNano <= 0) {
      throw ArgumentError.value(rateNano, 'rateNano', 'Must be positive');
    }
    if (foreignMinorExponent < 0 ||
        foreignMinorExponent > 18 ||
        functionalMinorExponent < 0 ||
        functionalMinorExponent > 18) {
      throw ArgumentError('Currency exponent out of range 0..18');
    }
    if (foreignMinor == 0) return 0;
    final num =
        BigInt.from(foreignMinor) *
        BigInt.from(rateNano) *
        BigInt.from(10).pow(functionalMinorExponent);
    final den =
        BigInt.from(unitScale) *
        BigInt.from(nanoScale) *
        BigInt.from(10).pow(foreignMinorExponent);
    return checkedToInt(divRounded(num, den, rounding));
  }

  /// Evaluates a single [FxRevalLot] across all 5 statutory revaluation modes.
  FxRevalOutcome evaluateLot(FxRevalLot lot) {
    if (!validFxUnitScales.contains(lot.unitScale)) {
      throw ArgumentError.value(
        lot.unitScale,
        'unitScale',
        'Must be one of 1, 10, 100, 1000',
      );
    }
    if (lot.rateNano <= 0) {
      throw ArgumentError.value(lot.rateNano, 'rateNano', 'Must be positive');
    }

    if (lot.mode == FxRevalMode.nonMonetaryHistorical ||
        (lot.mode == FxRevalMode.contractDriven && lot.contractIsFixedRub)) {
      return FxRevalOutcome(
        lotId: lot.lotId,
        mode: lot.mode,
        targetBuBaseMinor: lot.currentBuBaseMinor,
        buDeltaMinor: 0,
        nuDeltaMinor: 0,
        deferredNuDeltaMinor: 0,
        vatAdjustmentMinor: 0,
        pbu18Origin: 'pnl_99',
      );
    }

    final targetBu = convertSigned(
      foreignMinor: lot.foreignBalanceMinor,
      rateNano: lot.rateNano,
      unitScale: lot.unitScale,
      foreignMinorExponent: lot.foreignMinorExponent,
      functionalMinorExponent: lot.functionalMinorExponent,
      rounding: lot.rounding,
    );
    final buDelta = checkedToInt(
      BigInt.from(targetBu) - BigInt.from(lot.currentBuBaseMinor),
    );

    switch (lot.mode) {
      case FxRevalMode.nonMonetaryHistorical:
        return FxRevalOutcome(
          lotId: lot.lotId,
          mode: lot.mode,
          targetBuBaseMinor: lot.currentBuBaseMinor,
          buDeltaMinor: 0,
          nuDeltaMinor: 0,
          deferredNuDeltaMinor: 0,
          vatAdjustmentMinor: 0,
          pbu18Origin: 'pnl_99',
        );

      case FxRevalMode.monetarySpot:
        final nuDelta = lot.isTaxSystemNoFxNu ? 0 : buDelta;
        return FxRevalOutcome(
          lotId: lot.lotId,
          mode: lot.mode,
          targetBuBaseMinor: targetBu,
          buDeltaMinor: buDelta,
          nuDeltaMinor: nuDelta,
          deferredNuDeltaMinor: 0,
          vatAdjustmentMinor: 0,
          pbu18Origin: 'pnl_99',
          taxDiffCode: buDelta != nuDelta ? 'TEMP_CARRYING_DIFF' : null,
        );

      case FxRevalMode.monetaryDeferredTax:
      case FxRevalMode.contractDriven:
        if (lot.isTaxSystemNoFxNu) {
          return FxRevalOutcome(
            lotId: lot.lotId,
            mode: lot.mode,
            targetBuBaseMinor: targetBu,
            buDeltaMinor: buDelta,
            nuDeltaMinor: 0,
            deferredNuDeltaMinor: 0,
            vatAdjustmentMinor: 0,
            pbu18Origin: 'pnl_99',
          );
        }
        if (!lot.isSettlementEvent) {
          // Reporting-date revaluation: BU revalued, NU deferred until payoff.
          return FxRevalOutcome(
            lotId: lot.lotId,
            mode: lot.mode,
            targetBuBaseMinor: targetBu,
            buDeltaMinor: buDelta,
            nuDeltaMinor: 0,
            deferredNuDeltaMinor: checkedToInt(
              BigInt.from(targetBu) - BigInt.from(lot.currentNuBaseMinor),
            ),
            vatAdjustmentMinor: 0,
            pbu18Origin: 'pnl_99',
            taxDiffCode: buDelta != 0 ? 'TEMP_CARRYING_DIFF' : null,
          );
        }
        // Settlement event: realize proportional NU difference for the settled
        // slice (`settledForeignMinor` out of pre-settlement total).
        final preSettlementForeign = checkedToInt(
          BigInt.from(lot.foreignBalanceMinor) +
              BigInt.from(lot.settledForeignMinor),
        );
        final int nuRealized;
        if (lot.settledForeignMinor == 0 || preSettlementForeign == 0) {
          nuRealized = checkedToInt(
            BigInt.from(targetBu) - BigInt.from(lot.currentNuBaseMinor),
          );
        } else {
          final settledAtPayRate = convertSigned(
            foreignMinor: lot.settledForeignMinor,
            rateNano: lot.rateNano,
            unitScale: lot.unitScale,
            foreignMinorExponent: lot.foreignMinorExponent,
            functionalMinorExponent: lot.functionalMinorExponent,
            rounding: lot.rounding,
          );
          final nuHistoricalSettled =
              lot.foreignBalanceMinor == 0
              ? lot.currentNuBaseMinor
              : checkedToInt(
                  divRounded(
                    BigInt.from(lot.currentNuBaseMinor) *
                        BigInt.from(lot.settledForeignMinor),
                    BigInt.from(preSettlementForeign),
                    lot.rounding,
                  ),
                );
          nuRealized = checkedToInt(
            BigInt.from(settledAtPayRate) - BigInt.from(nuHistoricalSettled),
          );
        }
        final remainingNuBase = lot.foreignBalanceMinor == 0
            ? 0
            : checkedToInt(
                BigInt.from(lot.currentNuBaseMinor) -
                    (preSettlementForeign == 0
                        ? BigInt.zero
                        : divRounded(
                            BigInt.from(lot.currentNuBaseMinor) *
                                BigInt.from(lot.settledForeignMinor),
                            BigInt.from(preSettlementForeign),
                            lot.rounding,
                          )),
              );
        return FxRevalOutcome(
          lotId: lot.lotId,
          mode: lot.mode,
          targetBuBaseMinor: targetBu,
          buDeltaMinor: buDelta,
          nuDeltaMinor: nuRealized,
          deferredNuDeltaMinor: checkedToInt(
            BigInt.from(targetBu) - BigInt.from(remainingNuBase),
          ),
          vatAdjustmentMinor: 0,
          pbu18Origin: 'pnl_99',
          taxDiffCode: buDelta != nuRealized ? 'TEMP_CARRYING_DIFF' : null,
        );

      case FxRevalMode.netForeignInvestment:
        return FxRevalOutcome(
          lotId: lot.lotId,
          mode: lot.mode,
          targetBuBaseMinor: targetBu,
          buDeltaMinor: buDelta,
          nuDeltaMinor: 0,
          deferredNuDeltaMinor: buDelta,
          vatAdjustmentMinor: 0,
          pbu18Origin: 'oci_83',
          taxDiffCode: buDelta != 0 ? 'TEMP_CARRYING_DIFF' : null,
        );
    }
  }

  /// Evaluates a batch of [FxRevalLot]s synchronously with exact integers.
  Result<List<FxRevalOutcome>> evaluateLots(Iterable<FxRevalLot> lots) {
    try {
      return Result.ok(List.unmodifiable(lots.map(evaluateLot)));
      // ArgumentError / MoneyOverflowError map to controlled ValidationFailure.
      // ignore: avoid_catching_errors
    } on ArgumentError catch (e) {
      return Result.failure(ValidationFailure(message: e.message.toString()));
      // MoneyOverflowError maps to a controlled ValidationFailure.
      // ignore: avoid_catching_errors
    } on MoneyOverflowError catch (e) {
      return Result.failure(ValidationFailure(message: e.toString()));
    }
  }

  /// Evaluates [lots] asynchronously with exact `BigInt` arithmetic.
  /// Calling with omitted [lots] preserves v1's controlled refusal code.
  Future<Result<List<FxRevalOutcome>>> revalue([
    Iterable<FxRevalLot>? lots,
  ]) async {
    if (lots == null) {
      return Result.failure(
        ValidationFailure(
          code: 'unsupported.fx_revaluation',
          message: 'FX revaluation requires explicit lots',
        ),
      );
    }
    return evaluateLots(lots);
  }
}
