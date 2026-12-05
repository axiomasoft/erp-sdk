import 'dart:math';
import 'dart:typed_data';

import 'package:axioma_assistant/axioma_assistant.dart';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_fiscal/axioma_fiscal.dart';
import 'package:axioma_receipt/axioma_receipt.dart';
import 'package:axioma_sync/axioma_sync.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import '../../../axioma_assistant/test/support/host.dart' as ai;
import '../../../axioma_data/test/support/harness.dart' as data;
import '../../../axioma_fiscal/test/integration/recovery_test.dart'
    show TestAuthz, TestPreparer;
import '../support/host.dart' as h;

final class Printer extends ReceiptPrinterDriver {
  int calls = 0;
  @override
  String get deviceId => h.id(50);
  @override
  String get revision => 'it8-emulator/1';
  @override
  Future<PrintOutcome> send(String jobId, Uint8List bytes) async => ++calls == 1
      ? const PrintNoEffect('offline', retriable: true)
      : const PrintConfirmed();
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
  for (final pg in [false, true]) {
    test(
      'IT8 ${pg ? 'PG' : 'SQLite'} two stations, one authority, network '
      'faults, recovery and isolated printing',
      () async {
        final fixture = await (pg
            ? data.Fixture.postgres()
            : data.Fixture.sqlite());
        addTearDown(fixture.close);
        final db = await fixture.open(
          schema: [...h.schema(), FiscalSchemaModule(), ReceiptSchemaModule()],
        );
        final access = db.forOrganization(h.org);
        final ctx = h.HostContext(access);
        final clock = FixedClock(h.now);
        final ids = UuidV7UlidGenerator(clock);
        final authority = await access.claimAuthority(
          'venue',
          h.id(10),
          ids: ids,
          anchorPort: _TestAnchorPort(h.org.value.toString()),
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
        await expectLater(
          access.claimAuthority('venue', h.id(20), ids: ids),
          throwsStateError,
        );
        final strategy = h.Strategy();
        final transport = h.Transport();
        var peer = h.id(10);
        final engine = SyncEngine(
          storage: access.sync,
          authority: authority,
          context: () => ctx,
          clock: clock,
          ids: ids,
          nodeId: h.id(10),
          transport: transport,
          strategy: strategy,
          protocolVersion: 2,
          authenticatePeer: () => SyncPeer(
            orgId: h.id(1),
            nodeId: peer,
            allowedOrigins: [h.id(10), h.id(20)],
            isActive: true,
          ),
          notifyConflict: (_) async {},
        );
        final adapter = h.DocumentAdapter();
        engine.registerAdapter(adapter);
        Future<SyncAck> receive(SyncInboundItem item) {
          peer = item.originNodeId;
          return engine.receive(
            SyncEnvelope(
              syncProtocolVersion: 1,
              batchId: ids.next().toString(),
              correlationId: h.correlation,
              orgId: item.orgId,
              originNodeId: peer,
              items: [item],
            ).encode(),
          );
        }

        final records = [
          for (var i = 0; i < 30; i++)
            SyncInboundItem.fromJson({
              ...h.item(100 + i).toJson(),
              'originNodeId': h.id(i.isEven ? 10 : 20),
            }),
        ];
        final random = Random(740024);
        final attempts = [...records, ...records, ...records]..shuffle(random);
        // A partition/drop leaves no receiver effect; reconnect replays
        // originals.
        for (final item in attempts) {
          if (random.nextBool()) await receive(item);
        }
        for (final item in records.reversed) {
          expect(
            (await receive(item)).items[item.idempotencyKey],
            isA<Accepted>(),
          );
        }
        expect(adapter.applies, 30);
        final unknown = h.item(700, type: 'missing.plugin');
        expect(
          (await receive(unknown)).items[unknown.idempotencyKey],
          isA<AcceptedParked>(),
        );
        final foreign = h.item(701, organization: 3);
        final denial =
            (await receive(foreign)).items[foreign.idempotencyKey]! as Rejected;
        expect(denial.retriable, false);
        expect(
          await access.sync.transaction(
            () => access.sync.inbox(foreign.idempotencyKey),
          ),
          isNull,
        );
        await access.transaction(() => engine.enqueue(records.first));
        strategy.online = false;
        await engine.drainOnce();
        expect(transport.calls, 0);
        strategy.online = true;
        transport.send = (batch) async {
          await engine.receive(batch.encode());
          throw StateError('dropped ack after commit');
        };
        peer = h.id(10);
        expect((await engine.drainOnce()).retried, 1);
        clock.advance(const Duration(hours: 1));
        await engine.recover();
        transport.send = (batch) => engine.receive(batch.encode());
        expect((await engine.drainOnce()).accepted, 1);
        expect(adapter.applies, 30);

        final fiscalJobs = access.jobs(DurableQueueKind.fiscal, ids: ids);
        final driver = EmulatedFiscalDriver(
          deviceId: h.id(40),
          clock: clock,
          script: [EmulatedRegister.loseResponseAfterAccept],
        );
        final preparer = TestPreparer();
        FiscalService fiscal() => FiscalService(
          storage: fiscalJobs,
          authority: authority,
          driver: driver,
          preparer: preparer,
          clock: clock,
          ids: ids,
          authorizer: PdpFiscalAuthorizer(
            authz: TestAuthz(),
            readSubject: (actor) async =>
                Subject(actor, h.id(1), const ['cashier']),
            context: AuthzContext.new,
          ),
        );
        var service = fiscal();
        final receipt = NormalizedReceipt(
          orgId: h.id(1),
          kind: ReceiptKind.income,
          businessDate: const BusinessDate(2026, 9, 27),
          items: [
            ChargeItem(
              title: 'illustrative',
              unitPrice: const Money(101, 'RUB'),
              qty: const Quantity(1000000000, 'piece'),
            ),
          ],
          payments: [const PayItem(PayKind.cash, Money(101, 'RUB'))],
        );
        final job = await service.register(
          receipt,
          idempotencyKey: 'payment.closed:one',
          actorId: h.id(4),
          correlationId: h.correlation,
        );
        expect(
          await service.register(
            receipt,
            idempotencyKey: 'payment.closed:one',
            actorId: h.id(4),
            correlationId: h.correlation,
          ),
          job,
        );
        await service.drainOnce();
        await service.close();
        service = fiscal();
        await service.drainOnce();
        expect((await fiscalJobs.get(job))!.state, 'reconciled');
        expect(driver.sends, 1);
        expect(driver.documentCount, 1);
        final printer = Printer();
        final prints = PrintDispatcher(
          storage: access.jobs(DurableQueueKind.receipt, ids: ids),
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
          authorize: (actor, org) async {
            if (actor != h.id(4) || org != h.id(1)) {
              throw StateError('Denied printer actor');
            }
          },
          clock: clock,
          ids: ids,
        );
        await prints.enqueue(
          PrintableReceipt([const ReceiptRow('Total', right: '1.01 RUB')]),
          key: 'print:one',
          actorId: h.id(4),
          correlationId: h.correlation,
        );
        await prints.drainOnce();
        clock.advance(const Duration(minutes: 1));
        await prints.drainOnce();
        expect(printer.calls, 2);
        expect(driver.documentCount, 1);
        expect(driver.sends, 1);
        final host = ai.HostFixture(organization: h.id(1));
        var cloudCalls = 0;
        final assistant = AssistantOrchestrator(
          registry: host.registry,
          availability: () => const AssistantAvailability(connected: false),
          cloud: (_, _) async {
            cloudCalls++;
            return [];
          },
          deterministic: (_, _) async => [],
        );
        final turn = await assistant.run(
          AssistantPlan(
            correlationId: h.correlation,
            writeTools: [],
            instruction: 'Local command palette',
          ),
          AssistantCancellation(),
        );
        expect(turn.progress.banner, 'offline-limited');
        expect(cloudCalls, 0);
        await service.close();
      },
    );
  }
}
