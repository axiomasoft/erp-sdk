// ILLUSTRATIVE DEV SEED — не является налоговым контентом.
@Tags(['golden'])
library;

import 'dart:io';
import 'package:axioma_tax/src/dev_seed/loader.dart';
import 'package:test/test.dart';
import 'support.dart';

void main() {
  test('illustrative calendar, working week and loader guard', () async {
    final host = await GoldenHost.open(
      postgres: Platform.environment['DIALECT'] == 'postgres',
      calendar: true,
    );
    addTearDown(host.close);
    final rows = readJsonLines('lib/src/dev_seed/illustrative.jsonl');
    expect(
      rows.where((r) => r['table'] == 'ref_production_calendar'),
      hasLength(365),
    );
    for (final date in [DateTime.utc(2026), DateTime.utc(2026, 12, 31)]) {
      final calendar = await host.fixture.repositories
          .table('ref_production_calendar')
          .asOf(date);
      expect(calendar, hasLength(1));
      expect(calendar.single.values['year'], 2026);
      expect(
        calendar.single.values['legal_source_id'],
        host.symbols['demo-law'],
      );
      final week = await host.fixture.repositories
          .table('ref_working_week')
          .asOf(date);
      expect(week.single.values['weekday_mask'], 31);
    }
    await expectLater(
      loadIllustrativeSeed(
        profile: IllustrativeProfile.test,
        records: [
          {
            ...rows.first,
            'legal_source': {'kind': 'real'},
          },
        ],
        repositories: host.fixture.repositories,
        insertReference: (_) => throw StateError('must reject before write'),
      ),
      throwsFormatException,
    );
  });
}
