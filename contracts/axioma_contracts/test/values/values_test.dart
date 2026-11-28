import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:test/test.dart';

void main() {
  test(
    'Money equality/hash and diagnostics; boundary preserves currency case',
    () {
      const a = Money(1, 'RUB');
      expect(a, const Money(1, 'RUB'));
      expect(a.hashCode, const Money(1, 'RUB').hashCode);
      expect({a, const Money(1, 'USD')}.length, 2);
      expect(const Money(1, 'rub'), isNot(a));
      expect(a.toString(), 'Money(1 RUB)');
      expect(a.isZero, isFalse);
      expect(const Money.zero('RUB').isZero, isTrue);
      expect(const Money(-1, 'RUB').isNegative, isTrue);
      expect(() => Money(1, 'RU'), throwsA(isA<AssertionError>()));
      expect(() => Money.zero('RU'), throwsA(isA<AssertionError>()));
      expect(
        () => [a, const Money(1, 'USD')]..sort(),
        throwsA(isA<CurrencyMismatchError>()),
      );
    },
  );

  test('BusinessDate strict parse, leap day and UTC day arithmetic', () {
    for (final text in ['2024-02-29', '1970-01-01', '2025-12-31']) {
      expect(BusinessDate.parse(text).toString(), text);
      expect(
        BusinessDate.parse(text).hashCode,
        BusinessDate.parse(text).hashCode,
      );
    }
    for (final text in [
      '2025-02-29',
      '2026-00-01',
      '2026-13-01',
      '2026-01-00',
      '2026-04-31',
      '2026-1-01',
      '2026-01-01T00:00:00Z',
    ]) {
      expect(() => BusinessDate.parse(text), throwsFormatException);
    }
    expect(const BusinessDate(1970, 1, 1).daysSinceEpoch, 0);
    expect(const BusinessDate(1969, 12, 31).daysSinceEpoch, -1);
    expect(
      const BusinessDate(2024, 2, 28).addDays(1),
      const BusinessDate(2024, 2, 29),
    );
    expect(
      const BusinessDate(2024, 2, 29).addDays(1),
      const BusinessDate(2024, 3, 1),
    );
    expect(
      const BusinessDate(2025, 12, 31).addDays(1),
      const BusinessDate(2026, 1, 1),
    );
    expect(
      BusinessDate.ofUtc(DateTime.utc(2026, 1, 1, 23)),
      const BusinessDate(2026, 1, 1),
    );
    expect(() => BusinessDate.ofUtc(DateTime(2026)), throwsArgumentError);
  });

  test(
    'DateRange half-open boundaries, adjacency and unbounded intersection',
    () {
      const d0 = BusinessDate(2025, 12, 31);
      const d1 = BusinessDate(2026, 1, 1);
      const d2 = BusinessDate(2026, 1, 2);
      final old = DateRange(d0, d1);
      final current = DateRange(d1, null);
      expect(old.contains(d0), isTrue);
      expect(old.contains(d1), isFalse);
      expect(current.contains(d1), isTrue);
      expect(old.overlaps(current), isFalse);
      expect(old.intersect(current), isNull);
      expect(current.intersect(DateRange(d0, d2)), DateRange(d1, d2));
      expect(current.intersect(DateRange(d2, null)), DateRange(d2, null));
      expect(DateRange(d0, d2).overlaps(old), isTrue);
      expect(() => DateRange(d1, d0), throwsArgumentError);
      expect(() => DateRange(d1, d1), throwsArgumentError);
      for (var i = 1; i <= 1000; i++) {
        final end = d0.addDays(i);
        final left = DateRange(d0, end);
        final right = DateRange(end, null);
        expect(left.contains(end.addDays(-1)), isTrue);
        expect(left.contains(end), isFalse);
        expect(right.contains(end), isTrue);
        expect(left.overlaps(right), isFalse);
        expect(right.overlaps(left), isFalse);
        expect(left.intersect(right), right.intersect(left));
      }
    },
  );

  test('Quantity guards unit arithmetic and ordering', () {
    const a = Quantity(1000000000, 'kg');
    const b = Quantity(2000000000, 'kg');
    expect(a + b, const Quantity(3000000000, 'kg'));
    expect(b - a, a);
    expect(a.compareTo(b), lessThan(0));
    expect(a.hashCode, const Quantity(1000000000, 'kg').hashCode);
    const other = Quantity(1000000000, 'l');
    for (final operation in <Object Function()>[
      () => a + other,
      () => a - other,
      () => a.compareTo(other),
    ]) {
      expect(operation, throwsA(isA<UnitMismatchError>()));
    }
    expect(a == other, isFalse);
    expect(
      () => const Quantity(0x7fffffffffffffff, 'kg') + a,
      throwsA(isA<MoneyOverflowError>()),
    );
  });
}
