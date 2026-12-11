import 'package:axioma_tax/axioma_tax.dart';
import 'package:test/test.dart';

void main() {
  group('schedule_validation', () {
    RateSchedule make({
      int? upper = 100,
      int lower = 100,
      int? lastUpper,
      int rate = 2,
      bool switched = false,
    }) {
      final bs = [
        Bracket(id: 'a', seq: 0, rateNano: 10, fromMinor: 0, toMinor: upper),
        Bracket(
          id: 'b',
          seq: 1,
          rateNano: rate,
          fromMinor: lower,
          toMinor: lastUpper,
        ),
      ];
      return switched
          ? SwitchSchedule(id: 's', baseRef: 'b', brackets: bs)
          : MarginalSchedule(id: 's', baseRef: 'b', brackets: bs);
    }

    test(
      'contiguous marginal with decreasing nonnegative rates is monotone',
      () {
        validateSchedule(make());
      },
    );
    test('gap rejected', () {
      expect(() => validateSchedule(make(lower: 101)), throwsArgumentError);
    });
    test('overlap rejected', () {
      expect(() => validateSchedule(make(lower: 99)), throwsArgumentError);
    });
    test('closed last rejected', () {
      expect(() => validateSchedule(make(lastUpper: 200)), throwsArgumentError);
    });
    test('open intermediate rejected', () {
      expect(() => validateSchedule(make(upper: null)), throwsArgumentError);
    });
    test('negative rate rejected', () {
      expect(() => validateSchedule(make(rate: -1)), throwsArgumentError);
    });
    test('decreasing switch jump rejected', () {
      expect(() => validateSchedule(make(switched: true)), throwsArgumentError);
      validateSchedule(make(switched: true, rate: 20));
    });
    test('switch caps compared at transition using exact integers', () {
      validateSchedule(
        SwitchSchedule(
          id: 's',
          baseRef: 'b',
          brackets: const [
            Bracket(
              id: 'a',
              seq: 0,
              rateNano: 2000000000,
              fromMinor: 0,
              toMinor: 100,
              maxMinor: 10,
            ),
            Bracket(id: 'b', seq: 1, rateNano: 1000000000, fromMinor: 100),
          ],
        ),
      );
    });
  });
}
