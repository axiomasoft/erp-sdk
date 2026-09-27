import 'package:axioma_utils/axioma_utils.dart';
import 'package:decimal/decimal.dart';

/// Exact raw captured at one authoritative rounding step, before trace floor.
final class TaxEmission {
  /// Preserves canonical decimal precision independently of diagnostic trace.
  TaxEmission({
    required this.ruleVersionId,
    required this.taxCode,
    required this.roundingStepSeq,
    required String rawDecimal,
    required this.emittedMinor,
    required this.currencyCode,
    required this.effectiveDate,
    this.partyId,
  }) : rawDecimal = Decimal.parse(rawDecimal).toString() {
    checkedToInt(BigInt.from(emittedMinor));
    if (ruleVersionId.isEmpty || taxCode.isEmpty || roundingStepSeq < 0) {
      throw ArgumentError('Invalid emission identity');
    }
  }

  /// Frozen content rule version.
  final String ruleVersionId;

  /// Content-defined tax identity.
  final String taxCode;

  /// Corresponding rounding step in the unchanged ten-field trace.
  final int roundingStepSeq;

  /// Exact unrounded minor units.
  final String rawDecimal;

  /// Authoritative rounded minor-unit contribution.
  final int emittedMinor;

  /// Functional currency of the facts.
  final String currencyCode;

  /// Person attribution for per-line split rules.
  final String? partyId;

  /// Rule-selected business date.
  final BusinessDate effectiveDate;

  /// Portable journal representation; not part of trace hash or snapshot v1.
  Map<String, Object?> toJson() => {
    'ruleVersionId': ruleVersionId,
    'taxCode': taxCode,
    'roundingStepSeq': roundingStepSeq,
    'rawDecimal': rawDecimal,
    'emittedMinor': emittedMinor,
    'currencyCode': currencyCode,
    'partyId': partyId,
    'effectiveDate': effectiveDate.toString(),
  };
}
