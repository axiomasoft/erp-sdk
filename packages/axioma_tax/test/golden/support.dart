// ILLUSTRATIVE DEV SEED — не является налоговым контентом.
import 'dart:convert';
import 'dart:io';

import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_tax/src/dev_seed/loader.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:decimal/decimal.dart';

import '../../../axioma_data/test/support/harness.dart' as data;
import '../../../axioma_data/test/tax_content/support.dart';
import '../support/storage.dart';

File packageFile(String path) {
  final local = File(path);
  return local.existsSync() ? local : File('packages/axioma_tax/$path');
}

List<Map<String, Object?>> readJsonLines(String path) => packageFile(path)
    .readAsLinesSync()
    .where((l) => l.trim().isNotEmpty && !l.startsWith('#'))
    .map((l) => (jsonDecode(l) as Map).cast<String, Object?>())
    .toList();

final class GoldenHost {
  GoldenHost(this.fixture, this.symbols);
  final TaxFixture fixture;
  Map<String, String> symbols;
  static Future<GoldenHost> open({
    required bool postgres,
    bool calendar = false,
  }) async {
    final f = await TaxFixture.open(postgres: postgres);
    try {
      f.clock.now = DateTime.utc(2026, 6);
      final symbols = await loadIllustrativeSeed(
        profile: IllustrativeProfile.test,
        records: readJsonLines('lib/src/dev_seed/illustrative.jsonl').where(
          (r) =>
              r['lane'] == 'initial' &&
              (calendar || r['table'] != 'ref_production_calendar'),
        ),
        repositories: f.repositories,
        insertReference: (s) => insertSeed(f.storage, s),
      );
      await insertSeed(
        f.storage,
        SchemaSeed('ref_currency', {
          'id': 'currency',
          'created_at': 0,
          'code': 'RUB',
          'numeric_code': '643',
          'minor_exponent': 2,
          'rounding_mode_amount': 'halfEven',
          'rounding_mode_price': 'halfEven',
          'override_source': null,
        }),
      );
      await insertSeed(
        f.storage,
        SchemaSeed('core_organization', {
          'id': data.orgA.value.toString(),
          'created_at': 0,
          'name': 'Demo',
          'country_jurisdiction_id': symbols['country'],
          'functional_currency': 'RUB',
          'self_party_id': null,
          'settings': '{}',
          'period_locked_until': null,
          'deleted_at': null,
        }),
      );
      return GoldenHost(f, symbols);
    } catch (_) {
      await f.close();
      rethrow;
    }
  }

  Future<void> retro() async {
    fixture.clock.now = fixture.clock.now.add(const Duration(days: 1));
    symbols = await loadIllustrativeSeed(
      profile: IllustrativeProfile.test,
      records: readJsonLines(
        'lib/src/dev_seed/illustrative.jsonl',
      ).where((r) => r['lane'] == 'retro'),
      repositories: fixture.repositories,
      insertReference: (s) => insertSeed(fixture.storage, s),
      priorSymbols: symbols,
    );
    symbols['vat-new'] = symbols['vat-retro']!;
  }

  TaxFacts facts(Map<String, Object?> c) {
    final date = BusinessDate.parse(c['date']! as String);
    final base = c['base_before'] as int? ?? 0;
    return TaxFacts(
      orgId: data.orgA.value.toString(),
      dates: FactDates(
        docDate: date,
        shipmentDate: BusinessDate.parse(
          c['shipment'] as String? ?? date.toString(),
        ),
        paymentDate: BusinessDate.parse(
          c['payment'] as String? ?? date.toString(),
        ),
      ),
      payerKind: 'person',
      jurisdictionId: symbols[c['zone'] as String? ?? 'country']!,
      minorPerMajor: 100,
      lines: [
        LineFacts(
          lineId: 'line',
          amount: Money(c['amount_minor']! as int, 'RUB'),
          partyId: 'demo-person',
          quantity: Decimal.parse(c['quantity'] as String? ?? '1'),
        ),
      ],
      statuses: (c['statuses'] as List? ?? []).cast<String>(),
      firstRegisteredPeriods: 0,
      activityCodes: [const IndustryCode(scheme: 'demo-scheme', code: '62.01')],
      incomeShares: {
        'demo-activities': IncomeShare(partMinor: 90, totalMinor: 100),
      },
      requiredWatermark: 1,
      accumulators: {
        'base': AccumulatorFact(
          metricKey: 'base',
          valueMinor: base,
          sourceWatermark: 1,
        ),
        'base::demo-person': AccumulatorFact(
          metricKey: 'base',
          partyId: 'demo-person',
          valueMinor: base,
          sourceWatermark: 1,
        ),
      },
    );
  }

  Future<TaxRuleset> resolve(TaxFacts f, {DateTime? knowledgeAt}) =>
      fixture.resolver().resolve(
        dates: f.dates,
        jurisdictionId: f.jurisdictionId,
        context: f,
        knowledgeAt: knowledgeAt,
      );
  Future<Map<String, Object?>> run(Map<String, Object?> c) async {
    final f = facts(c);
    final rs = await resolve(f);
    final selected = c['tax_codes']! as List;
    final focused = TaxRuleset(
      rules: rs.rules.where((r) => selected.contains(r.taxCode)),
      params: rs.params,
      nanoParams: rs.nanoParams,
      activitySetsByRule: rs.activitySetsByRule,
      knowledgeAt: rs.knowledgeAt,
      engineVersion: rs.engineVersion,
    );
    final result = calculate(ruleset: focused, facts: f);
    return {
      'total_tax_minor': result.amountsPerTax.values.fold<int>(
        0,
        (a, m) => a + m.amountMinor,
      ),
      'per_tax': {
        for (final e in result.amountsPerTax.entries)
          e.key: e.value.amountMinor,
      },
      'trace_hash': result.trace.traceHash,
    };
  }

  Future<void> close() => fixture.close();
}
