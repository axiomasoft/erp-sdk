import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:test/test.dart';

import '../../axioma_core/test/unit/fixtures.dart' as core;
import '../../axioma_data/test/support/harness.dart' as data;
import 'support/fixture.dart';

void main() {
  for (final pg in [false, true]) {
    test(
      'ledger owns its transaction and recovers ${pg ? 'PG' : 'SQLite'}',
      () async {
        final f = await FinanceFixture.open(
          postgres: pg,
          extra: [CommandSchemaModule()],
        );
        addTearDown(f.raw.close);
        final debit = await f.account('100');
        final credit = await f.account('200');
        final request = f.request(debit, credit, 'ledger-command');
        final store = f.db.commandStore(clock: f.clock, ids: f.ids);
        var attempts = 0;
        final bus = CommandBusImpl(
          registry: CommandRegistry()
            ..register(
              CommandSpec<PostRequest, String>(
                key: 'fin.post',
                requiredAbility: 'fin.entry.post',
                payloadJsonSchema: const {},
                completion: CommandCompletion.idempotentHandler,
                encodePayload: (request) => {
                  ...request.toJson(),
                  'idempotency_key': request.idempotencyKey,
                },
                handler: (context, payload) async {
                  expect(
                    payload.idempotencyKey,
                    context.envelope.idempotencyKey,
                  );
                  final result = await Ledger(context: f.context).post(payload);
                  if (result.isErr) {
                    return Result.failure(result.failureOrNull!);
                  }
                  if (++attempts == 1) {
                    throw StateError('Lost response after ledger commit');
                  }
                  return Result.ok(result.valueOrNull!.id.toString());
                },
              ),
            ),
          chain: [
            const CorrelationMiddleware(),
            IdempotencyMiddleware(store),
            AuditMiddleware(store, f.clock),
          ],
          context: () => core.testContext(authz: core.FakeAuthz()),
          readiness: KernelReadiness()..markReady(),
        );
        Future<Result<String>> invoke() => bus.dispatch<PostRequest, String>(
          CommandEnvelope(
            commandId: data.id(600),
            commandKey: 'fin.post',
            payload: request,
            orgId: data.orgA,
            initiator: const Initiator(actorKind: ActorKind.system),
            correlationId: f.correlationId,
            idempotencyKey: 'ledger-command',
          ),
        );
        await expectLater(invoke(), throwsStateError);
        expect(await f.storage.head(data.orgA), 1);
        final second = await invoke();
        expect(second.isOk, isTrue);
        expect((await invoke()).valueOrNull, second.valueOrNull);
        expect(attempts, 2);
        expect(await f.storage.head(data.orgA), 1);
        final audit = await f.raw.raw('SELECT * FROM sys_audit_record', null);
        expect(audit.where((r) => r['object_type'] == 'command'), hasLength(1));
        expect(
          audit.every(
            (r) => r['correlation_id'] == f.correlationId.toOtlpTraceId(),
          ),
          isTrue,
        );
      },
      tags: [if (pg) 'pg' else 'sqlite'],
    );
  }
}
