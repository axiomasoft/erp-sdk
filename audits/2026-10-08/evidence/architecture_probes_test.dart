// Audit characterizations: these assertions reproduce the CURRENT gaps.
// A passing probe confirms the reported behavior, not architectural correctness.
import 'dart:async';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_assistant/axioma_assistant.dart';
import 'package:axioma_core/axioma_core.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_events/axioma_events.dart';
import 'package:axioma_mcp/axioma_mcp.dart';
import 'package:axioma_receipt/axioma_receipt.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:riverpod/riverpod.dart';
import 'package:test/test.dart';

import '../../../packages/axioma_core/test/unit/fixtures.dart' as core;
import '../../../packages/axioma_data/test/support/harness.dart' as data;
import '../../../packages/axioma_assistant/test/support/host.dart' as assistant;
import '../../../packages/axioma_receipt/test/integration/dispatcher_test.dart'
    show TestPrinter;

void main() {
  test('AUD-07 revoked first print job prevents a later allowed job', () async {
    final clock = FixedClock(DateTime.utc(2026));
    final ids = UuidV7UlidGenerator(clock);
    final db = await AxiomaDatabase.compose(
      connection: const MemoryConnection(),
      modules: data.modules(
        extra: [RuntimeAuthoritySchemaModule(), ReceiptSchemaModule()],
      ),
    );
    addTearDown(db.close);
    final access = db.forOrganization(data.orgA);
    final authority = await access.claimAuthority(
      'venue',
      data.id(10).toString(),
      ids: ids,
    );
    final jobs = access.jobs(DurableQueueKind.receipt, ids: ids);
    final printer = TestPrinter();
    final firstActor = data.id(4).toString();
    final nextActor = data.id(5).toString();
    var revoked = false;
    final dispatcher = PrintDispatcher(
      storage: jobs,
      authority: authority,
      driver: printer,
      renderer: EscPosRenderer(
        ReceiptPrinterProfile(
          deviceId: printer.deviceId,
          revision: printer.revision,
          columns: 32,
          charset: ReceiptCharset.utf8,
          initialize: const [],
        ),
      ),
      authorize: (actor, _) async {
        if (revoked && actor == firstActor) throw StateError('revoked');
      },
      clock: clock,
      ids: ids,
    );
    final receipt = PrintableReceipt([const ReceiptRow('Item')]);
    await dispatcher.enqueue(
      receipt,
      key: 'first',
      actorId: firstActor,
      correlationId: '0123456789abcdef0123456789abcdef',
    );
    final second = await dispatcher.enqueue(
      receipt,
      key: 'second',
      actorId: nextActor,
      correlationId: '0123456789abcdef0123456789abcdef',
    );
    revoked = true;
    await expectLater(dispatcher.drainOnce(), throwsStateError);
    await expectLater(dispatcher.drainOnce(), throwsStateError);
    expect(printer.calls, 0);
    expect((await jobs.get(second))!.state, 'queued');
  });
  test('AUD-06 offline turn reports queued with no persistence sink', () async {
    final host = assistant.HostFixture();
    host.registry.registerTool(
      host.tool(name: 'post', tier: ToolTier.operational),
    );
    final orchestrator = AssistantOrchestrator(
      registry: host.registry,
      availability: () => const AssistantAvailability(connected: false),
      cloud: (_, _) async => [],
      deterministic: (_, _) async => [
        AssistantStep(id: 'step', tool: 'post', arguments: {}),
      ],
    );
    final turn = await orchestrator.run(
      AssistantPlan(
        correlationId: 'offline-turn',
        writeTools: ['post'],
        instruction: 'Post document',
      ),
      AssistantCancellation(),
    );
    expect(orchestrator.queueOffline, isNull);
    expect(turn.progress.phase, AssistantPhase.queuedReconfirmation);
    expect(host.bus.writes, 0);
  });
  test(
    'AUD-01 audit failure after effect permits duplicate on retry',
    () async {
      var effects = 0;
      final sink = FailOnceAudit();
      final bus = makeBus(
        [
          IdempotencyMiddleware(core.MemoryIdempotencyStore()),
          AuditMiddleware(sink, FixedClock(DateTime.utc(2026))),
        ],
        (_, _) async => Result.ok(++effects),
      );
      final command = core.envelope(
        correlationId: CorrelationId.fromUlid(core.id(4)),
        idempotencyKey: 'same-intent',
      );
      await expectLater(bus.dispatch<Object?, int>(command), throwsException);
      expect(effects, 1);
      expect((await bus.dispatch<Object?, int>(command)).valueOrNull, 2);
      expect(effects, 2);
    },
  );

  test('AUD-02 same key with different payload returns old success', () async {
    var effects = 0;
    final bus = makeBus(
      [IdempotencyMiddleware(core.MemoryIdempotencyStore())],
      (_, payload) async {
        effects++;
        return Result.ok(payload! as int);
      },
    );
    final a = await bus.dispatch<Object?, int>(
      core.envelope(idempotencyKey: 'k', payload: 10),
    );
    final b = await bus.dispatch<Object?, int>(
      core.envelope(idempotencyKey: 'k', payload: 99),
    );
    expect(a.valueOrNull, 10);
    expect(b.valueOrNull, 10);
    expect(effects, 1);
  });

  test(
    'AUD-03 buildContext exception skips rollback of completed stages',
    () async {
      final stopped = <KernelStage>[];
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final bootstrap = KernelBootstrap(
        profile: DeployProfile.standalone,
        container: container,
        steps: stages(stopped),
        buildContext: () => throw StateError('missing product override'),
        scheduler: core.TestScheduler(),
        readiness: KernelReadiness(),
      );
      await expectLater(bootstrap.run(), throwsStateError);
      expect(stopped, isEmpty);
    },
  );

  test('AUD-03 stage StateError also skips rollback', () async {
    final stopped = <KernelStage>[];
    final steps = stages(stopped);
    steps[2] = KernelLifecycleStep(
      stage: KernelStage.migrated,
      start: () async => throw StateError('schema mismatch'),
    );
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final bootstrap = KernelBootstrap(
      profile: DeployProfile.standalone,
      container: container,
      steps: steps,
      buildContext: () => core.testContext(authz: core.FakeAuthz()),
      scheduler: core.TestScheduler(),
      readiness: KernelReadiness(),
    );
    await expectLater(bootstrap.run(), throwsStateError);
    expect(stopped, isEmpty);
  });

  test('AUD-04 scheduler stop completes while its task is running', () async {
    final clock = FixedClock(DateTime.utc(2026));
    final scheduler = InProcessScheduler(
      clock: clock,
      envelopeFactory: EnvelopeFactory(
        clock: clock,
        ids: UuidV7UlidGenerator(clock),
      ),
    );
    final entered = Completer<void>();
    final release = Completer<void>();
    var finished = false;
    await scheduler.register(
      ScheduledTask(
        key: 'slow',
        at: clock.nowUtc(),
        run: (_) async {
          entered.complete();
          await release.future;
          finished = true;
        },
      ),
    );
    await scheduler.start();
    await entered.future.timeout(const Duration(seconds: 2));
    await scheduler.stop();
    expect(finished, isFalse);
    release.complete();
    await Future<void>.delayed(Duration.zero);
    expect(finished, isTrue);
  });

  test('AUD-04 periodic tasks overlap without a configured policy', () async {
    final clock = FixedClock(DateTime.utc(2026));
    final scheduler = InProcessScheduler(
      clock: clock,
      envelopeFactory: EnvelopeFactory(
        clock: clock,
        ids: UuidV7UlidGenerator(clock),
      ),
    );
    final overlap = Completer<void>();
    final release = Completer<void>();
    var running = 0;
    await scheduler.register(
      ScheduledTask(
        key: 'overlap',
        every: const Duration(milliseconds: 5),
        run: (_) async {
          running++;
          if (running == 2) overlap.complete();
          await release.future;
          running--;
        },
      ),
    );
    await scheduler.start();
    await overlap.future.timeout(const Duration(seconds: 2));
    await scheduler.stop();
    expect(running, greaterThanOrEqualTo(2));
    release.complete();
    await Future<void>.delayed(Duration.zero);
  });

  test(
    'AUD-05 authorized facet exposes database and another tenant capability',
    () async {
      final db = await AxiomaDatabase.compose(
        connection: const MemoryConnection(),
        modules: data.modules(),
      );
      addTearDown(db.close);
      final denied = core.FakeAuthz(
        decision: core.testDecision(allowed: false),
      );
      final restricted = db
          .forOrganization(data.orgA)
          .authorized(
            RepositoryReadAuthorization(
              authz: denied,
              subject: Subject(
                core.id(2).toString(),
                data.orgA.value.toString(),
                const [],
              ),
              context: AuthzContext(),
              auditRead: (_) async {},
            ),
          );
      await db
          .forOrganization(data.orgB)
          .parties
          .create(
            id: data.id(501),
            kind: 'legal',
            name: 'Tenant B',
            createdAtEpoch: 0,
          );
      expect(() => restricted.finance, throwsStateError);
      final elevated = restricted.database.forOrganization(data.orgB);
      expect(elevated.finance, isA<FinanceStorage>());
      final read = await elevated.parties.get(data.id(501));
      expect(read.valueOrNull?.name, 'Tenant B');
    },
  );
}

CommandBusImpl makeBus(
  List<CommandMiddleware> chain,
  CommandHandler<Object?, int> handler,
) {
  final registry = CommandRegistry();
  registry.register(
    CommandSpec<Object?, int>(
      key: 'test.run',
      requiredAbility: 'test.run',
      handler: handler,
      payloadJsonSchema: const {'type': 'object'},
    ),
  );
  return CommandBusImpl(
    registry: registry,
    chain: chain,
    context: () => core.testContext(authz: core.FakeAuthz()),
    readiness: KernelReadiness()..markReady(),
  );
}

List<KernelLifecycleStep> stages(List<KernelStage> stopped) => [
  for (final stage in [
    KernelStage.configLoaded,
    KernelStage.dbOpened,
    KernelStage.migrated,
    KernelStage.pluginsActivated,
    KernelStage.projectionsReady,
  ])
    KernelLifecycleStep(
      stage: stage,
      start: () async => const Result.ok(null),
      stop: () async => stopped.add(stage),
    ),
];

final class FailOnceAudit implements AuditSink {
  bool fail = true;
  @override
  Future<void> record(AuditRecord record) async {
    if (fail) {
      fail = false;
      throw Exception('simulated audit store outage');
    }
  }
}
