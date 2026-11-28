import 'package:axioma_fiscal/src/domain/fiscal.dart';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Versioned reviewed country/driver dictionaries; tax rates themselves are
/// content.
final class RuFfdMapping {
  /// Unknown rates/regimes/units fail closed; no nearest-code fallback exists.
  RuFfdMapping({
    required this.version,
    required Map<String, int> regimes,
    required Map<String, int> measures,
    required Map<int, int> rateCodes,
    required this.noTaxCode,
    required this.defaultSubject,
    required this.defaultMethod,
    required Iterable<int> subjects,
    required Iterable<int> methods,
  }) : regimes = Map.unmodifiable(regimes),
       measures = Map.unmodifiable(measures),
       rateCodes = Map.unmodifiable(rateCodes),
       subjects = Set.unmodifiable(subjects),
       methods = Set.unmodifiable(methods) {
    if (version.isEmpty ||
        this.regimes.isEmpty ||
        this.measures.isEmpty ||
        !this.subjects.contains(defaultSubject) ||
        !this.methods.contains(defaultMethod)) {
      throw ArgumentError('Invalid reviewed FFD dictionary');
    }
  }

  /// Pinned country mapping build/hash, stored with each part.
  final String version;

  /// Content regime code to country tag value.
  final Map<String, int> regimes;

  /// Canonical quantity measure to country tag value.
  final Map<String, int> measures;

  /// Resolved nano rates to country driver values; not a rate selection policy.
  final Map<int, int> rateCodes;

  /// Distinct code for no tax, preserving null versus zero rate.
  final int noTaxCode;

  /// Reviewed country default item subject.
  final int defaultSubject;

  /// Reviewed country default settlement method.
  final int defaultMethod;

  /// Closed allowed item subjects.
  final Set<int> subjects;

  /// Closed allowed settlement methods.
  final Set<int> methods;
}

/// Real resolver/calculate/persistence bridge; country core cannot invent
/// rates.
final class RuFfdPreparer extends FiscalPreparer {
  /// The host fact collector owns as-of organization profile and fresh
  /// accumulators.
  RuFfdPreparer({
    required this.resolver,
    required this.calculations,
    required this.collectFacts,
    required this.mapping,
    required this.taxCode,
  });

  /// Sole rule version resolver.
  final TaxRuleResolver resolver;

  /// Authoritative calculation trace persistence.
  final TaxCalculationRepository calculations;

  /// One exact line's facts with currency scale and compound accumulator keys.
  final Future<TaxFacts> Function(
    NormalizedReceipt receipt,
    ChargeItem item,
    int index,
  )
  collectFacts;

  /// Pinned country dictionaries.
  final RuFfdMapping mapping;

  /// Reviewed VAT identity in the installed content set.
  final String taxCode;

  @override
  Future<List<PreparedFiscalPart>> prepare(NormalizedReceipt receipt) async {
    final groups = <String, List<Map<String, Object?>>>{};
    final idsByRegime = <String, List<String>>{};
    for (final (index, item) in receipt.items.indexed) {
      final facts = await collectFacts(receipt, item, index);
      if (facts.orgId != receipt.orgId ||
          facts.dates.docDate != receipt.businessDate ||
          facts.lines.length != 1 ||
          facts.lines.single.amount.currencyCode != receipt.currency ||
          facts.minorPerMajor == null ||
          facts.minorPerMajor! <= 0 ||
          facts.regimeCode == null ||
          (receipt.regimeCode != null &&
              facts.regimeCode != receipt.regimeCode) ||
          !mapping.regimes.containsKey(facts.regimeCode)) {
        throw StateError('Invalid as-of fiscal tax facts');
      }
      final ruleset = await resolver.resolve(
        dates: facts.dates,
        jurisdictionId: facts.jurisdictionId,
        context: facts,
        regimeCode: facts.regimeCode,
      );
      final selected = ruleset.rules
          .where((r) => r.taxCode == taxCode)
          .toList();
      if (selected.isEmpty) {
        throw StateError('Missing authoritative fiscal tax content');
      }
      final exempt = selected.every((r) => r.kind == RuleKind.exemption);
      if (!exempt && selected.any((r) => r.kind == RuleKind.exemption)) {
        throw StateError('Ambiguous fiscal exemption content');
      }
      final result = calculate(ruleset: ruleset, facts: facts);
      final rateSteps = result.trace.steps.where(
        (s) => s.taxCode == taxCode && s.rateNano != null,
      );
      final rates = rateSteps.map((s) => s.rateNano!).toSet();
      if (rates.length > 1 || result.emissions == null) {
        throw StateError('Fiscal line has ambiguous rate or legacy tax output');
      }
      if ((!exempt && rates.isEmpty) ||
          (exempt && (result.amountsPerTax[taxCode]?.amountMinor ?? 0) != 0)) {
        throw StateError('Unproven fiscal tax/exemption result');
      }
      final rate = exempt ? null : rates.singleOrNull;
      final taxAmount = result.amountsPerTax[taxCode]?.amountMinor;
      if ((rate != null && !mapping.rateCodes.containsKey(rate)) ||
          (taxAmount != null &&
              (taxAmount < 0 || taxAmount > item.totalMinor))) {
        throw StateError('Unsupported fiscal tax mapping');
      }
      final unit = mapping.measures[item.qty.unitCode];
      final subject =
          item.caseFields['payment.subject'] ?? mapping.defaultSubject;
      final method = item.caseFields['payment.method'] ?? mapping.defaultMethod;
      if (unit == null ||
          subject is! int ||
          method is! int ||
          !mapping.subjects.contains(subject) ||
          !mapping.methods.contains(method) ||
          item.caseFields.keys.any(
            (k) => !const {'payment.subject', 'payment.method'}.contains(k),
          )) {
        throw StateError('Unsupported FFD unit/case field');
      }
      final calculationId = await calculations.save(
        facts: facts,
        result: result,
      );
      final regime = facts.regimeCode!;
      idsByRegime.putIfAbsent(regime, () => []).add(calculationId);
      groups.putIfAbsent(regime, () => []).add({
        'title': item.title,
        'unitPriceMinor': item.unitPrice.amountMinor,
        'qtyNano': item.qty.valueNano,
        'totalMinor': item.totalMinor,
        'taxAmountMinor': taxAmount,
        'taxCode': rate == null ? mapping.noTaxCode : mapping.rateCodes[rate],
        'rateNano': rate,
        'calculationId': calculationId,
        'tags': {
          '1212': subject,
          '1214': method,
          '2108': unit,
          if (item.markingCode != null) '1163': item.markingCode,
        },
      });
    }
    final regimes = groups.keys.toList()..sort();
    final totals = regimes
        .map(
          (r) => checkedToInt(
            groups[r]!.fold<BigInt>(
              BigInt.zero,
              (sum, line) => sum + BigInt.from(line['totalMinor']! as int),
            ),
          ),
        )
        .toList();
    final allocations = <List<int>>[];
    for (final payment in receipt.payments) {
      final amounts = <int>[];
      var remaining = payment.amount.amountMinor;
      for (var i = 0; i < regimes.length; i++) {
        final proportional = receipt.totalMinor == 0
            ? 0
            : checkedToInt(
                divRounded(
                  BigInt.from(payment.amount.amountMinor) *
                      BigInt.from(totals[i]),
                  BigInt.from(receipt.totalMinor),
                  RoundingMode.halfUp,
                ),
              );
        final amount = i == regimes.length - 1
            ? remaining
            : proportional > remaining
            ? remaining
            : proportional;
        amounts.add(amount);
        remaining -= amount;
      }
      allocations.add(amounts);
    }
    // Balance the part totals without changing any tender's total. Initial
    // half-up rounding can overallocate tiny multi-tender splits; move only
    // the residual integer units from surplus columns in stable regime order.
    final columnTotals = [
      for (var i = 0; i < regimes.length; i++)
        allocations.fold<int>(0, (sum, row) => sum + row[i]),
    ];
    for (var target = 0; target < regimes.length; target++) {
      var deficit = totals[target] - columnTotals[target];
      if (deficit <= 0) continue;
      for (var donor = 0; donor < regimes.length && deficit > 0; donor++) {
        var surplus = columnTotals[donor] - totals[donor];
        if (surplus <= 0) continue;
        for (final row in allocations) {
          final available = surplus < row[donor] ? surplus : row[donor];
          final move = deficit < available ? deficit : available;
          row[donor] -= move;
          row[target] += move;
          columnTotals[donor] -= move;
          columnTotals[target] += move;
          surplus -= move;
          deficit -= move;
          if (deficit == 0 || surplus == 0) break;
        }
      }
      if (deficit != 0) {
        throw StateError('Unbalanced fiscal payment allocation');
      }
    }
    return [
      for (var i = 0; i < regimes.length; i++)
        PreparedFiscalPart(
          regimeCode: regimes[i],
          totalMinor: totals[i],
          calculationIds: idsByRegime[regimes[i]]!,
          payload: {
            'mappingVersion': mapping.version,
            'currency': receipt.currency,
            'kind': receipt.kind.name,
            'tags': {'1055': mapping.regimes[regimes[i]]},
            'items': groups[regimes[i]],
            'payments': [
              for (final (k, payment) in receipt.payments.indexed)
                {'kind': payment.kind.name, 'amountMinor': allocations[k][i]},
            ],
            'customer': receipt.toJson()['customer'],
            'correction': receipt.toJson()['correction'],
          },
        ),
    ];
  }
}
