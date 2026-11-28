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

/// Version 1.1 contract explicitly unsupported; v1 never writes fake entries.
final class FxRevaluation {
  /// No storage capability is needed for an unsupported operation.
  const FxRevaluation();

  /// Controlled refusal, with no journal or projection effects.
  Future<Result<Never>> revalue() => Future.value(
    Result.failure(
      ValidationFailure(
        code: 'unsupported.fx_revaluation',
        message: 'FX revaluation requires v1.1',
      ),
    ),
  );
}
