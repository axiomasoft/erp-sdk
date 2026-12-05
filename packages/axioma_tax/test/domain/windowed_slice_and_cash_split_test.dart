import 'dart:convert';

import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:decimal/decimal.dart';
import 'package:test/test.dart';

import '../../../axioma_data/test/support/harness.dart' as data;
import '../../../axioma_data/test/tax_content/support.dart' show insertSeed;
import '../support/storage.dart' as storage;

void main() {
  group('WindowedSliceSchedule 2D MONTH x YEAR evaluation', () {
    const baseSpec = WindowedSliceSpec(
      minMonthlyFloorMinor: 2000000, // 20 000.00 synthetic floor
      floorMultiplierNum: 3,
      floorMultiplierDen: 2, // 1.5x -> 30 000.00 effective monthly floor
      annualCapMinor: 10000000, // 100 000.00 synthetic annual cap
      belowFloorRateNano: 300000000, // 30%
      aboveFloorWithinCapRateNano: 150000000, // 15%
      aboveCapRateNano: 100000000, // 10%
    );
    final schedule = WindowedSliceSchedule(
      id: 'ws-test-1',
      baseRef: 'turnover',
      spec: baseSpec,
    );

    test('splits a month crossing annual cap mid-month into all 3 slices', () {
      // Effective floor = 30 000.00 (3_000_000).
      // Prior YTD = 5 000 000 -> remaining annual cap = 5 000 000.
      // Current month gross = 8 000 000:
      //   floorWithinCap   = 3 000 000 @ 30% = 900 000
      //   excessWithinCap  = 2 000 000 @ 15% = 300 000
      //   aboveCap         = 3 000 000 @ 10% = 300 000
      //   total            = 1 500 000
      final res = evalWindowedSlice(
        schedule,
        monthlyBaseMinor: 8000000,
        ytdPriorBaseMinor: 5000000,
      );
      expect(res.effectiveMonthlyFloorMinor, 3000000);
      expect(res.floorWithinCapBaseMinor, 3000000);
      expect(res.excessWithinCapBaseMinor, 2000000);
      expect(res.aboveCapBaseMinor, 3000000);
      expect(
        res.floorWithinCapBaseMinor +
            res.excessWithinCapBaseMinor +
            res.aboveCapBaseMinor,
        8000000,
      );
      expect(res.roundedTaxMinor, 1500000);
      expect(res.exactTaxDecimal, Decimal.fromInt(1500000));
    });

    test('month entirely below floor and within cap uses below-floor rate', () {
      final res = evalWindowedSlice(
        schedule,
        monthlyBaseMinor: 2500000,
        ytdPriorBaseMinor: 0,
      );
      expect(res.floorWithinCapBaseMinor, 2500000);
      expect(res.excessWithinCapBaseMinor, 0);
      expect(res.aboveCapBaseMinor, 0);
      expect(res.roundedTaxMinor, 750000);
    });

    test('month when YTD already exceeded annual cap uses above-cap rate', () {
      final res = evalWindowedSlice(
        schedule,
        monthlyBaseMinor: 4000000,
        ytdPriorBaseMinor: 12000000,
      );
      expect(res.floorWithinCapBaseMinor, 0);
      expect(res.excessWithinCapBaseMinor, 0);
      expect(res.aboveCapBaseMinor, 4000000);
      expect(res.roundedTaxMinor, 400000);
    });

    test('annual cap crossing inside the monthly floor slice', () {
      // Remaining cap = 1 000 000 < floor 3 000 000.
      final res = evalWindowedSlice(
        schedule,
        monthlyBaseMinor: 4000000,
        ytdPriorBaseMinor: 9000000,
      );
      expect(res.floorWithinCapBaseMinor, 1000000);
      expect(res.excessWithinCapBaseMinor, 0);
      expect(res.aboveCapBaseMinor, 3000000);
      expect(res.roundedTaxMinor, 600000);
    });

    test('rejects negative monthly or YTD bases', () {
      expect(
        () => evalWindowedSlice(
          schedule,
          monthlyBaseMinor: -1,
          ytdPriorBaseMinor: 0,
        ),
        throwsA(isA<ScheduleDomainError>()),
      );
      expect(
        () => evalWindowedSlice(
          schedule,
          monthlyBaseMinor: 100,
          ytdPriorBaseMinor: -5,
        ),
        throwsA(isA<ScheduleDomainError>()),
      );
    });
  });

  group('applyMonotonicCapDelta cumulative YTD cap and reversals', () {
    test('splits crossing delta and reverses accurately below cap', () {
      final m1 = applyMonotonicCapDelta(
        priorCumulativeMinor: 0,
        deltaBaseMinor: 6000000,
        annualCapMinor: 10000000,
      );
      expect(m1.cappedDeltaMinor, 6000000);
      expect(m1.excessDeltaMinor, 0);
      expect(m1.remainingCapMinor, 4000000);

      final m2 = applyMonotonicCapDelta(
        priorCumulativeMinor: m1.newCumulativeMinor,
        deltaBaseMinor: 7000000,
        annualCapMinor: 10000000,
      );
      expect(m2.newCumulativeMinor, 13000000);
      expect(m2.cappedDeltaMinor, 4000000);
      expect(m2.excessDeltaMinor, 3000000);
      expect(m2.remainingCapMinor, 0);

      // Reversal brings YTD back below cap (13M -> 8M).
      final rev = applyMonotonicCapDelta(
        priorCumulativeMinor: m2.newCumulativeMinor,
        deltaBaseMinor: -5000000,
        annualCapMinor: 10000000,
      );
      expect(rev.newCumulativeMinor, 8000000);
      expect(rev.cappedDeltaMinor, -2000000);
      expect(rev.excessDeltaMinor, -3000000);
      expect(rev.remainingCapMinor, 2000000);
    });
  });

  group('CashBasisSplitEvent telescopic exact-kopeck convergence', () {
    test('partial payouts converge to 100% accrued tax to exact minor unit',
        () {
      const accrued = {'tier_a': 10001, 'tier_b': 20003, 'tier_c': 3333};
      const planned = 300000;
      const tranches = [100000, 100000, 100000];

      var cumPaid = 0;
      var recognized = const <String, int>{};
      final sums = {'tier_a': 0, 'tier_b': 0, 'tier_c': 0};

      for (var i = 0; i < tranches.length; i++) {
        final ev = CashBasisSplitEvent(
          eventId: 'pay-$i',
          effectiveDate: BusinessDate(2026, 3, 10 + i),
          currencyCode: 'RUB',
          plannedPayoutMinor: planned,
          actualPayoutMinor: tranches[i],
          cumulativePaidBeforeMinor: cumPaid,
          accruedTaxByBucket: accrued,
          alreadyRecognizedByBucket: recognized,
        );
        final res = ev.evaluate();
        cumPaid = res.cumulativePaidAfterMinor;
        recognized = res.cumulativeRecognizedByBucket;
        for (final k in accrued.keys) {
          sums[k] = sums[k]! + res.recognizedDeltaByBucket[k]!;
        }
      }

      expect(cumPaid, planned);
      expect(sums, accrued);
      expect(recognized, accrued);
    });

    test('zero payout recognizes zero and negative payout throws', () {
      final zeroEv = CashBasisSplitEvent(
        eventId: 'pay-zero',
        effectiveDate: const BusinessDate(2026, 4, 1),
        currencyCode: 'RUB',
        plannedPayoutMinor: 10000,
        actualPayoutMinor: 0,
        accruedTaxByBucket: const {'t1': 1300},
      );
      final res = zeroEv.evaluate();
      expect(res.totalDeltaMinor, 0);
      expect(res.recognizedDeltaByBucket, {'t1': 0});

      expect(
        () => CashBasisSplitEvent(
          eventId: 'bad',
          effectiveDate: const BusinessDate(2026, 4, 1),
          currencyCode: 'RUB',
          plannedPayoutMinor: 10000,
          actualPayoutMinor: -1,
          accruedTaxByBucket: const {'t1': 1300},
        ),
        throwsArgumentError,
      );
    });
  });

  for (final pg in [false, true]) {
    group('TaxRuleResolver end-to-end (${pg ? 'PG' : 'SQLite'})', () {
      late storage.TaxFixture f;
      late String jurisdictionId;

      setUp(() async {
        f = await storage.TaxFixture.open(postgres: pg);
        jurisdictionId = (await f.jurisdiction('RU')).id;
      });

      tearDown(() => f.close());

      test(
        'materializes WindowedSliceSchedule parameter refs from storage',
        () async {
          await f.insert('ref_index_coefficient', {
            'param_key': 'synth_monthly_floor',
            'year': 2026,
            'value_minor': 2500000,
            'value_nano': null,
            'legal_source_id': 'law',
            'valid_from': '2026-01-01',
            'valid_to': '2027-01-01',
          });
          await f.insert('ref_index_coefficient', {
            'param_key': 'synth_annual_cap',
            'year': 2026,
            'value_minor': 12000000,
            'value_nano': null,
            'legal_source_id': 'law',
            'valid_from': '2026-01-01',
            'valid_to': '2027-01-01',
          });

          const schedId = 'ws_sched_1';
          await insertSeed(
            f.storage,
            SchemaSeed('tax_rate_schedule', {
              'id': schedId,
              'created_at': 0,
              'application': 'windowed_slice',
              'base_ref': 'turnover',
              'window_slice_spec_json': jsonEncode({
                'minor_window': 'MONTH',
                'major_window': 'YEAR',
                'min_monthly_floor_param_ref': 'synth_monthly_floor',
                'floor_multiplier_num': 3,
                'floor_multiplier_den': 2,
                'annual_cap_param_ref': 'synth_annual_cap',
                'below_floor_rate_nano': 300000000,
                'above_floor_within_cap_rate_nano': 150000000,
                'above_cap_rate_nano': 100000000,
              }),
            }),
          );

          await f.taxRule(
            jurisdictionId,
            key: 'synth_ws_rule',
            schedule: schedId,
          );

          final resolver = f.resolver();
          final ruleset = await f.resolve(
            resolver,
            jurisdictionId,
            on: const FactDates(docDate: BusinessDate(2026, 6, 15)),
          );
          final resolved = ruleset.rules
              .singleWhere((r) => r.ruleKey == 'synth_ws_rule')
              .schedule;
          expect(resolved, isA<WindowedSliceSchedule>());
          final ws = resolved! as WindowedSliceSchedule;
          expect(ws.spec.minMonthlyFloorMinor, 2500000);
          expect(ws.spec.annualCapMinor, 12000000);

          final out = evalWindowedSlice(
            ws,
            monthlyBaseMinor: 6000000,
            ytdPriorBaseMinor: 8000000,
          );
          // floor = 2.5M * 1.5 = 3.75M, remCap = 4M ->
          // floorWithinCap = 3.75M, excessWithinCap = 0.25M, aboveCap = 2M.
          expect(out.effectiveMonthlyFloorMinor, 3750000);
          expect(out.floorWithinCapBaseMinor, 3750000);
          expect(out.excessWithinCapBaseMinor, 250000);
          expect(out.aboveCapBaseMinor, 2000000);
        },
      );

      test(
        'FactDates.taxPointDateOverride resolves prior-period rate without '
        'polluting current-period cache',
        () async {
          await f.taxRule(
            jurisdictionId,
            key: 'hist_rate',
            value: 180000000,
            to: '2026-01-01',
          );
          await f.taxRule(
            jurisdictionId,
            key: 'hist_rate',
            value: 210000000,
            from: '2026-01-01',
          );

          final resolver = f.resolver();

          // Current 2026 document resolves 21%.
          final current = await f.resolve(
            resolver,
            jurisdictionId,
            on: const FactDates(docDate: BusinessDate(2026, 3, 10)),
          );
          expect(current.rules.single.valueNano, 210000000);

          // Same 2026 docDate with taxPointDateOverride in 2025 resolves 18%.
          final override = await f.resolve(
            resolver,
            jurisdictionId,
            on: const FactDates(
              docDate: BusinessDate(2026, 3, 10),
              taxPointDateOverride: BusinessDate(2025, 11, 20),
              overrideReason: 'correction_invoice_prior_period',
            ),
          );
          expect(override.rules.single.valueNano, 180000000);

          // Re-resolving without override still returns 21% (cache isolated).
          final currentAgain = await f.resolve(
            resolver,
            jurisdictionId,
            on: const FactDates(docDate: BusinessDate(2026, 3, 10)),
          );
          expect(currentAgain.rules.single.valueNano, 210000000);
        },
      );

      test(
        'calculate() applies fresh monthly floor and annual YTD cap on '
        'WindowedSliceSchedule (Major #8)',
        () async {
          await f.insert('ref_index_coefficient', {
            'param_key': 'synth_calc_floor',
            'year': 2026,
            'value_minor': 2000000,
            'value_nano': null,
            'legal_source_id': 'law',
            'valid_from': '2026-01-01',
            'valid_to': '2027-01-01',
          });
          await f.insert('ref_index_coefficient', {
            'param_key': 'synth_calc_cap',
            'year': 2026,
            'value_minor': 10000000,
            'value_nano': null,
            'legal_source_id': 'law',
            'valid_from': '2026-01-01',
            'valid_to': '2027-01-01',
          });
          const schedId = 'ws_calc_sched';
          await insertSeed(
            f.storage,
            SchemaSeed('tax_rate_schedule', {
              'id': schedId,
              'created_at': 0,
              'application': 'windowed_slice',
              'base_ref': 'turnover',
              'window_slice_spec_json': jsonEncode({
                'minor_window': 'MONTH',
                'major_window': 'YEAR',
                'min_monthly_floor_param_ref': 'synth_calc_floor',
                'floor_multiplier_num': 3,
                'floor_multiplier_den': 2,
                'annual_cap_param_ref': 'synth_calc_cap',
                'below_floor_rate_nano': 300000000,
                'above_floor_within_cap_rate_nano': 150000000,
                'above_cap_rate_nano': 100000000,
              }),
            }),
          );
          await f.taxRule(
            jurisdictionId,
            key: 'ws_calc_rule',
            schedule: schedId,
          );

          final ruleset = await f.resolve(
            f.resolver(),
            jurisdictionId,
            on: const FactDates(docDate: BusinessDate(2026, 2, 28)),
          );
          final ws = ruleset.rules
              .singleWhere((r) => r.ruleKey == 'ws_calc_rule')
              .schedule! as WindowedSliceSchedule;

          // 1-arg evalSchedule without ytdPriorBase fails closed.
          expect(
            () => evalSchedule(ws, Decimal.fromInt(8000000)),
            throwsArgumentError,
          );

          // Missing monthly accumulator (`turnover.month`) MUST fail closed
          // with MissingAccumulatorError instead of silently substituting 0
          // (which would re-apply the monthly floor on a second payout).
          final febMissingMonth = TaxFacts(
            orgId: 'org-1',
            minorPerMajor: 100,
            dates: const FactDates(docDate: BusinessDate(2026, 2, 28)),
            payerKind: 'org',
            jurisdictionId: jurisdictionId,
            lines: [
              const LineFacts(lineId: 'feb-2', amount: Money(5000000, 'RUB')),
            ],
            accumulators: const {
              'turnover': AccumulatorFact(
                metricKey: 'turnover',
                valueMinor: 8000000,
                sourceWatermark: 2,
              ),
            },
          );
          expect(
            () => calculate(ruleset: ruleset, facts: febMissingMonth),
            throwsA(
              isA<MissingAccumulatorError>().having(
                (e) => e.metricKey,
                'metricKey',
                'turnover.month',
              ),
            ),
          );

          // January exhausted the 3M monthly floor (Jan base = 5M).
          // February first payout = 8M with YTD prior = 5M and EXPLICIT
          // month prior = 0:
          //   floorWithinCap  = 3M @ 30% = 900k (fresh Feb monthly floor!)
          //   excessWithinCap = 2M @ 15% = 300k (remaining annual cap = 5M)
          //   aboveCap        = 3M @ 10% = 300k
          //   total           = 1_500_000
          final febFacts = TaxFacts(
            orgId: 'org-1',
            minorPerMajor: 100,
            dates: const FactDates(docDate: BusinessDate(2026, 2, 28)),
            payerKind: 'org',
            jurisdictionId: jurisdictionId,
            lines: [
              const LineFacts(lineId: 'feb-1', amount: Money(8000000, 'RUB')),
            ],
            accumulators: const {
              'turnover': AccumulatorFact(
                metricKey: 'turnover',
                valueMinor: 5000000,
                sourceWatermark: 1,
              ),
              'turnover.month': AccumulatorFact(
                metricKey: 'turnover.month',
                valueMinor: 0,
                sourceWatermark: 1,
              ),
            },
          );
          final febResult = calculate(ruleset: ruleset, facts: febFacts);
          expect(febResult.amountsPerTax['test']!.amountMinor, 1500000);

          // Mid-month split in February: prior month base = 3M (total YTD =
          // 8M), second Feb payout = 5M -> 2M @ 15% + 3M @ 10% = 600_000.
          final febSecondFacts = TaxFacts(
            orgId: 'org-1',
            minorPerMajor: 100,
            dates: const FactDates(docDate: BusinessDate(2026, 2, 28)),
            payerKind: 'org',
            jurisdictionId: jurisdictionId,
            lines: [
              const LineFacts(lineId: 'feb-2', amount: Money(5000000, 'RUB')),
            ],
            accumulators: const {
              'turnover': AccumulatorFact(
                metricKey: 'turnover',
                valueMinor: 8000000,
                sourceWatermark: 2,
              ),
              'turnover.month': AccumulatorFact(
                metricKey: 'turnover.month',
                valueMinor: 3000000,
                sourceWatermark: 2,
              ),
            },
          );
          final febSecond = calculate(ruleset: ruleset, facts: febSecondFacts);
          expect(febSecond.amountsPerTax['test']!.amountMinor, 600000);
        },
      );
    });
  }

  test(
    'TaxSchemaModule upgrades BASE_SHA v1 database to add '
    'window_slice_spec_json and tax_period_lock (Blocker #1)',
    () async {
      final baseMod = TaxSchemaModule(installAt: 1, windowedSliceUpgradeAt: 2);
      final v1Tables = [
        for (final c in baseMod.migrations.first.changes)
          if (c is CreateTable) c.table,
      ];
      final v1Tax = _FixedTaxModule(v1Tables);

      final fixture = await storage.TaxFixture.open(
        postgres: false,
      );
      await fixture.close();

      // Open a fresh SQLite DB with BASE_SHA v1 tax tables at version=1, then
      // reopen at version=2 with TaxSchemaModule(windowedSliceUpgradeAt: 2).
      final raw = await data.Fixture.sqlite();
      try {
        final v1Db = await raw.open(
          schema: [
            RefTaxSchemaModule(),
            CoreSchemaModule(),
            DocSchemaModule(),
            SysSchemaModule(),
            storage.RegContentHost(),
            v1Tax,
          ],
        );
        await v1Db.close();

        final v2Db = await raw.open(
          version: 2,
          schema: [
            RefTaxSchemaModule(),
            CoreSchemaModule(),
            DocSchemaModule(),
            SysSchemaModule(),
            storage.RegContentHost(),
            TaxSchemaModule(windowedSliceUpgradeAt: 2),
          ],
        );
        final schedCols = await raw.raw(
          'PRAGMA table_info("tax_rate_schedule")',
          null,
        );
        expect(
          schedCols.map((r) => r['name']),
          contains('window_slice_spec_json'),
        );
        final lockTable = await raw.raw(
          "SELECT name FROM sqlite_master WHERE type='table' "
          "AND name='tax_period_lock'",
          null,
        );
        expect(lockTable, hasLength(1));
        await v2Db.close();
      } finally {
        await raw.close();
      }
    },
  );
}

final class _FixedTaxModule extends SchemaModule {
  _FixedTaxModule(this._tables);
  final List<SchemaTable> _tables;
  @override
  String get key => 'tax';
  @override
  List<String> get dependencies => const ['core', 'doc', 'ref'];
  @override
  Set<String> get prefixes => const {'tax_'};
  @override
  List<SchemaTable> get tables => _tables;
}
