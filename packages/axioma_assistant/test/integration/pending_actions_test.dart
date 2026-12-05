import 'package:axioma_agentools/axioma_agentools.dart';
import 'package:axioma_assistant/axioma_assistant.dart';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_mcp/axioma_mcp.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import '../../../axioma_data/test/support/harness.dart' as data;
import '../support/host.dart' as host;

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
    group(postgres ? 'assistant PG' : 'assistant SQLite', () {
      late data.Fixture fixture;
      late host.HostFixture h;
      late AgentoolsStorage agtStorage;
      late AssistantPendingActions queue;
      var online = false;
      setUp(() async {
        fixture = await (postgres
            ? data.Fixture.postgres()
            : data.Fixture.sqlite());
        final db = await fixture.open(
          schema: data.modules(
            extra: [
              RuntimeAuthoritySchemaModule(),
              const AgtSchemaModule(),
            ],
          ),
        );
        final clock = FixedClock(DateTime.utc(2026, 9, 27));
        final ids = UuidV7UlidGenerator(clock);
        final access = db.forOrganization(data.orgA);
        final authority = await access.claimAuthority(
          'venue',
          data.id(10).toString(),
          ids: ids,
          anchorPort: _TestAnchorPort(data.orgA.value.toString()),
          clock: clock,
        );
        await authority.recordLineage(
          id: ids.next().toString(),
          lineageId: ids.next().toString(),
          dbWriterEpoch: 1,
          lastExternalEffectSeq: 0,
          highWaterHlc: '2026-09-27T00:00:00Z#0',
          now: clock.nowUtc(),
        );
        agtStorage = db.agentools(access);
        h = host.HostFixture(organization: data.orgA.value.toString());
        h.registry.registerTool(
          h.tool(name: 'save', tier: ToolTier.operational),
        );
        online = false;
        queue = AssistantPendingActions(
          storage: agtStorage,
          authority: authority,
          registry: h.registry,
          clock: h.clock,
          ids: ids,
          deviceId: data.id(11).toString(),
          connected: () => online,
        );
      });
      tearDown(() => fixture.close());
      AssistantPlan plan() => AssistantPlan(
        correlationId: '0123456789abcdef0123456789abcdef',
        writeTools: ['save'],
        instruction: 'Save draft',
      );
      AssistantStep step() => AssistantStep(
        id: 'step1',
        tool: 'save',
        arguments: {'text': 'draft'},
      );

      test(
        'offline proposal survives facade restart, reconnect requires new inspection',
        () async {
          final orchestrator = AssistantOrchestrator(
            registry: h.registry,
            availability: () => AssistantAvailability(connected: online),
            cloud: (_, _) async => [],
            deterministic: (_, _) async => [step()],
            queueOffline: (plan, step) async =>
                (await queue.propose(plan, step)).id,
          );
          final turn = await orchestrator.run(plan(), AssistantCancellation());
          expect(turn.progress.phase, AssistantPhase.queuedReconfirmation);
          final job = (await queue.get(turn.proposalId!))!;
          expect((await queue.propose(plan(), step())).id, job.id);
          expect(h.bus.writes, 0);
          await expectLater(queue.inspect(job.id), throwsStateError);
          online = true;
          final replacement = AssistantPendingActions(
            storage: agtStorage,
            authority: queue.authority,
            registry: h.registry,
            clock: h.clock,
            ids: queue.ids,
            deviceId: queue.deviceId,
            connected: () => online,
          );
          final inspection = await replacement.inspect(job.id);
          // The fresh artifact belongs to its actual inspecting facade.
          await expectLater(queue.confirmAndRun(inspection), throwsStateError);
          final result = await replacement.confirmAndRun(inspection);
          expect(result.isSuccess, true);
          expect(h.bus.writes, 1);
          expect(
            h.bus.envelopes.single.initiator.userId.toString(),
            host.uid(2),
          );
          expect((await queue.get(job.id))!.state, 'complete');
          await expectLater(
            replacement.confirmAndRun(inspection),
            throwsStateError,
          );
          expect(h.bus.writes, 1);
          expect((await queue.journal(job.id)).map((r) => r['state']), [
            'queuedReconfirmation',
            'dispatching',
            'complete',
          ]);
        },
      );

      test(
        'another initiator, revoked PDP and scope expansion never dispatch effects',
        () async {
          await expectLater(
            queue.propose(
              AssistantPlan(
                correlationId: plan().correlationId,
                writeTools: [],
                instruction: 'read',
              ),
              step(),
            ),
            throwsStateError,
          );
          final job = await queue.propose(plan(), step());
          online = true;
          h.current = ToolActor(
            Subject(host.uid(3), data.orgA.value.toString(), const []),
            AuthzContext(),
          );
          await expectLater(queue.inspect(job.id), throwsStateError);
          h.current = ToolActor(
            Subject(host.uid(2), data.orgA.value.toString(), const []),
            AuthzContext(),
          );
          final inspection = await queue.inspect(job.id);
          h.policy.allowed = false;
          final result = await queue.confirmAndRun(inspection);
          expect(result.isSuccess, false);
          expect(h.bus.writes, 0);
          expect((await queue.get(job.id))!.state, 'blocked');
        },
      );
    });
  }
}
