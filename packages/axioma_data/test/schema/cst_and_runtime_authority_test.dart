// Data-owned end-to-end tests for CstSchemaModule, StudioIndexManager,
// RuntimeAuthority, lockOrderedKeys, AuditReadObligation, and SemanticQuery.
// ignore_for_file: axioma_lints/axioma_no_raw_sql
import 'dart:io';

import 'package:axioma_authz/axioma_authz.dart';
import 'package:axioma_core/axioma_core.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:postgres/postgres.dart' as pg;
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:test/test.dart';

import '../../../axioma_core/test/unit/fixtures.dart' as core;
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
  _SensitiveJournalSchema({this.indexNoteColumn = false});
  final bool indexNoteColumn;

  @override
  String get key => 'test_journal';
  @override
  List<String> get dependencies => const ['core'];
  @override
  Set<String> get prefixes => const {'fin_'};
  @override
  List<SchemaTable> get tables => [
    SchemaTable(
      name: 'fin_journal_test_party',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('is_sensitive', StorageType.boolean),
      ],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
      ],
    ),
    SchemaTable(
      name: 'fin_journal_test_entry',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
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
    ),
    SchemaTable(
      name: 'fin_journal_test_leg',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('entry_id', StorageType.text),
        SchemaColumn('party_id', StorageType.text),
        SchemaColumn('side', StorageType.text),
        SchemaColumn('account_code', StorageType.text),
        SchemaColumn('unindexed_note', StorageType.text),
        SchemaColumn('amount_minor', StorageType.int64),
        SchemaColumn('occurred_at', StorageType.int64),
        SchemaColumn('posted_at', StorageType.int64),
      ],
      references: [
        SchemaReference(
          table: 'core_organization',
          columns: ['org_id'],
          targetColumns: ['id'],
        ),
        SchemaReference(
          table: 'fin_journal_test_entry',
          columns: ['org_id', 'entry_id'],
          targetColumns: ['org_id', 'id'],
        ),
        SchemaReference(
          table: 'fin_journal_test_party',
          columns: ['org_id', 'party_id'],
          targetColumns: ['org_id', 'id'],
        ),
      ],
      indexes: [
        SchemaIndex('fin_journal_test_leg_acct_idx', [
          'org_id',
          'account_code',
          'occurred_at',
        ]),
        if (indexNoteColumn)
          SchemaIndex('fin_journal_test_leg_note_idx', [
            'org_id',
            'unindexed_note',
          ]),
      ],
    ),
  ];

  @override
  List<SchemaSeed> get seeds {
    final org = h.orgA.value.toString();
    return [
      SchemaSeed('fin_journal_test_party', {
        'id': 'p_regular',
        'org_id': org,
        'is_sensitive': false,
      }),
      // Header table holds is_sensitive_entry; lines do NOT duplicate it!
      SchemaSeed('fin_journal_test_entry', {
        'id': 'e_regular',
        'org_id': org,
        'occurred_at': 10,
        'posted_at': 10,
        'is_sensitive_entry': false,
      }),
      SchemaSeed('fin_journal_test_entry', {
        'id': 'e_payroll',
        'org_id': org,
        'occurred_at': 20,
        'posted_at': 20,
        'is_sensitive_entry': true,
      }),
      // Normal entry: Dr 51 = 1000, Cr 62 = 1000.
      SchemaSeed('fin_journal_test_leg', {
        'id': h.id(601).toString(),
        'org_id': org,
        'entry_id': 'e_regular',
        'party_id': 'p_regular',
        'side': 'debit',
        'account_code': '51',
        'unindexed_note': 'normal',
        'amount_minor': 1000,
        'occurred_at': 10,
        'posted_at': 10,
      }),
      SchemaSeed('fin_journal_test_leg', {
        'id': h.id(602).toString(),
        'org_id': org,
        'entry_id': 'e_regular',
        'party_id': 'p_regular',
        'side': 'credit',
        'account_code': '62',
        'unindexed_note': 'normal',
        'amount_minor': 1000,
        'occurred_at': 10,
        'posted_at': 10,
      }),
      // Sensitive payroll entry (flag ONLY on header e_payroll):
      // Dr 26 = 9000, Cr 70 = 9000. Both legs must be excluded before GROUP BY!
      SchemaSeed('fin_journal_test_leg', {
        'id': h.id(603).toString(),
        'org_id': org,
        'entry_id': 'e_payroll',
        'party_id': 'p_regular',
        'side': 'debit',
        'account_code': '26',
        'unindexed_note': 'exec_bonus',
        'amount_minor': 9000,
        'occurred_at': 20,
        'posted_at': 20,
      }),
      SchemaSeed('fin_journal_test_leg', {
        'id': h.id(604).toString(),
        'org_id': org,
        'entry_id': 'e_payroll',
        'party_id': 'p_regular',
        'side': 'credit',
        'account_code': '70',
        'unindexed_note': 'exec_bonus',
        'amount_minor': 9000,
        'occurred_at': 20,
        'posted_at': 20,
      }),
    ];
  }
}

final class _BitemporalUpgradeModule extends SchemaModule {
  @override
  String get key => 'test_bitemporal';
  @override
  Set<String> get prefixes => const {'bt_'};
  @override
  List<SchemaTable> get tables => [
    SchemaTable(
      name: 'bt_rate',
      columns: [
        ...temporalColumns,
        const SchemaColumn('code', StorageType.text),
        const SchemaColumn('rate_bps', StorageType.int64),
      ],
      temporalKey: const ['code'],
    ),
  ];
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
      expect(pgStmts.last, contains('CREATE INDEX CONCURRENTLY "cst_idx_'));
      expect(pgStmts.last, contains('"cst_idx_invoice_total"'));

      final sqliteConn = sqlite.sqlite3.open(
        (fixture.connection as SqliteFileConnection).path,
      );
      try {
        manager
          ..executeOnSqlite(sqliteConn, spec)
          // Exact same spec retry is idempotent.
          ..executeOnSqlite(sqliteConn, spec);
        final idx = sqliteConn.select(
          'SELECT sql FROM sqlite_master '
          "WHERE type = 'index' AND name = 'cst_idx_invoice_total'",
        );
        expect(idx, hasLength(1));
        expect(idx.single['sql'], contains('json_extract'));

        // Major 7 / R2 M5: colliding indexName for another entity/field/unique
        // OR case-differing JSON key / entityDefId MUST throw StateError.
        expect(
          () => manager.executeOnSqlite(
            sqliteConn,
            StudioIndexSpec(
              indexName: 'cst_idx_invoice_total',
              entityDefId: h.id(701).toString(),
              fieldPath: 'totals.other_field',
              unique: true,
            ),
          ),
          throwsStateError,
        );
        expect(
          () => manager.executeOnSqlite(
            sqliteConn,
            StudioIndexSpec(
              indexName: 'cst_idx_invoice_total',
              entityDefId: spec.entityDefId,
              fieldPath: 'totals.Amount_minor',
              valueType: StorageType.int64,
            ),
          ),
          throwsStateError,
        );
        expect(
          () => manager.executeOnSqlite(
            sqliteConn,
            StudioIndexSpec(
              indexName: 'cst_idx_invoice_total',
              entityDefId: spec.entityDefId.toLowerCase(),
              fieldPath: spec.fieldPath,
              valueType: StorageType.int64,
            ),
          ),
          throwsStateError,
        );
      } finally {
        sqliteConn.close();
      }

      // Verify identical collision rejection (including case sensitivity) on
      // PostgreSQL direct session.
      final pgFixture = await h.Fixture.postgres();
      try {
        final pgDb = await pgFixture.open(schema: h.modules(extra: [cst]));
        await pgDb.close();
        final conn = pgFixture.connection as PostgresConnection;
        final direct = await pg.Connection.open(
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
          await manager.executeOnPostgres(direct, spec);
          await manager.executeOnPostgres(direct, spec);
          await expectLater(
            manager.executeOnPostgres(
              direct,
              StudioIndexSpec(
                indexName: 'cst_idx_invoice_total',
                entityDefId: h.id(701).toString(),
                fieldPath: 'totals.other_field',
                unique: true,
              ),
            ),
            throwsStateError,
          );
          await expectLater(
            manager.executeOnPostgres(
              direct,
              StudioIndexSpec(
                indexName: 'cst_idx_invoice_total',
                entityDefId: spec.entityDefId,
                fieldPath: 'totals.Amount_minor',
                valueType: StorageType.int64,
              ),
            ),
            throwsStateError,
          );
          await expectLater(
            manager.executeOnPostgres(
              direct,
              StudioIndexSpec(
                indexName: 'cst_idx_invoice_total',
                entityDefId: spec.entityDefId.toLowerCase(),
                fieldPath: spec.fieldPath,
                valueType: StorageType.int64,
              ),
            ),
            throwsStateError,
          );
        } finally {
          await direct.close();
        }
      } finally {
        await pgFixture.close();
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
          final accessB = db.forOrganization(h.orgB);
          final queue = access.jobs(DurableQueueKind.fiscal, ids: ids);

          final authA = await access.claimAuthority(
            'ledger_worker',
            h.id(800).toString(),
            ids: ids,
          );
          final authB = await accessB.claimAuthority(
            'ledger_worker',
            h.id(809).toString(),
            ids: ids,
          );

          // Major 9: calling lockOrderedKeys outside a transaction fails
          // closed so advisory locks are never released before protected work.
          await expectLater(
            authA.lockOrderedKeys(['k1']),
            throwsStateError,
          );

          // Concurrent reverse-order lock acquisition across TWO DISTINCT
          // organizations (no shared sync:<orgId> lock) -> 0 deadlocks, AND
          // locks remain held inside runWithOrderedKeys' protected callback.
          await Future.wait([
            for (var i = 0; i < 6; i++) ...[
              authA.runWithOrderedKeys(['k2', 'k1', 'k2'], () async {
                if (isPg) {
                  final conn = fixture.connection as PostgresConnection;
                  final probe = await pg.Connection.open(
                    pg.Endpoint(
                      host: conn.host,
                      port: conn.port,
                      database: conn.database,
                      username: conn.username,
                      password: conn.password,
                    ),
                    settings: const pg.ConnectionSettings(
                      sslMode: pg.SslMode.disable,
                    ),
                  );
                  try {
                    final gotK1 = await probe.execute(
                      "SELECT pg_try_advisory_lock(hashtextextended('k1', 0))",
                    );
                    final gotK2 = await probe.execute(
                      "SELECT pg_try_advisory_lock(hashtextextended('k2', 0))",
                    );
                    expect(gotK1.single.first, isFalse);
                    expect(gotK2.single.first, isFalse);
                  } finally {
                    await probe.close();
                  }
                }
              }),
              authB.runWithOrderedKeys(['k1', 'k2'], () async {}),
            ],
          ]);

          // Blocker 5 / R2 B3: Even BEFORE any lineage row exists (restored
          // snapshot without lineage or upgraded DB with empty table),
          // runExclusive() MUST fail closed with 0 external side effects!
          var sideEffects = 0;
          await expectLater(
            authA.runExclusive('fiscal:dev1', () async {
              sideEffects++;
            }),
            throwsStateError,
          );
          expect(sideEffects, 0);

          // Blocker 5: Restored DB with stale db_writer_epoch < anchor epoch
          // MUST block the very first runExclusive() call BEFORE any external
          // effect runs (without requiring a manual verifyWithAnchor() call).
          await authA.recordLineage(
            id: h.id(801).toString(),
            lineageId: h.id(802).toString(),
            dbWriterEpoch: 3,
            lastExternalEffectSeq: 10,
            highWaterHlc: '2026-12-05T00:00:00Z#0',
            now: clock.nowUtc(),
          );
          // Without an anchor attached, unverified lineage fails closed!
          await expectLater(
            authA.runExclusive('fiscal:dev1', () async {
              sideEffects++;
            }),
            throwsStateError,
          );
          expect(sideEffects, 0);

          // With external anchor bound at claim/attach time, matching epoch
          // allows runExclusive(), and stale epoch after restore fences the DB
          // automatically before the first effect!
          final anchorPort = _FakeAnchorPort(
            ExternalAuthorityAnchor(
              orgId: h.orgA.value.toString(),
              expectedWriterEpoch: 3,
              highWaterEffectSeq: 10,
            ),
          );
          authA.attachAnchor(anchorPort, clock: clock);
          await authA.runExclusive('fiscal:dev1', () async {
            sideEffects++;
          });
          expect(sideEffects, 1);
          expect(authA.isFencedReadOnly, isFalse);

          // External anchor advances epoch (PITR rollback detected on next
          // runExclusive without any manual verifyWithAnchor call!).
          anchorPort.anchor = ExternalAuthorityAnchor(
            orgId: h.orgA.value.toString(),
            expectedWriterEpoch: 4,
            highWaterEffectSeq: 10,
          );
          await expectLater(
            authA.runExclusive('fiscal:dev1', () async {
              sideEffects++;
            }),
            throwsStateError,
          );
          expect(sideEffects, 1);
          expect(authA.isFencedReadOnly, isTrue);
          final lineage = await authA.readLineage();
          expect(lineage!['fenced_read_only'], isTrue);
          await expectLater(authA.verify(), throwsStateError);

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

      // Blocker 3: composition WITHOUT AuthzSchemaModule (no authz_read_audit
      // table) MUST fail closed instead of skipping the audit INSERT.
      final noAuthzFixture = await h.Fixture.sqlite();
      addTearDown(noAuthzFixture.close);
      final noAuthzDb = await noAuthzFixture.open(schema: h.modules());
      final noAuthzHost = noAuthzDb.forOrganization(h.orgA);
      await noAuthzHost.documents.createDraft(
        id: h.id(906),
        number: 'SENS-NO-AUDIT',
        date: const BusinessDate(2026, 4, 1),
        currency: 'RUB',
        totalMinor: 5000,
        totalTaxMinor: 0,
        createdAtEpoch: 100,
      );
      final noAuthzAuthorized = noAuthzHost.authorized(
        RepositoryReadAuthorization(
          authz: pdp,
          subject: subject,
          context: AuthzContext(),
          auditRead: (_) async {},
          clock: clock,
          ids: ids,
        ),
      );
      final missingTableGet = await noAuthzAuthorized.documents.get(h.id(906));
      expect(missingTableGet.isErr, isTrue);
      expect(missingTableGet.valueOrNull, isNull);
      final missingTableAudited = await noAuthzAuthorized.readAudited(
        action: 'doc.document.read',
        resource: ResourceRef(
          'doc.document',
          h.id(906).toString(),
          h.orgA.value.toString(),
        ),
        query: () async => 'secret',
      );
      expect(missingTableAudited.isErr, isTrue);
      expect(missingTableAudited.valueOrNull, isNull);
    },
  );

  test(
    '4. MandatorySecurityRewriter auto-joins header & defaults read_sensitive '
    'to false; QueryCostGuard enforces on db.reporting() with pinned dims',
    () async {
      final fixture = await h.Fixture.sqlite();
      addTearDown(fixture.close);
      final ids = TestIds();
      final clock = TestClock();
      final journalSchema = _SensitiveJournalSchema();
      final db = await fixture.open(
        schema: h.modules(extra: [journalSchema, RptSchemaModule()]),
      );

      final entryModelId = h.id(949).toString();
      final legModelId = h.id(950).toString();
      final dimV1Id = h.id(952).toString();
      final dimV2Id = h.id(955).toString();
      await db.metrics.register({
        'models': [
          {
            'id': entryModelId,
            'key': 'fin_entries',
            'owner': 'core',
            'version': 1,
            'relation': 'fin_journal_test_entry',
            'resourceType': 'fin.entry',
            'readAbility': 'fin.entry.read',
            'timeColumn': 'occurred_at',
            'knowledgeColumn': 'posted_at',
            'attributes': {
              'resource.is_sensitive_entry': 'is_sensitive_entry',
            },
          },
          {
            'id': legModelId,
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
              'resource.account_code': 'account_code',
            },
            'joins': [
              {
                'targetModel': entryModelId,
                'localColumn': 'entry_id',
                'targetColumn': 'id',
              },
            ],
          },
        ],
        'dimensions': [
          {
            'id': h.id(951).toString(),
            'key': 'side',
            'owner': 'core',
            'version': 1,
            'modelId': legModelId,
            'column': 'side',
            'kind': 'categorical',
            'dataType': 'text',
          },
          {
            'id': dimV1Id,
            'key': 'account',
            'owner': 'core',
            'version': 1,
            'modelId': legModelId,
            'column': 'account_code',
            'kind': 'categorical',
            'dataType': 'text',
          },
          {
            'id': h.id(953).toString(),
            'key': 'note',
            'owner': 'core',
            'version': 1,
            'modelId': legModelId,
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
            'modelId': legModelId,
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
      // Register v2 of `account` pointing at an unindexed column to test
      // `request.dimensionVersions` pinning under QueryCostGuard (Major 2).
      await db.metrics.register({
        'models': <Object?>[],
        'dimensions': [
          {
            'id': dimV2Id,
            'key': 'account',
            'owner': 'core',
            'version': 2,
            'modelId': legModelId,
            'column': 'unindexed_note',
            'kind': 'categorical',
            'dataType': 'text',
          },
        ],
        'metrics': <Object?>[],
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
        ..putSubject(Subject('u_default', org, const ['accountant']))
        ..putSubject(Subject('u_privileged', org, const ['accountant']));

      // Use standard `db.reporting(...)` directly (NOT only guardedReporting!)
      final query = db.reporting(authz: pdp, clock: clock, ids: ids);
      final guarded = db.guardedReporting(authz: pdp, clock: clock, ids: ids);
      final req = SemanticRequest.fromJson({
        'metrics': ['turnover'],
        'groupBy': ['side'],
        'timeRange': [0, 100],
      });

      // Blocker 4: Actor with read_sensitive=false AND actor with ABSENT
      // read_sensitive attribute BOTH default-deny sensitive rows by
      // auto-joining fin_journal_test_entry BEFORE GROUP BY.
      for (final actor in [
        ActorContext(
          Subject('u_restricted', org, const ['accountant']),
          AuthzContext(attrs: const {'read_sensitive': false}),
        ),
        ActorContext(
          Subject('u_default', org, const ['accountant']),
          AuthzContext(),
        ),
      ]) {
        final outcome = await query.run(req, actor);
        expect(outcome, isA<SemanticResult>());
        final json = outcome.toJson();
        expect(
          (json['appliedGovernance']! as Map)['maskedSensitiveRows'],
          isTrue,
        );
        expect(
          (json['reportingObligations']! as Map)['maskedSensitiveRows'],
          isTrue,
        );
        expect(json['rows'], [
          {'side': 'credit', 'turnover': 1000},
          {'side': 'debit', 'turnover': 1000},
        ]);
      }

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

      // Major 2: Pinning `account` to v1 (indexed `account_code`) PASSES on
      // BOTH `db.reporting()` and `db.guardedReporting()`, even though latest
      // v2 points to unindexed `unindexed_note`!
      final pinnedIndexedReq = SemanticRequest.fromJson({
        'metrics': ['turnover'],
        'groupBy': ['side'],
        'filters': [
          {'dimension': 'account', 'op': 'eq', 'value': '51'},
        ],
        'dimensionVersions': {'account': dimV1Id},
        'timeRange': [0, 100],
      });
      expect(
        await query.run(pinnedIndexedReq, privilegedActor),
        isA<SemanticResult>(),
      );
      expect(
        await guarded.run(pinnedIndexedReq, privilegedActor),
        isA<SemanticResult>(),
      );

      // R2 M2: Composing a SECOND database with the same table name
      // `fin_journal_test_leg` WITH an index on `unindexed_note` MUST NOT
      // leak index metadata into `db`'s `db.reporting()` QueryCostGuard!
      final indexedFixture = await h.Fixture.sqlite();
      addTearDown(indexedFixture.close);
      final indexedDb = await indexedFixture.open(
        schema: h.modules(
          extra: [
            _SensitiveJournalSchema(indexNoteColumn: true),
            RptSchemaModule(),
          ],
        ),
      );
      await indexedDb.metrics.register({
        'models': [
          {
            'id': entryModelId,
            'key': 'fin_entries',
            'owner': 'core',
            'version': 1,
            'relation': 'fin_journal_test_entry',
            'resourceType': 'fin.entry',
            'readAbility': 'fin.entry.read',
            'timeColumn': 'occurred_at',
            'knowledgeColumn': 'posted_at',
            'attributes': {
              'resource.is_sensitive_entry': 'is_sensitive_entry',
            },
          },
          {
            'id': legModelId,
            'key': 'fin_legs',
            'owner': 'core',
            'version': 1,
            'relation': 'fin_journal_test_leg',
            'resourceType': 'fin.leg',
            'readAbility': 'fin.leg.read',
            'timeColumn': 'occurred_at',
            'knowledgeColumn': 'posted_at',
            'defaultGrouping': ['side'],
            'attributes': {'resource.account_code': 'account_code'},
            'joins': [
              {
                'targetModel': entryModelId,
                'localColumn': 'entry_id',
                'targetColumn': 'id',
              },
            ],
          },
        ],
        'dimensions': [
          {
            'id': h.id(951).toString(),
            'key': 'side',
            'owner': 'core',
            'version': 1,
            'modelId': legModelId,
            'column': 'side',
            'kind': 'categorical',
            'dataType': 'text',
          },
          {
            'id': h.id(953).toString(),
            'key': 'note',
            'owner': 'core',
            'version': 1,
            'modelId': legModelId,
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
            'modelId': legModelId,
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

      // Latest v2 (`unindexed_note`) and `note` are STILL REJECTED on `db`
      // even after `indexedDb` validated an index on the same table name!
      final unindexedReq = SemanticRequest.fromJson({
        'metrics': ['turnover'],
        'groupBy': ['side'],
        'filters': [
          {'dimension': 'note', 'op': 'eq', 'value': 'normal'},
        ],
        'timeRange': [0, 100],
      });
      for (final endpoint in [query, guarded]) {
        expect(
          (await endpoint.validate(unindexedReq, privilegedActor)).reason,
          'ERR_QUERY_MISSING_INDEX',
        );
        expect(
          await endpoint.run(unindexedReq, privilegedActor),
          isA<SemanticReject>().having(
            (r) => r.reason,
            'reason',
            'ERR_QUERY_MISSING_INDEX',
          ),
        );
      }
      // Meanwhile `indexedDb` (which actually owns the index) succeeds.
      final indexedQuery = indexedDb.reporting(
        authz: pdp,
        clock: clock,
        ids: ids,
      );
      expect(
        await indexedQuery.run(unindexedReq, privilegedActor),
        isA<SemanticResult>(),
      );

      // R2 B2: Journal leg model joined ONLY to an unrelated sensitive entity
      // (`fin_journal_test_party` with `resource.is_sensitive`) and MISSING the
      // join to `fin_journal_test_entry` MUST fail closed with
      // `deny.unmapped_sensitivity_guard` instead of leaking sensitive legs!
      final rogueFixture = await h.Fixture.sqlite();
      addTearDown(rogueFixture.close);
      final rogueDb = await rogueFixture.open(
        schema: h.modules(
          extra: [_SensitiveJournalSchema(), RptSchemaModule()],
        ),
      );
      final partyModelId = h.id(960).toString();
      final rogueLegModelId = h.id(961).toString();
      await rogueDb.metrics.register({
        'models': [
          {
            'id': partyModelId,
            'key': 'fin_parties',
            'owner': 'core',
            'version': 1,
            'relation': 'fin_journal_test_party',
            'resourceType': 'fin.party',
            'readAbility': 'fin.party.read',
            'attributes': {'resource.is_sensitive': 'is_sensitive'},
          },
          {
            'id': rogueLegModelId,
            'key': 'fin_legs',
            'owner': 'core',
            'version': 1,
            'relation': 'fin_journal_test_leg',
            'resourceType': 'fin.leg',
            'readAbility': 'fin.leg.read',
            'timeColumn': 'occurred_at',
            'knowledgeColumn': 'posted_at',
            'defaultGrouping': ['side'],
            'attributes': {'resource.account_code': 'account_code'},
            'joins': [
              {
                'targetModel': partyModelId,
                'localColumn': 'party_id',
                'targetColumn': 'id',
              },
            ],
          },
        ],
        'dimensions': [
          {
            'id': h.id(962).toString(),
            'key': 'side',
            'owner': 'core',
            'version': 1,
            'modelId': rogueLegModelId,
            'column': 'side',
            'kind': 'categorical',
            'dataType': 'text',
          },
        ],
        'metrics': [
          {
            'id': h.id(963).toString(),
            'key': 'turnover',
            'owner': 'core',
            'version': 1,
            'modelId': rogueLegModelId,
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
      final rogueQuery = rogueDb.reporting(authz: pdp, clock: clock, ids: ids);
      final restrictedActor = ActorContext(
        Subject('u_restricted', org, const ['accountant']),
        AuthzContext(attrs: const {'read_sensitive': false}),
      );
      expect(
        (await rogueQuery.validate(req, restrictedActor)).reason,
        'deny.unmapped_sensitivity_guard',
      );
      expect(
        await rogueQuery.run(req, restrictedActor),
        isA<SemanticReject>().having(
          (r) => r.reason,
          'reason',
          'deny.unmapped_sensitivity_guard',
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

      // Major 3: Live PG CommandStore.execute uses T14 ON CONFLICT ...
      // RETURNING * upsert automatically through the SDK command path.
      final pgFixture = await h.Fixture.postgres();
      try {
        final db = await pgFixture.open(
          schema: h.modules(extra: [CommandSchemaModule()]),
        );
        final ids = TestIds();
        final clock = TestClock();
        final store = db.commandStore(clock: clock, ids: ids);
        final spec = CommandSpec<Object?, String>(
          key: 'fin.post',
          handler: (_, _) async => const Result.ok('done-1'),
          requiredAbility: 'fin.post',
          payloadJsonSchema: const {},
        );
        final envelope = CommandEnvelope<Object?>(
          commandId: h.id(982),
          commandKey: spec.key,
          orgId: h.orgA,
          idempotencyKey: 'cmd-idem-t14',
          initiator: const Initiator(actorKind: ActorKind.system),
          correlationId: CorrelationId.fromUlid(h.id(982)),
          payload: const {'x': 1},
        );
        final ctx = CommandContext(
          spec: spec,
          envelope: envelope,
          context: core.testContext(authz: core.FakeAuthz()),
        );
        var executions = 0;
        final upsertsBeforeFirst = PgTransactionPrologue.cmdReceiptUpsertCount;
        final firstRes = await store.execute<String>(ctx, 'fp-t14', () async {
          executions++;
          await store.record(
            AuditRecord(
              orgId: h.orgA,
              commandId: envelope.commandId,
              commandKey: spec.key,
              initiator: envelope.initiator,
              correlationId: envelope.correlationId!,
              at: clock.nowUtc(),
            ),
          );
          return const Result.ok('done-1');
        });
        expect(firstRes.valueOrNull, 'done-1');
        expect(executions, 1);
        expect(
          PgTransactionPrologue.cmdReceiptUpsertCount,
          upsertsBeforeFirst + 1,
        );
        expect(
          PgTransactionPrologue.lastCmdReceiptUpsertSql,
          allOf(
            contains(
              'ON CONFLICT ("org_id", "command_key", "idempotency_key")',
            ),
            contains('RETURNING *'),
          ),
        );
        // R2 M3: Replay MUST ALSO exercise T14 `ON CONFLICT ... RETURNING *`
        // and consume the returned receipt row without running the handler.
        final upsertsBeforeReplay = PgTransactionPrologue.cmdReceiptUpsertCount;
        final replayRes = await store.execute<String>(ctx, 'fp-t14', () async {
          executions++;
          return const Result.ok('should-not-run');
        });
        expect(replayRes.valueOrNull, 'done-1');
        expect(executions, 1);
        expect(
          PgTransactionPrologue.cmdReceiptUpsertCount,
          upsertsBeforeReplay + 1,
          reason: 'Replay must execute T14 ON CONFLICT ... RETURNING *',
        );

        // Non-atomic (external) command replay also executes T14 upsert.
        final extSpec = CommandSpec<Object?, String>(
          key: 'fin.external',
          handler: (_, _) async => const Result.ok('ext-done'),
          requiredAbility: 'fin.external',
          payloadJsonSchema: const {},
          completion: CommandCompletion.external,
        );
        final extEnvelope = CommandEnvelope<Object?>(
          commandId: h.id(983),
          commandKey: extSpec.key,
          orgId: h.orgA,
          idempotencyKey: 'cmd-idem-t14-ext',
          initiator: const Initiator(actorKind: ActorKind.system),
          correlationId: CorrelationId.fromUlid(h.id(983)),
          payload: const {'y': 2},
        );
        final extCtx = CommandContext(
          spec: extSpec,
          envelope: extEnvelope,
          context: core.testContext(authz: core.FakeAuthz()),
        );
        var extExecutions = 0;
        final extBeforeFirst = PgTransactionPrologue.cmdReceiptUpsertCount;
        final extFirst = await store.execute<String>(
          extCtx,
          'fp-ext',
          () async {
            extExecutions++;
            await store.record(
              AuditRecord(
                orgId: h.orgA,
                commandId: extEnvelope.commandId,
                commandKey: extSpec.key,
                initiator: extEnvelope.initiator,
                correlationId: extEnvelope.correlationId!,
                at: clock.nowUtc(),
              ),
            );
            return const Result.ok('ext-done');
          },
        );
        expect(extFirst.valueOrNull, 'ext-done');
        expect(extExecutions, 1);
        expect(PgTransactionPrologue.cmdReceiptUpsertCount, extBeforeFirst + 1);
        final extBeforeReplay = PgTransactionPrologue.cmdReceiptUpsertCount;
        final extReplay = await store.execute<String>(
          extCtx,
          'fp-ext',
          () async {
            extExecutions++;
            return const Result.ok('should-not-run');
          },
        );
        expect(extReplay.valueOrNull, 'ext-done');
        expect(extExecutions, 1);
        expect(
          PgTransactionPrologue.cmdReceiptUpsertCount,
          extBeforeReplay + 1,
        );
        await db.close();
      } finally {
        await pgFixture.close();
      }

      // verify_parity.dart CLI: passes with --check-idempotent, fails closed
      // when one expected constraint is mutated OR when PostgreSQL is
      // unreachable (Major 6).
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

      final unreachablePgRun = await Process.run(
        Platform.resolvedExecutable,
        [
          'run',
          'tools/schema_export/bin/verify_parity.dart',
          '--check-idempotent',
        ],
        workingDirectory: root.path,
        environment: {...Platform.environment, 'PGPORT': '1'},
      );
      expect(unreachablePgRun.exitCode, isNot(0));
      expect(unreachablePgRun.stdout.toString(), isNot(contains('PARITY OK')));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    '6. Pre-existing BASE_SHA SQLite (non-STRICT + bitemporal) & PG databases '
    'upgrade seamlessly with STRICT, sys_runtime_lineage, and additive columns',
    () async {
      final legacyModules = h.modules(
        extra: [
          _TestQueueModule(),
          RuntimeAuthoritySchemaModule(),
          const ModeMigrationSchemaModule(),
          AuthzSchemaModule(),
          _BitemporalUpgradeModule(),
        ],
      );
      for (final isPg in [false, true]) {
        final fixture = await (isPg
            ? h.Fixture.postgres()
            : h.Fixture.sqlite());
        try {
          // Create fresh DB, seed a pre-existing bitemporal row, then strip
          // P0.2 additions (and for SQLite, strip STRICT & bitemporal triggers
          // from EVERY table to simulate a genuine BASE_SHA database).
          final initial = await fixture.open(schema: legacyModules);
          await initial.close();

          if (!isPg) {
            final raw = sqlite.sqlite3.open(
              (fixture.connection as SqliteFileConnection).path,
            );
            try {
              raw
                ..execute('PRAGMA foreign_keys = OFF')
                ..execute(
                  'INSERT INTO bt_rate '
                  '(id, valid_from, valid_to, recorded_at, superseded_by_id, '
                  'superseded_at, code, rate_bps) VALUES '
                  "('01ARZ3NDEKTSV4RRFFQ69G5901', '2026-01-01', NULL, 100, "
                  "NULL, NULL, 'VAT', 2000)",
                )
                ..execute('DROP TABLE sys_runtime_lineage')
                ..execute('ALTER TABLE sync_authority DROP COLUMN writer_epoch')
                ..execute(
                  'ALTER TABLE sync_authority '
                  'DROP COLUMN high_water_effect_seq',
                )
                ..execute('ALTER TABLE fiscal_job DROP COLUMN attempt_count')
                ..execute(
                  'ALTER TABLE mode_migration_run DROP COLUMN placement_epoch',
                )
                ..execute(
                  'ALTER TABLE mode_migration_run DROP COLUMN pii_vault_bundle',
                )
                ..execute('ALTER TABLE authz_role DROP COLUMN default_persona')
                ..execute('DROP TRIGGER IF EXISTS trg_bt_rate_no_overlap')
                ..execute('DROP TRIGGER IF EXISTS trg_bt_rate_supersede_only');

              // Strip `STRICT` from every pre-existing table to faithfully
              // replicate a BASE_SHA SQLite database. Drop triggers first so
              // cross-table triggers (e.g. mode_fence) don't block RENAME, then
              // restore non-temporal triggers.
              final savedTrgs = raw
                  .select(
                    'SELECT name, sql FROM sqlite_master '
                    "WHERE type = 'trigger' AND sql IS NOT NULL",
                  )
                  .map((r) => (r['name']! as String, r['sql']! as String))
                  .toList();
              for (final (name, _) in savedTrgs) {
                raw.execute('DROP TRIGGER IF EXISTS "$name"');
              }
              final tableRows = raw.select(
                'SELECT name, sql FROM sqlite_master '
                "WHERE type = 'table' AND name NOT LIKE 'sqlite_%'",
              );
              for (final row in tableRows) {
                final tbl = row['name']! as String;
                final ddl = row['sql']! as String;
                final withoutStrict = ddl.replaceFirst(
                  RegExp(r'\s+STRICT\s*$', caseSensitive: false),
                  '',
                );
                if (withoutStrict == ddl) continue;
                final tmp = '__legacy_$tbl';
                final createTmp = withoutStrict.replaceFirst(
                  RegExp(
                    'CREATE\\s+TABLE\\s+"?${RegExp.escape(tbl)}"?',
                    caseSensitive: false,
                  ),
                  'CREATE TABLE "$tmp"',
                );
                raw
                  ..execute(createTmp)
                  ..execute('INSERT INTO "$tmp" SELECT * FROM "$tbl"')
                  ..execute('DROP TABLE "$tbl"')
                  ..execute('ALTER TABLE "$tmp" RENAME TO "$tbl"');
              }
              for (final (name, sql) in savedTrgs) {
                if (name == 'trg_bt_rate_no_overlap' ||
                    name == 'trg_bt_rate_supersede_only') {
                  continue;
                }
                raw.execute(sql);
              }

              // Confirm pre-upgrade DB truly lacks STRICT on bt_rate!
              final preDdl = raw
                  .select(
                    "SELECT sql FROM sqlite_master WHERE type = 'table' "
                    "AND name = 'bt_rate'",
                  )
                  .single['sql']! as String;
              expect(
                RegExp(r'\bSTRICT\s*$', caseSensitive: false).hasMatch(preDdl),
                isFalse,
              );
              raw
                ..execute(
                  'INSERT INTO bt_rate '
                  '(id, valid_from, valid_to, recorded_at, superseded_by_id, '
                  'superseded_at, code, rate_bps) VALUES '
                  "('01ARZ3NDEKTSV4RRFFQ69G5902', '2026-01-01', NULL, "
                  "'not-an-integer', NULL, NULL, 'TMP', 100)",
                )
                ..execute(
                  "DELETE FROM bt_rate WHERE id = '01ARZ3NDEKTSV4RRFFQ69G5902'",
                )
                ..execute('PRAGMA foreign_keys = ON');
            } finally {
              raw.close();
            }
          } else {
            final conn = fixture.connection as PostgresConnection;
            final admin = await pg.Connection.open(
              pg.Endpoint(
                host: conn.host,
                port: conn.port,
                database: conn.database,
                username: conn.username,
                password: conn.password,
              ),
              settings: const pg.ConnectionSettings(
                sslMode: pg.SslMode.disable,
              ),
            );
            try {
              await admin.execute('DROP TABLE sys_runtime_lineage');
              await admin.execute(
                'ALTER TABLE sync_authority DROP COLUMN writer_epoch, '
                'DROP COLUMN high_water_effect_seq',
              );
              await admin.execute(
                'ALTER TABLE fiscal_job DROP COLUMN attempt_count',
              );
              await admin.execute(
                'ALTER TABLE mode_migration_run DROP COLUMN placement_epoch, '
                'DROP COLUMN pii_vault_bundle',
              );
              await admin.execute(
                'ALTER TABLE authz_role DROP COLUMN default_persona',
              );
            } finally {
              await admin.close();
            }
          }

          // Re-open the BASE_SHA database with upgraded SDK -> additive tables,
          // columns, AND SQLite STRICT rebuild are applied seamlessly!
          final upgraded = await fixture.open(schema: legacyModules);
          if (!isPg) {
            final sqlitePath =
                (fixture.connection as SqliteFileConnection).path;
            final catalogAfter = inspectSqliteCatalog(sqlitePath);
            for (final t
                in (catalogAfter['tables']! as List)
                    .cast<Map<String, Object?>>()) {
              expect(
                RegExp(
                  r'\bSTRICT\s*$',
                  caseSensitive: false,
                ).hasMatch(t['sql']! as String),
                isTrue,
                reason: 'Upgraded SQLite table ${t['name']} must be STRICT',
              );
            }
            // Pre-existing bitemporal row survived AND bt_rate now enforces
            // STRICT types + overlap trigger!
            final rawAfter = sqlite.sqlite3.open(sqlitePath);
            try {
              rawAfter.execute('PRAGMA foreign_keys = ON');
              final kept = rawAfter.select(
                'SELECT code, rate_bps FROM bt_rate '
                "WHERE id = '01ARZ3NDEKTSV4RRFFQ69G5901'",
              );
              expect(kept.single['code'], 'VAT');
              expect(kept.single['rate_bps'], 2000);
              expect(
                () => rawAfter.execute(
                  'INSERT INTO bt_rate '
                  '(id, valid_from, valid_to, recorded_at, superseded_by_id, '
                  'superseded_at, code, rate_bps) VALUES '
                  "('01ARZ3NDEKTSV4RRFFQ69G5903', '2026-01-01', NULL, "
                  "'not-an-integer', NULL, NULL, 'NEW', 100)",
                ),
                throwsA(isA<sqlite.SqliteException>()),
              );
            } finally {
              rawAfter.close();
            }
          }

          final ids = TestIds();
          final clock = TestClock();
          final access = upgraded.forOrganization(h.orgA);
          final authority = await access.claimAuthority(
            'upgrade_worker',
            h.id(990).toString(),
            ids: ids,
          );
          // R2 B3: Upgraded DB with empty sys_runtime_lineage MUST fail closed
          // on verify() and runExclusive() until lineage + external anchor are
          // verified!
          var effectsBeforeAnchor = 0;
          await expectLater(authority.verify(), throwsStateError);
          await expectLater(
            authority.runExclusive('fiscal:upgrade', () async {
              effectsBeforeAnchor++;
            }),
            throwsStateError,
          );
          expect(effectsBeforeAnchor, 0);

          await authority.recordLineage(
            id: h.id(991).toString(),
            lineageId: h.id(992).toString(),
            dbWriterEpoch: 1,
            lastExternalEffectSeq: 0,
            highWaterHlc: '2026-12-05T00:00:00Z#0',
            now: clock.nowUtc(),
          );
          authority.attachAnchor(
            _FakeAnchorPort(
              ExternalAuthorityAnchor(
                orgId: h.orgA.value.toString(),
                expectedWriterEpoch: 1,
                highWaterEffectSeq: 0,
              ),
            ),
            clock: clock,
          );
          await authority.verify();
          await authority.runExclusive('fiscal:upgrade', () async {
            effectsBeforeAnchor++;
          });
          expect(effectsBeforeAnchor, 1);

          final queue = access.jobs(DurableQueueKind.fiscal, ids: ids);
          final job = await queue.create(
            id: h.id(993).toString(),
            deviceId: h.id(994).toString(),
            key: 'upgrade-job-1',
            actorId: h.id(995).toString(),
            correlationId: '0123456789abcdef0123456789abcdef',
            intent: const {'amount_minor': 100},
            state: 'QUEUED',
            now: clock.nowUtc(),
          );
          expect(job.attemptCount, 0);
          final parked = await queue.parkByKillSwitch(
            job,
            reason: const {'kill_switch': 'active'},
            now: clock.nowUtc(),
          );
          expect(parked.state, DurableJobStorage.parkedByKillSwitch);
          expect(parked.attemptCount, 0);
        } finally {
          await fixture.close();
        }
      }
    },
  );
}
