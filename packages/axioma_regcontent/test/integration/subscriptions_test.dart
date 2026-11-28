import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_regcontent/axioma_regcontent.dart';
import 'package:test/test.dart';
import '../../../axioma_data/test/support/harness.dart' as data;
import '../../../axioma_data/test/tax_content/support.dart';
import 'fixtures.dart';

void main() {
  test(
    'federal/region entitlement lifetime, tenant isolation and urgent advisory',
    () async {
      final signed = SignedFixtures();
      await signed.init();
      final host = await Host.open(pg: false);
      addTearDown(host.fixture.close);
      for (final seed in data.modules().first.seeds.where(
        (s) => s.table == 'ref_currency',
      )) {
        await insertSeed(host.fixture, seed);
      }
      for (final seed in data.modules()[1].seeds) {
        await insertSeed(
          host.fixture,
          SchemaSeed(seed.table, {
            ...seed.values,
            'country_jurisdiction_id': host.jurisdiction,
          }),
        );
      }
      final subs = RegulatorySubscriptions(
        storage: host.db.regcontent,
        clock: host.clock,
        ids: host.ids,
      );
      final scope = ContentManifestScope('RU', 'urgent', {
        'federal': true,
        'regions': ['73'],
      });
      await subs.update(
        orgId: data.orgA,
        jurisdiction: 'RU',
        channel: 'urgent',
      );
      expect(await subs.allows(data.orgA, scope), isFalse);
      await subs.update(
        orgId: data.orgA,
        jurisdiction: 'RU',
        channel: 'urgent',
        region: '73',
        entitlementUntil: host.clock.now.add(const Duration(days: 1)),
      );
      expect(await subs.allows(data.orgA, scope), isTrue);
      expect(await subs.allows(data.orgB, scope), isFalse);
      host.clock.now = host.clock.now.add(const Duration(days: 2));
      expect(await subs.allows(data.orgA, scope), isFalse);
      host.clock.now = host.clock.now.subtract(const Duration(days: 2));
      final client = host.client(signed, channel: 'urgent');
      final p = (await client.verifyCandidate(
        await signed.candidate(
          await host.pack(channel: 'urgent'),
          channel: 'urgent',
        ),
      )).getOrThrow();
      expect(await client.urgentOverdue(p), isTrue);
      expect((await client.apply(p)).isOk, isTrue);
      expect(await client.urgentOverdue(p), isFalse);
    },
  );
}
