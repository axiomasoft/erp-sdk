import 'dart:math';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:decimal/decimal.dart';
import 'package:test/test.dart';
import '../support/calculation.dart';

void main() {
  group('schedule_eval', () {
    test(
      'marginal versus switch at the exact boundary and retro component',
      () {
        for (final kind in ['marginal', 'switch', 'split']) {
          final s = schedule(kind);
          expect(
            evalSchedule(s, Decimal.fromInt(1000)),
            Decimal.fromInt(kind == 'switch' ? 210 : 120),
          );
          expect(
            evalSchedule(s, Decimal.fromInt(1100)) -
                evalSchedule(s, Decimal.fromInt(900)),
            Decimal.fromInt(kind == 'switch' ? 123 : 33),
          );
        }
      },
    );
    test('switch fixed/min/max and continuous marginal cap', () {
      final s = SwitchSchedule(
        id: 's',
        baseRef: 'b',
        brackets: [
          const Bracket(
            id: 'b',
            seq: 0,
            fromMinor: 0,
            rateNano: 100000000,
            fixedMinor: 2,
            minMinor: 5,
            maxMinor: 12,
          ),
        ],
      );
      for (final v in [(0, 5), (50, 7), (200, 12)]) {
        expect(evalSchedule(s, Decimal.fromInt(v.$1)), Decimal.fromInt(v.$2));
      }
      final m = MarginalSchedule(
        id: 'm',
        baseRef: 'b',
        brackets: [
          const Bracket(
            id: 'b',
            seq: 0,
            fromMinor: 0,
            rateNano: 100000000,
            maxMinor: 12,
          ),
        ],
      );
      expect(evalSchedule(m, Decimal.fromInt(500)), Decimal.fromInt(12));
    });
    test('rejects negative domain and malformed schedule', () {
      expect(
        () => evalSchedule(schedule('marginal'), Decimal.fromInt(-1)),
        throwsA(isA<ScheduleDomainError>()),
      );
      expect(
        () => evalSchedule(
          MarginalSchedule(id: 'x', baseRef: 'b', brackets: []),
          Decimal.zero,
        ),
        throwsArgumentError,
      );
    });
    test(
      'N3 N4 N5: 500 generated cases, exact telescoping and '
      'boundary continuity',
      () {
        final rng = Random(6202);
        for (var i = 0; i < 500; i++) {
          final edge = 1 + rng.nextInt(100000);
          final lo = rng.nextInt(500000000);
          final hi = lo + rng.nextInt(500000000);
          final y = Decimal.fromInt(rng.nextInt(edge * 2));
          final a = Decimal.fromInt(rng.nextInt(edge));
          final b = Decimal.fromInt(rng.nextInt(edge));
          for (final kind in ['marginal', 'switch', 'split']) {
            final s = schedule(kind, edge: edge, low: lo, high: hi);
            Decimal f(Decimal x) => evalSchedule(s, x);
            expect(
              f(y + a + b) - f(y),
              (f(y + a) - f(y)) + (f(y + a + b) - f(y + a)),
            );
            final e = Decimal.fromInt(edge);
            expect(
              f(e - Decimal.one) <= f(e) && f(e) <= f(e + Decimal.one),
              isTrue,
            );
            if (kind != 'switch') {
              expect(
                f(e + Decimal.one) - f(e - Decimal.one) <=
                    rateFromNano(hi) * Decimal.fromInt(2),
                isTrue,
              );
            }
            if (kind == 'switch') {
              final before = Decimal.fromInt(edge - 1);
              expect(
                f(e + Decimal.one) - f(before),
                rateFromNano(hi) * Decimal.fromInt(2) +
                    (rateFromNano(hi) - rateFromNano(lo)) * before,
              );
            }
          }
        }
      },
    );
  });
}
