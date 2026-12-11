import 'package:axioma_tax/axioma_tax.dart';
import 'package:decimal/decimal.dart';
import 'package:test/test.dart';

void main() {
  group('rounding prerequisite', () {
    test('signed ties and explicit currency factor', () {
      for (final unit in RoundingUnit.values) {
        for (final mode in TaxRoundingMode.values) {
          final r = Rounding(
            unit: unit,
            mode: mode,
            scope: RoundingScope.perDocument,
          );
          for (final factor in [1, 100, 1000]) {
            final scale = unit == RoundingUnit.major ? factor : 1;
            for (final sign in [-1, 1]) {
              final raw = Decimal.parse('2.5') * Decimal.fromInt(scale * sign);
              expect(
                r
                    .apply(raw, minorPerMajor: factor, currencyCode: 'RUB')
                    .amountMinor,
                (mode == TaxRoundingMode.halfEven ? 2 : 3) * scale * sign,
              );
            }
            for (var i = -250; i < 250; i++) {
              final out = r.apply(
                Decimal.parse('$i.37'),
                minorPerMajor: factor,
                currencyCode: 'RUB',
              );
              expect(
                r.apply(
                  Decimal.fromInt(out.amountMinor),
                  minorPerMajor: factor,
                  currencyCode: 'RUB',
                ),
                out,
              );
            }
          }
        }
      }
    });
  });
}
