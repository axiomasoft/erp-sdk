import 'dart:convert';

import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_tax/src/domain/calculate.dart';
import 'package:axioma_tax/src/domain/facts.dart';
import 'package:axioma_tax/src/domain/trace.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Persisted calculation with replay-ready facts and its original explanation.
final class PersistedTaxCalculation {
  /// Immutable domain readback.
  const PersistedTaxCalculation({
    required this.id,
    required this.facts,
    required this.result,
    required this.calculatedAt,
    this.documentId,
  });

  /// Storage identity.
  final String id;

  /// Facts restored from the stored snapshot, without projection reads.
  final TaxFacts facts;

  /// Historical result reconstructed from authoritative rounding steps.
  final TaxResult result;

  /// Infrastructure clock instant, excluded from trace hashes.
  final DateTime calculatedAt;

  /// Optional document reference.
  final String? documentId;
}

/// Tax encoding over the narrow data port; clocks/identities stay outside domain.
final class TaxCalculationRepository {
  /// Binds trusted tenant storage and deterministic injectable infrastructure.
  const TaxCalculationRepository({
    required this.storage,
    required this.clock,
    required this.ids,
  });

  /// Atomic tenant persistence capability.
  final TaxCalculationStorage storage;

  /// Timestamp source.
  final Clock clock;

  /// Unique identities for header and child rows.
  final UlidGenerator ids;

  /// Atomically saves a result bound to exactly these facts.
  Future<String> save({
    required TaxFacts facts,
    required TaxResult result,
    String? documentId,
  }) async {
    if (facts.orgId != storage.orgId.value.toString() ||
        canonicalFactsHash(facts) != result.trace.factsHash) {
      throw ArgumentError('Calculation facts or tenant mismatch');
    }
    final currency = facts.lines.isEmpty
        ? null
        : facts.lines.first.amount.currencyCode;
    if (result.trace.steps.any((s) => s.resultMinor.currencyCode != currency) ||
        result.amountsPerTax.values.any((m) => m.currencyCode != currency)) {
      throw ArgumentError('Calculation currency differs from facts');
    }
    final totals = _totals(result.trace.steps);
    if (totals.length != result.amountsPerTax.length ||
        totals.entries.any((e) => result.amountsPerTax[e.key] != e.value)) {
      throw ArgumentError('Calculation totals mismatch');
    }
    final total = _total(result.amountsPerTax.values);
    final id = ids.next().toString();
    final at = clock.nowUtc().microsecondsSinceEpoch;
    await storage.append(
      {
        'id': id,
        'created_at': at,
        'calculated_at': at,
        'engine_version': result.trace.engineVersion,
        'ruleset_knowledge_at':
            result.trace.rulesetKnowledgeAt.microsecondsSinceEpoch,
        'facts_hash': result.trace.factsHash,
        'facts_snapshot': CanonicalJson.canonicalize(factsSnapshot(facts)),
        'document_id': documentId,
        'total_tax_minor': total,
        'status': 'applied',
      },
      [
        for (final step in result.trace.steps)
          {
            'id': ids.next().toString(),
            'created_at': at,
            'calculation_id': id,
            'seq': step.seq,
            'tax_code': step.taxCode,
            'rule_version_id': step.ruleVersionId,
            'step_kind': step.stepKind,
            'base_minor': step.baseMinor,
            'rate_nano': step.rateNano,
            'result_minor': step.resultMinor.amountMinor,
            'bracket_id': step.bracketId,
            'note': step.note,
            'legal_source_id': step.legalSourceId,
          },
      ],
    );
    return id;
  }

  /// Reads the immutable stored snapshot; never consults tax_payer_state.
  Future<PersistedTaxCalculation?> read(String id) async {
    final stored = await storage.read(id);
    if (stored == null) return null;
    final h = stored.header;
    final facts = taxFactsFromSnapshot(
      (jsonDecode(h['facts_snapshot']! as String)! as Map)
          .cast<String, Object?>(),
    );
    if (facts.orgId != storage.orgId.value.toString() ||
        canonicalFactsHash(facts) != h['facts_hash']) {
      throw const FormatException('Stored facts integrity mismatch');
    }
    final currency = facts.lines.isEmpty
        ? null
        : facts.lines.first.amount.currencyCode;
    final steps = [
      for (final row in stored.steps)
        TraceStep(
          seq: row['seq']! as int,
          taxCode: row['tax_code']! as String,
          ruleVersionId: row['rule_version_id']! as String,
          stepKind: row['step_kind']! as String,
          baseMinor: row['base_minor']! as int,
          rateNano: row['rate_nano'] as int?,
          resultMinor: Money(row['result_minor']! as int, currency!),
          bracketId: row['bracket_id'] as String?,
          note: row['note'] as String?,
          legalSourceId: row['legal_source_id']! as String,
        ),
    ];
    final amounts = _totals(steps);
    if (_total(amounts.values) != h['total_tax_minor']) {
      throw const FormatException('Stored total mismatch');
    }
    return PersistedTaxCalculation(
      id: id,
      facts: facts,
      calculatedAt: DateTime.fromMicrosecondsSinceEpoch(
        h['calculated_at']! as int,
        isUtc: true,
      ),
      documentId: h['document_id'] as String?,
      result: TaxResult(
        amountsPerTax: amounts,
        trace: EvaluationTrace(
          steps: steps,
          engineVersion: h['engine_version']! as String,
          rulesetKnowledgeAt: DateTime.fromMicrosecondsSinceEpoch(
            h['ruleset_knowledge_at']! as int,
            isUtc: true,
          ),
          factsHash: h['facts_hash']! as String,
        ),
      ),
    );
  }
}

Map<String, Money> _totals(Iterable<TraceStep> steps) {
  final totals = <String, Money>{};
  for (final s in steps.where((s) => s.stepKind == 'rounding')) {
    totals.update(
      s.taxCode,
      (v) => v + s.resultMinor,
      ifAbsent: () => s.resultMinor,
    );
  }
  return totals;
}

int _total(Iterable<Money> values) {
  if (values.isEmpty) return 0;
  return values
      .fold(Money(0, values.first.currencyCode), (a, b) => a + b)
      .amountMinor;
}
