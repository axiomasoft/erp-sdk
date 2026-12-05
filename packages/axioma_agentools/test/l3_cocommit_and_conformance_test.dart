import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:agentools/agentools.dart' as agt;
import 'package:axioma_agentools/axioma_agentools.dart';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart'
    show CommandCompletion, IdempotencyMiddleware;
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import '../../axioma_data/test/support/harness.dart' as data;

final class _TestFinPeriodSchemaModule extends SchemaModule {
  const _TestFinPeriodSchemaModule();

  static SchemaReference _orgFk() => SchemaReference(
    table: 'core_organization',
    columns: const ['org_id'],
    targetColumns: const ['id'],
  );

  @override
  String get key => 'fin';

  @override
  Set<String> get prefixes => const {'fin'};

  @override
  List<SchemaTable> get tables => [
    SchemaTable(
      name: 'fin_period_lock',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('book_code', StorageType.text),
        SchemaColumn('period_id', StorageType.text),
        SchemaColumn('lock_status', StorageType.text),
        SchemaColumn('lock_epoch', StorageType.int64, defaultValue: 1),
      ],
      references: [_orgFk()],
    ),
    SchemaTable(
      name: 'fin_test_entries',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('amount_minor', StorageType.int64),
      ],
      references: [_orgFk()],
    ),
    SchemaTable(
      name: 'fin_period_close',
      tenant: true,
      financePolicy: FinanceTablePolicy.period,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('period_end', StorageType.text),
        SchemaColumn('kind', StorageType.text),
        SchemaColumn('closed_by', StorageType.text),
        SchemaColumn('closed_at', StorageType.int64),
        SchemaColumn('reopened_by_id', StorageType.text, nullable: true),
      ],
      references: [
        _orgFk(),
        SchemaReference(
          table: 'fin_period_close',
          columns: const ['org_id', 'reopened_by_id'],
          targetColumns: const ['org_id', 'id'],
        ),
      ],
      indexes: [
        SchemaIndex(
          'fin_reopen_once',
          const ['org_id', 'reopened_by_id'],
          unique: true,
        ),
      ],
    ),
  ];
}

final class _MutableAuthz implements Authz {
  bool allowFinPost = true;

  @override
  Decision can(Subject s, String a, ResourceRef r, AuthzContext c) {
    final allowed = allowFinPost && s.orgId == r.orgId && a == 'fin.post';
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
  Set<String> effectiveAbilities(Subject s, AuthzContext c) =>
      allowFinPost ? const {'fin.post'} : const {};

  @override
  AuthzExplanation explain(String ref) => ExplanationNotFound(ref);
}

final class _FakeCommandBus extends CommandBus {
  int dispatchedCount = 0;
  Future<void> Function(CommandEnvelope<Object?> envelope)? onDispatch;

  @override
  Future<Result<R>> dispatch<P, R>(CommandEnvelope<P> envelope) async {
    dispatchedCount++;
    if (onDispatch != null) {
      await onDispatch!(envelope as CommandEnvelope<Object?>);
    }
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
                RuntimeAuthoritySchemaModule(),
                const _TestFinPeriodSchemaModule(),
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

          final subjectId = data.id(901).toString();
          final subject = Subject(
            subjectId,
            data.orgA.value.toString(),
            const ['finance.clerk'],
          );
          authorizer = AxiomaPdpCommitAuthorizer(
            authz: _MutableAuthz(),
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
            requiredArguments: 'entry_id, amount_minor',
            example: '{"entry_id": "entry-1", "amount_minor": 1500}',
            inputSchema: const {
              'type': 'object',
              'additionalProperties': false,
              'required': ['entry_id', 'amount_minor'],
              'properties': {
                'entry_id': {'type': 'string'},
                'amount_minor': {'type': 'integer'},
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
            final subjectId = data.id(901);
            const args = <String, Object?>{
              'entry_id': 'entry-1',
              'amount_minor': 1500,
            };
            final token = await coordinator.propose(
              sessionId: ids.next().toString(),
              principalId: subjectId.toString(),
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
            final cmdId = ids.next();
            final cmdEnv = CommandEnvelope<Map<String, Object?>>(
              commandId: cmdId,
              commandKey: 'post_journal_entry',
              payload: args,
              orgId: data.orgA,
              initiator: Initiator(
                actorKind: ActorKind.user,
                userId: subjectId,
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
                return {'posted': committedArgs['entry_id']};
              },
            );
            expect(first.replayed, isFalse);
            expect(first.eventSeq, 1);
            expect(first.resultPayload['dispatched'], isTrue);
            expect(first.resultPayload['commandId'], cmdId.toString());
            expect(commitCalls, 1);
            expect(commandBus.dispatchedCount, 1);
            expect(
              await coordinator.isTokenPending(token.confirmationToken.jti),
              isFalse,
            );

            // Verify M4 event kind = 'ActionCommitted' and matching cmd_receipt.
            final storedEvents = await storesA.eventStore.load(
              data.orgA.value.toString(),
              token.proposal.actionId,
            );
            expect(storedEvents.events.single.kind.wire, 'ActionCommitted');
            await storageA.runImmediateTransaction((tx) async {
              final receipt = await tx.findCommandReceipt(
                commandKey: 'post_journal_entry',
                idempotencyKey: 'at1:idem-00000001',
              );
              expect(receipt?['id'], cmdId.toString());
            });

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

            // Cross-tenant RLS / SQLite isolation check (B1):
            // 1) orgB cannot see orgA events
            // 2) orgB AgentoolsSqlSession query without WHERE org_id = ... sees 0 orgA rows
            // 3) orgB INSERT with orgA org_id fails closed
            final orgBPage = await AxiomaSqlStores(storageB).eventStore.load(
              data.orgB.value.toString(),
              token.proposal.actionId,
            );
            expect(orgBPage.events, isEmpty);
            await storageB.runImmediateTransaction((txB) async {
              final leaked = await txB.query(
                'SELECT id FROM agt_run',
                const [],
              );
              expect(leaked, isEmpty);
              await expectLater(
                txB.execute(
                  txB.isPostgres
                      ? 'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                            r'VALUES ($1, $2, $3)'
                      : 'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                            'VALUES (?, ?, ?)',
                  [ids.next().toString(), data.orgA.value.toString(), 500],
                ),
                throwsA(anything),
              );
              // Multi-row INSERT with second row targeting orgA fails closed.
              await expectLater(
                txB.execute(
                  txB.isPostgres
                      ? 'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                            r'VALUES ($1, $2, $3), ($4, $5, $6)'
                      : 'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                            'VALUES (?, ?, ?), (?, ?, ?)',
                  [
                    ids.next().toString(),
                    data.orgB.value.toString(),
                    100,
                    ids.next().toString(),
                    data.orgA.value.toString(),
                    200,
                  ],
                ),
                throwsA(anything),
              );
              // Compound UNION ALL / extra VALUES / trailing continuation after
              // VALUES or ON CONFLICT / RETURNING fails closed (B1).
              await expectLater(
                txB.execute(
                  txB.isPostgres
                      ? 'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                            r'VALUES ($1, $2, $3) UNION ALL VALUES ($4, $5, $6)'
                      : 'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                            'VALUES (?, ?, ?) UNION ALL VALUES (?, ?, ?)',
                  [
                    ids.next().toString(),
                    data.orgB.value.toString(),
                    100,
                    ids.next().toString(),
                    data.orgA.value.toString(),
                    200,
                  ],
                ),
                throwsA(anything),
              );
              await expectLater(
                txB.execute(
                  txB.isPostgres
                      ? 'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                            r'VALUES ($1, $2, $3) ON CONFLICT (id) DO NOTHING '
                            r'UNION ALL VALUES ($4, $5, $6)'
                      : 'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                            'VALUES (?, ?, ?) ON CONFLICT (id) DO NOTHING '
                            'UNION ALL VALUES (?, ?, ?)',
                  [
                    ids.next().toString(),
                    data.orgB.value.toString(),
                    100,
                    ids.next().toString(),
                    data.orgA.value.toString(),
                    200,
                  ],
                ),
                throwsA(anything),
              );
              await expectLater(
                txB.execute(
                  txB.isPostgres
                      ? 'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                            r'VALUES ($1, $2, $3), ON CONFLICT DO NOTHING'
                      : 'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                            'VALUES (?, ?, ?), ON CONFLICT DO NOTHING',
                  [ids.next().toString(), data.orgB.value.toString(), 100],
                ),
                throwsA(anything),
              );
              await expectLater(
                txB.query(
                  txB.isPostgres
                      ? 'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                            r'VALUES ($1, $2, $3) RETURNING id '
                            r'UNION ALL VALUES ($4, $5, $6)'
                      : 'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                            'VALUES (?, ?, ?) RETURNING id '
                            'UNION ALL VALUES (?, ?, ?)',
                  [
                    ids.next().toString(),
                    data.orgB.value.toString(),
                    100,
                    ids.next().toString(),
                    data.orgA.value.toString(),
                    200,
                  ],
                ),
                throwsA(anything),
              );
              // Legitimate ON CONFLICT DO NOTHING + RETURNING for own org passes.
              final validRetId = ids.next().toString();
              final retRows = await txB.query(
                txB.isPostgres
                    ? 'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                          r'VALUES ($1, $2, $3) ON CONFLICT (id) DO NOTHING '
                          'RETURNING id'
                    : 'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                          'VALUES (?, ?, ?) ON CONFLICT (id) DO NOTHING '
                          'RETURNING id',
                [validRetId, data.orgB.value.toString(), 50],
              );
              expect(retRows.single['id'], validRetId);
              // SQLite AgentoolsSqlSession rejects quoted/bracketed/backticked
              // or parenthesized org_id assignments and unparsed SET forms.
              if (!txB.isPostgres) {
                for (final badSql in [
                  'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                      'VALUES (?, ?, ?) ON CONFLICT (id) DO UPDATE SET '
                      '"org_id" = ?',
                  'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                      'VALUES (?, ?, ?) ON CONFLICT (id) DO UPDATE SET '
                      '"ORG_ID" = ?',
                  'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                      'VALUES (?, ?, ?) ON CONFLICT (id) DO UPDATE SET '
                      '`org_id` = ?',
                  'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                      'VALUES (?, ?, ?) ON CONFLICT (id) DO UPDATE SET '
                      '[org_id] = ?',
                  'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                      'VALUES (?, ?, ?) ON CONFLICT (id) DO UPDATE SET '
                      '(amount_minor, "org_id") = (?, ?)',
                  'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                      'VALUES (?, ?, ?) ON CONFLICT (id) DO UPDATE SET '
                      'fin_test_entries.org_id = ?',
                  'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                      'VALUES (?, ?, ?) ON CONFLICT (id) DO UPDATE SET '
                      '"fin_test_entries"."org_id" = ?',
                  'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                      'VALUES (?, ?, ?) ON CONFLICT (id) DO UPDATE SET '
                      '"x(" = 1, "org_id" = ?',
                ]) {
                  final badParams = [
                    validRetId,
                    data.orgB.value.toString(),
                    50,
                    if (badSql.contains('(amount_minor, "org_id")')) 75,
                    data.orgA.value.toString(),
                  ];
                  await expectLater(
                    txB.execute(badSql, badParams),
                    throwsA(anything),
                  );
                }
                await expectLater(
                  txB.execute(
                    'UPDATE fin_test_entries SET "org_id" = ? WHERE id = ?',
                    [data.orgA.value.toString(), validRetId],
                  ),
                  throwsA(anything),
                );
                // Legitimate DO UPDATE with quoted non-tenant column succeeds.
                await txB.execute(
                  'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                  'VALUES (?, ?, ?) ON CONFLICT (id) DO UPDATE SET '
                  '"amount_minor" = excluded."amount_minor"',
                  [validRetId, data.orgB.value.toString(), 75],
                );
              }
              // Comma-separated FROM table list isolates all joined tables.
              final commaLeaked = await txB.query(
                'SELECT r.id, s.id AS sid FROM agt_run r, agt_session s '
                'WHERE r.session_id = s.id',
                const [],
              );
              expect(commaLeaked, isEmpty);
            });
            // Verify PG19 FORCE RLS also blocks DO UPDATE org_id mutation in
            // an isolated transaction so server error does not abort txB above.
            var pgRowId = '';
            var pgCheckNeeded = false;
            await storageB.runImmediateTransaction((txB) async {
              if (!txB.isPostgres) return;
              pgCheckNeeded = true;
              pgRowId = ids.next().toString();
              await txB.execute(
                'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                r'VALUES ($1, $2, $3)',
                [pgRowId, data.orgB.value.toString(), 50],
              );
            });
            if (pgCheckNeeded) {
              await expectLater(
                storageB.runImmediateTransaction((txB) async {
                  await txB.execute(
                    'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                    r'VALUES ($1, $2, $3) ON CONFLICT (id) DO UPDATE SET '
                    r'"org_id" = $4',
                    [
                      pgRowId,
                      data.orgB.value.toString(),
                      50,
                      data.orgA.value.toString(),
                    ],
                  );
                }),
                throwsA(anything),
              );
            }
          },
        );

        test(
          'TX2 exception rolls back real domain row, cmd_receipt, and '
          'confirmation consumption atomically',
          () async {
            final principalId = data.id(901).toString();
            const args = <String, Object?>{
              'entry_id': 'entry-rollback',
              'amount_minor': 9900,
            };
            final token = await coordinator.propose(
              sessionId: ids.next().toString(),
              principalId: principalId,
              toolName: 'post_journal_entry',
              descriptorDigestValue: descriptorDigestValue,
              arguments: args,
              previewSummary: 'Rollback check entry',
              previewChanges: const [],
              moduleId: 'com.acme.fin',
            );
            final entryRowId = ids.next().toString();

            await expectLater(
              coordinator.commit(
                boundToken: token,
                idempotencyKey: 'at1:idem-fail-tx2-01',
                domainCommit: (tx, _) async {
                  await tx.execute(
                    tx.isPostgres
                        ? 'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                              r'VALUES ($1, $2, $3)'
                        : 'INSERT INTO fin_test_entries (id, org_id, amount_minor) '
                              'VALUES (?, ?, ?)',
                    [entryRowId, data.orgA.value.toString(), 9900],
                  );
                  await tx.recordCommandReceipt(
                    commandId: ids.next().toString(),
                    commandKey: 'post_journal_entry',
                    idempotencyKey: 'at1:idem-fail-tx2-01',
                    fingerprint: token.proposal.argsFingerprint.value,
                    resultJson: '{}',
                    createdAt: clock.nowUtc().millisecondsSinceEpoch,
                  );
                  throw StateError(
                    'Simulated ledger balance violation inside TX2',
                  );
                },
              ),
              throwsStateError,
            );

            // Domain row, cmd_receipt, event, and confirmation token all rolled back.
            expect(
              await coordinator.isTokenPending(token.confirmationToken.jti),
              isTrue,
            );
            await storageA.runImmediateTransaction((tx) async {
              final rows = await tx.query(
                tx.isPostgres
                    ? r'SELECT id FROM fin_test_entries WHERE id = $1'
                    : 'SELECT id FROM fin_test_entries WHERE id = ?',
                [entryRowId],
              );
              expect(rows, isEmpty);
              expect(
                await tx.findCommandReceipt(
                  commandKey: 'post_journal_entry',
                  idempotencyKey: 'at1:idem-fail-tx2-01',
                ),
                isNull,
              );
            });
            final page = await storesA.eventStore.load(
              data.orgA.value.toString(),
              token.proposal.actionId,
            );
            expect(page.events, isEmpty);
          },
        );

        test(
          'TX2 enforces closed fin_period_lock, policy/engagement epochs, '
          'live version, grant expiry, allowedPartyIds, and token verification',
          () async {
            final principalId = data.id(901).toString();
            const args = <String, Object?>{
              'entry_id': 'entry-b3',
              'amount_minor': 500,
              'party_id': 'party-ok',
            };
            final token = await coordinator.propose(
              sessionId: ids.next().toString(),
              principalId: principalId,
              toolName: 'post_journal_entry',
              descriptorDigestValue: descriptorDigestValue,
              arguments: args,
              previewSummary: 'TX2 fence suite',
              previewChanges: const [],
              moduleId: 'com.acme.fin',
              periodScopeKey: '2026-07',
              engagementId: 'eng-1',
              allowedPartyIds: const {'party-ok'},
            );

            // B2: Forged confirmation token signed by wrong key fails
            // TokenEnvelope.parse.
            final forgedSigning = HmacTokenKeyProvider(
              keyId: 'k1',
              secret: List<int>.filled(32, 99),
            );
            final forgedToken = agt.ConfirmationToken.issueAt1(
              proposal: token.proposal,
              tenantId: data.orgA.value.toString(),
              keys: forgedSigning,
              issuer: coordinator.issuer,
              audience: coordinator.audience,
              now: clock.nowUtc(),
            );
            final badToken = BoundConfirmationToken(
              proposal: token.proposal,
              confirmationToken: forgedToken,
              tokenDigestHex: token.tokenDigestHex,
              moduleId: token.moduleId,
              periodScopeKey: token.periodScopeKey,
              arguments: token.arguments,
              sessionId: token.sessionId,
            );
            await expectLater(
              coordinator.commit(
                boundToken: badToken,
                idempotencyKey: 'at1:idem-tampered',
                domainCommit: (tx, _) async => const {},
              ),
              throwsA(isA<ConfirmationFailure>()),
            );

            // B3: Closed fiscal period inside fin_period_lock blocks inside TX2.
            await storageA.runImmediateTransaction((tx) async {
              await tx.execute(
                tx.isPostgres
                    ? 'INSERT INTO fin_period_lock '
                          '(id, org_id, book_code, period_id, lock_status) '
                          r'VALUES ($1, $2, $3, $4, $5)'
                    : 'INSERT INTO fin_period_lock '
                          '(id, org_id, book_code, period_id, lock_status) '
                          'VALUES (?, ?, ?, ?, ?)',
                [
                  ids.next().toString(),
                  data.orgA.value.toString(),
                  'RSBU',
                  '2026-07',
                  'HARD_CLOSED',
                ],
              );
            });
            await expectLater(
              coordinator.commit(
                boundToken: token,
                idempotencyKey: 'at1:idem-period-closed',
                domainCommit: (tx, _) async => const {},
              ),
              throwsA(isA<PeriodClosedFailure>()),
            );

            // Re-open period; bump policy epoch -> fails TX2.
            await storageA.runImmediateTransaction((tx) async {
              await tx.execute(
                tx.isPostgres
                    ? r'UPDATE fin_period_lock SET lock_status = $1 '
                          r'WHERE org_id = $2 AND period_id = $3'
                    : 'UPDATE fin_period_lock SET lock_status = ? '
                          'WHERE org_id = ? AND period_id = ?',
                ['OPEN', data.orgA.value.toString(), '2026-07'],
              );
            });
            await storageA.bumpAuthEpoch(fenceKind: 'policy', scopeId: 'org');
            await expectLater(
              coordinator.commit(
                boundToken: token,
                idempotencyKey: 'at1:idem-policy-epoch',
                domainCommit: (tx, _) async => const {},
              ),
              throwsA(isA<ModuleEpochFenceException>()),
            );

            // Live readCurrentVersion drift inside TX2 -> STALE_VERSION.
            final token2 = await coordinator.propose(
              sessionId: ids.next().toString(),
              principalId: principalId,
              toolName: 'post_journal_entry',
              descriptorDigestValue: descriptorDigestValue,
              arguments: args,
              previewSummary: 'TX2 version & party bounds',
              previewChanges: const [],
              moduleId: 'com.acme.fin',
              periodScopeKey: '2026-07',
              allowedPartyIds: const {'party-ok'},
            );
            await expectLater(
              coordinator.commit(
                boundToken: token2,
                idempotencyKey: 'at1:idem-live-version',
                readCurrentVersion: (tx) async => 99,
                domainCommit: (tx, _) async => const {},
              ),
              throwsA(
                isA<CoCommitPreconditionException>().having(
                  (e) => e.code,
                  'code',
                  'STALE_VERSION',
                ),
              ),
            );

            // M5 TX2: party outside allowedPartyIds fails closed, and
            // tampering boundToken.allowedPartyIds cannot expand session bounds.
            final expandedCopy = BoundConfirmationToken(
              proposal: token2.proposal,
              confirmationToken: token2.confirmationToken,
              tokenDigestHex: token2.tokenDigestHex,
              moduleId: token2.moduleId,
              periodScopeKey: token2.periodScopeKey,
              arguments: const {
                'entry_id': 'entry-b3',
                'amount_minor': 500,
                'party_id': 'party-evil',
              },
              sessionId: token2.sessionId,
              allowedPartyIds: const {'party-ok', 'party-evil'},
            );
            await expectLater(
              coordinator.commit(
                boundToken: expandedCopy,
                idempotencyKey: 'at1:idem-expanded-party',
                domainCommit: (tx, _) async => const {},
              ),
              throwsA(isA<ConfirmationFailure>()),
            );
            final emptyPartiesToken = await coordinator.propose(
              sessionId: ids.next().toString(),
              principalId: principalId,
              toolName: 'post_journal_entry',
              descriptorDigestValue: descriptorDigestValue,
              arguments: args,
              previewSummary: 'Empty party allow-list',
              previewChanges: const [],
              moduleId: 'com.acme.fin',
              periodScopeKey: '2026-07',
              allowedPartyIds: const {},
            );
            await expectLater(
              coordinator.commit(
                boundToken: emptyPartiesToken,
                idempotencyKey: 'at1:idem-empty-parties',
                domainCommit: (tx, _) async => const {},
              ),
              throwsA(
                isA<CoCommitPreconditionException>().having(
                  (e) => e.code,
                  'code',
                  'PARTY_OUTSIDE_FROZEN_BOUNDS',
                ),
              ),
            );
            final emptyToolsToken = await coordinator.propose(
              sessionId: ids.next().toString(),
              principalId: principalId,
              toolName: 'post_journal_entry',
              descriptorDigestValue: descriptorDigestValue,
              arguments: const {'entry_id': 'entry-empty-tools', 'amount_minor': 10},
              previewSummary: 'Empty write tools',
              previewChanges: const [],
              moduleId: 'com.acme.fin',
              periodScopeKey: '2026-07',
              frozenWriteTools: const {},
            );
            await expectLater(
              coordinator.commit(
                boundToken: emptyToolsToken,
                idempotencyKey: 'at1:idem-empty-tools',
                domainCommit: (tx, _) async => const {},
              ),
              throwsA(
                isA<CoCommitPreconditionException>().having(
                  (e) => e.code,
                  'code',
                  'TOOL_OUTSIDE_FROZEN_BOUNDS',
                ),
              ),
            );
            // B3: fin_period_close (period_end / reopened_by_id) works when
            // open, blocks when closed, and unblocks when reopened.
            final closeId = ids.next().toString();
            final reopenId = ids.next().toString();
            await storageA.runImmediateTransaction((tx) async {
              await tx.execute(
                tx.isPostgres
                    ? 'INSERT INTO fin_period_close '
                          '(id, created_at, org_id, period_end, kind, '
                          'closed_by, closed_at) '
                          r'VALUES ($1, $2, $3, $4, $5, $6, $7)'
                    : 'INSERT INTO fin_period_close '
                          '(id, created_at, org_id, period_end, kind, '
                          'closed_by, closed_at) '
                          'VALUES (?, ?, ?, ?, ?, ?, ?)',
                [
                  closeId,
                  clock.nowUtc().millisecondsSinceEpoch,
                  data.orgA.value.toString(),
                  '2026-07-31',
                  'hard',
                  principalId,
                  clock.nowUtc().millisecondsSinceEpoch,
                ],
              );
            });
            await expectLater(
              coordinator.commit(
                boundToken: token2,
                idempotencyKey: 'at1:idem-fin-period-closed',
                domainCommit: (tx, _) async => const {},
              ),
              throwsA(isA<PeriodClosedFailure>()),
            );
            await storageA.runImmediateTransaction((tx) async {
              await tx.execute(
                tx.isPostgres
                    ? 'INSERT INTO fin_period_close '
                          '(id, created_at, org_id, period_end, kind, '
                          'closed_by, closed_at, reopened_by_id) '
                          r'VALUES ($1, $2, $3, $4, $5, $6, $7, $8)'
                    : 'INSERT INTO fin_period_close '
                          '(id, created_at, org_id, period_end, kind, '
                          'closed_by, closed_at, reopened_by_id) '
                          'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
                [
                  reopenId,
                  clock.nowUtc().millisecondsSinceEpoch,
                  data.orgA.value.toString(),
                  '2026-07-31',
                  'hard',
                  principalId,
                  clock.nowUtc().millisecondsSinceEpoch,
                  closeId,
                ],
              );
            });
            // M4: CommandBus creating cmd_receipt during dispatch does not
            // trigger duplicate INSERT in TX2.
            final busReceiptToken = await coordinator.propose(
              sessionId: ids.next().toString(),
              principalId: principalId,
              toolName: 'post_journal_entry',
              descriptorDigestValue: descriptorDigestValue,
              arguments: const {'entry_id': 'entry-bus-rcpt', 'amount_minor': 42},
              previewSummary: 'Bus receipt check',
              previewChanges: const [],
              moduleId: 'com.acme.fin',
              periodScopeKey: '2026-07',
            );
            final busCmdId = ids.next();
            commandBus.onDispatch = (env) async {
              await storageA.runImmediateTransaction((tx) async {
                await tx.recordCommandReceipt(
                  commandId: env.commandId.toString(),
                  commandKey: env.commandKey,
                  idempotencyKey: env.idempotencyKey!,
                  fingerprint: IdempotencyMiddleware.fingerprintFromParts(
                    receiptVersion: 1,
                    completionName: CommandCompletion.atomic.name,
                    commandKey: env.commandKey,
                    envelope: env,
                    canonicalPayload: env.payload,
                  ),
                  resultJson: '{"fromBus":true}',
                  createdAt: clock.nowUtc().millisecondsSinceEpoch,
                );
              });
            };
            try {
              final busOutcome = await coordinator.commit(
                boundToken: busReceiptToken,
                idempotencyKey: 'at1:idem-bus-receipt-01',
                commandEnvelope: CommandEnvelope<Map<String, Object?>>(
                  commandId: busCmdId,
                  commandKey: 'post_journal_entry',
                  payload: const {'entry_id': 'entry-bus-rcpt', 'amount_minor': 42},
                  orgId: data.orgA,
                  initiator: Initiator(
                    actorKind: ActorKind.user,
                    userId: data.id(901),
                  ),
                  correlationId: CorrelationId.fromUlid(ids.next()),
                  idempotencyKey: 'at1:idem-bus-receipt-01',
                ),
                domainCommit: (tx, _) async => const {'ok': true},
              );
              expect(busOutcome.resultPayload['commandId'], busCmdId.toString());
            } finally {
              commandBus.onDispatch = null;
            }
            // B3: Token expiring while waiting on TX2 locks is rejected using
            // post-lock clock before consumption.
            var mutableNow = clock.nowUtc();
            final lockCoord = AxiomaToolCoordinator(
              storage: storageA,
              stores: storesA,
              authorizer: authorizer,
              tokenKeys: HmacTokenKeyProvider(
                keyId: 'k1',
                secret: List<int>.filled(32, 7),
              ),
              ids: ids,
              clock: () => mutableNow,
            );
            final expToken = await lockCoord.propose(
              sessionId: ids.next().toString(),
              principalId: principalId,
              toolName: 'post_journal_entry',
              descriptorDigestValue: descriptorDigestValue,
              arguments: const {'entry_id': 'entry-exp', 'amount_minor': 10},
              previewSummary: 'Expiry during lock wait',
              previewChanges: const [],
              moduleId: 'com.acme.fin',
              ttl: const Duration(minutes: 5),
            );
            await expectLater(
              lockCoord.commit(
                boundToken: expToken,
                idempotencyKey: 'at1:idem-exp-postlock',
                readCurrentVersion: (_) async {
                  mutableNow = mutableNow.add(const Duration(minutes: 10));
                  return 1;
                },
                domainCommit: (tx, _) async => const {},
              ),
              throwsA(isA<ConfirmationFailure>()),
            );
            final badPartyToken = await coordinator.propose(
              sessionId: ids.next().toString(),
              principalId: principalId,
              toolName: 'post_journal_entry',
              descriptorDigestValue: descriptorDigestValue,
              arguments: const {
                'entry_id': 'entry-evil-party',
                'amount_minor': 500,
                'party_id': 'party-evil',
              },
              previewSummary: 'Bad party',
              previewChanges: const [],
              moduleId: 'com.acme.fin',
              periodScopeKey: '2026-07',
              allowedPartyIds: const {'party-ok'},
            );
            await expectLater(
              coordinator.commit(
                boundToken: badPartyToken,
                idempotencyKey: 'at1:idem-bad-party',
                domainCommit: (tx, _) async => const {},
              ),
              throwsA(
                isA<CoCommitPreconditionException>().having(
                  (e) => e.code,
                  'code',
                  'PARTY_OUTSIDE_FROZEN_BOUNDS',
                ),
              ),
            );

            // B5 DB: parkJobs distinguishes PARKED_IN_DOUBT when
            // external_request_sent is set.
            final scenarioNormalId = ids.next().toString();
            final scenarioInDoubtId = ids.next().toString();
            final nowMs = clock.nowUtc().millisecondsSinceEpoch;
            await storageA.runImmediateTransaction((tx) async {
              for (final entry in [
                (scenarioNormalId, false),
                (scenarioInDoubtId, true),
              ]) {
                await tx.execute(
                  tx.isPostgres
                      ? 'INSERT INTO agt_scenario_runs '
                            '(id, org_id, module_id, scenario_id, status, '
                            'attempt_count, step_cursor, '
                            'external_request_sent, state_json, created_at, '
                            'updated_at) '
                            r'VALUES ($1, $2, $3, $4, $5, 1, 0, $6, $7, '
                            r'$8, $9)'
                      : 'INSERT INTO agt_scenario_runs '
                            '(id, org_id, module_id, scenario_id, status, '
                            'attempt_count, step_cursor, '
                            'external_request_sent, state_json, created_at, '
                            'updated_at) '
                            'VALUES (?, ?, ?, ?, ?, 1, 0, ?, ?, ?, ?)',
                  [
                    entry.$1,
                    data.orgA.value.toString(),
                    'plg_acme_inv',
                    'close_scenario',
                    'running',
                    if (tx.isPostgres) entry.$2 else (entry.$2 ? 1 : 0),
                    '{}',
                    nowMs,
                    nowMs,
                  ],
                );
              }
            });
            final parked = await storageA.parkJobs(
              orgId: data.orgA.value.toString(),
              moduleId: 'plg_acme_inv',
              parkState: 'PARKED_BY_KILL_SWITCH',
            );
            expect(parked, 2);
            await storageA.runImmediateTransaction((tx) async {
              final rows = await tx.query(
                'SELECT id, status, attempt_count FROM agt_scenario_runs',
                const [],
              );
              final statuses = {
                for (final r in rows)
                  r['id']! as String: r['status']! as String,
              };
              expect(statuses[scenarioNormalId], 'PARKED_BY_KILL_SWITCH');
              expect(statuses[scenarioInDoubtId], 'PARKED_IN_DOUBT');
              for (final r in rows) {
                expect(r['attempt_count'], 1);
              }
            });
          },
        );

        test(
          'stale plg_module_epoch or kill switch fences TX2 and leaves token '
          'pending',
          () async {
            final principalId = data.id(901).toString();
            const args = <String, Object?>{
              'entry_id': 'entry-epoch',
              'amount_minor': 500,
            };
            final token = await coordinator.propose(
              sessionId: ids.next().toString(),
              principalId: principalId,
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

              final principalId = data.id(901).toString();
              // Warm SQLite + Dart JIT optimizer before timing.
              for (var w = 0; w < 15; w++) {
                final wt = await memCoordinator.propose(
                  sessionId: ids.next().toString(),
                  principalId: principalId,
                  toolName: 'post_journal_entry',
                  descriptorDigestValue: descriptorDigestValue,
                  arguments: {'entry_id': 'entry-w-$w', 'amount_minor': 50 + w},
                  previewSummary: 'Warmup draft',
                  previewChanges: const [],
                );
                await memCoordinator.editAndCommit(
                  originalToken: wt,
                  delta: EditableDraftDelta(
                    patchedArguments: {
                      'entry_id': 'entry-w-$w',
                      'amount_minor': 60 + w,
                    },
                    editorPrincipal: principalId,
                    idempotencyKey: 'at1:idem-edit-warm-0$w',
                  ),
                  domainCommit: (tx, patched) async => {
                    'amount_minor': patched['amount_minor'],
                  },
                );
                // M3: superseded original token must no longer be pending!
                expect(
                  await memCoordinator.isTokenPending(wt.confirmationToken.jti),
                  isFalse,
                );
              }

              const args = <String, Object?>{
                'entry_id': 'entry-fast',
                'amount_minor': 100,
              };
              final token = await memCoordinator.propose(
                sessionId: ids.next().toString(),
                principalId: principalId,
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
                    'entry_id': 'entry-fast',
                    'amount_minor': 250,
                  },
                  editorPrincipal: principalId,
                  idempotencyKey: 'at1:idem-edit-fast-01',
                ),
                domainCommit: (tx, patched) async => {
                  'amount_minor': patched['amount_minor'],
                },
              );
              sw.stop();

              expect(outcome.resultPayload['amount_minor'], 250);
              expect(memCoordinator.llmInvocationCount, 0);
              expect(sw.elapsedMilliseconds, lessThan(10));
              expect(
                await memCoordinator.isTokenPending(
                  token.confirmationToken.jti,
                ),
                isFalse,
              );
              final events = await AxiomaSqlStores(memStorage).eventStore.load(
                data.orgA.value.toString(),
                token.proposal.actionId,
              );
              expect(
                events.events.map((e) => e.kind.wire),
                const ['ProposalEditedByHuman', 'ActionCommitted'],
              );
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
                principalId: data.id(901).toString(),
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

        test(
          'B2: editAndCommit verifies originalToken signature and agt_run '
          'lineage before minting any successor token',
          () async {
            final principalId = data.id(901).toString();
            final token = await coordinator.propose(
              sessionId: ids.next().toString(),
              principalId: principalId,
              toolName: 'post_journal_entry',
              descriptorDigestValue: descriptorDigestValue,
              arguments: const {'entry_id': 'entry-b2', 'amount_minor': 100},
              previewSummary: 'B2 edit test',
              previewChanges: const [],
            );

            // Forged originalToken signature is rejected before creating a
            // successor agt_run row or ProposalEditedByHuman event.
            final forgedKeys = HmacTokenKeyProvider(
              keyId: 'k1',
              secret: List<int>.filled(32, 99),
            );
            final forgedOrig = BoundConfirmationToken(
              proposal: token.proposal,
              confirmationToken: agt.ConfirmationToken.issueAt1(
                proposal: token.proposal,
                tenantId: data.orgA.value.toString(),
                keys: forgedKeys,
                issuer: coordinator.issuer,
                audience: coordinator.audience,
                now: clock.nowUtc(),
              ),
              tokenDigestHex: token.tokenDigestHex,
              moduleId: token.moduleId,
              periodScopeKey: token.periodScopeKey,
              arguments: token.arguments,
              sessionId: token.sessionId,
            );
            await expectLater(
              coordinator.editAndCommit(
                originalToken: forgedOrig,
                delta: EditableDraftDelta(
                  patchedArguments: const {
                    'entry_id': 'entry-b2',
                    'amount_minor': 999,
                  },
                  editorPrincipal: principalId,
                  idempotencyKey: 'at1:idem-b2-forged-edit',
                ),
                domainCommit: (tx, _) async => const {},
              ),
              throwsA(isA<ConfirmationFailure>()),
            );
            final evAfterForged = await storesA.eventStore.load(
              data.orgA.value.toString(),
              token.proposal.actionId,
            );
            expect(evAfterForged.events, isEmpty);

            // Tampered Proposal (mismatched toolName vs persisted agt_run) signed
            // with another actionId/proposal is rejected in TX2 lineage check.
            final mismatchedProposal = agt.Proposal(
              proposalId: ids.next().toString(),
              proposalVersion: token.proposal.proposalVersion,
              actionId: ids.next().toString(),
              toolName: token.proposal.toolName,
              proposerId: principalId,
              principal: principalId,
              argsFingerprint: token.proposal.argsFingerprint,
              descriptorDigest: token.proposal.descriptorDigest,
              expiresAt: token.proposal.expiresAt,
              preview: token.proposal.preview,
            );
            final validKeys = HmacTokenKeyProvider(
              keyId: 'k1',
              secret: List<int>.filled(32, 7),
            );
            final unbackedToken = agt.ConfirmationToken.issueAt1(
              proposal: mismatchedProposal,
              tenantId: data.orgA.value.toString(),
              keys: validKeys,
              issuer: coordinator.issuer,
              audience: coordinator.audience,
              now: clock.nowUtc(),
            );
            final mismatchedBound = BoundConfirmationToken(
              proposal: mismatchedProposal,
              confirmationToken: unbackedToken,
              tokenDigestHex: sha256Hex(
                Uint8List.fromList(utf8.encode(unbackedToken.value)),
              ),
              moduleId: token.moduleId,
              periodScopeKey: token.periodScopeKey,
              arguments: token.arguments,
              sessionId: token.sessionId,
            );
            await expectLater(
              coordinator.editAndCommit(
                originalToken: mismatchedBound,
                delta: EditableDraftDelta(
                  patchedArguments: const {
                    'entry_id': 'entry-b2',
                    'amount_minor': 222,
                  },
                  editorPrincipal: principalId,
                  idempotencyKey: 'at1:idem-b2-unbacked',
                ),
                domainCommit: (tx, _) async => const {},
              ),
              throwsA(isA<ConfirmationFailure>()),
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
        requiredArguments: 'party_id, amount_minor',
        example: '{"party_id": "p1", "amount_minor": 1000}',
        inputSchema: const {
          'type': 'object',
          'additionalProperties': false,
          'required': ['party_id', 'amount_minor'],
          'properties': {
            'party_id': {'type': 'string'},
            'amount_minor': {'type': 'integer'},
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
        moduleId: 'com.acme.inv',
        moduleVersion: '1.2.0',
        isPluginTool: true,
        vendor: 'acme',
        moduleShort: 'inv',
        actionSlug: 'create_draft',
      );
      expect(record.wireName, 'plg_acme__inv__create_draft');
      expect(record.schemaPin, startsWith('sha256:'));
      expect(record.descriptor.containsKey('title'), isFalse);
      final annotations =
          record.descriptor['annotations']! as Map<String, Object?>;
      expect(annotations['title'], isA<String>());
      final schema = record.descriptor['inputSchema']! as Map<String, Object?>;
      expect(
        schema[r'$schema'],
        'https://json-schema.org/draft/2020-12/schema',
      );
      expect(schema.containsKey('x-provenance'), isFalse);
      final props = schema['properties']! as Map<String, Object?>;
      expect(
        (props['party_id']! as Map<String, Object?>)['x-provenance'],
        'llm_free',
      );
      final meta = record.descriptor['_meta']! as Map<String, Object?>;
      expect(meta.keys.toSet(), const {
        'dev.agentools/action',
        'com.axioma/security',
        'com.axioma/schemaPin',
      });
      final actionMeta = meta['dev.agentools/action']! as Map<String, Object?>;
      expect(actionMeta['sideEffect'], 'write');
      expect(actionMeta['confirmation'], 'confirm');
      expect(actionMeta['idempotentCommit'], isTrue);
      final securityMeta = meta['com.axioma/security']! as Map<String, Object?>;
      expect(securityMeta['aiForbidden'], isFalse);
      expect(meta['com.axioma/schemaPin'], record.schemaPin);

      // Disallow `_` inside `<vendor>` segment of plugin wire name.
      expect(
        () => synth.synthesize(
          canonicalName: 'bad_vendor_tool',
          purpose: 'Should fail vendor check.',
          callWhen: 'Never.',
          requiredArguments: 'party_id',
          example: '{"party_id": "p1"}',
          inputSchema: const {
            'type': 'object',
            'additionalProperties': false,
            'properties': {
              'party_id': {'type': 'string'},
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
          isPluginTool: true,
          vendor: 'acme_bad',
          moduleShort: 'inv',
          actionSlug: 'op',
        ),
        throwsFormatException,
      );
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
    'Candidate axioma_agentools adapter passes all 213 conformance vectors',
    () async {
      final pkgUri = await Isolate.resolvePackageUri(
        Uri.parse('package:agentools/agentools.dart'),
      );
      expect(
        pkgUri,
        isNotNull,
        reason: 'package:agentools URI must resolve in workspace',
      );
      final agentoolsRoot = Directory.fromUri(pkgUri!.resolve('../../..'));
      final vectorRoot = Directory('${agentoolsRoot.path}/fixtures/v1/vectors');
      expect(
        vectorRoot.existsSync(),
        isTrue,
        reason: 'Conformance vectors directory must exist (no silent skip)',
      );
      final vectorFiles =
          vectorRoot
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.json'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      expect(vectorFiles.length, 213);

      final runBin = File('${agentoolsRoot.path}/conformance/bin/run');
      expect(
        runBin.existsSync(),
        isTrue,
        reason: 'Upstream conformance runner binary must be present (no skip)',
      );
      final reportDir = Directory.systemTemp.createTempSync('agt-conf-');
      try {
        final adapterDir = Directory('${reportDir.path}/adapter')..createSync();
        final adapterCmd = _buildCandidateAdapterExecutable(adapterDir);
        final reportPath = '${reportDir.path}/report.json';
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
          workingDirectory: agentoolsRoot.path,
        );
        expect(
          result.exitCode,
          0,
          reason:
              'Candidate conformance harness failed:\n'
              '${result.stdout}\n${result.stderr}',
        );
        final report =
            jsonDecode(File(reportPath).readAsStringSync())
                as Map<String, Object?>;
        final summary = report['summary']! as Map<String, Object?>;
        expect(summary['total'], 213);
        expect(summary['pass'], 213);
        expect(summary['fail'], 0);
        expect(summary['warn'], 0);
        expect(summary['baseline-expected'], 0);
      } finally {
        reportDir.deleteSync(recursive: true);
      }
    },
  );

  test(
    'Candidate security admission & all 51 semantic mutants fail closed',
    () async {
      final pkgUri = await Isolate.resolvePackageUri(
        Uri.parse('package:agentools/agentools.dart'),
      );
      expect(pkgUri, isNotNull);
      final agentoolsRoot = Directory.fromUri(pkgUri!.resolve('../../..'));
      final gateFile = File(
        '${agentoolsRoot.path}/fixtures/v1/gate-b-remediation.json',
      );
      expect(gateFile.existsSync(), isTrue);
      final gateJson =
          jsonDecode(gateFile.readAsStringSync()) as Map<String, Object?>;
      expect(gateJson['mutation_reject_count'], 51);
      final evidence = gateJson['evidence']! as List<Object?>;
      expect(evidence, hasLength(51));

      final venvPython = File('${agentoolsRoot.path}/.venv/bin/python3');
      final pythonBin = venvPython.existsSync() ? venvPython.path : 'python3';
      final lintRun = Process.runSync(
        pythonBin,
        [
          '${agentoolsRoot.path}/tools/spec_lint.py',
          '--gate-b-remediation-check',
          '${agentoolsRoot.path}/fixtures/v1',
        ],
        workingDirectory: agentoolsRoot.path,
      );
      expect(
        lintRun.exitCode,
        0,
        reason: '51-mutant gate failed:\n${lintRun.stdout}\n${lintRun.stderr}',
      );
      expect(lintRun.stdout.toString(), contains('51 mutants rejected'));

      // Verify candidate adapter catches ALL 38 behavior mutants from
      // gate-b-remediation.json (swapping negative->positive expectations or
      // flipping final_state when expectations match), plus a mutated
      // scenario-009 (saga_reverse) compensation expectation.
      final runBin = File('${agentoolsRoot.path}/conformance/bin/run');
      final vectorIndex = <String, File>{};
      for (final entity in Directory(
        '${agentoolsRoot.path}/fixtures/v1/vectors',
      ).listSync(recursive: true)) {
        if (entity is File && entity.path.endsWith('.json')) {
          final doc =
              jsonDecode(entity.readAsStringSync()) as Map<String, Object?>;
          final vid = doc['id']?.toString();
          if (vid != null) vectorIndex[vid] = entity;
        }
      }

      final mutWork = Directory.systemTemp.createTempSync('agt-mut-cand-');
      try {
        final adapterDir = Directory('${mutWork.path}/adapter')..createSync();
        final adapterCmd = _buildCandidateAdapterExecutable(adapterDir);
        final mutFixtures = Directory('${mutWork.path}/fixtures/v1');

        var behaviorMutantCount = 0;
        for (final rawEntry in evidence) {
          final entry = rawEntry! as Map<String, Object?>;
          if (entry['carrier_class'] != 'behavior') continue;
          final carriers = (entry['carrier_ids']! as List<Object?>)
              .cast<String>();
          expect(carriers, hasLength(2));
          final negFile = vectorIndex[carriers[0]]!;
          final posFile = vectorIndex[carriers[1]]!;
          final negDoc =
              jsonDecode(negFile.readAsStringSync()) as Map<String, Object?>;
          final posDoc =
              jsonDecode(posFile.readAsStringSync()) as Map<String, Object?>;
          final negExpectStr = jsonEncode(negDoc['expect']);
          final posExpectStr = jsonEncode(posDoc['expect']);
          if (negExpectStr != posExpectStr) {
            negDoc['expect'] = posDoc['expect'];
          } else {
            final mutExpect = Map<String, Object?>.from(
              negDoc['expect']! as Map<String, Object?>,
            );
            mutExpect['final_state'] =
                mutExpect['final_state'] == 'failed' ? 'completed' : 'failed';
            negDoc['expect'] = mutExpect;
          }
          final levelDir = negFile.parent.uri.pathSegments
              .where((s) => s.isNotEmpty)
              .last;
          final mutVecDir = Directory('${mutFixtures.path}/vectors/$levelDir')
            ..createSync(recursive: true);
          File('${mutVecDir.path}/${carriers[0]}.json')
              .writeAsStringSync(jsonEncode(negDoc));
          behaviorMutantCount++;
        }
        expect(behaviorMutantCount, 38);

        // Also mutate scenario-009 (saga_reverse) to expect FAILED instead of
        // COMPENSATED so compensation execution is verified against the candidate.
        final sagaDoc =
            jsonDecode(vectorIndex['scenario-009']!.readAsStringSync())
                as Map<String, Object?>;
        final sagaMutExpect = Map<String, Object?>.from(
          sagaDoc['expect']! as Map<String, Object?>,
        )..['final_state'] = 'failed';
        sagaDoc['expect'] = sagaMutExpect;
        final l2MutDir = Directory('${mutFixtures.path}/vectors/l2')
          ..createSync(recursive: true);
        File('${l2MutDir.path}/scenario-009.json')
            .writeAsStringSync(jsonEncode(sagaDoc));

        final expectedTotal = behaviorMutantCount + 1;
        final mutReport = '${mutWork.path}/mut-report.json';
        final mutRun = Process.runSync(
          'php',
          [
            runBin.path,
            '--adapter',
            adapterCmd,
            '--vectors',
            mutFixtures.path,
            '--spec-rev',
            'v1',
            '--report',
            mutReport,
          ],
          workingDirectory: agentoolsRoot.path,
        );
        expect(mutRun.exitCode, isNonZero);
        final mutJson =
            jsonDecode(File(mutReport).readAsStringSync())
                as Map<String, Object?>;
        final mutSummary = mutJson['summary']! as Map<String, Object?>;
        expect(mutSummary['total'], expectedTotal);
        expect(mutSummary['fail'], expectedTotal);
        expect(mutSummary['pass'], 0);
      } finally {
        mutWork.deleteSync(recursive: true);
      }

      const synth = AxiomaDescriptorSynthesizer();
      final readDesc = synth.synthesize(
        canonicalName: 'get_account_balance',
        purpose: 'Read ledger balance for account.',
        callWhen: 'Operator inspects balance.',
        requiredArguments: 'account_code',
        example: '{"account_code": "51"}',
        inputSchema: const {
          'type': 'object',
          'additionalProperties': false,
          'required': ['account_code'],
          'properties': {
            'account_code': {'type': 'string'},
          },
        },
        actionProfile: agt.ActionProfile(
          sideEffect: 'read',
          confirmation: 'none',
          idempotentCommit: true,
        ),
        annotations: const agt.ToolAnnotations(
          readOnlyHint: true,
          destructiveHint: false,
          idempotentHint: true,
          openWorldHint: false,
        ),
        moduleId: 'com.acme.fin',
        moduleVersion: '1.0.0',
      );
      final profile = StatelessMcpServerProfile(
        serverName: 'axioma-candidate',
        serverVersion: '0.1.0',
        toolDescriptors: [readDesc.descriptor],
      );

      // P6.2 admission & stateless HTTP header mutants:
      // 1) GET/DELETE rejected with 405
      final getResp = await profile.handleHttpRequest(
        httpMethod: 'GET',
        headers: const {'MCP-Protocol-Version': '2026-07-28'},
        jsonRpcBody: const {},
        dispatcher: (_, _, _) async => const {},
      );
      expect(getResp.statusCode, 405);
      // 2) Unsupported protocol version rejected (-32022)
      final badProto = await profile.handleHttpRequest(
        httpMethod: 'POST',
        headers: const {
          'MCP-Protocol-Version': '1999-01-01',
          'Mcp-Method': 'tools/list',
          'Mcp-Name': '-',
        },
        jsonRpcBody: const {'jsonrpc': '2.0', 'id': 1, 'method': 'tools/list'},
        dispatcher: (_, _, _) async => const {},
      );
      expect(badProto.statusCode, 400);
      // 3) Header spoofing (Mcp-Name != params.name) rejected (-32020)
      final spoof = await profile.handleHttpRequest(
        httpMethod: 'POST',
        headers: const {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'other_tool',
        },
        jsonRpcBody: const {
          'jsonrpc': '2.0',
          'id': 2,
          'method': 'tools/call',
          'params': {
            'name': 'get_account_balance',
            'arguments': {'account_code': '51'},
          },
        },
        dispatcher: (_, _, _) async => const {},
      );
      expect(spoof.statusCode, 400);
      // 4) Float money arg rejected
      expect(
        () => synth.synthesize(
          canonicalName: 'pay_vendor',
          purpose: 'Reject float.',
          callWhen: 'Never.',
          requiredArguments: 'amount',
          example: '{"amount": 1}',
          inputSchema: const {
            'type': 'object',
            'additionalProperties': false,
            'properties': {
              'amount': {'type': 'number'},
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
        ),
        throwsFormatException,
      );
      // 5) Irreversible action cannot weaken confirmation or set tier3Eligible
      expect(
        () => synth.synthesize(
          canonicalName: 'close_fiscal_year',
          purpose: 'Close fiscal year.',
          callWhen: 'Year end.',
          requiredArguments: 'year',
          example: '{"year": 2026}',
          inputSchema: const {
            'type': 'object',
            'additionalProperties': false,
            'properties': {
              'year': {'type': 'integer'},
            },
          },
          actionProfile: agt.ActionProfile(
            sideEffect: 'irreversible',
            confirmation: 'none',
            idempotentCommit: true,
          ),
          annotations: const agt.ToolAnnotations(
            readOnlyHint: false,
            destructiveHint: true,
            idempotentHint: true,
            openWorldHint: false,
          ),
          moduleId: 'com.acme.fin',
          moduleVersion: '1.0.0',
        ),
        throwsArgumentError,
      );
    },
  );
}

/// Builds the candidate conformance adapter CLI bundle (including native assets)
/// into [outputDir] and returns the executable path.
String _buildCandidateAdapterExecutable(Directory outputDir) {
  final pkgConfig = File('.dart_tool/package_config.json').existsSync()
      ? File('.dart_tool/package_config.json').absolute.path
      : File('../../.dart_tool/package_config.json').absolute.path;
  final candidateAdapter = File('tool/conformance_adapter.dart').existsSync()
      ? File('tool/conformance_adapter.dart').absolute
      : File('packages/axioma_agentools/tool/conformance_adapter.dart')
            .absolute;
  expect(
    candidateAdapter.existsSync(),
    isTrue,
    reason: 'Candidate conformance_adapter.dart must exist',
  );
  final build = Process.runSync(Platform.resolvedExecutable, [
    'build',
    'cli',
    '-t',
    candidateAdapter.path,
    '-p',
    pkgConfig,
    '--root-package=axioma_agentools',
    '-o',
    outputDir.path,
  ]);
  expect(
    build.exitCode,
    0,
    reason:
        'Candidate adapter build failed:\n'
        '${build.stdout}\n${build.stderr}',
  );
  return '${outputDir.path}/bundle/bin/conformance_adapter';
}
