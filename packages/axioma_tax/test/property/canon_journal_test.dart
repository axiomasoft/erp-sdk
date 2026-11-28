@Tags(['property'])
library;

import 'package:axioma_data/axioma_data.dart';
import 'package:kiri_check/kiri_check.dart';
import 'package:test/test.dart';
import '../../../axioma_data/test/projections/projection_test.dart'
    show Journal;
import '../../../axioma_data/test/support/harness.dart' as data;
import '../support/domain.dart' show TestClock, TestIds;
import 'support/gen.dart';

// Minimal host journal fixture. Ledger posting integration belongs to IT-5.
Map<String, Object?> leg(
  int base,
  int transaction,
  String currency,
  String account,
  String calculation,
) => {
  'base_amount_minor': base,
  'transaction_amount_minor': transaction,
  'currency': currency,
  'account_version_id': account,
  'tax_calculation_id': calculation,
};
Map<String, Object?> sumVersions(
  Map<String, Object?> state,
  List<Map<String, Object?>> legs,
) {
  final result = Map<String, Object?>.of(state);
  for (final line in legs) {
    final key = '${line['account_version_id']}::${line['tax_calculation_id']}';
    result[key] =
        (result[key] as int? ?? 0) + (line['base_amount_minor']! as int);
  }
  return result;
}

void main() {
  property('§9.2 PT-14 Мультивалютный баланс', () async {
    for (final postgres in [false, true]) {
      final f = await (postgres
          ? data.Fixture.postgres()
          : data.Fixture.sqlite());
      addTearDown(f.close);
      final db = await f.open();
      final journal = Journal();
      final projection = db.projection(
        orgId: data.orgA,
        key: 'multicurrency',
        version: 1,
        source: journal,
        initial: () => 0,
        reduce: (s, e) =>
            (s! as int) +
            (e! as List).cast<Map<String, Object?>>().fold<int>(
              0,
              (sum, l) => sum + (l['base_amount_minor']! as int),
            ),
        clock: TestClock(),
        ids: TestIds(),
      );
      samples(integer(min: 1, max: 100000000), (base) async {
        final legs = [
          leg(base, base, 'AAA', 'a-v1', 'tax-v1'),
          leg(-base, -base * 2, 'BBB', 'b-v2', 'tax-v1'),
        ];
        expect(
          legs.fold<int>(0, (s, l) => s + (l['base_amount_minor']! as int)),
          0,
        );
        expect(
          legs.fold<int>(
            0,
            (s, l) => s + (l['transaction_amount_minor']! as int),
          ),
          isNot(0),
        );
        final events = journal.events.putIfAbsent(data.orgA, () => []);
        events.add(ProjectionEvent(events.length + 1, legs));
        expect((await projection.ensureReady()).state, 0);
        expect((await projection.rebuild()).state, 0);
      });
    }
  });
  property('§9.2 PT-15 Сторно на version-грануле', () async {
    for (final postgres in [false, true]) {
      final f = await (postgres
          ? data.Fixture.postgres()
          : data.Fixture.sqlite());
      addTearDown(f.close);
      final db = await f.open();
      final journal = Journal();
      final projection = db.projection(
        orgId: data.orgA,
        key: 'version-balance',
        version: 1,
        source: journal,
        initial: () => <String, Object?>{},
        reduce: (s, e) => sumVersions(
          (s! as Map).cast<String, Object?>(),
          (e! as List).cast<Map<String, Object?>>(),
        ),
        clock: TestClock(),
        ids: TestIds(),
      );
      samples(
        combine2(integer(min: 1, max: 100000000), integer(min: 1, max: 100000)),
        (v) async {
          final original = leg(
            v.$1,
            v.$1,
            'AAA',
            'account-${v.$2}',
            'calculation-${v.$2}',
          );
          final reversal = {
            ...original,
            'base_amount_minor': -v.$1,
            'transaction_amount_minor': -v.$1,
          };
          expect(
            reversal['account_version_id'],
            original['account_version_id'],
          );
          expect(
            reversal['tax_calculation_id'],
            original['tax_calculation_id'],
          );
          final events = journal.events.putIfAbsent(data.orgA, () => []);
          events.add(ProjectionEvent(events.length + 1, [original]));
          final posted = (await projection.ensureReady()).state! as Map;
          expect(posted['account-${v.$2}::calculation-${v.$2}'], v.$1);
          events.add(ProjectionEvent(events.length + 1, [reversal]));
          expect(
            ((await projection.ensureReady()).state! as Map).values,
            everyElement(0),
          );
          expect(
            ((await projection.rebuild()).state! as Map).values,
            everyElement(0),
          );
        },
      );
    }
  });
}
