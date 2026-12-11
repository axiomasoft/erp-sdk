@Tags(['property'])
library;

import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:decimal/decimal.dart';
import 'package:kiri_check/kiri_check.dart';
import 'package:kiri_check/stateful_test.dart';
import 'package:test/test.dart';

import '../support/storage.dart';
import 'support/gen.dart';

typedef Contribution = (int, int, int);

final class FoldSystem {
  PayerState state = PayerState.empty('org');
  final journal = <PayerPosting>[];
  void post(Contribution v) {
    final posting = PayerPosting(
      position: journal.length + 1,
      orgId: 'org',
      effectiveDate: BusinessDate(2024 + v.$1, 1, 1),
      deltas: [
        PayerMetricDelta(metricKey: 'income', valueMinor: v.$2),
        PayerMetricDelta.raw(
          metricKey: 'tax.raw_ytd',
          rawDecimal: (Decimal.fromInt(v.$3) * Decimal.parse('0.00000001'))
              .toString(),
        ),
      ],
    );
    journal.add(posting);
    state = state.applyPosting(posting);
    expect(state.applyPosting(posting), same(state));
    state = PayerState.fromJson(state.toJson());
    expect(state.toJson(), PayerState.rebuild('org', journal).toJson());
  }
}

final class FoldBehavior extends Behavior<List<Contribution>, FoldSystem> {
  @override
  List<Contribution> initialState() => [];
  @override
  FoldSystem createSystem(List<Contribution> state) => FoldSystem();
  @override
  void destroySystem(FoldSystem system) {}
  bool verify(List<Contribution> model, FoldSystem system) {
    for (var year = 0; year < 3; year++) {
      final selected = model.where((v) => v.$1 == year);
      if (selected.isEmpty) continue;
      final sum = selected.fold(BigInt.zero, (s, v) => s + BigInt.from(v.$2));
      final raw = selected.fold(BigInt.zero, (s, v) => s + BigInt.from(v.$3));
      final metrics = system.state.metrics.values.where(
        (v) => v.periodYear == 2024 + year,
      );
      expect(
        metrics.singleWhere((m) => m.metricKey == 'income').valueMinor,
        sum.toInt(),
      );
      expect(
        metrics.singleWhere((m) => m.metricKey == 'tax.raw_ytd').rawDecimal,
        (Decimal.parse(raw.toString()) * Decimal.parse('0.00000001'))
            .toString(),
      );
    }
    return true;
  }

  @override
  List<Command<List<Contribution>, FoldSystem>> generateCommands(
    List<Contribution> state,
  ) => [
    Action<List<Contribution>, FoldSystem, Contribution, FoldSystem>(
      'signed posting / retro year',
      combine3(
        integer(min: 0, max: 2),
        integer(min: -100000, max: 100000),
        integer(min: -10000000, max: 10000000),
      ),
      nextState: (s, v) => s.add(v),
      run: (sys, v) {
        sys.post(v);
        return sys;
      },
      postcondition: (s, v, sys) => verify([...s, v], sys),
    ),
    Action0<List<Contribution>, FoldSystem, FoldSystem>(
      'reverse last version',
      precondition: (s) => s.isNotEmpty,
      nextState: (s) {
        final v = s.last;
        s.add((v.$1, -v.$2, -v.$3));
      },
      run: (sys) {
        final p = sys.journal.last;
        sys.post((
          p.effectiveDate.year - 2024,
          -p.deltas.first.valueMinor!,
          -(Decimal.parse(p.deltas.last.rawDecimal!) *
                  Decimal.fromInt(100000000))
              .toBigInt()
              .toInt(),
        ));
        return sys;
      },
      postcondition: (s, sys) {
        final v = s.last;
        return verify([...s, (v.$1, -v.$2, -v.$3)], sys);
      },
    ),
  ];
}

final class TemporalSystem {
  TemporalSystem(this.fixture, this.zone, this.key);
  final TaxFixture fixture;
  final String zone;
  final String key;
  String? current;
}

final class TemporalBehavior extends Behavior<List<int>, TemporalSystem> {
  TemporalBehavior({required this.postgres});
  final bool postgres;
  late TaxFixture fixture;
  late String zone;
  int cycle = 0;
  @override
  Future<void> setUpAll() async {
    fixture = await TaxFixture.open(postgres: postgres);
    zone = (await fixture.jurisdiction('xx')).id;
  }

  @override
  Future<void> tearDownAll() => fixture.close();
  @override
  List<int> initialState() => [];
  @override
  Future<TemporalSystem> createSystem(List<int> state) async {
    return TemporalSystem(fixture, zone, 'cycle-${cycle++}');
  }

  @override
  void destroySystem(TemporalSystem sys) {}
  @override
  List<Command<List<int>, TemporalSystem>> generateCommands(List<int> state) =>
      [
        Action<List<int>, TemporalSystem, int, int>(
          'concurrent supersede / retro validity',
          integer(min: 0, max: 1000000000),
          nextState: (s, v) => s.add(v),
          run: (sys, v) async {
            final retired = sys.current;
            final supersedes = retired == null ? <String>[] : [retired];
            final results = await Future.wait([
              for (final rate in [v, (v + 1) % 1000000001])
                sys.fixture
                    .taxRule(
                      sys.zone,
                      value: rate,
                      key: sys.key,
                      from: '202${3 + rate % 3}-01-01',
                      to: '202${7 + rate % 3}-01-01',
                      supersedes: supersedes,
                    )
                    .then<Object>((r) => r)
                    .catchError((Object e) => e),
            ]);
            final success = results.whereType<TaxTemporalRecord>().toList();
            expect(success, hasLength(1));
            expect(
              results.where((r) => r is! TaxTemporalRecord).single,
              isA<TemporalWriteError>(),
            );
            sys.current = success.single.id;
            final active = await sys.fixture.repositories
                .table('tax_rule')
                .asOf(DateTime.utc(2026));
            final scoped = active
                .where((r) => r.values['rule_key'] == sys.key)
                .toList();
            expect(scoped, hasLength(1));
            expect(scoped.single.id, sys.current);
            return scoped.length;
          },
          postcondition: (s, v, count) => count == 1,
        ),
      ];
}

void main() {
  property('§9.2 PT-11 Non-overlap', () {
    // Real transactions and overlapping concurrent calls on both dialects.
    for (final pg in [false, true]) {
      runBehavior(
        TemporalBehavior(postgres: pg),
        seed: propertySeed,
        maxCycles: propertyExamples,
        maxSteps: 12,
      );
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
  property('§9.2 PT-12 Накопители', () {
    runBehavior(
      FoldBehavior(),
      seed: propertySeed,
      maxCycles: propertyExamples,
      maxSteps: 60,
    );
  });
}
