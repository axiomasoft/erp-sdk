// Data-owned end-to-end tests for CstSchemaModule, StudioIndexManager,
// RuntimeAuthority, lockOrderedKeys, AuditReadObligation, and SemanticQuery.
// ignore_for_file: axioma_lints/axioma_no_raw_sql
import 'dart:convert';
import 'dart:io';

import 'package:axioma_authz/axioma_authz.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:postgres/postgres.dart' as pg;
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:test/test.dart';

import '../support/harness.dart' as h;
import '../temporal/support.dart' show TestClock, TestIds;

final class _FakeAnchorPort implements ExternalAuthorityAnchorPort {
  _FakeAnchorPort(this.anchor);
  ExternalAuthorityAnchor anchor;
  @override
  Future<ExternalAuthorityAnchor> fetchAnchor(String orgId) async => anchor;
}

final class _TestQueueModule extends SchemaModule {
  @override
  String get key => 'test_queues';
  @override
  List<String> get dependencies => const ['core'];
  @override
  Set<String> get prefixes => const {'fiscal_'};
  @override
  List<SchemaTable> get tables => durableQueueTables(DurableQueueKind.fiscal);
}

final class _SensitiveJournalSchema extends SchemaModule {
  @override
  String get key => 'test_journal';
  @override
  List<String> get dependencies => const ['core'];
  @override
  Set<String> get prefixes => const {'fin_'};
  @override
  List<SchemaTable> get tables => [
    SchemaTable(
      name: 'fin_journal_test_leg',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('entry_id', StorageType.text),
        SchemaColumn('side', StorageType.text),
        SchemaColumn('account_code', StorageType.text),
        SchemaColumn('unindexed_note', StorageType.text),
        SchemaColumn('amount_minor', StorageType.int64),
        SchemaColumn('occurred_at', StorageType.int64),
        SchemaColumn('posted_at', StorageType.int64),
        SchemaColumn('is_sensitive_entry', StorageType.boolean),
      ],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
      indexes: [
        SchemaIndex('fin_journal_test_leg_acct_idx', [
          'org_id',
          'account_code',
          'occurred_at',
        ]),
      ],
    ),
  ];

  @override
  List<SchemaSeed> get seeds {
    final org = h.orgA.value.toString();
    return [
      // Normal entry (both legs non-sensitive): Dr 51 = 1000, Cr 62 = 1000.
      SchemaSeed('fin_journal_test_leg', {
        'id': h.id(601).toString(),
        'org_id': org,
        'entry_id': 'e_regular',
        'side': 'debit',
        'account_code': '51',
        'unindexed_note': 'normal',
        'amount_minor': 1000,
        'occurred_at': 10,
        'posted_at': 10,
        'is_sensitive_entry': false,
      }),
      SchemaSeed('fin_journal_test_leg', {
        'id': h.id(602).toString(),
        'org_id': org,
        'entry_id': 'e_regular',
        'side': 'credit',
        'account_code': '62',
        'unindexed_note': 'normal',
        'amount_minor': 1000,
        'occurred_at': 10,
        'posted_at': 10,
        'is_sensitive_entry': false,
      }),
      // Sensitive payroll entry (BOTH legs flagged is_sensitive_entry=true):
      // Dr 26 = 9000, Cr 70 = 9000. Both legs must be excluded before GROUP BY!
      SchemaSeed('fin_journal_test_leg', {
        'id': h.id(603).toString(),
        'org_id': org,
        'entry_id': 'e_payroll',
        'side': 'debit',
        'account_code': '26',
        'unindexed_note': 'exec_bonus',
        'amount_minor': 9000,
        'occurred_at': 20,
        'posted_at': 20,
        'is_sensitive_entry': true,
      }),
      SchemaSeed('fin_journal_test_leg', {
        'id': h.id(604).toString(),
        'org_id': org,
        'entry_id': 'e_payroll',
        'side': 'credit',
        'account_code': '70',
        'unindexed_note': 'exec_bonus',
        'amount_minor': 9000,
        'occurred_at': 20,
        'posted_at': 20,
        'is_sensitive_entry': true,
      }),
    ];
  }
}

Directory _repoRoot() {
  var dir = Directory.current;
  while (!File('${dir.path}/pubspec.lock').existsSync()) {
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError('Unable to locate erp-sdk workspace root');
    }
    dir = parent;
  }
  return dir;
}

void main() {
  test(
    '1. CstSchemaModule declares 8 tables & StudioIndexManager executes',
    () async {
      const cst = CstSchemaModule();
      expect(cst.key, 'cst');
      expect(cst.prefixes, {'cst_', 'studio_'});
      expect(cst.tables.map((t) => t.name).toSet(), {
        'cst_entity_defs',
        'cst_records',
        'cst_lines',
        'cst_reg_movements',
        'cst_ref_edges',
        'studio_packages',
        'studio_revisions',
        'studio_index_jobs',
      });
      expect(
        cst.tables
            .firstWhere((t) => t.name == 'cst_records')
            .columns
            .map((c) => c.name),
        containsAll(['is_sandbox', 'data_json']),
      );

      final fixture = await h.Fixture.sqlite();
      addTearDown(fixture.close);
      final db = await fixture.open(schema: h.modules(extra: [cst]));
      await db.close();

      final spec = StudioIndexSpec(
        indexName: 'cst_idx_invoice_total',
        entityDefId: h.id(700).toString(),
        fieldPath: 'totals.amount_minor',
        valueType: StorageType.int64,
      );
      const manager = StudioIndexManager();
      final pgStmts = manager.buildPostgresStatements(spec);
      expect(pgStmts.first, "SET lock_timeout = '2s'");
      expect(pgStmts.last, contains('CREATE INDEX CONCURRENTLY IF NOT EXISTS'));
      expect(pgStmts.last, contains('"cst_idx_invoice_total"'));

      final sqliteConn = sqlite.sqlite3.open(
        (fixture.connection as SqliteFileConnection).path,
      );
      try {
        manager.executeOnSqlite(sqliteConn, spec);
        final idx = sqliteConn.select(
          'SELECT sql FROM sqlite_master '
          "WHERE type = 'index' AND name = 'cst_idx_invoice_total'",
        );
        expect(idx, hasLength(1));
        expect(idx.single['sql'], contains('json_extract'));
      } finally {
        sqliteConn.close();
      }

      // Unsafe JSON path or foreign index prefix rejected fail-closed.
      expect(
        () => StudioIndexSpec(
          indexName: 'bad_prefix',
          entityDefId: 'e1',
          fieldPath: 'a',
        ),
        throwsArgumentError,
      );
      expect(
        () => StudioIndexSpec(
          indexName: 'cst_idx_bad_path',
          entityDefId: 'e1',
          fieldPath: "a'; DROP TABLE cst_records;--",
        ),
        throwsArgumentError,
      );
    },
  );

  test(
    '2. Concurrent lockOrderedKeys (0 deadlocks) + RuntimeAuthority fencing '
    '+ PARKED_BY_KILL_SWITCH',
    () async {
      expect(canonicalizeOrderedLockKeys(['k2', 'k1', 'k2']), ['k1', 'k2']);

      for (final isPg in [false, true]) {
        final fixture = await (isPg
            ? h.Fixture.postgres()
            : h.Fixture.sqlite());
        try {
          final db = await fixture.open(
            schema: h.modules(
              extra: [_TestQueueModule(), RuntimeAuthoritySchemaModule()],
            ),
          );
          final ids = TestIds();
          final clock = TestClock();
          final access = db.forOrganization(h.orgA);
          final queue = access.jobs(DurableQueueKind.fiscal, ids: ids);

          // Concurrent reverse-order lock acquisition -> 0 deadlocks.
          await Future.wait([
            for (var i = 0; i < 6; i++) ...[
              queue.transaction(
                () => queue.lockOrderedKeys(['k2', 'k1', 'k2']),
              ),
              queue.transaction(() => queue.lockOrderedKeys(['k1', 'k2'])),
            ],
          ]);

          // RuntimeAuthority fencing when
          // db_writer_epoch < anchor.expectedWriterEpoch.
          final authority = await access.claimAuthority(
            'ledger_worker',
            h.id(800).toString(),
            ids: ids,
          );
          await authority.recordLineage(
            id: h.id(801).toString(),
            lineageId: h.id(802).toString(),
            dbWriterEpoch: 3,
            lastExternalEffectSeq: 10,
            highWaterHlc: '2026-12-05T00:00:00Z#0',
            now: clock.nowUtc(),
          );
          final anchorPort = _FakeAnchorPort(
            ExternalAuthorityAnchor(
              orgId: h.orgA.value.toString(),
              expectedWriterEpoch: 3,
              highWaterEffectSeq: 10,
            ),
          );
          expect(
            await authority.verifyWithAnchor(anchorPort, now: clock.nowUtc()),
            isTrue,
          );
          expect(authority.isFencedReadOnly, isFalse);

          // External anchor advances epoch (PITR rollback detected!).
          anchorPort.anchor = ExternalAuthorityAnchor(
            orgId: h.orgA.value.toString(),
            expectedWriterEpoch: 4,
            highWaterEffectSeq: 10,
          );
          expect(
            await authority.verifyWithAnchor(anchorPort, now: clock.nowUtc()),
            isFalse,
          );
          expect(authority.isFencedReadOnly, isTrue);
          final lineage = await authority.readLineage();
          expect(lineage!['fenced_read_only'], isTrue);
          await expectLater(authority.verify(), throwsStateError);

          // PARKED_BY_KILL_SWITCH preserves attempt_count unchanged.
          const corr = '0123456789abcdef0123456789abcdef';
          final created = await queue.create(
            id: h.id(810).toString(),
            deviceId: h.id(811).toString(),
            key: 'dispatch-1',
            actorId: h.id(812).toString(),
            correlationId: corr,
            intent: {'amount_minor': 500},
            state: 'QUEUED',
            now: clock.nowUtc(),
          );
          expect(created.attemptCount, 0);
          final attempted = await queue.transition(
            created,
            'RETRY_SCHEDULED',
            result: {'err': 'timeout'},
            now: clock.nowUtc(),
          );
          expect(attempted.attemptCount, 1);

          final parked = await queue.parkByKillSwitch(
            attempted,
            reason: {'kill_switch': 'module_revoked'},
            now: clock.nowUtc(),
          );
          expect(parked.state, DurableJobStorage.parkedByKillSwitch);
          expect(parked.attemptCount, 1);
          expect(parked.revision, attempted.revision + 1);
        } finally {
          await fixture.close();
        }
      }
    },
  );

  test(
    '3. Synchronous AuditReadObligation rolls back sensitive read on DB error',
    () async {
      final fixture = await h.Fixture.sqlite();
      addTearDown(fixture.close);
      final ids = TestIds();
      final clock = TestClock();
      final db = await fixture.open(
        schema: h.modules(
          extra: [
            AuthzSchemaModule(
              seeds: [
                SchemaSeed('authz_ability', {
                  'id': h.id(900).toString(),
                  'created_at': 0,
                  'version': 1,
                  'key': 'doc.document.read',
                  'source': 'doc',
                  'resource_type': 'doc.document',
                  'action': 'read',
                  'sensitivity': 'sensitive',
                  'risk_class': 'high',
                  'ai_forbidden': false,
                  'title': 'Read sensitive doc',
                  'status': 'active',
                }),
              ],
            ),
          ],
        ),
      );
      final subject = Subject(
        h.id(901).toString(),
        h.orgA.value.toString(),
        const [],
      );
      final pdp = Pdp(
        [],
        clock: () => 100,
        newRef: () => ids.next().toString(),
      );
      final repo = RoleRepository(
        db.authzStorage(h.orgA),
        pdp: pdp,
        clock: () => 100,
        ids: ids,
        loadSubject: (u) async => Subject(u, h.orgA.value.toString(), const []),
        loadOrgAttributes: () async => const {
          'sod_enforcement': 'strict',
          'ai_tier3_enabled': false,
        },
      );
      final role = Role(h.id(902).toString(), {
        'doc.document.read': [],
      }, orgId: subject.orgId);
      await repo.saveRole(role, title: 'Reader', actor: subject.id);
      await repo.assign(
        subject.id,
        role.id,
        actor: subject.id,
        reason: 'Audit test',
      );
      await repo.savePolicy(
        Policy(
          'audit-sensitive',
          'ability',
          'doc.document.read',
          const Lit(true),
          orgId: subject.orgId,
          obligation: 'auditRead',
        ),
      );
      await repo.prepare(subject);

      final host = db.forOrganization(h.orgA);
      await host.documents.createDraft(
        id: h.id(905),
        number: 'SENS-01',
        date: const BusinessDate(2026, 4, 1),
        currency: 'RUB',
        totalMinor: 10000,
        totalTaxMinor: 0,
        createdAtEpoch: 100,
      );

      final authorized = host.authorized(
        RepositoryReadAuthorization(
          authz: pdp,
          subject: subject,
          context: AuthzContext(),
          auditRead: (_) async {},
          clock: clock,
          ids: ids,
        ),
      );
      // Normal read persists authz_read_audit inside the same transaction.
      final ok = await authorized.documents.get(h.id(905));
      expect(ok.valueOrNull?.number, 'SENS-01');
      final auditBefore = await fixture.raw(
        'SELECT COUNT(*) AS n FROM authz_read_audit',
        h.orgA,
      );
      expect(auditBefore.single['n'], 1);

      // Inject a write failure directly on authz_read_audit table: read MUST
      // roll back and return 0 rows (Err)!
      final rawDb = sqlite.sqlite3.open(
        (fixture.connection as SqliteFileConnection).path,
      );
      try {
        rawDb.execute(
          'CREATE TRIGGER fail_audit_insert BEFORE INSERT ON authz_read_audit '
          "BEGIN SELECT RAISE(ABORT, 'injected_audit_failure'); END",
        );
      } finally {
        rawDb.close();
      }
      final failedGet = await authorized.documents.get(h.id(905));
      expect(failedGet.isErr, isTrue);
      expect(failedGet.valueOrNull, isNull);
      final failedList = await authorized.documents.list(
        Pagination(limit: 10),
      );
      expect(failedList.isErr, isTrue);
      expect(failedList.valueOrNull, isNull);
    },
  );

  test(
    '4. MandatorySecurityRewriter excludes both sensitive legs before GROUP BY '
    '& QueryCostGuard rejects unindexed filters with ERR_QUERY_MISSING_INDEX',
    () async {
      final fixture = await h.Fixture.sqlite();
      addTearDown(fixture.close);
      final ids = TestIds();
      final clock = TestClock();
      final journalSchema = _SensitiveJournalSchema();
      final db = await fixture.open(
        schema: h.modules(extra: [journalSchema, RptSchemaModule()]),
      );

      final modelId = h.id(950).toString();
      await db.metrics.register({
        'models': [
          {
            'id': modelId,
            'key': 'fin_legs',
            'owner': 'core',
            'version': 1,
            'relation': 'fin_journal_test_leg',
            'resourceType': 'fin.leg',
            'readAbility': 'fin.leg.read',
            'timeColumn': 'occurred_at',
            'knowledgeColumn': 'posted_at',
            'defaultGrouping': ['side'],
            'attributes': {
              'resource.is_sensitive_entry': 'is_sensitive_entry',
              'resource.account_code': 'account_code',
            },
          },
        ],
        'dimensions': [
          {
            'id': h.id(951).toString(),
            'key': 'side',
            'owner': 'core',
            'version': 1,
            'modelId': modelId,
            'column': 'side',
            'kind': 'categorical',
            'dataType': 'text',
          },
          {
            'id': h.id(952).toString(),
            'key': 'account',
            'owner': 'core',
            'version': 1,
            'modelId': modelId,
            'column': 'account_code',
            'kind': 'categorical',
            'dataType': 'text',
          },
          {
            'id': h.id(953).toString(),
            'key': 'note',
            'owner': 'core',
            'version': 1,
            'modelId': modelId,
            'column': 'unindexed_note',
            'kind': 'categorical',
            'dataType': 'text',
          },
        ],
        'metrics': [
          {
            'id': h.id(954).toString(),
            'key': 'turnover',
            'owner': 'core',
            'version': 1,
            'modelId': modelId,
            'type': 'simple',
            'expression': {'op': 'sum', 'column': 'amount_minor'},
            'grain': 'leg',
            'currencyRole': 'functional',
            'statutorySafe': false,
            'scopeSemantics': 'row_scoped',
            'rowScopedAllowed': true,
            'formatRole': 'money',
          },
        ],
      });

      final pdp = Pdp(
        [const Ability('fin.leg.read', 'fin.leg')],
        clock: () => 100,
        newRef: () => ids.next().toString(),
      );
      final org = h.orgA.value.toString();
      pdp
        ..putRole(Role('accountant', {'fin.leg.read': []}))
        ..putSubject(Subject('u_restricted', org, const ['accountant']))
        ..putSubject(Subject('u_privileged', org, const ['accountant']));

      final query = db.guardedReporting(authz: pdp, clock: clock, ids: ids);
      final req = SemanticRequest.fromJson({
        'metrics': ['turnover'],
        'groupBy': ['side'],
        'timeRange': [0, 100],
      });

      // Restricted actor (`read_sensitive: false`) excludes BOTH debit and
      // credit legs of the sensitive payroll entry BEFORE GROUP BY and sets
      // maskedSensitiveRows == true.
      final restrictedActor = ActorContext(
        Subject('u_restricted', org, const ['accountant']),
        AuthzContext(attrs: const {'read_sensitive': false}),
      );
      final restrictedOutcome = await query.run(req, restrictedActor);
      expect(restrictedOutcome, isA<SemanticResult>());
      final restrictedJson = restrictedOutcome.toJson();
      expect(
        (restrictedJson['appliedGovernance']! as Map)['maskedSensitiveRows'],
        isTrue,
      );
      expect(
        (restrictedJson['reportingObligations']! as Map)['maskedSensitiveRows'],
        isTrue,
      );
      expect(restrictedJson['rows'], [
        {'side': 'credit', 'turnover': 1000},
        {'side': 'debit', 'turnover': 1000},
      ]);

      // Privileged actor (`read_sensitive: true`) sees both entries (10000).
      final privilegedActor = ActorContext(
        Subject('u_privileged', org, const ['accountant']),
        AuthzContext(attrs: const {'read_sensitive': true}),
      );
      final privilegedJson = (await query.run(req, privilegedActor)).toJson();
      expect(privilegedJson['rows'], [
        {'side': 'credit', 'turnover': 10000},
        {'side': 'debit', 'turnover': 10000},
      ]);

      // Indexed filter (`account` -> `account_code` covered by leading org_id)
      // passes QueryCostGuard.
      final indexedOutcome = await query.run(
        SemanticRequest.fromJson({
          'metrics': ['turnover'],
          'groupBy': ['side'],
          'filters': [
            {'dimension': 'account', 'op': 'eq', 'value': '51'},
          ],
          'timeRange': [0, 100],
        }),
        privilegedActor,
      );
      expect(indexedOutcome, isA<SemanticResult>());

      // Unindexed filter (`note` -> `unindexed_note`) is rejected with
      // ERR_QUERY_MISSING_INDEX!
      final unindexedOutcome = await query.run(
        SemanticRequest.fromJson({
          'metrics': ['turnover'],
          'groupBy': ['side'],
          'filters': [
            {'dimension': 'note', 'op': 'eq', 'value': 'normal'},
          ],
          'timeRange': [0, 100],
        }),
        privilegedActor,
      );
      expect(
        unindexedOutcome,
        isA<SemanticReject>().having(
          (r) => r.reason,
          'reason',
          'ERR_QUERY_MISSING_INDEX',
        ),
      );
    },
  );

  test(
    '5. ModeMigration columns, CmdReceipt T14 upsert & verify_parity CLI',
    () async {
      // ModeMigrationSchemaModule carries placement_epoch & pii_vault_bundle.
      const modeModule = ModeMigrationSchemaModule();
      final runCols = {
        for (final c in modeModule.tables.single.columns) c.name: c,
      };
      expect(runCols['placement_epoch']?.type, StorageType.int64);
      expect(runCols['placement_epoch']?.nullable, isTrue);
      expect(runCols['pii_vault_bundle']?.type, StorageType.text);
      expect(runCols['pii_vault_bundle']?.nullable, isTrue);

      // CmdReceiptUpsertSql selects PG 19 DO SELECT FOR UPDATE RETURNING.
      expect(
        CmdReceiptUpsertSql.forServerMajorVersion(19),
        contains(
          'ON CONFLICT ("org_id", "command_key", "idempotency_key") '
          'DO SELECT FOR UPDATE RETURNING *',
        ),
      );
      expect(
        CmdReceiptUpsertSql.forServerMajorVersion(16),
        contains(
          'ON CONFLICT ("org_id", "command_key", "idempotency_key") '
          'DO UPDATE SET',
        ),
      );

      // Live PG execution of CmdReceiptUpsertSql T14 upsert.
      final pgFixture = await h.Fixture.postgres();
      try {
        final db = await pgFixture.open(
          schema: h.modules(extra: [CommandSchemaModule()]),
        );
        await db.close();
        final conn = pgFixture.connection as PostgresConnection;
        final session = await pg.Connection.open(
          pg.Endpoint(
            host: conn.host,
            port: conn.port,
            database: conn.database,
            username: conn.username,
            password: conn.password,
          ),
          settings: const pg.ConnectionSettings(sslMode: pg.SslMode.disable),
        );
        try {
          final org = h.orgA.value.toString();
          final sql = pg.Sql(CmdReceiptUpsertSql.forServerMajorVersion(16));
          final first = await session.execute(
            sql,
            parameters: [
              h.id(980).toString(),
              org,
              100,
              'fin.post',
              'idem-1',
              'fp-1',
              1,
              'completed',
              jsonEncode({'ok': true}),
            ],
          );
          final replay = await session.execute(
            sql,
            parameters: [
              h.id(981).toString(),
              org,
              101,
              'fin.post',
              'idem-1',
              'fp-1',
              1,
              'pending',
              null,
            ],
          );
          expect(replay.single.first, first.single.first);
        } finally {
          await session.close();
        }
      } finally {
        await pgFixture.close();
      }

      // verify_parity.dart CLI: passes with --check-idempotent, fails with
      // non-zero exit code when one expected constraint is intentionally
      // mutated.
      final root = _repoRoot();
      final okRun = await Process.run(
        Platform.resolvedExecutable,
        [
          'run',
          'tools/schema_export/bin/verify_parity.dart',
          '--check-idempotent',
        ],
        workingDirectory: root.path,
      );
      expect(okRun.exitCode, 0, reason: '${okRun.stdout}\n${okRun.stderr}');

      final badRun = await Process.run(
        Platform.resolvedExecutable,
        [
          'run',
          'tools/schema_export/bin/verify_parity.dart',
          '--check-idempotent',
          '--mutate-expected-constraint',
        ],
        workingDirectory: root.path,
      );
      expect(badRun.exitCode, isNot(0));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
