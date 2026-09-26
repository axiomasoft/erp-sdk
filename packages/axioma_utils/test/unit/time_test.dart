import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

void main() {
  test(
    'fixed clock enforces UTC and shifts dates across organization midnight',
    () {
      final clock = FixedClock(DateTime.utc(2025, 12, 31, 22));
      expect(
        clock.todayInOffset(const Duration(hours: 3)),
        const BusinessDate(2026, 1, 1),
      );
      expect(
        clock.todayInOffset(const Duration(hours: -3)),
        const BusinessDate(2025, 12, 31),
      );
      clock.advance(const Duration(hours: 2));
      expect(clock.nowUtc(), DateTime.utc(2026));
      clock
        ..now = DateTime.utc(2024, 3)
        ..advance(const Duration(days: -1));
      expect(clock.nowUtc(), DateTime.utc(2024, 2, 29));
      expect(() => FixedClock(DateTime(2026)), throwsArgumentError);
      expect(() => clock.now = DateTime(2026), throwsArgumentError);
      expect(clock.nowUtc().isUtc, isTrue);
    },
  );

  test('SystemClock is the UTC wall-clock boundary', () {
    const clock = SystemClock();
    expect(clock.nowUtc().isUtc, isTrue);
    expect(clock.todayInOffset(Duration.zero).year, greaterThanOrEqualTo(2026));
  });
}
