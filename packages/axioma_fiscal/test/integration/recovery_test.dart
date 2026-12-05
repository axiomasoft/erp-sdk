import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_fiscal/axioma_fiscal.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import '../../../axioma_data/test/support/harness.dart' as h;

final class TestTrace extends DecisionTrace {
  TestTrace()
    : super('test-fiscal', [
        const TraceLine(
          step: 'policy',
          kind: 'policy',
          refId: 'cashier',
          outcome: true,
        ),
      ], const []);
  @override
  String hash() => sha256Hex(
    CanonicalJson.canonicalBytes(lines.map((l) => l.toJson()).toList()),
  );
}

final class TestAuthz implements Authz {
  bool allow = true;
  @override
  Decision can(Subject s, String ability, ResourceRef r, AuthzContext c) =>
      Decision(
        allow && s.orgId == r.orgId ? Effect.allow : Effect.deny,
        allow && s.orgId == r.orgId ? 'allow' : 'deny.condition',
        TestTrace(),
      );
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

final class TestPreparer extends FiscalPreparer {
  int calls = 0;
  @override
  Future<List<PreparedFiscalPart>> prepare(NormalizedReceipt receipt) async {
    calls++;
    return [
      PreparedFiscalPart(
        regimeCode: 'dev-seed',
        totalMinor: receipt.totalMinor,
        payload: {'illustrative': true, 'totalMinor': receipt.totalMinor},
        calculationIds: [h.id(900).toString()],
      ),
    ];
  }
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
    group(postgres ? 'fiscal PG' : 'fiscal SQLite', () {
      late h.Fixture fixture;
      late AxiomaDatabase db;
      late FixedClock clock;
      late UlidGenerator ids;
      late RuntimeAuthority authority;
      late DurableJobStorage storage;
      late TestAuthz authz;
      late TestPreparer preparer;
      late EmulatedFiscalDriver driver;
      late FiscalService service;
      final actor = h.id(4).toString();
      const correlation = '0123456789abcdef0123456789abcdef';
      NormalizedReceipt receipt({int amount = 101}) => NormalizedReceipt(
        orgId: h.orgA.value.toString(),
        kind: ReceiptKind.income,
        businessDate: const BusinessDate(2026, 9, 27),
        items: [
          ChargeItem(
            title: 'dev-seed',
            unitPrice: Money(amount, 'RUB'),
            qty: const Quantity(1000000000, 'piece'),
          ),
        ],
        payments: [PayItem(PayKind.cash, Money(amount, 'RUB'))],
      );
      FiscalService compose() => FiscalService(
        storage: storage,
        authority: authority,
        driver: driver,
        preparer: preparer,
        clock: clock,
        ids: ids,
        authorizer: PdpFiscalAuthorizer(
          authz: authz,
          readSubject: (id) async => id == actor
              ? Subject(actor, h.orgA.value.toString(), const ['cashier'])
              : null,
          context: AuthzContext.new,
        ),
      );
      Future<String> register({String key = 'payment-1'}) => service.register(
        receipt(),
        correlationId: correlation,
        idempotencyKey: key,
        actorId: actor,
      );
      setUp(() async {
        fixture = await (postgres ? h.Fixture.postgres() : h.Fixture.sqlite());
        db = await fixture.open(
          schema: h.modules(
            extra: [RuntimeAuthoritySchemaModule(), FiscalSchemaModule()],
          ),
        );
        clock = FixedClock(DateTime.utc(2026, 9, 27));
        ids = UuidV7UlidGenerator(clock);
        final access = db.forOrganization(h.orgA);
        authority = await access.claimAuthority(
          'venue',
          h.id(10).toString(),
          ids: ids,
          anchorPort: _TestAnchorPort(h.orgA.value.toString()),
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
        storage = access.jobs(DurableQueueKind.fiscal, ids: ids);
        authz = TestAuthz();
        preparer = TestPreparer();
        driver = EmulatedFiscalDriver(
          deviceId: h.id(11).toString(),
          clock: clock,
        );
        service = compose();
      });
      tearDown(() async {
        await service.close();
        await fixture.close();
      });

      test('worker never claims another physical registrar binding', () async {
        final other = await storage.create(
          id: ids.next().toString(),
          deviceId: h.id(12).toString(),
          key: 'another-device',
          actorId: actor,
          correlationId: correlation,
          intent: {'notThisRegistrar': true},
          state: 'queued',
          now: clock.nowUtc(),
        );
        await register();
        await service.drainOnce();
        expect(driver.sends, 1);
        expect((await storage.get(other.id))!.state, 'queued');
      });

      test(
        'shift lost-response recovery, status and reports are distinct from '
        'receipts',
        () async {
          driver.loseShiftResponse = true;
          final close = FiscalShiftCommand(
            operationKey: 'shift-close',
            kind: FiscalShiftKind.close,
            operatorName: 'Dev operator',
          );
          final job = await service.enqueueShift(
            close,
            actorId: actor,
            correlationId: correlation,
          );
          await service.drainOnce();
          expect((await storage.get(job))!.state, 'uncertain');
          await service.close();
          service = compose();
          await service.drainOnce();
          expect((await storage.get(job))!.state, 'reconciled');
          expect(driver.shiftSends, 1);
          expect(driver.documentCount, 0);
          expect(
            (await service.deviceStatus(actorId: actor)).shiftOpenedAt,
            isNull,
          );
          driver.loseShiftResponse = false;
          final opened = await service.enqueueShift(
            FiscalShiftCommand(
              operationKey: 'shift-open',
              kind: FiscalShiftKind.open,
              operatorName: 'Dev operator',
            ),
            actorId: actor,
            correlationId: correlation,
          );
          await service.drainOnce();
          expect((await storage.get(opened))!.state, 'confirmed');
          expect((await service.xReport(actorId: actor))['documents'], 0);
          expect(driver.shiftSends, 2);
          authz.allow = false;
          await expectLater(
            service.deviceStatus(actorId: actor),
            throwsStateError,
          );
          await expectLater(
            service.enqueueShift(
              close,
              actorId: actor,
              correlationId: correlation,
            ),
            throwsStateError,
          );
        },
      );

      test(
        'configured shift policy and marking preflight deny before receipt '
        'send',
        () async {
          driver.shiftOpenedAt = clock.nowUtc().subtract(
            const Duration(hours: 7),
          );
          const policy = FiscalMonitoringPolicy(
            shiftWarningAge: Duration(hours: 5),
            shiftMaximumAge: Duration(hours: 6),
            memoryWarningPercent: 80,
            ofdWarningDays: 3,
          );
          driver
            ..memoryPercent = 90
            ..ofdOfflineDays = 4;
          expect(
            policy.warnings(await driver.status()),
            containsAll([
              'shift_expiring',
              'memory_near_capacity',
              'ofd_offline',
            ]),
          );
          await service.close();
          service = FiscalService(
            storage: storage,
            authority: authority,
            driver: driver,
            preparer: preparer,
            clock: clock,
            ids: ids,
            monitoring: policy,
            authorizer: PdpFiscalAuthorizer(
              authz: authz,
              readSubject: (id) async =>
                  Subject(id, h.orgA.value.toString(), const ['cashier']),
              context: AuthzContext.new,
            ),
          );
          final blocked = await register();
          await service.drainOnce();
          expect((await storage.get(blocked))!.state, 'rejected');
          expect(driver.sends, 0);
          driver.shiftOpenedAt = clock.nowUtc();
          final marked = NormalizedReceipt(
            orgId: h.orgA.value.toString(),
            kind: ReceiptKind.income,
            businessDate: const BusinessDate(2026, 9, 27),
            items: [
              ChargeItem(
                title: 'Dev marked',
                unitPrice: const Money(101, 'RUB'),
                qty: const Quantity(1000000000, 'piece'),
                markingCode: 'unverified',
              ),
            ],
            payments: [const PayItem(PayKind.cash, Money(101, 'RUB'))],
          );
          final denied = await service.register(
            marked,
            idempotencyKey: 'marked',
            actorId: actor,
            correlationId: correlation,
          );
          await service.drainOnce();
          expect((await storage.get(denied))!.state, 'rejected');
          expect(driver.sends, 0);
        },
      );

      test(
        'duplicate submit gives one intent, one preparation, one device '
        'document',
        () async {
          final keys = await Future.wait([register(), register(), register()]);
          expect(keys.toSet().length, 1);
          expect(preparer.calls, 1);
          await service.drainOnce();
          await service.drainOnce();
          expect(driver.documentCount, 1);
          expect(driver.sends, 1);
          expect((await storage.get(keys.first))!.state, 'confirmed');
          final journal = await storage.journal(keys.first);
          expect(journal.map((r) => r['sequence']), [0, 1, 2]);
          expect(
            journal.every((r) => r['correlation_id'] == correlation),
            true,
          );
          await expectLater(
            service.register(
              receipt(amount: 102),
              correlationId: correlation,
              idempotencyKey: 'payment-1',
              actorId: actor,
            ),
            throwsStateError,
          );
        },
      );

      test(
        'lost successful response plus service restart never sends again',
        () async {
          driver = EmulatedFiscalDriver(
            deviceId: h.id(11).toString(),
            clock: clock,
            script: [EmulatedRegister.loseResponseAfterAccept],
          );
          await service.close();
          service = compose();
          final id = await register();
          await service.drainOnce();
          expect((await storage.get(id))!.state, 'uncertain');
          expect(driver.documentCount, 1);
          await service.close();
          service = compose();
          await service.drainOnce();
          await service.drainOnce();
          expect((await storage.get(id))!.state, 'reconciled');
          expect(driver.documentCount, 1);
          expect(driver.sends, 1);
        },
      );

      test(
        'proven absence allows scheduled identical retry; ambiguity blocks '
        'send',
        () async {
          driver = EmulatedFiscalDriver(
            deviceId: h.id(11).toString(),
            clock: clock,
            script: [
              EmulatedRegister.loseResponseBeforeAccept,
              EmulatedRegister.accept,
              EmulatedRegister.foreignDocument,
            ],
          );
          await service.close();
          service = compose();
          final id = await register();
          await service.drainOnce();
          await service.drainOnce();
          expect((await storage.get(id))!.state, 'retryable');
          clock.advance(const Duration(minutes: 1));
          await service.drainOnce();
          expect((await storage.get(id))!.state, 'confirmed');
          final ambiguous = await register(key: 'payment-2');
          await service.drainOnce();
          await service.drainOnce();
          await service.drainOnce();
          expect((await storage.get(ambiguous))!.state, 'manualRecovery');
          expect(driver.sends, 3);
          expect(driver.documentCount, 1);
        },
      );

      test(
        'double authority, wrong tenant, revoked PDP and stale CAS denied',
        () async {
          await expectLater(
            db
                .forOrganization(h.orgA)
                .claimAuthority('venue', h.id(12).toString(), ids: ids),
            throwsStateError,
          );
          final id = await register();
          final old = (await storage.get(id))!;
          authz.allow = false;
          await expectLater(service.drainOnce(), throwsStateError);
          expect(driver.sends, 0);
          expect(
            await db
                .forOrganization(h.orgB)
                .jobs(DurableQueueKind.fiscal, ids: ids)
                .get(id),
            isNull,
          );
          await storage.transition(
            old,
            'sent',
            result: {},
            now: clock.nowUtc(),
          );
          await expectLater(
            storage.transition(old, 'sent', result: {}, now: clock.nowUtc()),
            throwsStateError,
          );
        },
      );
    }, tags: [if (postgres) 'pg' else 'sqlite']);
  }
  test('full FSM matrix rejects every unlisted and terminal transition', () {
    final allowed = <FiscalJobState, Set<FiscalJobState>>{
      FiscalJobState.queued: {FiscalJobState.sent, FiscalJobState.rejected},
      FiscalJobState.sent: {
        FiscalJobState.confirmed,
        FiscalJobState.reconciled,
        FiscalJobState.queued,
        FiscalJobState.retryable,
        FiscalJobState.rejected,
        FiscalJobState.uncertain,
      },
      FiscalJobState.uncertain: {FiscalJobState.reconciling},
      FiscalJobState.reconciling: {
        FiscalJobState.reconciled,
        FiscalJobState.queued,
        FiscalJobState.retryable,
        FiscalJobState.manualRecovery,
      },
      FiscalJobState.retryable: {FiscalJobState.sent},
    };
    for (final from in FiscalJobState.values) {
      for (final to in FiscalJobState.values) {
        if (allowed[from]?.contains(to) ?? false) {
          expect(() => FiscalTransitions.check(from, to), returnsNormally);
        } else {
          expect(() => FiscalTransitions.check(from, to), throwsStateError);
        }
      }
    }
  });
}
