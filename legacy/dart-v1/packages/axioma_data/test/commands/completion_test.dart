import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:test/test.dart';

import '../../../axioma_core/test/unit/fixtures.dart' as core;
import '../support/harness.dart' as h;
import '../sync/durable_job_test.dart' show Queues;
import '../temporal/support.dart' show TestClock, TestIds;

void main() {
  for (final pg in [false, true]) {
    group('command completion ${pg ? 'PG' : 'SQLite'}', () {
      late h.Fixture fixture;
      late AxiomaDatabase db;
      late CommandStore store;
      final clock = TestClock();
      late TestIds ids;
      var calls = 0;
      final schemas = h.modules(extra: [CommandSchemaModule(), Queues()]);
      Future<Result<String>> draft(CommandContext context, Object? _) async {
        calls++;
        final record = await db
            .forOrganization(context.envelope.orgId)
            .documents
            .createDraft(
              id: h.id(500 + calls),
              number: '$calls',
              date: const BusinessDate(2026, 10, 8),
              currency: 'RUB',
              totalMinor: 100,
              totalTaxMinor: 0,
              createdAtEpoch: 0,
            );
        return record.isOk
            ? Result.ok(record.valueOrNull!.id.toString())
            : Result.failure(record.failureOrNull!);
      }

      CommandBusImpl bus({
        CommandHandler<Object?, String>? handler,
        CommandCompletion mode = CommandCompletion.atomic,
        CommandHandler<Object?, String>? recover,
        CommandStore? completion,
        AuditSink? audit,
        core.FakeAuthz? policy,
        CommandResultCodec<String>? codec,
        int version = 1,
      }) {
        final persistence = completion ?? store;
        return CommandBusImpl(
          registry: CommandRegistry()
            ..register(
              CommandSpec<Object?, String>(
                key: 'doc.create',
                handler: handler ?? draft,
                requiredAbility: 'doc.create',
                payloadJsonSchema: const {},
                completion: mode,
                recover: recover,
                receiptVersion: version,
                resultCodec: codec,
              ),
            ),
          chain: [
            const CorrelationMiddleware(),
            AuthzMiddleware(
              core.RecordingDenySink(),
              resolve: (ctx) async => CommandAuthorization(
                Subject(
                  ctx.envelope.initiator.userId?.toString() ?? 'system',
                  ctx.envelope.orgId.value.toString(),
                  const [],
                ),
                ResourceRef('doc', null, ctx.envelope.orgId.value.toString()),
                AuthzContext(
                  actorKind: switch (ctx.envelope.initiator.actorKind) {
                    ActorKind.plugin || ActorKind.integration => 'vendor',
                    final kind => kind.name,
                  },
                ),
              ),
              recordDecision: (_, _) async {},
            ),
            IdempotencyMiddleware(persistence),
            AuditMiddleware(audit ?? persistence, clock),
          ],
          context: () => core.testContext(authz: policy ?? core.FakeAuthz()),
          readiness: KernelReadiness()..markReady(),
        );
      }

      Future<Result<String>> send(
        CommandBusImpl bus, {
        Object? payload = const {'b': 2, 'a': 1},
        OrgId? org,
        Initiator? actor,
        String? key = 'retry',
        int invocation = 400,
      }) => bus.dispatch<Object?, String>(
        CommandEnvelope(
          commandId: h.id(invocation),
          commandKey: 'doc.create',
          payload: payload,
          orgId: org ?? h.orgA,
          initiator: actor ?? const Initiator(actorKind: ActorKind.system),
          correlationId: CorrelationId.fromUlid(h.id(invocation)),
          idempotencyKey: key,
        ),
      );
      Future<int> count(String table) async =>
          (await fixture.raw('SELECT * FROM $table', null)).length;
      setUp(() async {
        calls = 0;
        fixture = await (pg ? h.Fixture.postgres() : h.Fixture.sqlite());
        db = await fixture.open(schema: schemas);
        ids = TestIds();
        store = db.commandStore(clock: clock, ids: ids);
      });
      tearDown(() => fixture.close());

      test(
        'mutation, audit and receipt survive restart; canonical replay',
        () async {
          final first = await send(bus());
          expect(first.isOk, isTrue);
          db = await fixture.open(schema: schemas);
          store = db.commandStore(clock: clock, ids: ids);
          final replay = await send(
            bus(),
            invocation: 401,
            payload: {'a': 1, 'b': 2},
            actor: const Initiator(
              actorKind: ActorKind.system,
              sessionId: 'reconnect',
            ),
          );
          expect(replay.valueOrNull, first.valueOrNull);
          expect(calls, 1);
          expect(await count('doc_document'), 1);
          expect(await count('sys_audit_record'), 1);
          expect(await count('cmd_receipt'), 1);
          final audit = (await fixture.raw(
            'SELECT * FROM sys_audit_record',
            null,
          )).single;
          expect(audit['created_at'], clock.nowUtc().microsecondsSinceEpoch);
          final receipt = (await fixture.raw(
            'SELECT * FROM cmd_receipt',
            null,
          )).single;
          expect(receipt['created_at'], clock.nowUtc().microsecondsSinceEpoch);
          expect(
            audit['correlation_id'],
            CorrelationId.fromUlid(h.id(400)).toOtlpTraceId(),
          );
        },
      );

      test(
        'same key with different payload, actor or version conflicts',
        () async {
          expect((await send(bus())).isOk, isTrue);
          for (final result in [
            await send(bus(), payload: {'a': 2, 'b': 2}),
            await send(
              bus(),
              actor: const Initiator(
                actorKind: ActorKind.plugin,
                pluginKey: 'p',
              ),
            ),
            await send(bus(version: 2)),
          ]) {
            expect(result.failureOrNull, isA<ConflictFailure>());
          }
          expect(calls, 1);
          expect((await send(bus(), org: h.orgB)).isOk, isTrue);
          expect(calls, 2);
          expect(
            await fixture.raw('SELECT * FROM cmd_receipt', h.orgA),
            hasLength(pg ? 1 : 2),
          );
        },
      );

      test('fresh PDP denial also blocks a completed receipt replay', () async {
        final policy = core.FakeAuthz();
        final commandBus = bus(policy: policy);
        expect((await send(commandBus)).isOk, isTrue);
        policy.decision = core.testDecision(allowed: false);
        expect(
          (await send(commandBus)).failureOrNull,
          isA<PermissionFailure>(),
        );
        expect(calls, 1);
      });

      test(
        'result codec survives restart; unsupported version never executes',
        () async {
          final codec = CommandResultCodec<String>(
            encode: (value) => {'id': value},
            decode: (value) =>
                (value! as Map<String, Object?>)['id']! as String,
          );
          final first = await send(bus(codec: codec));
          db = await fixture.open(schema: schemas);
          store = db.commandStore(clock: clock, ids: ids);
          expect(
            (await send(bus(codec: codec))).valueOrNull,
            first.valueOrNull,
          );
          expect((await send(bus(codec: codec, version: 2))).isErr, isTrue);
          expect(calls, 1);
        },
      );

      test(
        'existing host installs command schema through explicit migration',
        () async {
          final existing = await (pg
              ? h.Fixture.postgres()
              : h.Fixture.sqlite());
          addTearDown(existing.close);
          await existing.open();
          final upgraded = await existing.open(
            version: 2,
            schema: h.modules(
              extra: [CommandSchemaModule(installAtSchemaVersion: 2)],
            ),
          );
          final completion = upgraded.commandStore(clock: clock, ids: ids);
          final result = await send(
            bus(
              completion: completion,
              handler: (_, _) async => const Result.ok('migrated'),
            ),
          );
          expect(result.valueOrNull, 'migrated');
          expect(
            await existing.raw('SELECT * FROM cmd_receipt', null),
            hasLength(1),
          );
        },
      );

      for (final point in [
        'handler',
        'failure',
        'audit',
        'receipt',
        'commit',
      ]) {
        test(
          '$point failure rolls back effect/audit/receipt; retry succeeds',
          () async {
            if (['audit', 'receipt', 'commit'].contains(point)) {
              await _fault(fixture, pg: pg, point: point);
            }
            final invocation = send(
              bus(
                handler: (context, payload) async {
                  final result = await draft(context, payload);
                  if (point == 'handler') {
                    throw StateError('Injected after mutation');
                  }
                  if (point == 'failure') {
                    return Result.failure(ValidationFailure());
                  }
                  return result;
                },
              ),
            );
            if (point == 'failure') {
              expect((await invocation).isErr, isTrue);
            } else {
              await expectLater(invocation, throwsA(isA<Object>()));
            }
            expect(await count('doc_document'), 0);
            expect(await count('sys_audit_record'), 0);
            expect(await count('cmd_receipt'), 0);
            if (['audit', 'receipt', 'commit'].contains(point)) {
              await _removeFault(fixture, pg: pg, point: point);
            }
            db = await fixture.open(schema: schemas);
            store = db.commandStore(clock: clock, ids: ids);
            expect((await send(bus())).isOk, isTrue);
            expect(await count('doc_document'), 1);
            expect(await count('sys_audit_record'), 1);
            expect(await count('cmd_receipt'), 1);
          },
        );
      }

      test(
        'independent stores/connections coordinate through storage',
        () async {
          AxiomaDatabase? other;
          if (pg) {
            other = await AxiomaDatabase.compose(
              connection: fixture.connection,
              modules: schemas,
            );
            addTearDown(other.close);
          }
          final alternate = (other ?? db).commandStore(clock: clock, ids: ids);
          final results = await Future.wait([
            send(bus()),
            send(
              bus(
                completion: alternate,
                handler: (context, _) async {
                  calls++;
                  final created = await (other ?? db)
                      .forOrganization(h.orgA)
                      .documents
                      .createDraft(
                        id: h.id(600),
                        number: 'concurrent',
                        date: const BusinessDate(2026, 10, 8),
                        currency: 'RUB',
                        totalMinor: 100,
                        totalTaxMinor: 0,
                        createdAtEpoch: 0,
                      );
                  return Result.ok(created.valueOrNull!.id.toString());
                },
              ),
            ),
          ]);
          expect(results.first.valueOrNull, results.last.valueOrNull);
          expect(calls, 1);
          expect(await count('sys_audit_record'), 1);
        },
      );

      test('wrong audit sink fails atomic completion and rolls back', () async {
        await expectLater(
          send(bus(audit: core.RecordingAuditSink())),
          throwsStateError,
        );
        expect(await count('doc_document'), 0);
        expect(await count('cmd_receipt'), 0);
      });

      test(
        'external unknown outcome needs recovery from durable intent',
        () async {
          final queue = db
              .forOrganization(h.orgA)
              .jobs(DurableQueueKind.fiscal, ids: ids);
          var sent = 0;
          Future<Result<String>> external(
            CommandContext context,
            Object? payload,
          ) async {
            sent++;
            await queue.create(
              id: h.id(700).toString(),
              deviceId: h.id(701).toString(),
              key: context.envelope.idempotencyKey!,
              actorId: h.id(702).toString(),
              correlationId: context.envelope.correlationId!.toOtlpTraceId(),
              intent: {'amount': 100},
              state: 'sent',
              now: clock.nowUtc(),
            );
            throw StateError('Transport response lost');
          }

          final original = bus(
            mode: CommandCompletion.external,
            handler: external,
          );
          await expectLater(send(original), throwsStateError);
          expect(
            (await send(original)).failureOrNull?.details['recovery_required'],
            isTrue,
          );
          expect(sent, 1);
          expect(await count('sys_audit_record'), 0);
          final intent = (await queue.get(h.id(700).toString()))!;
          await queue.transition(
            intent,
            'confirmed',
            result: {'provider_receipt': 'confirmed'},
            now: clock.nowUtc(),
          );
          final recovery = bus(
            mode: CommandCompletion.external,
            handler: external,
            recover: (context, _) async {
              expect(context.isRecovery, isTrue);
              final outcome = (await queue.get(h.id(700).toString()))!;
              return outcome.state == 'confirmed'
                  ? Result.ok(outcome.id)
                  : Result.failure(
                      InfraFailure(message: 'unknown', retryable: false),
                    );
            },
          );
          expect((await send(recovery)).valueOrNull, h.id(700).toString());
          expect((await send(recovery)).valueOrNull, h.id(700).toString());
          expect(sent, 1);
          expect(await count('sys_audit_record'), 1);
          expect(
            (await send(original, key: null)).failureOrNull?.code,
            'COMMAND_KEY_REQUIRED',
          );
        },
      );
    }, tags: [if (pg) 'pg' else 'sqlite']);
  }
}

Future<void> _fault(
  h.Fixture f, {
  required bool pg,
  required String point,
}) async {
  final table = point == 'audit' ? 'sys_audit_record' : 'cmd_receipt';
  if (point == 'commit') {
    await f.raw(
      'CREATE TABLE fault_commit (org TEXT REFERENCES core_organization(id) '
      'DEFERRABLE INITIALLY DEFERRED)',
      null,
    );
  }
  if (pg) {
    final body = point == 'commit'
        ? "INSERT INTO fault_commit VALUES ('missing'); RETURN NEW;"
        : "RAISE EXCEPTION 'Injected $point failure';";
    await f.raw(
      'CREATE FUNCTION fault_command() RETURNS trigger LANGUAGE plpgsql AS '
      '\$\$ BEGIN $body END \$\$',
      null,
    );
    await f.raw(
      'CREATE TRIGGER fault_command AFTER INSERT ON $table '
      'FOR EACH ROW EXECUTE FUNCTION fault_command()',
      null,
    );
  } else {
    final body = point == 'commit'
        ? "INSERT INTO fault_commit VALUES ('missing');"
        : "SELECT RAISE(ABORT, 'Injected $point failure');";
    await f.raw(
      'CREATE TRIGGER fault_command AFTER INSERT ON $table BEGIN $body END',
      null,
    );
  }
}

Future<void> _removeFault(
  h.Fixture f, {
  required bool pg,
  required String point,
}) async {
  final table = point == 'audit' ? 'sys_audit_record' : 'cmd_receipt';
  await f.raw(
    pg ? 'DROP TRIGGER fault_command ON $table' : 'DROP TRIGGER fault_command',
    null,
  );
  if (pg) await f.raw('DROP FUNCTION fault_command()', null);
  if (point == 'commit') await f.raw('DROP TABLE fault_commit', null);
}
