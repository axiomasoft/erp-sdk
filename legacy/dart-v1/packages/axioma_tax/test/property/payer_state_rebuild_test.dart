@Tags(['property'])
library;

import 'dart:math';

import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:decimal/decimal.dart';
import 'package:test/test.dart';

import '../../../../tool/test/property_seed.dart';

void main() {
  final seed = propertyTestSeed(630099);
  test(
    'payer_state N9: 500 journals with retro, reversal and replay seed=$seed',
    () {
      final random = Random(seed);
      for (var sample = 0; sample < 500; sample++) {
        final journal = <PayerPosting>[];
        final expected = <String, BigInt>{};
        var incremental = PayerState.empty('org');
        for (var position = 1; position <= 60; position++) {
          final year = 2024 + random.nextInt(3);
          final party = random.nextBool() ? 'employee' : null;
          final base = random.nextInt(200001) - 100000;
          final rawScaled = random.nextInt(2000001) - 1000000;
          final emitted = random.nextInt(2001) - 1000;
          final raw = (Decimal.fromInt(rawScaled) * Decimal.parse('0.00000001'))
              .toString();
          final deltas = [
            PayerMetricDelta(metricKey: 'income_ytd.test', valueMinor: base),
            PayerMetricDelta(
              metricKey: 'employee_base_ytd',
              partyId: party,
              valueMinor: base,
            ),
            PayerMetricDelta.raw(metricKey: 'test.raw_ytd', rawDecimal: raw),
            PayerMetricDelta(
              metricKey: 'test.emitted_ytd',
              valueMinor: emitted,
            ),
          ];
          final event = PayerPosting(
            position: position * 3,
            orgId: 'org',
            effectiveDate: BusinessDate(year, 1 + random.nextInt(12), 1),
            deltas: deltas,
          );
          journal.add(event);
          // Independent integer-scaled sum oracle, separate from rebuild/fold.
          for (var index = 0; index < deltas.length; index++) {
            final d = deltas[index];
            final key = CanonicalJson.canonicalize([
              year,
              d.partyId,
              d.metricKey,
            ]);
            final amount = index == 2 ? rawScaled : d.valueMinor!;
            expected[key] =
                (expected[key] ?? BigInt.zero) + BigInt.from(amount);
          }
          incremental = incremental.applyPosting(event);
          expect(
            identical(incremental.applyPosting(event), incremental),
            isTrue,
          );
          // Detach and restore the snapshot periodically, as on process
          // restart.
          if (position % 7 == 0) {
            incremental = PayerState.fromJson(incremental.toJson());
          }
        }
        final rebuilt = PayerState.rebuild('org', journal);
        expect(
          CanonicalJson.canonicalize(rebuilt.toJson()),
          CanonicalJson.canonicalize(incremental.toJson()),
          reason: 'sample=$sample',
        );
        expect(rebuilt.metrics.length, expected.length);
        for (final entry in expected.entries) {
          final metric = rebuilt.metrics[entry.key]!;
          final actual = metric.rawDecimal == null
              ? BigInt.from(metric.valueMinor!)
              : (Decimal.parse(metric.rawDecimal!) * Decimal.fromInt(100000000))
                    .toRational()
                    .numerator;
          expect(
            actual,
            entry.value,
            reason: 'sample=$sample key=${entry.key}',
          );
        }
        // T-15: changing a prior snapshot must not seed a full rebuild.
        final corrupted = incremental.toJson();
        final first = (corrupted['metrics']! as List).first as Map;
        if (first['rawDecimal'] != null) {
          first['rawDecimal'] = '9999999.123456789';
        } else {
          first['valueMinor'] = 999999999;
        }
        final bad = PayerState.fromJson(corrupted);
        expect(
          CanonicalJson.canonicalize(bad.toJson()),
          isNot(CanonicalJson.canonicalize(rebuilt.toJson())),
        );
        expect(
          PayerState.rebuild('org', journal).toJson(),
          incremental.toJson(),
        );
      }
    },
  );
}
