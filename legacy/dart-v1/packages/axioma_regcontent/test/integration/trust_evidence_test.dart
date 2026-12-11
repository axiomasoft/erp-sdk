import 'dart:convert';

import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  for (final pg in [false, true]) {
    test('${pg ? 'pg' : 'sqlite'} trust evidence isolates lane and retains '
        'all accepted floors and time after cache loss', () async {
      final signed = SignedFixtures();
      await signed.init();
      final host = await Host.open(pg: pg);
      addTearDown(host.fixture.close);
      final client = host.client(signed);
      final c = await signed.candidate(await host.pack(), version: 2);
      final verified = (await client.verifyCandidate(c)).getOrThrow();
      expect((await client.apply(verified)).isOk, isTrue);
      final original = (await host.db.regcontent.rows('regc_apply_log')).single;
      for (final lane in [('KZ', 'stable'), ('RU', 'urgent')]) {
        await host.db.regcontent.append('regc_apply_log', {
          ...original,
          'id': '${lane.$1}:${lane.$2}',
          'applied_at': DateTime.utc(2040).microsecondsSinceEpoch,
          'accepted_metadata': jsonEncode({
            'jurisdiction': lane.$1,
            'channel': lane.$2,
            'roles': <String, String>{},
          }),
        });
      }
      await host.db.regcontent.append('regc_apply_log', {
        ...original,
        'id': 'failure',
        'status': 'failed',
        'accepted_metadata': '{}',
        'applied_at': DateTime.utc(2040).microsecondsSinceEpoch,
      });
      final evidence = await host.db.regcontent.trustEvidence('RU', 'stable');
      expect(evidence.states, hasLength(4));
      expect(evidence.accepted.map((r) => r['id']), [original['id']]);
      // An unrelated lane/failure cannot freeze this repository's time.
      expect((await client.verifyCandidate(c)).isOk, isTrue);
      await host.fixture.raw('DELETE FROM regc_tuf_state', null);
      host.clock.now = DateTime.utc(2020);
      expect((await client.verifyCandidate(c)).isOk, isTrue);
      expect(
        (await client.verifyCandidate(
          await signed.candidate(await host.pack()),
        )).isErr,
        isTrue,
      );
      // Immutable accepted time remains binding after both clock/cache rollback.
      await host.db.regcontent.append('regc_apply_log', {
        ...original,
        'id': 'future-accepted',
        'applied_at': DateTime.utc(2040).microsecondsSinceEpoch,
      });
      expect((await client.verifyCandidate(c)).isErr, isTrue);
    });
  }
}
