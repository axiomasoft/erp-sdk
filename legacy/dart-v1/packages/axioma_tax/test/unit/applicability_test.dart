import 'package:axioma_tax/axioma_tax.dart';
import 'package:test/test.dart';
import '../support/domain.dart';

void main() {
  group('applicability', () {
    test('unrestricted selectors and nonempty field count', () {
      expect(
        Applicability(payerKind: [], statusRequired: []).filledFieldCount,
        0,
      );
      expect(Applicability().evaluate(facts()).applies, isTrue);
      expect(
        Applicability(
          payerKind: ['ip', 'org'],
          statusRequired: ['a', 'b'],
        ).filledFieldCount,
        2,
      );
    });
    test('OR within allowed statuses, AND between fields, absent veto', () {
      final a = Applicability(
        payerKind: ['ip'],
        statusRequired: ['small', 'micro'],
        statusAbsent: ['revoked'],
      );
      expect(a.evaluate(facts(statuses: ['micro'])).applies, isTrue);
      expect(
        a.evaluate(facts(statuses: ['micro', 'revoked'])).applies,
        isFalse,
      );
      expect(
        a.evaluate(facts(payer: 'other', statuses: ['micro'])).applies,
        isFalse,
      );
      expect(a.evaluate(facts()).applies, isFalse);
    });
    test('activity prefixes are segment and scheme aware', () {
      final set = ActivitySet(
        id: 'v',
        setKey: 'eligible',
        items: [const ActivitySetItem(scheme: 'scheme', codePrefix: '10.1')],
      );
      final a = Applicability(activityInSet: 'eligible');
      bool matches(String scheme, String code) => a
          .evaluate(
            facts(
              activitySets: {'eligible': set},
              codes: [IndustryCode(scheme: scheme, code: code)],
            ),
          )
          .applies;
      expect(matches('scheme', '10.1'), isTrue);
      expect(matches('scheme', '10.1.2'), isTrue);
      expect(matches('scheme', '10.11'), isFalse);
      expect(matches('another', '10.1'), isFalse);
      expect(() => a.evaluate(facts()), throwsA(isA<MissingTaxFact>()));
    });
    test('income shares avoid overflow and floating point', () {
      final a = Applicability(
        shareOfIncome: ShareOfIncomeCond(activitySet: 's', gtePct: 75),
      );
      expect(
        a
            .evaluate(
              facts(
                shares: {
                  's': IncomeShare(
                    partMinor: 750000000000000000,
                    totalMinor: 1000000000000000000,
                  ),
                },
              ),
            )
            .applies,
        isTrue,
      );
      expect(
        a
            .evaluate(
              facts(
                shares: {
                  's': IncomeShare(
                    // Native int64 boundary exceeds the JS exact range.
                    // ignore: avoid_js_rounded_ints
                    partMinor: 749999999999999999,
                    totalMinor: 1000000000000000000,
                  ),
                },
              ),
            )
            .applies,
        isFalse,
      );
    });
    test('registration uses explicit content periods and tenure', () {
      final a = Applicability(
        firstRegistered: FirstRegisteredCond(withinPeriods: 2),
        registeredIn: RegisteredInCond(jurisdiction: 'area', minYears: 1),
      );
      expect(a.evaluate(facts(periods: 1, years: {'area': 1})).applies, isTrue);
      expect(
        a.evaluate(facts(periods: 2, years: {'area': 1})).applies,
        isFalse,
      );
      expect(() => a.evaluate(facts()), throwsA(isA<MissingTaxFact>()));
    });
    test('threshold half-open boundaries require fresh explicit facts', () {
      final a = Applicability(
        threshold: ThresholdCond(metric: 'm', gteMinor: 10, ltMinor: 20),
      );
      TaxFacts withValue(int n, {int mark = 4}) => facts(
        watermark: 4,
        accumulators: {
          'm': AccumulatorFact(
            metricKey: 'm',
            valueMinor: n,
            sourceWatermark: mark,
          ),
        },
      );
      expect(a.evaluate(withValue(10)).applies, isTrue);
      expect(a.evaluate(withValue(19)).applies, isTrue);
      expect(a.evaluate(withValue(20)).applies, isFalse);
      expect(a.evaluate(withValue(9)).applies, isFalse);
      expect(
        () => a.evaluate(withValue(10, mark: 3)),
        throwsA(isA<MissingTaxFact>()),
      );
    });
    test(
      'closed wire format rejects executable predicates and unknown fields',
      () {
        for (final json in [
          '{"predicate":"true"}',
          '{"payer_kind":"ip"}',
          '{"unknown":1}',
          '{"threshold":{"metric":"m","lt_minor":1.5}}',
        ]) {
          expect(
            () => decodeApplicability(json),
            throwsA(isA<TaxContentError>()),
          );
        }
        expect(decodeApplicability('{"predicate":null}').filledFieldCount, 0);
        expect(
          () => decodeFormula('[{"kind":"eval","source":"1"}]'),
          throwsA(isA<TaxContentError>()),
        );
        expect(
          () => decodeFormula(
            '[{"kind":"percent_of_base","rate_nano":1,"eval":true}]',
          ),
          throwsA(isA<TaxContentError>()),
        );
      },
    );
    test('selector collection copied before caller mutates', () {
      final input = ['ip'];
      final a = Applicability(payerKind: input);
      input.clear();
      expect(a.evaluate(facts(payer: 'other')).applies, isFalse);
      expect(() => a.payerKind!.add('other'), throwsUnsupportedError);
    });
  });
}
