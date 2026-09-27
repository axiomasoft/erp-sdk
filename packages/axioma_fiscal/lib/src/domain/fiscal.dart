import 'dart:convert';

import 'package:axioma_fiscal/src/domain/device.dart';

import 'package:axioma_utils/axioma_utils.dart';

/// Jurisdiction-neutral receipt operation.
enum ReceiptKind {
  /// Receipt of funds.
  income,

  /// Return referencing an original receipt.
  incomeReturn,

  /// Authorized correction.
  correction,

  /// Return correction.
  correctionReturn,
}

/// Jurisdiction-neutral payment fact; acquiring is a separate subsystem.
enum PayKind {
  /// Cash fact.
  cash,

  /// Confirmed electronic payment fact.
  electronic,

  /// Prepayment offset.
  prepaid,

  /// Credit fact.
  credit,

  /// Another registered payment fact.
  other,
}

/// Exact item quantities and integer minor-unit tax-inclusive prices.
final class ChargeItem {
  /// Deeply freezes country case data using the shared canonical JSON contract.
  ChargeItem({
    required this.title,
    required this.unitPrice,
    required this.qty,
    this.taxRuleHint,
    this.markingCode,
    Map<String, Object?> caseFields = const {},
  }) : _caseJson = CanonicalJson.canonicalize(caseFields) {
    if (title.isEmpty ||
        title.length > 512 ||
        unitPrice.amountMinor < 0 ||
        qty.valueNano <= 0 ||
        qty.unitCode.isEmpty ||
        _caseJson.length > 4096) {
      throw ArgumentError('Invalid fiscal charge');
    }
    totalMinor;
  }

  /// Human receipt line title; never copied to telemetry.
  final String title;

  /// Tax-inclusive price in currency minor units.
  final Money unitPrice;

  /// Exact fixed-point quantity.
  final Quantity qty;

  /// Optional content hint, never a caller-selected rate.
  final String? taxRuleHint;

  /// Country marking data; never copied to telemetry.
  final String? markingCode;
  final String _caseJson;

  /// Detached adapter case fields.
  Map<String, Object?> get caseFields =>
      Map<String, Object?>.from(jsonDecode(_caseJson) as Map);

  /// Round half-up only once at the line total, using checked integer
  /// arithmetic.
  int get totalMinor => checkedToInt(
    (BigInt.from(unitPrice.amountMinor) * BigInt.from(qty.valueNano) +
            BigInt.from(500000000)) ~/
        BigInt.from(1000000000),
  );

  /// Generic stable snapshot.
  Map<String, Object?> toJson() => {
    'title': title,
    'unitPriceMinor': unitPrice.amountMinor,
    'currency': unitPrice.currencyCode,
    'qtyNano': qty.valueNano,
    'measureUnit': qty.unitCode,
    'taxRuleHint': taxRuleHint,
    'markingCode': markingCode,
    'caseFields': caseFields,
  };
}

/// Immutable already-confirmed payment fact.
final class PayItem {
  /// Money is never expressed through doubles.
  const PayItem(this.kind, this.amount);

  /// Generic payment class.
  final PayKind kind;

  /// Confirmed amount in minor units.
  final Money amount;

  /// Stable payment snapshot.
  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'amountMinor': amount.amountMinor,
    'currency': amount.currencyCode,
  };
}

/// Generic business snapshot; country mappings belong to an adapter.
final class NormalizedReceipt {
  /// Validates balanced payment facts before tax enrichment or device I/O.
  NormalizedReceipt({
    required this.orgId,
    required this.kind,
    required Iterable<ChargeItem> items,
    required Iterable<PayItem> payments,
    required this.businessDate,
    this.regimeCode,
    Map<String, Object?> correction = const {},
    Map<String, Object?> customer = const {},
  }) : items = List.unmodifiable(items),
       payments = List.unmodifiable(payments),
       _correction = CanonicalJson.canonicalize(correction),
       _customer = CanonicalJson.canonicalize(customer) {
    Ulid.parse(orgId);
    if (this.items.isEmpty ||
        this.items.length > 100 ||
        this.payments.isEmpty ||
        this.payments.length > 16 ||
        _customer.length > 4096 ||
        _correction.length > 4096) {
      throw ArgumentError('Invalid fiscal receipt shape');
    }
    final currencies = {
      ...this.items.map((i) => i.unitPrice.currencyCode),
      ...this.payments.map((p) => p.amount.currencyCode),
    };
    if (currencies.length != 1 ||
        this.payments.any((p) => p.amount.amountMinor < 0) ||
        this.payments.fold<BigInt>(
              BigInt.zero,
              (a, p) => a + BigInt.from(p.amount.amountMinor),
            ) !=
            BigInt.from(totalMinor) ||
        ((kind == ReceiptKind.correction ||
                kind == ReceiptKind.correctionReturn) &&
            correction.isEmpty)) {
      throw ArgumentError('Unbalanced or incomplete fiscal receipt');
    }
  }

  /// Fixed tenant business ownership.
  final String orgId;

  /// Operation selected by an authorized human command.
  final ReceiptKind kind;

  /// Immutable charge list.
  final List<ChargeItem> items;

  /// Confirmed payment facts, independent of printing.
  final List<PayItem> payments;

  /// Explicit date for tax version selection.
  final BusinessDate businessDate;

  /// Optional regime hint; actual regime is resolved as-of.
  final String? regimeCode;
  final String _correction;
  final String _customer;

  /// Currency shared by all amounts.
  String get currency => items.first.unitPrice.currencyCode;

  /// Checked sum of rounded line totals.
  int get totalMinor => checkedToInt(
    items.fold<BigInt>(
      BigInt.zero,
      (sum, i) => sum + BigInt.from(i.totalMinor),
    ),
  );

  /// Stable generic snapshot persisted separately from prepared driver parts.
  Map<String, Object?> toJson() => {
    'orgId': orgId,
    'kind': kind.name,
    'businessDate': businessDate.toString(),
    'regimeCode': regimeCode,
    'items': items.map((i) => i.toJson()).toList(),
    'payments': payments.map((p) => p.toJson()).toList(),
    'correction': jsonDecode(_correction),
    'customer': jsonDecode(_customer),
  };
}

/// Exact immutable country-prepared part; core never interprets country tags.
final class PreparedFiscalPart {
  /// Copies wire tags; each part carries one resolved regime and tax
  /// provenance.
  PreparedFiscalPart({
    required this.regimeCode,
    required this.totalMinor,
    required Map<String, Object?> payload,
    required Iterable<String> calculationIds,
  }) : _payload = CanonicalJson.canonicalize(payload),
       calculationIds = List.unmodifiable(calculationIds) {
    if (regimeCode.isEmpty ||
        totalMinor < 0 ||
        _payload.length > 262144 ||
        this.calculationIds.isEmpty) {
      throw ArgumentError('Invalid prepared fiscal part');
    }
    for (final id in this.calculationIds) {
      Ulid.parse(id);
    }
  }

  /// Reconstructs the exact previously prepared data, without recalculation.
  factory PreparedFiscalPart.fromJson(Map<String, Object?> json) =>
      PreparedFiscalPart(
        regimeCode: json['regimeCode']! as String,
        totalMinor: json['totalMinor']! as int,
        payload: Map<String, Object?>.from(json['payload']! as Map),
        calculationIds: (json['calculationIds']! as List).cast<String>(),
      );

  /// Content-resolved regime identity, never a tax enum.
  final String regimeCode;

  /// Integer part total.
  final int totalMinor;

  /// Persisted authoritative tax calculation identities.
  final List<String> calculationIds;
  final String _payload;

  /// Detached driver data.
  Map<String, Object?> get payload =>
      Map<String, Object?>.from(jsonDecode(_payload) as Map);

  /// Portable immutable part.
  Map<String, Object?> toJson() => {
    'regimeCode': regimeCode,
    'totalMinor': totalMinor,
    'payload': payload,
    'calculationIds': calculationIds,
  };
}

/// Device identity survives timeouts/restarts and never changes on retry.
final class FiscalReceiptIdentity {
  /// Binds business key, exact content, device revision and monetary semantics.
  const FiscalReceiptIdentity({
    required this.operationKey,
    required this.hash,
    required this.kind,
    required this.totalMinor,
    required this.currency,
  });

  /// Stable per-part business key.
  final String operationKey;

  /// Exact prepared driver content hash.
  final String hash;

  /// Generic fiscal operation.
  final ReceiptKind kind;

  /// Exact minor total.
  final int totalMinor;

  /// ISO currency identity.
  final String currency;

  /// Stable identity used by device evidence/reconciliation.
  Map<String, Object?> toJson() => {
    'operationKey': operationKey,
    'hash': hash,
    'kind': kind.name,
    'totalMinor': totalMinor,
    'currency': currency,
  };

  /// All fields must match; equal amount alone is insufficient.
  bool matches(FiscalReceiptIdentity other) =>
      CanonicalJson.canonicalize(toJson()) ==
      CanonicalJson.canonicalize(other.toJson());
}

/// Registered country wire part with jurisdiction-neutral reconciliation
/// identity.
final class DriverReceipt {
  /// Keeps the original identity and frozen country data together.
  const DriverReceipt(this.identity, this.part);

  /// Business operation and exact content identity.
  final FiscalReceiptIdentity identity;

  /// Country-prepared driver payload.
  final PreparedFiscalPart part;
}

/// Fiscal attempt result; unknown is never interpreted as no-effect.
sealed class FiscalOutcome {
  const FiscalOutcome();
}

/// Device durably registered this exact receipt.
final class FiscalConfirmed extends FiscalOutcome {
  /// Requires exact receipt identity and device evidence.
  const FiscalConfirmed({
    required this.identity,
    required this.fiscalDocNumber,
    required this.fiscalSign,
    required this.deviceTime,
  });

  /// Evidence binding to the intended operation.
  final FiscalReceiptIdentity identity;

  /// Fiscal document number.
  final String fiscalDocNumber;

  /// Fiscal sign.
  final String fiscalSign;

  /// Device-authoritative commit instant.
  final DateTime deviceTime;

  /// Durable response evidence.
  Map<String, Object?> toJson() => {
    'identity': identity.toJson(),
    'fiscalDocNumber': fiscalDocNumber,
    'fiscalSign': fiscalSign,
    'deviceTime': deviceTime.toIso8601String(),
  };
}

/// Driver proved that this attempt had no effect.
final class FiscalRejected extends FiscalOutcome {
  /// Safe rejection is permitted only with a no-effect guarantee from driver.
  const FiscalRejected(this.code, {required this.retriable});

  /// Stable safe driver error code.
  final String code;

  /// Whether a scheduled identical retry is safe.
  final bool retriable;
}

/// Timeout or failure after submit may have committed on the device.
final class FiscalUncertain extends FiscalOutcome {
  /// A machine code, never raw error content.
  const FiscalUncertain(this.reason);

  /// Reason requiring device evidence.
  final String reason;
}

/// Reconciliation evidence provided by the actual bound device.
sealed class FiscalQueryResult {
  const FiscalQueryResult();
}

/// Exact receipt found in the fiscal device journal.
final class FiscalReceiptFound extends FiscalQueryResult {
  /// Contains complete confirmed identity evidence.
  const FiscalReceiptFound(this.receipt);

  /// Device-authoritative result.
  final FiscalConfirmed receipt;
}

/// Complete device evidence proves that the operation did not commit.
final class FiscalReceiptAbsent extends FiscalQueryResult {
  /// Must only be returned by a driver capable of proving absence.
  const FiscalReceiptAbsent(this.identity);

  /// Exact operation whose absence is proven.
  final FiscalReceiptIdentity identity;
}

/// Device unavailable, foreign document, or ambiguous receipt mapping.
final class FiscalReceiptUnknown extends FiscalQueryResult {
  /// Blind retry remains forbidden.
  const FiscalReceiptUnknown();
}

/// Evolvable driver contract. One binding represents one physical registrar.
abstract class FiscalDriver {
  /// Enrolled immutable device ID.
  String get deviceId;

  /// Pinned driver build/config revision, checked before each send/reconcile.
  String get revision;

  /// Host controls the reviewed device lifecycle; absent capabilities fail
  /// closed.
  Future<void> connect() async =>
      throw UnsupportedError('Device lifecycle unavailable');

  /// Releases the host-configured device session.
  Future<void> disconnect() async =>
      throw UnsupportedError('Device lifecycle unavailable');

  /// Fresh physical device evidence, serialized with registrations by the
  /// service.
  Future<FiscalDeviceStatus> status() async =>
      throw UnsupportedError('Device status unavailable');

  /// A distinct shift/report effect with its original durable command identity.
  Future<FiscalShiftOutcome> shift(FiscalShiftCommand command) async =>
      const FiscalShiftNoEffect('shift_unsupported', retriable: false);

  /// Fail-closed default; mere open/closed status is insufficient to reconcile.
  Future<FiscalShiftQuery> queryShift(FiscalShiftCommand command) async =>
      const FiscalShiftUnknown();

  /// Nonclosing report; device evidence, never an inferred receipt
  /// confirmation.
  Future<Map<String, Object?>> xReport() async =>
      throw UnsupportedError('Report unavailable');

  /// Optional marking verification; a marked item requires actual allowed
  /// evidence.
  Future<FiscalMarkingDecision> verifyMarking(String code) async =>
      FiscalMarkingDecision.unavailable;

  /// Context-aware preflight for the exact country-prepared part. Legacy
  /// drivers keep their existing per-code verifier through this default.
  Future<FiscalMarkingDecision> verifyReceiptMarking(
    DriverReceipt receipt,
    Iterable<String> codes,
  ) async {
    for (final code in codes) {
      final decision = await verifyMarking(code);
      if (decision != FiscalMarkingDecision.allowed) return decision;
    }
    return FiscalMarkingDecision.allowed;
  }

  /// Sends country-prepared data; cannot be assumed idempotent.
  Future<FiscalOutcome> registerReceipt(DriverReceipt receipt);

  /// Default fail-closed reconciliation for drivers without exact evidence.
  Future<FiscalQueryResult> queryReceipt(
    FiscalReceiptIdentity identity,
  ) async => const FiscalReceiptUnknown();
}

/// Country adapter obtains rates/regimes exclusively through the tax owner.
// Named evolvable country adapter port shared by real tax bridge and CI driver.
// ignore: one_member_abstracts
abstract class FiscalPreparer {
  /// Returns immutable resolved/split parts with persisted calculation IDs.
  Future<List<PreparedFiscalPart>> prepare(NormalizedReceipt receipt);
}
