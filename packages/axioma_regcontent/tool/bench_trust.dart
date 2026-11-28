import 'dart:convert';
import 'dart:io';

import '../../axioma_data/test/support/regcontent_volume.dart';
import '../test/integration/fixtures.dart';

/// Diagnostic volume experiment. No latency gate or production SLO claim.
Future<void> main(List<String> args) async {
  final rows = int.parse(args.single);
  for (final pg in [false, true]) {
    final host = await Host.open(pg: pg);
    try {
      final signed = SignedFixtures();
      await signed.init();
      final client = host.client(signed);
      final candidate = await signed.candidate(await host.pack());
      (await client.apply(
        (await client.verifyCandidate(candidate)).getOrThrow(),
      )).getOrThrow();
      await seedRegcontentHistory(host.fixture, rows, pg: pg);
      final samples = <String, List<int>>{};
      for (final scoped in [false, true]) {
        final elapsed = <int>[];
        for (var i = 0; i < 13; i++) {
          final timer = Stopwatch()..start();
          await host.db.regcontent.transaction('RU', 'stable', () async {
            if (scoped) {
              final evidence = await host.db.regcontent.trustEvidence(
                'RU',
                'stable',
              );
              if (evidence.accepted.length != 1) {
                throw StateError('Lane leakage');
              }
            } else {
              // Previous implementation fetched each complete table twice.
              for (var pass = 0; pass < 2; pass++) {
                await host.db.regcontent.rows('regc_tuf_state');
                await host.db.regcontent.rows('regc_apply_log');
              }
            }
          });
          if (i >= 3) elapsed.add(timer.elapsedMicroseconds);
        }
        samples[scoped ? 'scoped_us' : 'previous_us'] = elapsed;
      }
      stdout.writeln(
        jsonEncode({
          'db': pg ? 'pg' : 'sqlite',
          'unrelated_rows': rows,
          'warmups': 3,
          'scope': 'writer lock + trust reads (no signature verification)',
          'samples': samples,
          'plan': await explainRegcontent(host.fixture, pg: pg),
        }),
      );
    } finally {
      await host.fixture.close();
    }
  }
}
