import 'dart:convert';
import 'dart:typed_data';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_finance/src/application/context.dart';
import 'package:axioma_finance/src/domain/journal.dart';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Host/content classification of a monetary base; no tax rate constant.
final class BaseClassification {
  /// Declares the durable metric identity and its temporal/person grain.
  const BaseClassification({
    required this.metricKey,
    required this.dateBasis,
    this.perParty = false,
  });

  /// Content/host metric name, never hardcoded by Ledger.
  final String metricKey;

  /// Effective-date basis determining annual buckets.
  final DateBasis dateBasis;

  /// Whether contributions are grouped separately by person.
  final bool perParty;

  /// Canonical policy stamp, preserved indirectly by saved group payloads.
  Map<String, Object?> toJson() => {
    'metric': metricKey,
    'basis': dateBasis.name,
    'perParty': perParty,
  };
}

/// Trusted host preparation; monetary facts do not enter PostRequest JSON.
final class TaxSelection {
  /// Captures non-accumulator facts and explicit base classification metadata.
  TaxSelection({
    required this.facts,
    Iterable<BaseClassification> bases = const [],
  }) : bases = List.unmodifiable(bases);

  /// Explicit immutable context; accumulators are replaced under org lock.
  final TaxFacts facts;

  /// Explicit pinned base classification.
  final List<BaseClassification> bases;

  /// Binds host context and monetary lines across preparation and commit.
  String get stamp => hashJson({
    'facts': factsSnapshot(facts),
    'bases': bases.map((b) => b.toJson()).toList(),
  });
}

/// Local host selection policy; cannot be deserialized from a user command.
typedef TaxSelector =
    TaxSelection? Function(
      PostRequest request,
      Map<String, Object?>? document,
      List<Map<String, Object?>> lines,
    );

/// Immutable content snapshot prepared outside the write transaction (D58).
final class PreparedTax {
  PreparedTax._(this.selection, this.candidates);

  /// Trusted facts template and pinned classification.
  final TaxSelection selection;

  /// Full coherent content candidates, before fresh-facts applicability.
  final CandidateSet candidates;
}

/// Fresh pure result, snapshot and complete durable classified groups.
final class FinanceTaxCalculation {
  FinanceTaxCalculation._(this.facts, this.result, this.postings);

  /// Fresh immutable tax facts certified through the captured journal head.
  final TaxFacts facts;

  /// Complete exact emissions from the existing engine.
  final TaxResult result;

  /// Positions assigned from the committed group head; empty result still
  /// advances.
  final List<PayerPosting> postings;
}

/// Finance facade over content resolution/calculate; no country-specific logic.
final class VatCalculator {
  /// Installs an existing snapshot read port and trusted local classification.
  const VatCalculator({
    required this.readPort,
    required this.selector,
    required this.clock,
    required this.engineVersion,
  });

  /// Existing coherent read-only content snapshot.
  final TaxRuleReadPort readPort;

  /// Host-defined applicability/monetary selection.
  final TaxSelector selector;

  /// Knowledge observation clock.
  final Clock clock;

  /// Pinned engine identity for trace replay.
  final String engineVersion;

  /// Reads candidates before acquiring Ledger's write transaction/lock.
  Future<PreparedTax?> prepare(
    PostRequest request,
    FinanceStorage storage,
  ) async {
    final doc = request.documentId == null
        ? null
        : await storage.document(request.documentId.toString());
    final rows = request.documentId == null
        ? <Map<String, Object?>>[]
        : await storage.documentLines(request.documentId.toString());
    final selection = selector(request, doc, rows);
    if (selection == null) return null;
    if (selection.facts.orgId != storage.orgId.value.toString()) {
      throw ArgumentError('Foreign tax preparation');
    }
    final f = selection.facts;
    final fingerprint = _fingerprint(f);
    final candidates = await readPort.read(
      dates: f.dates,
      jurisdictionId: f.jurisdictionId,
      specialZoneIds: f.specialZoneIds,
      fingerprint: fingerprint,
      observedAt: clock.nowUtc(),
      regimeCode: f.regimeCode,
    );
    if (candidates.fingerprint != fingerprint) {
      throw ArgumentError('Content fingerprint mismatch');
    }
    return PreparedTax._(selection, candidates);
  }

  /// Builds facts from a fully consumed prefix and calculates exactly once.
  Future<FinanceTaxCalculation> calculatePrepared({
    required PreparedTax prepared,
    required PostRequest request,
    required FinanceStorage storage,
    required PayerState state,
    required int head,
    required String currency,
    required int factor,
  }) async {
    final doc = request.documentId == null
        ? null
        : await storage.document(request.documentId.toString());
    final rows = request.documentId == null
        ? <Map<String, Object?>>[]
        : await storage.documentLines(request.documentId.toString());
    final current = selector(request, doc, rows);
    if (current == null || current.stamp != prepared.selection.stamp) {
      throw FinanceRefusal(
        ConflictFailure(message: 'Prepared tax context changed'),
      );
    }
    final template = current.facts;
    if (state.orgId != storage.orgId.value.toString() ||
        state.watermark != head ||
        template.lines.any((l) => l.amount.currencyCode != currency) ||
        template.minorPerMajor != factor) {
      throw ArgumentError('Tax snapshot org/currency/denomination mismatch');
    }
    final years = <String, int>{};
    void require(String metric, int year, [String? party]) {
      final key = party == null ? metric : '$metric::$party';
      if (years.containsKey(key) && years[key] != year) {
        throw FinanceRefusal(
          ConflictFailure(
            message: 'One TaxFacts metric requires multiple years',
            details: {'metric': key},
          ),
        );
      }
      years[key] = year;
    }

    for (final rule in prepared.candidates.rules) {
      if (!rule.visible(
        template.dates.byBasis(rule.dateBasis),
        prepared.candidates.knowledgeAt,
      )) {
        continue;
      }
      final year = template.dates.byBasis(rule.dateBasis).year;
      final threshold = rule.applicability.threshold;
      if (threshold != null) require(threshold.metric, year);
      final parties = rule.schedule is SplitBaseSchedule
          ? template.lines.map((l) => l.partyId).toSet()
          : <String?>{null};
      for (final party in parties) {
        if (rule.schedule != null) require(rule.schedule!.baseRef, year, party);
        for (final deduction
            in (rule.formula ?? const <FormulaStep>[])
                .whereType<SubtractDeduction>()) {
          require(deduction.deductionRef, year, party);
        }
      }
      if (rule.rounding.scope == RoundingScope.perPayerPeriod) {
        require('${rule.taxCode}.raw_ytd', year);
        require('${rule.taxCode}.emitted_ytd', year);
      }
    }
    final accumulators = <String, AccumulatorFact>{};
    for (final e in years.entries) {
      final existing = state.facts(periodYear: e.value, keys: {e.key})[e.key];
      final pieces = e.key.split('::');
      // Typed initialization is justified by the COMPLETE source prefix and the
      // explicit content-required metric definition, including zero journal.
      accumulators[e.key] =
          existing ??
          AccumulatorFact(
            metricKey: pieces.first,
            partyId: pieces.length == 2 ? pieces.last : null,
            valueMinor: 0,
            rawDecimal: pieces.first.endsWith('.raw_ytd') ? '0' : null,
            sourceWatermark: head,
          );
    }
    final facts = TaxFacts(
      orgId: template.orgId,
      dates: template.dates,
      payerKind: template.payerKind,
      jurisdictionId: template.jurisdictionId,
      minorPerMajor: factor,
      lines: template.lines,
      regimeCode: template.regimeCode,
      objectKind: template.objectKind,
      statuses: template.statuses,
      activityCodes: template.activityCodes,
      accumulators: accumulators,
      activitySets: template.activitySets,
      incomeShares: template.incomeShares,
      firstRegisteredPeriods: template.firstRegisteredPeriods,
      registeredYears: template.registeredYears,
      requiredWatermark: head,
      specialZoneIds: template.specialZoneIds,
    );
    final resolver = TaxRuleResolver(
      port: _PinnedPort(prepared.candidates),
      cache: LruRulesetCache(),
      engineVersion: engineVersion,
      clock: clock,
    );
    final ruleset = await resolver.resolve(
      dates: facts.dates,
      jurisdictionId: facts.jurisdictionId,
      context: facts,
      regimeCode: facts.regimeCode,
      knowledgeAt: prepared.candidates.knowledgeAt,
    );
    final result = calculate(ruleset: ruleset, facts: facts);
    final emissions = result.emissions;
    if (emissions == null ||
        result.trace.factsHash != canonicalFactsHash(facts)) {
      throw ArgumentError('Exact tax output unavailable or mismatched');
    }
    final grouped = <String, List<PayerMetricDelta>>{};
    void add(BusinessDate date, PayerMetricDelta delta) =>
        grouped.putIfAbsent(date.toString(), () => []).add(delta);
    for (final b in current.bases) {
      final amounts = <String?, BigInt>{};
      for (final l in facts.lines) {
        final party = b.perParty ? l.partyId : null;
        if (b.perParty && party == null) {
          throw ArgumentError('Missing classified person');
        }
        amounts.update(
          party,
          (a) => a + BigInt.from(l.amount.amountMinor),
          ifAbsent: () => BigInt.from(l.amount.amountMinor),
        );
      }
      for (final e in amounts.entries) {
        add(
          facts.dates.byBasis(b.dateBasis),
          PayerMetricDelta(
            metricKey: b.metricKey,
            partyId: e.key,
            valueMinor: checkedToInt(e.value),
          ),
        );
      }
    }
    for (final emission in emissions) {
      final step = result.trace.steps[emission.roundingStepSeq];
      if (step.stepKind != 'rounding' ||
          step.ruleVersionId != emission.ruleVersionId ||
          step.resultMinor.amountMinor != emission.emittedMinor ||
          emission.currencyCode != currency) {
        throw ArgumentError('Exact emission linkage mismatch');
      }
      // Per-payer rounding uses tax-wide raw/emitted, while split bases above
      // retain their independent per-person grain.
      add(
        emission.effectiveDate,
        PayerMetricDelta.raw(
          metricKey: '${emission.taxCode}.raw_ytd',
          rawDecimal: emission.rawDecimal,
        ),
      );
      add(
        emission.effectiveDate,
        PayerMetricDelta(
          metricKey: '${emission.taxCode}.emitted_ytd',
          valueMinor: emission.emittedMinor,
        ),
      );
    }
    if (grouped.isEmpty) grouped[request.occurredOn.toString()] = [];
    final dates = grouped.keys.toList()..sort();
    return FinanceTaxCalculation._(
      facts,
      result,
      List.unmodifiable([
        for (final (i, date) in dates.indexed)
          PayerPosting(
            position: checkedToInt(BigInt.from(head) + BigInt.from(i + 1)),
            orgId: facts.orgId,
            effectiveDate: BusinessDate.parse(date),
            deltas: grouped[date]!,
          ),
      ]),
    );
  }
}

String _fingerprint(TaxFacts f) => CanonicalJson.canonicalize({
  'dates': f.dates.basisDates,
  'jurisdiction': f.jurisdictionId,
  'special_zones': f.specialZoneIds.toList()..sort(),
  'regime': f.regimeCode,
});

/// SHA-256 over the sole canonical JSON representation.
String hashJson(Object? value) => sha256Hex(
  Uint8List.fromList(utf8.encode(CanonicalJson.canonicalize(value))),
);

final class _PinnedPort implements TaxRuleReadPort {
  _PinnedPort(this.candidates);
  final CandidateSet candidates;
  @override
  Future<CandidateSet> read({
    required FactDates dates,
    required String jurisdictionId,
    required Set<String> specialZoneIds,
    required String fingerprint,
    required DateTime observedAt,
    String? regimeCode,
    DateTime? knowledgeAt,
  }) async {
    final expected = CanonicalJson.canonicalize({
      'dates': dates.basisDates,
      'jurisdiction': jurisdictionId,
      'special_zones': specialZoneIds.toList()..sort(),
      'regime': regimeCode,
    });
    if (fingerprint != candidates.fingerprint ||
        expected != candidates.fingerprint ||
        knowledgeAt != candidates.knowledgeAt) {
      throw FinanceRefusal(
        ConflictFailure(message: 'Pinned content selection changed'),
      );
    }
    return candidates;
  }
}
