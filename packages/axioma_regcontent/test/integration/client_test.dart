import 'dart:convert';
import 'package:axioma_regcontent/axioma_regcontent.dart';
import 'package:test/test.dart';
import 'fixtures.dart';

void main() {
  for (final pg in [false, true]) {
    group(pg ? 'PostgreSQL synthetic SDK' : 'SQLite synthetic SDK', () {
      late Host host;
      late SignedFixtures signed;
      late RegulatoryClient client;
      setUp(() async {
        signed = SignedFixtures();
        await signed.init();
        host = await Host.open(pg: pg);
        client = host.client(signed);
      });
      tearDown(() async {
        await host.fixture.close();
      });
      test(
        'actual signed ZIP, staged golden, commit, cache/notice, '
        'restart/no duplicate',
        () async {
          final c = await signed.candidate(await host.pack());
          final p = (await client.verifyCandidate(c)).getOrThrow();
          expect((await client.validate(p)).isOk, isTrue);
          expect(
            await host.fixture.raw('SELECT * FROM tax_rule', null),
            isEmpty,
          );
          expect((await client.golden(p)).isOk, isTrue);
          final result = await client.apply(p);
          expect(result.failureOrNull, isNull);
          expect(host.notices, 1);
          expect(host.cache.generation, 1);
          expect((await host.db.regcontent.rows('regc_tuf_state')).length, 4);
          expect(
            (await host.db.regcontent.rows('regc_apply_log')).single['status'],
            'applied',
          );
          await host.fixture.open(schema: Host.schema());
          final restarted = Host(
            host.fixture,
            host.fixture.db!,
            host.jurisdiction,
          );
          final newClient = restarted.client(signed);
          final again = (await newClient.verifyCandidate(c)).getOrThrow();
          expect((await newClient.apply(again)).isOk, isTrue);
          expect(
            (await restarted.db.regcontent.rows('regc_apply_log')).length,
            1,
          );
          expect(restarted.notices, 0);
        },
      );
      test(
        'tamper, expiry, mixed identity, unknown payload, '
        'incompatible lane never trusted',
        () async {
          final bytes = await host.pack();
          final good = await signed.candidate(bytes);
          final tamper = TufCandidate(
            targetPath: good.targetPath,
            target: [...bytes, 1],
            roots: [],
            timestamp: good.timestamp,
            snapshot: good.snapshot,
            targets: good.targets,
          );
          for (final c in [
            tamper,
            await signed.candidate(bytes, expired: true),
            await signed.candidate(bytes, channel: 'urgent'),
            await signed.candidate(bytes, jurisdiction: 'KZ'),
            await signed.candidate(await host.pack(unknown: 'injected_field')),
            await signed.candidate(await host.pack(schema: 0)),
            await signed.candidate(bytes, snapshotTargets: 'changed'),
          ]) {
            expect((await client.verifyCandidate(c)).isErr, isTrue);
          }
          expect(await host.db.regcontent.rows('regc_package'), isEmpty);
          expect(await host.db.regcontent.rows('regc_tuf_state'), isEmpty);
        },
      );
      test(
        'golden failure rolls back rules/floors; failed append '
        'preserved separately',
        () async {
          final p = (await client.verifyCandidate(
            await signed.candidate(await host.pack(goldenFail: true)),
          )).getOrThrow();
          expect((await client.apply(p)).isErr, isTrue);
          expect(
            await host.fixture.raw('SELECT * FROM tax_rule', null),
            isEmpty,
          );
          expect(await host.db.regcontent.rows('regc_tuf_state'), isEmpty);
          expect(
            (await host.db.regcontent.rows('regc_apply_log')).single['status'],
            'failed',
          );
          expect(host.notices, 0);
          expect(host.cache.generation, 0);
        },
      );
      test(
        'old AND new root threshold, rotation, newer floor and '
        'rollback after restart',
        () async {
          final bytes = await host.pack();
          final invalid = await signed.makeRoot(2, ['new']);
          expect(
            (await client.verifyCandidate(
              await signed.candidate(bytes, roots: [invalid]),
            )).isErr,
            isTrue,
          );
          final root2 = await signed.makeRoot(2, ['old', 'new']);
          final rotated = await signed.candidate(
            bytes,
            version: 2,
            roots: [root2],
          );
          final p = (await client.verifyCandidate(rotated)).getOrThrow();
          expect((await client.apply(p)).isOk, isTrue);
          final role = (await host.db.regcontent.rows(
            'regc_tuf_state',
          )).firstWhere((r) => r['role'] == 'root');
          expect(role['version'], 2);
          // State deletion models a stale operational cache; log-derived floor
          // wins.
          await host.fixture.raw('DELETE FROM regc_tuf_state', null);
          await host.fixture.open(schema: Host.schema());
          final restarted = Host(
            host.fixture,
            host.fixture.db!,
            host.jurisdiction,
          ).client(signed);
          expect(
            (await restarted.verifyCandidate(
              await signed.candidate(bytes),
            )).isErr,
            isTrue,
          );
          expect(
            (await restarted.apply(
              (await restarted.verifyCandidate(rotated)).getOrThrow(),
            )).isOk,
            isTrue,
          );
        },
      );
      test(
        'idle scheduling and lapse preserve rules; N-1 and immutable identity',
        () async {
          // Target schema custom must agree with the N-1 manifest.
          final bytes = await host.pack();
          final p = (await client.verifyCandidate(
            await signed.candidate(bytes),
          )).getOrThrow();
          host.isIdle = false;
          expect((await client.apply(p)).isErr, isTrue);
          expect(await host.db.regcontent.rows('regc_apply_log'), isEmpty);
          host
            ..isIdle = true
            ..hasEntitlement = false;
          expect((await client.apply(p)).isErr, isTrue);
          host.hasEntitlement = true;
          expect((await client.apply(p)).isOk, isTrue);
          host.hasEntitlement = false;
          expect(
            (await host.fixture.raw('SELECT * FROM tax_rule', null)).length,
            1,
          );
          final changed = (await client.verifyCandidate(
            await signed.candidate(await host.pack(number: 2), version: 2),
          )).getOrThrow();
          host.hasEntitlement = true;
          expect((await client.apply(changed)).isErr, isTrue);
          expect(
            (await host.fixture.raw('SELECT * FROM tax_rule', null)).length,
            1,
          );
          host.clock.now = host.clock.now.add(const Duration(days: 91));
          expect((await client.staleness()).warning, isTrue);
          expect(
            (await client.staleness()).cryptographicOfflineFreshness,
            isFalse,
          );
        },
      );
      test('append-only accepted log rejects mutation', () async {
        final p = (await client.verifyCandidate(
          await signed.candidate(await host.pack()),
        )).getOrThrow();
        expect((await client.apply(p)).isOk, isTrue);
        await expectLater(
          host.fixture.raw("UPDATE regc_apply_log SET status='failed'", null),
          throwsA(anything),
        );
      });
    });
  }
  test(
    'canonical TUF rejects float/control, preserves unicode and sorts keys',
    () {
      expect(tufCanonical({'z': 1, 'a': 'я'}), '{"a":"я","z":1}');
      expect(() => tufCanonical({'a': 0.1}), throwsFormatException);
      expect(() => tufCanonical({'a': '\n'}), throwsFormatException);
      expect(jsonDecode(tufCanonical({'quote': r'"\'})), {'quote': r'"\'});
    },
  );
}
