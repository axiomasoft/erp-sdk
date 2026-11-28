import 'dart:async';
import 'dart:io';

import 'package:axioma_tax/axioma_tax.dart';
import 'package:kiri_check/kiri_check.dart';

import '../../../../../tool/test/property_seed.dart';

final int propertySeed = propertyTestSeed(640017);
final int propertyExamples = int.parse(
  Platform.environment['AXIOMA_PROPERTY_EXAMPLES'] ?? '500',
);
Arbitrary<int> genMoneyMinor() => integer(min: 0, max: 10000000000000);
Arbitrary<List<int>> genAmounts() =>
    list(integer(min: 0, max: 10000000), minLength: 1, maxLength: 20);
Arbitrary<RateSchedule> genMarginal() =>
    list(integer(min: 1, max: 1000000), minLength: 1, maxLength: 6).flatMap(
      (widths) =>
          list(
            integer(min: 0, max: 1000000000),
            minLength: widths.length,
            maxLength: widths.length,
          ).map((rates) {
            var lower = 0;
            final brackets = <Bracket>[];
            for (var i = 0; i < widths.length; i++) {
              brackets.add(
                Bracket(
                  id: 'b$i',
                  seq: i,
                  fromMinor: lower,
                  toMinor: i == widths.length - 1 ? null : lower + widths[i],
                  rateNano: rates[i],
                ),
              );
              lower += widths[i];
            }
            return MarginalSchedule(
              id: 'generated',
              baseRef: 'base',
              brackets: brackets,
            );
          }),
    );
void samples<T>(Arbitrary<T> gen, FutureOr<void> Function(T) body) => forAll(
  gen,
  body,
  seed: propertySeed,
  maxExamples: propertyExamples,
  shrinkingPolicy: ShrinkingPolicy.full,
);
