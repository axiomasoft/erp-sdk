import 'package:axioma_data/axioma_data.dart';
import 'package:test/test.dart';

import '../support/harness.dart' as h;
import '../temporal/support.dart' show TestClock, TestIds;

final class Queues extends SchemaModule {
  @override
  String get key => 'test_queues';
  @override
  List<String> get dependencies => ['core'];
  @override
  Set<String> get prefixes => {'fiscal_', 'receipt_', 'ai_'};
  @override
  List<SchemaTable> get tables => [
    for (final kind in DurableQueueKind.values) ...durableQueueTables(kind),
  ];
}

final class _TestAnchorPort implements ExternalAuthorityAnchorPort {
  const _TestAnchorPort(this.orgId);
  final String orgId;
  @override
  Future<ExternalAuthorityAnchor> fetchAnchor(String requestedOrgId) async =>
      ExternalAuthorityAnchor(
        orgId: orgId,
        expectedWriterEpoch: 1,
        highWaterEffectSeq: 0,
      );
}

void main() {
  for (final postgres in [false, true]) {
    group(postgres ? 'durable jobs PG' : 'durable jobs SQLite', () {
      late h.Fixture fixture;
      late AxiomaDatabase db;
      final clock = TestClock();
      late TestIds ids;
      setUp(() async {
        fixture = await (postgres ? h.Fixture.postgres() : h.Fixture.sqlite());
        db = await fixture.open(
          schema: h.modules(extra: [Queues(), RuntimeAuthoritySchemaModule()]),
        );
        ids = TestIds();
      });
      tearDown(() => fixture.close());
      test(
        'atomic intent/journal, tenant isolation, immutable key, CAS and fencing',
        () async {
          final access = db.forOrganization(h.orgA);
          final queue = access.jobs(DurableQueueKind.fiscal, ids: ids);
          const correlation = '0123456789abcdef0123456789abcdef';
          final job = await queue.create(
            id: h.id(500).toString(),
            deviceId: h.id(501).toString(),
            key: 'payment',
            actorId: h.id(502).toString(),
            correlationId: correlation,
            intent: {'minor': 101},
            state: 'queued',
            now: clock.nowUtc(),
          );
          final next = await queue.transition(
            job,
            'sent',
            result: {'attempt': 1},
            now: clock.nowUtc(),
          );
          expect(next.revision, 1);
          await expectLater(
            queue.transition(job, 'confirmed', result: {}, now: clock.nowUtc()),
            throwsStateError,
          );
          expect((await queue.journal(job.id)).map((r) => r['sequence']), [
            0,
            1,
          ]);
          expect(
            await db
                .forOrganization(h.orgB)
                .jobs(DurableQueueKind.fiscal, ids: ids)
                .get(job.id),
            isNull,
          );
          await expectLater(
            queue.create(
              id: h.id(503).toString(),
              deviceId: job.deviceId,
              key: job.idempotencyKey,
              actorId: job.actorId,
              correlationId: correlation,
              intent: {'minor': 999},
              state: 'queued',
              now: clock.nowUtc(),
            ),
            throwsStateError,
          );
          await expectLater(
            queue.transaction(() async {
              await queue.transition(
                next,
                'confirmed',
                result: {},
                now: clock.nowUtc(),
              );
              throw StateError('crash');
            }),
            throwsStateError,
          );
          expect((await queue.get(job.id))!.state, 'sent');
          expect((await queue.journal(job.id)).length, 2);
          final claim = await access.claimAuthority(
            'venue',
            h.id(504).toString(),
            ids: ids,
          );
          await expectLater(
            access.claimAuthority('venue', h.id(505).toString(), ids: ids),
            throwsStateError,
          );
          await claim.release();
          await expectLater(claim.verify(), throwsStateError);
          final replacement = await access.claimAuthority(
            'venue',
            h.id(505).toString(),
            ids: ids,
            anchorPort: _TestAnchorPort(h.orgA.value.toString()),
            clock: clock,
          );
          await expectLater(replacement.verify(), throwsStateError);
          await replacement.recordLineage(
            id: ids.next().toString(),
            lineageId: ids.next().toString(),
            dbWriterEpoch: 1,
            lastExternalEffectSeq: 0,
            highWaterHlc: '2026-12-05T00:00:00Z#0',
            now: clock.nowUtc(),
          );
          await replacement.verify();
        },
      );
    }, tags: [if (postgres) 'pg' else 'sqlite']);
  }
}
