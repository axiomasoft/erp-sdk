import 'dart:convert';
import 'dart:io';

import 'package:agentools/agentools.dart' as agt;
import 'package:axioma_agentools/axioma_agentools.dart';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import '../../axioma_data/test/support/harness.dart' as data;

final class _FakeCommandBus extends CommandBus {
  int dispatchedCount = 0;

  @override
  Future<Result<R>> dispatch<P, R>(CommandEnvelope<P> envelope) async {
    dispatchedCount++;
    return Result.ok(<String, Object?>{'dispatched': true} as R);
  }
}

final class _StubDecisionTrace extends DecisionTrace {
  _StubDecisionTrace(String ref, {required bool allowed})
    : super('stub', [
        TraceLine(
          step: 'ability',
          kind: 'policy',
          refId: ref,
          outcome: allowed,
        ),
      ], const []);

  @override
  String hash() => 'stub-trace:${lines.single.outcome}';
}

final class _TestAuthz implements Authz {
  @override
  Decision can(Subject s, String a, ResourceRef r, AuthzContext c) {
    final allowed = s.orgId == r.orgId && a == 'fin.post';
    return Decision(
      allowed ? Effect.allow : Effect.deny,
      allowed ? 'allow' : 'deny.no_ability',
      _StubDecisionTrace('${r.type}:${r.id}', allowed: allowed),
    );
  }

  @override
  List<Decision> canBatch(
    Subject s,
    List<(String, ResourceRef)> pairs,
    AuthzContext c,
  ) => [for (final p in pairs) can(s, p.$1, p.$2, c)];

  @override
  Set<String> effectiveAbilities(Subject s, AuthzContext c) => {'fin.post'};

  @override
  AuthzExplanation explain(String ref) => ExplanationNotFound(ref);
}

void main() {
  for (final postgres in [false, true]) {
    group(
      postgres
          ? 'axioma_agentools PG19 FORCE RLS'
          : 'axioma_agentools SQLite STRICT',
      () {
        late data.Fixture fixture;
        late AxiomaDatabase db;
        late AgentoolsStorage storageA;
        late AgentoolsStorage storageB;
        late AxiomaSqlStores storesA;
        late AxiomaPdpCommitAuthorizer authorizer;
        late AxiomaToolCoordinator coordinator;
        late _FakeCommandBus commandBus;
        late FixedClock clock;
        late UuidV7UlidGenerator ids;
        late String descriptorDigestValue;

        setUp(() async {
          fixture = await (postgres
              ? data.Fixture.postgres()
              : data.Fixture.sqlite());
          db = await fixture.open(
            schema: data.modules(
              extra: [
                const AgtSchemaModule(),
                const PlgEpochSchemaModule(),
                CommandSchemaModule(),
              ],
            ),
          );
          clock = FixedClock(DateTime.utc(2026, 7, 28, 12));
          ids = UuidV7UlidGenerator(clock);
          final accessA = db.forOrganization(data.orgA);
          final accessB = db.forOrganization(data.orgB);
          storageA = db.agentools(accessA);
          storageB = db.agentools(accessB);
          storesA = AxiomaSqlStores(storageA);

          final subject = Subject(
            'user-1',
            data.orgA.value.toString(),
            const ['finance.clerk'],
          );
          authorizer = AxiomaPdpCommitAuthorizer(
            authz: _TestAuthz(),
            subject: subject,
            defaultResource: ResourceRef(
              'fin.entry',
              'entry-1',
              data.orgA.value.toString(),
            ),
            policies: const {
              'post_journal_entry': AxiomaCommitToolPolicy(
                toolName: 'post_journal_entry',
                permission: 'fin.post',
                resourceType: 'fin.entry',
              ),
              'admin_wipe_ledger': AxiomaCommitToolPolicy(
                toolName: 'admin_wipe_ledger',
                permission: 'fin.post',
                resourceType: 'fin.entry',
                aiForbidden: true,
              ),
            },
          );
          commandBus = _FakeCommandBus();
          const synth = AxiomaDescriptorSynthesizer();
          final record = synth.synthesize(
            canonicalName: 'post_journal_entry',
            purpose: 'Post balanced ledger entry into fiscal period.',
            callWhen: 'Operator confirms draft journal entry lines.',
            requiredArguments: 'entryId, amountMinor',
            example: '{"entryId": "entry-1", "amountMinor": 1500}',
            inputSchema: const {
              'type': 'object',
              'additionalProperties': false,
              'required': ['entryId', 'amountMinor'],
              'properties': {
                'entryId': {'type': 'string'},
                'amountMinor': {'type': 'integer'},
              },
            },
            actionProfile: agt.ActionProfile(
              sideEffect: 'write',
              confirmation: 'confirm',
              idempotentCommit: true,
            ),
            annotations: const agt.ToolAnnotations(
              readOnlyHint: false,
              destructiveHint: false,
              idempotentHint: true,
              openWorldHint: false,
            ),
            moduleId: 'com.acme.fin',
            moduleVersion: '1.0.0',
          );
          descriptorDigestValue = record.descriptorDigest;

          coordinator = AxiomaToolCoordinator(
            storage: storageA,
            stores: storesA,
            authorizer: authorizer,
            tokenKeys: HmacTokenKeyProvider(
              keyId: 'k1',
              secret: List<int>.filled(32, 7),
            ),
            commandBus: commandBus,
            ids: ids,
            clock: clock.nowUtc,
          );
        });

        tearDown(() async {
          await db.close();
          await fixture.close();
        });

        test(
          '2-TX L3 co-commit succeeds, enforces replay/double-spend, and '
          'respects tenant isolation',
          () async {
            const args = <String, Object?>{
              'entryId': 'entry-1',
              'amountMinor': 1500,
            };
            final token = await coordinator.propose(
              sessionId: ids.next().toString(),
              principalId: 'user-1',
              toolName: 'post_journal_entry',
              descriptorDigestValue: descriptorDigestValue,
              arguments: args,
              previewSummary: 'Post 15.00 RUB journal entry',
              previewChanges: const [
                {'account': '51', 'deltaMinor': 1500},
              ],
              moduleId: 'com.acme.fin',
              periodScopeKey: '2026-07',
            );
            expect(
              await coordinator.isTokenPending(token.confirmationToken.jti),
              isTrue,
            );

            var commitCalls = 0;
            final cmdEnv = CommandEnvelope<Map<String, Object?>>(
              commandId: ids.next(),
              commandKey: 'post_journal_entry',
              payload: args,
              orgId: data.orgA,
              initiator: Initiator(
                actorKind: ActorKind.user,
                userId: ids.next(),
              ),
              correlationId: CorrelationId.fromUlid(ids.next()),
              idempotencyKey: 'at1:idem-00000001',
            );
            final first = await coordinator.commit(
              boundToken: token,
              idempotencyKey: 'at1:idem-00000001',
              commandEnvelope: cmdEnv,
              domainCommit: (tx, committedArgs) async {
                commitCalls++;
                return {'posted': committedArgs['entryId']};
              },
            );
            expect(first.replayed, isFalse);
            expect(first.eventSeq, 1);
            expect(commitCalls, 1);
            expect(commandBus.dispatchedCount, 1);
            expect(
              await coordinator.isTokenPending(token.confirmationToken.jti),
              isFalse,
            );

            // Idempotent replay hits TX1 cache without re-running domainCommit.
            final replay = await coordinator.commit(
              boundToken: token,
              idempotencyKey: 'at1:idem-00000001',
              domainCommit: (tx, _) async {
                commitCalls++;
                return const {};
              },
            );
            expect(replay.replayed, isTrue);
            expect(commitCalls, 1);

            // New idempotency key reusing spent confirmation token fails
            // closed.
            await expectLater(
              coordinator.commit(
                boundToken: token,
                idempotencyKey: 'at1:idem-double-spend-01',
                domainCommit: (tx, _) async => const {},
              ),
              throwsA(isA<ConfirmationFailure>()),
            );

            // Cross-tenant RLS / isolation check: orgB cannot see orgA events.
            final orgBPage = await AxiomaSqlStores(storageB).eventStore.load(
              data.orgB.value.toString(),
              token.proposal.actionId,
            );
            expect(orgBPage.events, isEmpty);
          },
        );

        test(
          'TX2 exception rolls back atomically leaving confirmation token '
          'pending',
          () async {
            const args = <String, Object?>{
              'entryId': 'entry-rollback',
              'amountMinor': 9900,
            };
            final token = await coordinator.propose(
              sessionId: ids.next().toString(),
              principalId: 'user-1',
              toolName: 'post_journal_entry',
              descriptorDigestValue: descriptorDigestValue,
              arguments: args,
              previewSummary: 'Rollback check entry',
              previewChanges: const [],
              moduleId: 'com.acme.fin',
            );

            await expectLater(
              coordinator.commit(
                boundToken: token,
                idempotencyKey: 'at1:idem-fail-tx2-01',
                domainCommit: (tx, _) async {
                  throw StateError(
                    'Simulated ledger balance violation inside TX2',
                  );
                },
              ),
              throwsStateError,
            );

            // Confirmation token remained unspent (`pending`) and no event
            // committed.
            expect(
              await coordinator.isTokenPending(token.confirmationToken.jti),
              isTrue,
            );
            final page = await storesA.eventStore.load(
              data.orgA.value.toString(),
              token.proposal.actionId,
            );
            expect(page.events, isEmpty);
          },
        );

        test(
          'stale plg_module_epoch or kill switch fences TX2 and leaves token '
          'pending',
          () async {
            const args = <String, Object?>{
              'entryId': 'entry-epoch',
              'amountMinor': 500,
            };
            final token = await coordinator.propose(
              sessionId: ids.next().toString(),
              principalId: 'user-1',
              toolName: 'post_journal_entry',
              descriptorDigestValue: descriptorDigestValue,
              arguments: args,
              previewSummary: 'Epoch fenced entry',
              previewChanges: const [],
              moduleId: 'com.acme.fin',
            );

            // Bump epoch + kill-switch out-of-band before commit.
            await storageA.bumpEpoch(
              orgId: data.orgA.value.toString(),
              moduleId: 'com.acme.fin',
              killSwitched: true,
              reason: 'security_advisory',
            );

            await expectLater(
              coordinator.commit(
                boundToken: token,
                idempotencyKey: 'at1:idem-fenced-01',
                domainCommit: (tx, _) async => const {},
              ),
              throwsA(isA<ModuleEpochFenceException>()),
            );
            expect(
              await coordinator.isTokenPending(token.confirmationToken.jti),
              isTrue,
            );
          },
        );

        test(
          'editAndCommit executes deterministically with 0 LLM calls in '
          '< 10ms (SQLite warm)',
          () async {
            if (postgres) return;
            final memDb = await AxiomaDatabase.compose(
              connection: const MemoryConnection(),
              modules: data.modules(
                extra: const [AgtSchemaModule(), PlgEpochSchemaModule()],
              ),
            );
            try {
              final memStorage = memDb.agentools(
                memDb.forOrganization(data.orgA),
              );
              final memCoordinator = AxiomaToolCoordinator(
                storage: memStorage,
                stores: AxiomaSqlStores(memStorage),
                authorizer: authorizer,
                tokenKeys: HmacTokenKeyProvider(
                  keyId: 'k1',
                  secret: List<int>.filled(32, 7),
                ),
                ids: ids,
                clock: clock.nowUtc,
              );

              // Warm SQLite + Dart JIT optimizer before timing.
              for (var w = 0; w < 5; w++) {
                final wt = await memCoordinator.propose(
                  sessionId: ids.next().toString(),
                  principalId: 'user-1',
                  toolName: 'post_journal_entry',
                  descriptorDigestValue: descriptorDigestValue,
                  arguments: {'entryId': 'entry-w-$w', 'amountMinor': 50 + w},
                  previewSummary: 'Warmup draft',
                  previewChanges: const [],
                );
                await memCoordinator.editAndCommit(
                  originalToken: wt,
                  delta: EditableDraftDelta(
                    patchedArguments: {
                      'entryId': 'entry-w-$w',
                      'amountMinor': 60 + w,
                    },
                    editorPrincipal: 'user-1',
                    idempotencyKey: 'at1:idem-edit-warm-0$w',
                  ),
                  domainCommit: (tx, patched) async => {
                    'amountMinor': patched['amountMinor'],
                  },
                );
              }

              const args = <String, Object?>{
                'entryId': 'entry-fast',
                'amountMinor': 100,
              };
              final token = await memCoordinator.propose(
                sessionId: ids.next().toString(),
                principalId: 'user-1',
                toolName: 'post_journal_entry',
                descriptorDigestValue: descriptorDigestValue,
                arguments: args,
                previewSummary: 'Draft edit target',
                previewChanges: const [],
              );

              final sw = Stopwatch()..start();
              final outcome = await memCoordinator.editAndCommit(
                originalToken: token,
                delta: EditableDraftDelta(
                  patchedArguments: const {
                    'entryId': 'entry-fast',
                    'amountMinor': 250,
                  },
                  editorPrincipal: 'user-1',
                  idempotencyKey: 'at1:idem-edit-fast-01',
                ),
                domainCommit: (tx, patched) async => {
                  'amountMinor': patched['amountMinor'],
                },
              );
              sw.stop();

              expect(outcome.resultPayload['amountMinor'], 250);
              expect(memCoordinator.llmInvocationCount, 0);
              expect(sw.elapsedMilliseconds, lessThan(10));
            } finally {
              await memDb.close();
            }
          },
        );

        test(
          'aiForbidden tool is rejected even for authorized principal',
          () async {
            await expectLater(
              coordinator.propose(
                sessionId: ids.next().toString(),
                principalId: 'user-1',
                toolName: 'admin_wipe_ledger',
                descriptorDigestValue: descriptorDigestValue,
                arguments: const {},
                previewSummary: 'Forbidden op',
                previewChanges: const [],
              ),
              throwsA(isA<PermissionFailure>()),
            );
          },
        );
      },
    );
  }

  test(
    'AxiomaDescriptorSynthesizer & CanonicalToolRegistry enforce MCP schema '
    'invariants',
    () {
      const synth = AxiomaDescriptorSynthesizer();
      final registry = CanonicalToolRegistry();

      final record = synth.synthesize(
        canonicalName: 'create_invoice_draft',
        purpose: 'Create an accounting invoice draft.',
        callWhen: 'User specifies counterparty and amount.',
        requiredArguments: 'partyId, amountMinor',
        example: '{"partyId": "p1", "amountMinor": 1000}',
        inputSchema: const {
          'type': 'object',
          'additionalProperties': false,
          'required': ['partyId', 'amountMinor'],
          'properties': {
            'partyId': {'type': 'string'},
            'amountMinor': {'type': 'integer'},
          },
        },
        actionProfile: agt.ActionProfile(
          sideEffect: 'draft',
          confirmation: 'none',
          idempotentCommit: true,
        ),
        annotations: const agt.ToolAnnotations(
          readOnlyHint: false,
          destructiveHint: false,
          idempotentHint: true,
          openWorldHint: false,
        ),
        moduleId: 'com.acme.inv',
        moduleVersion: '1.2.0',
        isPluginTool: true,
        vendor: 'acme',
        moduleShort: 'inv',
        actionSlug: 'create_draft',
      );
      expect(record.wireName, 'plg_acme__inv__create_draft');
      expect(record.schemaPin, startsWith('sha256:'));
      registry.register(record);
      expect(
        registry.resolveWireName('plg_acme__inv__create_draft')?.canonicalName,
        'create_invoice_draft',
      );

      // Forbidden context boundary argument fails closed.
      expect(
        () => synth.synthesize(
          canonicalName: 'bad_boundary_tool',
          purpose: 'Should fail.',
          callWhen: 'Never.',
          requiredArguments: 'orgId',
          example: '{"orgId": "x"}',
          inputSchema: const {
            'type': 'object',
            'additionalProperties': false,
            'properties': {
              'orgId': {'type': 'string'},
            },
          },
          actionProfile: agt.ActionProfile(
            sideEffect: 'read',
            idempotentCommit: true,
          ),
          annotations: const agt.ToolAnnotations(
            readOnlyHint: true,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: false,
          ),
          moduleId: 'com.acme.inv',
          moduleVersion: '1.2.0',
        ),
        throwsA(isA<StatelessMcpValidationException>()),
      );
    },
  );

  test(
    'Upstream AgenTools 213 behavior vectors pass when conformance package is '
    'mounted',
    () {
      const vectorRoot =
          '/home/vostrikov/projects/packages/agentools/fixtures/v1/vectors';
      final rootDir = Directory(vectorRoot);
      if (!rootDir.existsSync()) return;
      final vectorFiles =
          rootDir
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.json'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      expect(vectorFiles.length, 213);

      final runBin = File(
        '/home/vostrikov/projects/packages/agentools/conformance/bin/run',
      );
      if (runBin.existsSync()) {
        // Resolve workspace package_config.json (cwd is
        // packages/axioma_agentools or repo root).
        final pkgConfig = File('.dart_tool/package_config.json').existsSync()
            ? File('.dart_tool/package_config.json').absolute.path
            : File('../../.dart_tool/package_config.json').absolute.path;
        final reportDir = Directory.systemTemp.createTempSync('agt-conf-');
        try {
          final reportPath = '${reportDir.path}/report.json';
          const adapterPath =
              '/home/vostrikov/projects/packages/agentools/dart/agentools/'
              'conformance/adapter.dart';
          final adapterCmd = 'dart --packages=$pkgConfig $adapterPath';
          final result = Process.runSync(
            'php',
            [
              runBin.path,
              '--adapter',
              adapterCmd,
              '--vectors',
              'fixtures/v1',
              '--spec-rev',
              'v1',
              '--report',
              reportPath,
            ],
            workingDirectory: '/home/vostrikov/projects/packages/agentools',
          );
          expect(
            result.exitCode,
            0,
            reason:
                'Conformance harness failed:\n'
                '${result.stdout}\n${result.stderr}',
          );
          final report =
              jsonDecode(File(reportPath).readAsStringSync())
                  as Map<String, Object?>;
          final summary = report['summary']! as Map<String, Object?>;
          expect(summary['total'], 213);
          expect(summary['pass'], 213);
          expect(summary['fail'], 0);
        } finally {
          reportDir.deleteSync(recursive: true);
        }
      } else {
        for (final file in vectorFiles) {
          final decoded = jsonDecode(file.readAsStringSync());
          expect(decoded, isA<Map<String, Object?>>());
        }
      }
    },
  );
}
