// Data-owned RLS, dialect parity & crypto-prologue end-to-end tests.
// ignore_for_file: axioma_lints/axioma_no_raw_sql
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:axioma_authz/axioma_authz.dart' as authz;
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_data/rls_tools.dart';
import 'package:postgres/postgres.dart' as pg;
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:test/test.dart';

import '../support/harness.dart' as h;

final class _TestFinGuardModule extends SchemaModule {
  @override
  String get key => 'fin';
  @override
  List<String> get dependencies => const ['core', 'doc'];
  @override
  Set<String> get prefixes => const {'fin_'};

  static final _org = SchemaReference(
    table: 'core_organization',
    columns: ['org_id'],
    targetColumns: ['id'],
  );

  @override
  List<SchemaTable> get tables => [
    SchemaTable(
      name: 'fin_journal_entry',
      tenant: true,
      financePolicy: FinanceTablePolicy.entry,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('sequence', StorageType.int64),
        SchemaColumn('group_count', StorageType.int64),
        SchemaColumn('classification_version', StorageType.int64),
        SchemaColumn('functional_currency', StorageType.text),
      ],
      references: [_org],
    ),
    SchemaTable(
      name: 'fin_journal_line',
      tenant: true,
      financePolicy: FinanceTablePolicy.line,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('entry_id', StorageType.text),
        SchemaColumn('side', StorageType.text),
        SchemaColumn('amount_minor', StorageType.int64),
        SchemaColumn('base_amount_minor', StorageType.int64),
        SchemaColumn('direction_id', StorageType.text, nullable: true),
      ],
      references: [
        _org,
        SchemaReference(
          table: 'fin_journal_entry',
          columns: ['org_id', 'entry_id'],
          targetColumns: ['org_id', 'id'],
        ),
      ],
    ),
    SchemaTable(
      name: 'fin_posting_group',
      tenant: true,
      financePolicy: FinanceTablePolicy.group,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('created_at', StorageType.int64),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('entry_id', StorageType.text),
        SchemaColumn('sequence', StorageType.int64),
        SchemaColumn('effective_date', StorageType.text),
        SchemaColumn('payload', StorageType.text),
      ],
      references: [
        _org,
        SchemaReference(
          table: 'fin_journal_entry',
          columns: ['org_id', 'entry_id'],
          targetColumns: ['org_id', 'id'],
        ),
      ],
    ),
    SchemaTable(
      name: 'fin_sensitive_item',
      tenant: true,
      columns: const [
        SchemaColumn('id', StorageType.text),
        SchemaColumn('org_id', StorageType.text),
        SchemaColumn('direction_id', StorageType.text, nullable: true),
        SchemaColumn('is_sensitive', StorageType.boolean, defaultValue: false),
        SchemaColumn('amount_minor', StorageType.int64),
      ],
      references: [_org],
    ),
    SchemaTable(
      name: 'fin_temporal_rate',
      tenant: true,
      columns: [
        ...temporalColumns,
        const SchemaColumn('org_id', StorageType.text),
        const SchemaColumn('code', StorageType.text),
        const SchemaColumn('rate_bps', StorageType.int64),
      ],
      temporalKey: const ['org_id', 'code'],
      references: [_org],
    ),
  ];
}

final class _CountingTxSession implements pg.TxSession {
  _CountingTxSession(this._inner);
  final pg.TxSession _inner;
  int executeCount = 0;

  @override
  Future<pg.Result> execute(
    Object query, {
    Object? parameters,
    bool ignoreRows = false,
    pg.QueryMode? queryMode,
    Duration? timeout,
  }) {
    executeCount++;
    return _inner.execute(
      query,
      parameters: parameters,
      ignoreRows: ignoreRows,
      queryMode: queryMode,
      timeout: timeout,
    );
  }

  @override
  bool get isOpen => _inner.isOpen;

  @override
  Future<void> get closed => _inner.closed;

  @override
  Future<pg.Statement> prepare(Object query) => _inner.prepare(query);

  @override
  Future<void> rollback() => _inner.rollback();
}

final class _TemporalJurisdictionModule extends SchemaModule {
  @override
  String get key => 'ref';
  @override
  Set<String> get prefixes => const {'ref_'};
  @override
  List<SchemaTable> get tables => [
    SchemaTable(
      name: 'ref_jurisdiction',
      columns: [
        ...temporalColumns,
        const SchemaColumn('created_at', StorageType.int64),
        const SchemaColumn('parent_id', StorageType.text, nullable: true),
        const SchemaColumn('kind', StorageType.text),
        const SchemaColumn('code', StorageType.text),
        const SchemaColumn('path', StorageType.text),
        const SchemaColumn('name_i18n', StorageType.text),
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
  test('1. 3-manifest postgres ^3.5.19 & sqlite3 ^3.9.0 sync + RLS golden', () {
    final root = _repoRoot();
    final manifests = [
      'packages/axioma_data/pubspec.yaml',
      'packages/axioma_authz/pubspec.yaml',
      'tools/perf/pubspec.yaml',
    ];
    for (final rel in manifests) {
      final content = File('${root.path}/$rel').readAsStringSync();
      expect(
        RegExp(r'postgres:\s*\^3\.5\.19').hasMatch(content),
        isTrue,
        reason: '$rel must pin postgres: ^3.5.19',
      );
      expect(
        RegExp(r'sqlite3:\s*\^3\.9\.0').hasMatch(content),
        isTrue,
        reason: '$rel must pin sqlite3: ^3.9.0',
      );
    }

    final sources =
        jsonDecode(
              File(
                '${root.path}/packages/axioma_authz/policies/sources.json',
              ).readAsStringSync(),
            )
            as Map<String, Object?>;
    final compiledStmts = authz.compileRls(
      sources['schema']! as String,
      const {},
      appRole: sources['role']! as String,
    );
    final compiled = '${compiledStmts.join(';\n')};\n';
    final golden = File(
      '${root.path}/packages/axioma_authz/policies/generated.sql',
    ).readAsStringSync();
    expect(compiled, golden);

    for (final table in authz.tables) {
      expect(
        golden,
        contains(
          'ALTER TABLE "public"."${table.name}" ENABLE ROW LEVEL SECURITY;',
        ),
      );
      expect(
        golden,
        contains(
          'ALTER TABLE "public"."${table.name}" FORCE ROW LEVEL SECURITY;',
        ),
      );
      expect(
        golden,
        contains(
          'CREATE POLICY axg_tenant ON "public"."${table.name}" '
          'AS RESTRICTIVE FOR ALL TO "axioma_app"',
        ),
      );
      for (final cmd in ['select', 'insert', 'update', 'delete']) {
        expect(
          golden,
          contains(
            'CREATE POLICY axg_scope_$cmd ON "public"."${table.name}" '
            'AS PERMISSIVE',
          ),
        );
      }
      expect(
        golden,
        contains(
          'CREATE POLICY axg_guard_tenant ON "public"."${table.name}" '
          'AS RESTRICTIVE FOR ALL TO "axioma_ledger_guard"',
        ),
      );
      expect(
        golden,
        contains(
          'CREATE POLICY axg_guard_scope ON "public"."${table.name}" '
          'AS PERMISSIVE FOR ALL TO "axioma_ledger_guard"',
        ),
      );
    }

    // Premortem K4 guard: renderRls refuses bare RESTRICTIVE without PERMISSIVE
    expect(
      () => renderRls(
        table: 'doc_document',
        schema: 'public',
        role: defaultAppRole,
        scopes: const {},
      ),
      throwsArgumentError,
    );

    // R5 Blocker guard: partial paired-RLS repair refuses to synthesize
    // default `axg_scope_select` (`USING (TRUE)`) when omitted from preserved.
    expect(
      () => renderRls(
        table: 'doc_document',
        role: defaultAppRole,
        guardRole: defaultGuardRole,
        tenantName: 'tenant_scope',
        scopePrefix: 'bootstrap_scope_',
        scopes: const {'ALL': 'TRUE'},
        preservePolicies: const {
          'axg_tenant',
          'axg_scope_insert',
          'axg_scope_update',
          'axg_scope_delete',
          'axg_guard_tenant',
          'axg_guard_scope',
        },
      ),
      throwsStateError,
    );
  });

  test(
    '2. Live PG paired FORCE RLS, v_sens_predicate, sandbox, guard & 8-GUC',
    () async {
      final disposable = await openDisposablePostgresParityDb(
        host: '127.0.0.1',
        port: 55452,
        username: 'axioma_test',
        password: 'axioma_local_test',
      );
      final conn = disposable.connection;
      final admin = await pg.Connection.open(
        pg.Endpoint(
          host: conn.host,
          port: conn.port,
          database: conn.database,
          username: conn.username,
          password: conn.password,
        ),
        settings: const pg.ConnectionSettings(sslMode: pg.SslMode.disable),
      );
      final appSession = await pg.Connection.open(
        pg.Endpoint(
          host: conn.host,
          port: conn.port,
          database: conn.database,
          username: conn.username,
          password: conn.password,
        ),
        settings: const pg.ConnectionSettings(sslMode: pg.SslMode.disable),
      );
      final guardSession = await pg.Connection.open(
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
        for (final sql in renderPairedForceRlsHelpers()) {
          await admin.execute(sql);
        }
        await admin.execute('''
          CREATE TABLE public.fin_probe (
            id TEXT PRIMARY KEY,
            org_id TEXT NOT NULL,
            direction_id TEXT,
            is_sensitive BOOLEAN NOT NULL DEFAULT FALSE,
            amount BIGINT NOT NULL
          )
        ''');
        await admin.execute('''
          CREATE TABLE public.studio_probe (
            id TEXT PRIMARY KEY,
            org_id TEXT NOT NULL,
            is_sandbox BOOLEAN NOT NULL DEFAULT FALSE,
            payload TEXT NOT NULL
          )
        ''');
        await admin.execute(
          "CALL axioma.install_paired_force_rls('public', 'fin_probe', "
          "'org_id', 'direction_id', 'is_sensitive', FALSE, FALSE, FALSE)",
        );
        await admin.execute(
          "CALL axioma.install_paired_force_rls('public', 'studio_probe', "
          "'org_id', NULL, NULL, FALSE, FALSE, TRUE)",
        );

        // Catalog audit: zero defects on intact paired FORCE RLS.
        expect(
          await verifyPairedRlsCatalog(
            admin,
            'public',
            tenantTables: const {'fin_probe', 'studio_probe'},
          ),
          isEmpty,
        );

        // Premortem K4: dropping axg_scope_select or axg_guard_scope is caught.
        for (final dropped in ['axg_scope_select', 'axg_guard_scope']) {
          await admin.runTx((tx) async {
            await tx.execute('DROP POLICY $dropped ON public.fin_probe');
            final issues = await verifyPairedRlsCatalog(
              tx,
              'public',
              tenantTables: const {'fin_probe'},
            );
            expect(
              issues.any((i) => i.code.startsWith('PREMORTEM_K4_')),
              isTrue,
              reason: 'Dropping $dropped must trigger Premortem K4 defect',
            );
            await tx.rollback();
          });
        }

        // Unmanaged policy without axg_ prefix is caught.
        await admin.runTx((tx) async {
          await tx.execute(
            'CREATE POLICY rogue_policy ON public.fin_probe USING (TRUE)',
          );
          final issues = await verifyPairedRlsCatalog(
            tx,
            'public',
            tenantTables: const {'fin_probe'},
          );
          expect(
            issues.any((i) => i.code == 'UNMANAGED_POLICY_PREFIX'),
            isTrue,
          );
          await tx.rollback();
        });

        await appSession.execute('SET ROLE "axioma_app"');
        await guardSession.execute('SET ROLE "axioma_ledger_guard"');

        final org1 = h.orgA.value.toString();
        final org2 = h.orgB.value.toString();
        final actor1 = h.id(10).toString();

        // 1-RTT 8-GUC write transaction inserts visible + sensitive rows.
        await PgTransactionPrologue.runTx(
          appSession,
          PgTransactionContext(
            tenantId: 'tenant-1',
            orgId: org1,
            actorId: actor1,
            activePersona: 'chief_role',
            readSensitive: true,
            placementEpoch: 3,
            isWrite: true,
          ),
          (tx) async {
            final gucs = await tx.execute(
              'SELECT axioma.current_tenant_id(), axioma.current_org_id(), '
              'axioma.current_actor_id(), axioma.current_active_persona(), '
              'axioma.scope_all_directions(), axioma.can_read_sensitive(), '
              'axioma.is_sandbox(), axioma.current_placement_epoch()',
            );
            expect(gucs.single, [
              'tenant-1',
              org1,
              actor1,
              'chief_role',
              true,
              true,
              false,
              3,
            ]);
            await tx.execute(
              'INSERT INTO public.fin_probe VALUES '
              "('r1', '$org1', 'dir-a', FALSE, 100), "
              "('r2', '$org1', 'dir-b', TRUE, 500)",
            );
          },
        );

        // Next transaction on SAME connection sees empty local GUC (T13).
        await appSession.runTx((tx) async {
          final leaked = await tx.execute(
            "SELECT current_setting('axioma.org_id', true)",
          );
          expect(leaked.single.first ?? '', isEmpty);
          final emptyRows = await tx.execute('SELECT id FROM public.fin_probe');
          expect(emptyRows, isEmpty);
        });
        await expectLater(
          appSession.runTx(
            (tx) => tx.execute(
              'INSERT INTO public.fin_probe VALUES '
              "('r_empty', '$org1', 'dir-a', FALSE, 1)",
            ),
          ),
          throwsA(
            isA<pg.ServerException>().having((e) => e.code, 'code', '42501'),
          ),
        );

        // Actor with read_sensitive=false cannot read, INSERT, or UPDATE
        // is_sensitive=true rows (symmetric v_sens_predicate).
        final restrictedCtx = PgTransactionContext(
          tenantId: 'tenant-1',
          orgId: org1,
          actorId: actor1,
          activePersona: 'operator_role',
          visibleDirectionIds: const ['dir-a'],
          isWrite: true,
        );
        await PgTransactionPrologue.runTx(appSession, restrictedCtx, (
          tx,
        ) async {
          final seen = await tx.execute('SELECT id FROM public.fin_probe');
          expect(seen.map((r) => r.first).toList(), ['r1']);
        });
        await expectLater(
          PgTransactionPrologue.runTx(
            appSession,
            restrictedCtx,
            (tx) => tx.execute(
              'INSERT INTO public.fin_probe VALUES '
              "('r_blind', '$org1', 'dir-a', TRUE, 999)",
            ),
          ),
          throwsA(
            isA<pg.ServerException>().having((e) => e.code, 'code', '42501'),
          ),
        );
        await expectLater(
          PgTransactionPrologue.runTx(
            appSession,
            restrictedCtx,
            (tx) => tx.execute(
              'UPDATE public.fin_probe SET is_sensitive = TRUE '
              "WHERE id = 'r1'",
            ),
          ),
          throwsA(
            isA<pg.ServerException>().having((e) => e.code, 'code', '42501'),
          ),
        );

        // Sandbox session cannot write to p_allow_in_sandbox=FALSE table,
        // but CAN write to p_allow_in_sandbox=TRUE studio table.
        final sandboxCtx = PgTransactionContext(
          tenantId: 'tenant-1',
          orgId: org1,
          actorId: actor1,
          activePersona: 'studio_role',
          readSensitive: true,
          sandbox: true,
          isWrite: true,
        );
        await expectLater(
          PgTransactionPrologue.runTx(
            appSession,
            sandboxCtx,
            (tx) => tx.execute(
              'INSERT INTO public.fin_probe VALUES '
              "('r_sbx', '$org1', 'dir-a', FALSE, 10)",
            ),
          ),
          throwsA(
            isA<pg.ServerException>().having((e) => e.code, 'code', '42501'),
          ),
        );
        await PgTransactionPrologue.runTx(
          appSession,
          sandboxCtx,
          (tx) => tx.execute(
            'INSERT INTO public.studio_probe VALUES '
            "('s1', '$org1', TRUE, '{}')",
          ),
        );

        // axioma_ledger_guard sees ALL org1 rows (including sensitive + other
        // directions) with SELECT ... FOR SHARE, and zero org2 rows.
        await PgTransactionPrologue.runTx(guardSession, restrictedCtx, (
          tx,
        ) async {
          final guarded = await tx.execute(
            'SELECT id FROM public.fin_probe ORDER BY id FOR SHARE',
          );
          expect(guarded.map((r) => r.first).toList(), ['r1', 'r2']);
        });
        await PgTransactionPrologue.runTx(
          guardSession,
          PgTransactionContext(
            tenantId: 'tenant-2',
            orgId: org2,
            actorId: actor1,
            activePersona: 'guard',
          ),
          (tx) async {
            final foreign = await tx.execute('SELECT id FROM public.fin_probe');
            expect(foreign, isEmpty);
          },
        );
      } finally {
        await appSession.close();
        await guardSession.close();
        await admin.close();
        await disposable.dispose();
      }
    },
    tags: const ['pg'],
  );

  test(
    '3. Bitemporal PG <-> SQLite parity: sentinel ban, overlap, supersede_only',
    () async {
      final dir = await Directory.systemTemp.createTemp('axioma_bitemporal_');
      final sqlitePath = '${dir.path}/bitemporal.sqlite';
      final modules = [_TemporalJurisdictionModule()];
      final disposablePg = await openDisposablePostgresParityDb(
        host: '127.0.0.1',
        port: 55452,
        username: 'axioma_test',
        password: 'axioma_local_test',
      );
      try {
        final sqliteDb = await AxiomaDatabase.compose(
          connection: SqliteFileConnection(sqlitePath),
          modules: modules,
        );
        await sqliteDb.close();
        final sqliteCatalog = inspectSqliteCatalog(sqlitePath);
        final sqliteDdl =
            (sqliteCatalog['tables']! as List)
                    .cast<Map<String, Object?>>()
                    .firstWhere((t) => t['name'] == 'ref_jurisdiction')['sql']!
                as String;
        expect(
          RegExp(r'\bSTRICT\s*$', caseSensitive: false).hasMatch(sqliteDdl),
          isTrue,
          reason: 'SQLite tables must be created with STRICT',
        );
        verifySqliteTemporalSemantics(sqlitePath);

        final pgDb = await AxiomaDatabase.compose(
          connection: disposablePg.connection,
          modules: modules,
        );
        await pgDb.close();
        await verifyPostgresTemporalSemantics(disposablePg.connection);
      } finally {
        await disposablePg.dispose();
        if (dir.existsSync()) await dir.delete(recursive: true);
      }
    },
  );

  test('4. SqliteMcCipherPrologue fails closed on all 3 barriers', () {
    final key = 'a' * 64;
    final prologue = SqliteMcCipherPrologue(hexKey: key);

    // Invalid key or non-chacha20 cipher rejected immediately.
    expect(() => SqliteMcCipherPrologue(hexKey: 'short'), throwsArgumentError);
    expect(
      () => SqliteMcCipherPrologue(hexKey: key, cipher: 'aes256cbc'),
      throwsArgumentError,
    );

    // Vanilla SQLite lacks pragma_cipher -> fails closed with InfraFailure.
    final vanilla = sqlite.sqlite3.openInMemory();
    try {
      expect(
        () => prologue.apply(vanilla),
        throwsA(
          isA<InfraFailure>().having(
            (e) => e.message,
            'message',
            'sqlite3mc_cipher_unavailable',
          ),
        ),
      );
    } finally {
      vanilla.close();
    }

    // Barrier 1 mismatch (wrong cipher) -> fails closed.
    expect(
      () => prologue.applyWith(
        execute: (_) {},
        select: (sql) => sql.contains('pragma_cipher')
            ? [
                {'cipher': 'sqlcipher'},
              ]
            : [
                {'count(*)': 0},
              ],
      ),
      throwsA(
        isA<InfraFailure>().having(
          (e) => e.message,
          'message',
          'sqlite3mc_cipher_unavailable',
        ),
      ),
    );

    // Barrier 2 MAC failure -> fails closed.
    expect(
      () => prologue.applyWith(
        execute: (_) {},
        select: (sql) {
          if (sql.contains('pragma_cipher')) {
            return [
              {'cipher': 'chacha20'},
            ];
          }
          throw StateError('file is not a database');
        },
      ),
      throwsA(
        isA<InfraFailure>().having(
          (e) => e.message,
          'message',
          'sqlite3mc_mac_verification_failed',
        ),
      ),
    );

    // Barrier 3 foreign_keys == 0 -> fails closed.
    expect(
      () => prologue.applyWith(
        execute: (_) {},
        select: (sql) {
          if (sql.contains('pragma_cipher')) {
            return [
              {'cipher': 'chacha20'},
            ];
          }
          if (sql.contains('pragma_foreign_keys')) {
            return [
              {'foreign_keys': 0},
            ];
          }
          return [
            {'count(*)': 0},
          ];
        },
      ),
      throwsA(
        isA<InfraFailure>().having(
          (e) => e.message,
          'message',
          'sqlite_foreign_keys_disabled',
        ),
      ),
    );

    // All 3 barriers healthy -> applies full hardening pragma sequence.
    final executed = <String>[];
    prologue.applyWith(
      execute: executed.add,
      select: (sql) {
        if (sql.contains('pragma_cipher')) {
          return [
            {'cipher': 'chacha20'},
          ];
        }
        if (sql.contains('pragma_foreign_keys')) {
          return [
            {'foreign_keys': 1},
          ];
        }
        return [
          {'count(*)': 0},
        ];
      },
    );
    expect(executed, contains('PRAGMA trusted_schema = OFF'));
    expect(executed, contains('PRAGMA cell_size_check = ON'));
    expect(executed, contains('PRAGMA memory_security = ON'));
    expect(executed, contains('PRAGMA foreign_keys = ON'));
    expect(executed, contains('PRAGMA defer_foreign_keys = OFF'));
    expect(executed, contains('PRAGMA busy_timeout = 5000'));
  });

  test(
    '5. AxiomaDatabase.compose installs paired FORCE RLS on all tenant tables, '
    '8-GUC + shared org lock on repo/writer txs, timeout before lock wait, '
    'and axioma_ledger_guard SECURITY DEFINER financial triggers',
    () async {
      final cstSpecs = authz.tableSpecsFromModules([
        const CstSchemaModule(),
        _TestFinGuardModule(),
      ]);
      expect(
        cstSpecs.map((s) => s.name).toSet(),
        containsAll([
          'cst_entity_defs',
          'cst_records',
          'cst_lines',
          'cst_reg_movements',
          'cst_ref_edges',
          'studio_packages',
          'studio_revisions',
          'studio_index_jobs',
          'fin_journal_entry',
          'fin_journal_line',
          'fin_posting_group',
        ]),
      );
      expect(
        cstSpecs
            .firstWhere((s) => s.name == 'fin_journal_line')
            .directionColumn,
        'direction_id',
      );
      expect(
        cstSpecs.firstWhere((s) => s.name == 'fin_temporal_rate').allowDelete,
        isFalse,
      );
      final temporalCompiled = authz.compileRlsForModules(
        'public',
        [_TestFinGuardModule()],
        {
          'org-1/u1': {
            'fin.temporal_rate.read': [
              authz.CompiledSource(
                authz.SourceEntry('r', 'r', const []),
                [
                  (
                    'p1',
                    const authz.Binary(
                      'eq',
                      authz.Attr('resource.state'),
                      authz.Lit('active'),
                    ),
                  ),
                ],
                const [],
                const {},
              ),
            ],
            'fin.temporal_rate.delete': [
              authz.CompiledSource(
                authz.SourceEntry('r', 'r', const []),
                const [],
                const [],
                const {},
              ),
            ],
          },
        },
      );
      expect(
        temporalCompiled.firstWhere(
          (s) => s.startsWith(
            'CREATE POLICY axg_scope_delete ON "public"."fin_temporal_rate"',
          ),
        ),
        endsWith('USING (FALSE)'),
      );

      final fixture = await h.Fixture.postgres();
      try {
        final composedModules = h.modules(
          extra: [const CstSchemaModule(), _TestFinGuardModule()],
        );
        final db = await fixture.open(schema: composedModules);
        final conn = fixture.connection as PostgresConnection;
        final admin = await pg.Connection.open(
          pg.Endpoint(
            host: conn.host,
            port: conn.port,
            database: conn.database,
            username: conn.username,
            password: conn.password,
          ),
          settings: const pg.ConnectionSettings(sslMode: pg.SslMode.disable),
        );
        final runtime = await pg.Connection.open(
          pg.Endpoint(
            host: conn.host,
            port: conn.port,
            database: conn.database,
            username: conn.username,
            password: conn.password,
          ),
          settings: const pg.ConnectionSettings(sslMode: pg.SslMode.disable),
        );
        final locker = await pg.Connection.open(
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
          // Blocker 1: every tenant table in AxiomaDatabase.compose has paired
          // FORCE RLS scoped strictly to `axioma_app` (NOT `TO PUBLIC`) +
          // `axioma_ledger_guard`, with zero bootstrap_scope_all / tenant_scope.
          final allTenantTables = {
            for (final m in composedModules)
              for (final t in m.tables)
                if (t.tenant) t.name,
          };
          final auditIssues = await verifyPairedRlsCatalog(
            admin,
            'public',
            tenantTables: allTenantTables,
          );
          expect(auditIssues, isEmpty, reason: auditIssues.join('; '));

          await runtime.execute('SET ROLE "${conn.runtimeRole}"');
          final org1 = h.orgA.value.toString();
          final actor1 = h.id(50).toString();

          // Blocker 1 (sensitivity & direction on arbitrary composed tenant
          // table `fin_sensitive_item`, plus non-`axioma_app` role blocked):
          await PgTransactionPrologue.runTx(
            runtime,
            PgTransactionContext(
              tenantId: org1,
              orgId: org1,
              actorId: actor1,
              activePersona: 'chief_role',
              readSensitive: true,
              isWrite: true,
            ),
            (tx) => tx.execute(
              'INSERT INTO public.fin_sensitive_item '
              '(id, org_id, direction_id, is_sensitive, amount_minor) VALUES '
              "('si_norm_a', '$org1', 'dir-a', FALSE, 100), "
              "('si_norm_b', '$org1', 'dir-b', FALSE, 200), "
              "('si_sens_a', '$org1', 'dir-a', TRUE, 900)",
            ),
          );
          final restrictedRuntimeCtx = PgTransactionContext(
            tenantId: org1,
            orgId: org1,
            actorId: actor1,
            activePersona: 'operator_role',
            visibleDirectionIds: const ['dir-a'],
            isWrite: true,
          );
          await PgTransactionPrologue.runTx(runtime, restrictedRuntimeCtx, (
            tx,
          ) async {
            final visible = await tx.execute(
              'SELECT id FROM public.fin_sensitive_item ORDER BY id',
            );
            expect(visible.map((r) => r.first).toList(), ['si_norm_a']);
          });
          await expectLater(
            PgTransactionPrologue.runTx(
              runtime,
              restrictedRuntimeCtx,
              (tx) => tx.execute(
                'INSERT INTO public.fin_sensitive_item '
                '(id, org_id, direction_id, is_sensitive, amount_minor) VALUES '
                "('si_blind', '$org1', 'dir-a', TRUE, 777)",
              ),
            ),
            throwsA(
              isA<pg.ServerException>().having((e) => e.code, 'code', '42501'),
            ),
          );
          await expectLater(
            PgTransactionPrologue.runTx(
              runtime,
              restrictedRuntimeCtx,
              (tx) => tx.execute(
                'UPDATE public.fin_sensitive_item SET is_sensitive = TRUE '
                "WHERE id = 'si_norm_a'",
              ),
            ),
            throwsA(
              isA<pg.ServerException>().having((e) => e.code, 'code', '42501'),
            ),
          );
          // Non-axioma_app role must NOT match app policies (not TO PUBLIC).
          final rogueRole = '${conn.database}_rogue';
          await admin.execute(
            'CREATE ROLE "$rogueRole" NOLOGIN NOSUPERUSER NOBYPASSRLS',
          );
          await admin.execute('GRANT USAGE ON SCHEMA public TO "$rogueRole"');
          await admin.execute(
            'GRANT SELECT, INSERT ON TABLE public.fin_sensitive_item '
            'TO "$rogueRole"',
          );
          final rogueConn = await pg.Connection.open(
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
            await rogueConn.execute('SET ROLE "$rogueRole"');
            await PgTransactionPrologue.runTx(
              rogueConn,
              PgTransactionContext(
                tenantId: org1,
                orgId: org1,
                actorId: actor1,
                activePersona: 'chief_role',
                readSensitive: true,
              ),
              (tx) async {
                final leaked = await tx.execute(
                  'SELECT id FROM public.fin_sensitive_item',
                );
                expect(leaked, isEmpty);
              },
            );
          } finally {
            await rogueConn.close();
            await admin.execute('DROP OWNED BY "$rogueRole"');
            await admin.execute('DROP ROLE "$rogueRole"');
          }

          // R3 Blocker 2: runtimeRole inherits from axioma_app, so BOTH
          // runtimeRole and axioma_app MUST lack DELETE and business-column
          // UPDATE on tenant bitemporal tables (`fin_temporal_rate`), while
          // still allowing INSERT and supersede UPDATE (superseded_by_id,
          // superseded_at).
          final canRuntimeDelete = await admin.execute(
            pg.Sql.named(
              "SELECT has_table_privilege(@role, 'public.fin_temporal_rate', "
              "'DELETE')",
            ),
            parameters: {'role': conn.runtimeRole},
          );
          expect(canRuntimeDelete.single.first, isFalse);
          final canAppDelete = await admin.execute(
            "SELECT has_table_privilege('axioma_app', "
            "'public.fin_temporal_rate', 'DELETE')",
          );
          expect(canAppDelete.single.first, isFalse);

          final rateV1 = h.id(65).toString();
          final rateV2 = h.id(66).toString();
          await PgTransactionPrologue.runTx(
            runtime,
            PgTransactionContext(
              tenantId: org1,
              orgId: org1,
              actorId: actor1,
              activePersona: 'chief_role',
              isWrite: true,
            ),
            (tx) => tx.execute(
              'INSERT INTO public.fin_temporal_rate '
              '(id, valid_from, valid_to, recorded_at, superseded_by_id, '
              'superseded_at, org_id, code, rate_bps) VALUES '
              "('$rateV1', '2026-01-01', NULL, 100, NULL, NULL, '$org1', "
              "'VAT', 2000)",
            ),
          );
          await expectLater(
            PgTransactionPrologue.runTx(
              runtime,
              PgTransactionContext(
                tenantId: org1,
                orgId: org1,
                actorId: actor1,
                activePersona: 'chief_role',
                isWrite: true,
              ),
              (tx) => tx.execute(
                "DELETE FROM public.fin_temporal_rate WHERE id = '$rateV1'",
              ),
            ),
            throwsA(
              isA<pg.ServerException>().having((e) => e.code, 'code', '42501'),
            ),
          );
          await expectLater(
            PgTransactionPrologue.runTx(
              runtime,
              PgTransactionContext(
                tenantId: org1,
                orgId: org1,
                actorId: actor1,
                activePersona: 'chief_role',
                isWrite: true,
              ),
              (tx) => tx.execute(
                'UPDATE public.fin_temporal_rate SET rate_bps = 9999 '
                "WHERE id = '$rateV1'",
              ),
            ),
            throwsA(
              isA<pg.ServerException>().having((e) => e.code, 'code', '42501'),
            ),
          );
          // Valid supersede via runtimeRole succeeds with deferred FK.
          await PgTransactionPrologue.runTx(
            runtime,
            PgTransactionContext(
              tenantId: org1,
              orgId: org1,
              actorId: actor1,
              activePersona: 'chief_role',
              isWrite: true,
            ),
            (tx) async {
              await tx.execute(
                'UPDATE public.fin_temporal_rate '
                "SET superseded_by_id = '$rateV2', superseded_at = 200 "
                "WHERE id = '$rateV1'",
              );
              await tx.execute(
                'INSERT INTO public.fin_temporal_rate '
                '(id, valid_from, valid_to, recorded_at, superseded_by_id, '
                'superseded_at, org_id, code, rate_bps) VALUES '
                "('$rateV2', '2026-01-01', NULL, 200, NULL, NULL, '$org1', "
                "'VAT', 2200)",
              );
            },
          );

          // R3 Blocker 1: Re-opening a pre-existing PG DB whose table carries
          // legacy Round 1/2 `axg_scope_* TO PUBLIC` policies lacking
          // sensitivity/direction predicates MUST upgrade them in place to
          // paired `axioma_app` + `axioma_ledger_guard` FORCE RLS.
          await admin.execute(
            'DROP POLICY IF EXISTS axg_tenant ON public.fin_sensitive_item',
          );
          await admin.execute(
            'DROP POLICY IF EXISTS axg_scope_select '
            'ON public.fin_sensitive_item',
          );
          await admin.execute(
            'DROP POLICY IF EXISTS axg_scope_insert '
            'ON public.fin_sensitive_item',
          );
          await admin.execute(
            'DROP POLICY IF EXISTS axg_scope_update '
            'ON public.fin_sensitive_item',
          );
          await admin.execute(
            'DROP POLICY IF EXISTS axg_scope_delete '
            'ON public.fin_sensitive_item',
          );
          await admin.execute(
            'CREATE POLICY axg_tenant ON public.fin_sensitive_item '
            'AS RESTRICTIVE FOR ALL TO PUBLIC '
            'USING (org_id = (SELECT axioma.current_org_id())) '
            'WITH CHECK (org_id = (SELECT axioma.current_org_id()))',
          );
          await admin.execute(
            'CREATE POLICY axg_scope_select ON public.fin_sensitive_item '
            'AS PERMISSIVE FOR SELECT TO PUBLIC USING (TRUE)',
          );
          await admin.execute(
            'CREATE POLICY axg_scope_insert ON public.fin_sensitive_item '
            'AS PERMISSIVE FOR INSERT TO PUBLIC WITH CHECK (TRUE)',
          );
          await admin.execute(
            'CREATE POLICY axg_scope_update ON public.fin_sensitive_item '
            'AS PERMISSIVE FOR UPDATE TO PUBLIC USING (TRUE) WITH CHECK (TRUE)',
          );
          await admin.execute(
            'CREATE POLICY axg_scope_delete ON public.fin_sensitive_item '
            'AS PERMISSIVE FOR DELETE TO PUBLIC USING (TRUE)',
          );
          await db.close();
          final reopened = await fixture.open(schema: composedModules);
          try {
            final postUpgradeIssues = await verifyPairedRlsCatalog(
              admin,
              'public',
              tenantTables: allTenantTables,
            );
            expect(
              postUpgradeIssues,
              isEmpty,
              reason: postUpgradeIssues.join('; '),
            );
            await PgTransactionPrologue.runTx(runtime, restrictedRuntimeCtx, (
              tx,
            ) async {
              final visible = await tx.execute(
                'SELECT id FROM public.fin_sensitive_item ORDER BY id',
              );
              expect(visible.map((r) => r.first).toList(), ['si_norm_a']);
            });
          } finally {
            await reopened.close();
          }

          // R4 Blocker 1: When a bitemporal table has a non-FALSE authz DELETE
          // policy alongside ABAC SELECT/INSERT/UPDATE policies, re-opening via
          // compose MUST repair ONLY `axg_scope_delete` -> FALSE and preserve
          // the authz ABAC predicates on SELECT/INSERT/UPDATE.
          await admin.execute(
            'DROP POLICY axg_scope_select ON public.fin_temporal_rate',
          );
          await admin.execute(
            'DROP POLICY axg_scope_insert ON public.fin_temporal_rate',
          );
          await admin.execute(
            'DROP POLICY axg_scope_update ON public.fin_temporal_rate',
          );
          await admin.execute(
            'DROP POLICY axg_scope_delete ON public.fin_temporal_rate',
          );
          await admin.execute(
            'CREATE POLICY axg_scope_select ON public.fin_temporal_rate '
            'AS PERMISSIVE FOR SELECT TO "axioma_app" '
            "USING ((SELECT axioma.current_org_id()) = '$org1' "
            "AND code = 'VAT')",
          );
          await admin.execute(
            'CREATE POLICY axg_scope_insert ON public.fin_temporal_rate '
            'AS PERMISSIVE FOR INSERT TO "axioma_app" '
            "WITH CHECK ((SELECT axioma.current_org_id()) = '$org1' "
            "AND code = 'VAT' AND NOT (SELECT axioma.is_sandbox()))",
          );
          await admin.execute(
            'CREATE POLICY axg_scope_update ON public.fin_temporal_rate '
            'AS PERMISSIVE FOR UPDATE TO "axioma_app" '
            "USING ((SELECT axioma.current_org_id()) = '$org1' "
            "AND code = 'VAT' AND NOT (SELECT axioma.is_sandbox())) "
            "WITH CHECK ((SELECT axioma.current_org_id()) = '$org1' "
            "AND code = 'VAT' AND NOT (SELECT axioma.is_sandbox()))",
          );
          await admin.execute(
            'CREATE POLICY axg_scope_delete ON public.fin_temporal_rate '
            'AS PERMISSIVE FOR DELETE TO "axioma_app" '
            "USING ((SELECT axioma.current_org_id()) = '$org1' "
            "AND code = 'VAT' AND NOT (SELECT axioma.is_sandbox()))",
          );

          // Also confirm an existing ABAC SELECT policy missing a mandatory
          // barrier is tightened via AND instead of overwritten with TRUE.
          await admin.execute(
            'DROP POLICY axg_scope_select ON public.fin_sensitive_item',
          );
          await admin.execute(
            'CREATE POLICY axg_scope_select ON public.fin_sensitive_item '
            'AS PERMISSIVE FOR SELECT TO "axioma_app" '
            'USING (amount_minor >= 0)',
          );

          final dbPreserved = await fixture.open(schema: composedModules);
          final temporalPols = await admin.execute(
            'SELECT polname, pg_get_expr(polqual, polrelid), '
            'pg_get_expr(polwithcheck, polrelid) FROM pg_policy '
            "WHERE polrelid = 'public.fin_temporal_rate'::regclass "
            "AND polname LIKE 'axg_scope_%' ORDER BY polname",
          );
          final temporalByName = {
            for (final r in temporalPols)
              r[0]! as String: (r[1] as String?, r[2] as String?),
          };
          expect(
            temporalByName['axg_scope_delete']!.$1?.trim().toLowerCase(),
            'false',
          );
          expect(temporalByName['axg_scope_select']!.$1, contains('VAT'));
          expect(temporalByName['axg_scope_insert']!.$2, contains('VAT'));
          expect(temporalByName['axg_scope_update']!.$1, contains('VAT'));
          expect(temporalByName['axg_scope_update']!.$2, contains('VAT'));

          final preservedExpr = await admin.execute(
            'SELECT pg_get_expr(polqual, polrelid) FROM pg_policy '
            "WHERE polrelid = 'public.fin_sensitive_item'::regclass "
            "AND polname = 'axg_scope_select'",
          );
          final sensitiveSelExpr = preservedExpr.single.first! as String;
          expect(sensitiveSelExpr, contains('amount_minor >= 0'));
          expect(sensitiveSelExpr, contains('can_read_sensitive()'));
          expect(sensitiveSelExpr, contains('visible_direction_ids()'));

          // R5 Blocker: When a table has partial paired/authz policies (e.g.,
          // `axg_scope_select` missing on a table without direction/sensitivity
          // columns), PostgreSQL denies reads by default; compose MUST fail
          // closed instead of creating `axg_scope_select USING (TRUE)`.
          final hiddenEntityId = h.id(68).toString();
          await PgTransactionPrologue.runTx(
            runtime,
            PgTransactionContext(
              tenantId: org1,
              orgId: org1,
              actorId: actor1,
              activePersona: 'chief_role',
              isWrite: true,
            ),
            (tx) => tx.execute(
              'INSERT INTO public.cst_entity_defs '
              '(id, org_id, entity_key, title, schema_json, version, '
              'is_active, created_at, updated_at) VALUES '
              "('$hiddenEntityId', '$org1', 'hidden_entity', 'Hidden', '{}', "
              '1, TRUE, 100, 100)',
            ),
          );
          await admin.execute(
            'DROP POLICY axg_scope_select ON public.cst_entity_defs',
          );
          try {
            await expectLater(
              AxiomaDatabase.compose(
                connection: conn,
                modules: composedModules,
              ),
              throwsStateError,
            );
            final recreated = await admin.execute(
              'SELECT polname FROM pg_policy '
              "WHERE polrelid = 'public.cst_entity_defs'::regclass "
              "AND polname = 'axg_scope_select'",
            );
            expect(
              recreated,
              isEmpty,
              reason:
                  'Fail-closed compose must NOT synthesize axg_scope_select',
            );
            await PgTransactionPrologue.runTx(
              runtime,
              PgTransactionContext(
                tenantId: org1,
                orgId: org1,
                actorId: actor1,
                activePersona: 'chief_role',
              ),
              (tx) async {
                final leaked = await tx.execute(
                  'SELECT id FROM public.cst_entity_defs '
                  "WHERE id = '$hiddenEntityId'",
                );
                expect(leaked, isEmpty);
              },
            );
          } finally {
            await admin.execute(
              'CREATE POLICY axg_scope_select ON public.cst_entity_defs '
              'AS PERMISSIVE FOR SELECT TO "axioma_app" USING (TRUE)',
            );
          }

          // Also verify dropping any other `axg_scope_*` policy fails closed.
          await admin.execute(
            'DROP POLICY axg_scope_insert ON public.cst_entity_defs',
          );
          try {
            await expectLater(
              AxiomaDatabase.compose(
                connection: conn,
                modules: composedModules,
              ),
              throwsStateError,
            );
          } finally {
            await admin.execute(
              'CREATE POLICY axg_scope_insert ON public.cst_entity_defs '
              'AS PERMISSIVE FOR INSERT TO "axioma_app" '
              'WITH CHECK (NOT (SELECT axioma.is_sandbox()))',
            );
          }

          // R4 Blocker 2: Extra/unknown PERMISSIVE policies (both with `axg_`
          // prefix and without) MUST cause compose to fail closed and be
          // flagged by catalog audit.
          for (final extraPolicy in [
            (
              name: 'axg_extra_read',
              code: 'UNKNOWN_POLICY_NAME',
              role: '"axioma_app"',
            ),
            (
              name: 'rogue_read',
              code: 'UNMANAGED_POLICY_PREFIX',
              role: 'PUBLIC',
            ),
          ]) {
            await admin.execute(
              'CREATE POLICY ${extraPolicy.name} ON public.fin_sensitive_item '
              'AS PERMISSIVE FOR SELECT TO ${extraPolicy.role} USING (TRUE)',
            );
            try {
              final rogueIssues = await verifyPairedRlsCatalog(
                admin,
                'public',
                tenantTables: const {'fin_sensitive_item'},
              );
              expect(
                rogueIssues.any((i) => i.code == extraPolicy.code),
                isTrue,
                reason: 'Expected ${extraPolicy.code} for ${extraPolicy.name}',
              );
              await expectLater(
                AxiomaDatabase.compose(
                  connection: conn,
                  modules: composedModules,
                ),
                throwsStateError,
              );
            } finally {
              await admin.execute(
                'DROP POLICY IF EXISTS ${extraPolicy.name} '
                'ON public.fin_sensitive_item',
              );
            }
          }

          // R3 Major 1: 1-RTT PG prologue literal escaping MUST be invariant
          // under `standard_conforming_strings = off` and
          // `backslash_quote = off`.
          await runtime.execute('SET standard_conforming_strings = off');
          await runtime.execute('SET backslash_quote = off');
          try {
            const trickyActor = r"act\'x\nb\";
            const trickyPersona = r"p\q'r\";
            await runtime.runTx((tx) async {
              final counting = _CountingTxSession(tx);
              await PgTransactionPrologue.apply(
                counting,
                PgTransactionContext(
                  tenantId: org1,
                  orgId: org1,
                  actorId: trickyActor,
                  activePersona: trickyPersona,
                  visibleDirectionIds: const [r'dir\a', "dir'b"],
                  isWrite: true,
                ),
              );
              expect(counting.executeCount, 1);
              final check = await tx.execute(
                'SELECT axioma.current_actor_id(), '
                'axioma.current_active_persona(), '
                "current_setting('axioma.visible_direction_ids', true)",
              );
              expect(check.single, [
                trickyActor,
                trickyPersona,
                r"dir\a,dir'b",
              ]);
            });
          } finally {
            await runtime.execute('SET standard_conforming_strings = on');
            await runtime.execute('SET backslash_quote = safe_encoding');
          }

          // Sandbox write inside own org is blocked on production tables
          // (doc_document, fin_journal_entry) and allowed on studio_packages.
          final sandboxCtx = PgTransactionContext(
            tenantId: org1,
            orgId: org1,
            actorId: actor1,
            activePersona: 'studio_role',
            sandbox: true,
            isWrite: true,
          );
          await expectLater(
            PgTransactionPrologue.runTx(
              runtime,
              sandboxCtx,
              (tx) => tx.execute(
                'INSERT INTO public.fin_journal_entry '
                '(id, created_at, org_id, sequence, group_count, '
                'classification_version, functional_currency) VALUES '
                "('${h.id(51)}', 100, '$org1', 1, 1, 1, 'RUB')",
              ),
            ),
            throwsA(
              isA<pg.ServerException>().having((e) => e.code, 'code', '42501'),
            ),
          );
          await PgTransactionPrologue.runTx(
            runtime,
            sandboxCtx,
            (tx) => tx.execute(
              'INSERT INTO public.studio_packages '
              '(id, org_id, package_key, title, status, created_at, '
              'updated_at) VALUES '
              "('${h.id(52)}', '$org1', 'pkg_sbx', 'Sandbox', 'draft', "
              '100, 100)',
            ),
          );

          // Major 1: financial trigger functions are SECURITY DEFINER owned by
          // axioma_ledger_guard, so balanced cross-direction entries commit
          // even when caller only sees one direction!
          final procRows = await admin.execute(
            'SELECT proname, prosecdef, pg_get_userbyid(proowner)::text '
            'FROM pg_proc '
            "WHERE proname IN ('axioma_fin_append_guard', "
            "'axioma_fin_balance') "
            'ORDER BY proname',
          );
          expect(procRows, hasLength(2));
          for (final r in procRows) {
            expect(r[1], isTrue, reason: '${r[0]} must be SECURITY DEFINER');
            expect(r[2], defaultGuardRole);
          }

          final entryId = h.id(60).toString();
          final line1Id = h.id(61).toString();
          final line2Id = h.id(62).toString();
          await PgTransactionPrologue.runTx(
            runtime,
            PgTransactionContext(
              tenantId: org1,
              orgId: org1,
              actorId: actor1,
              activePersona: 'accountant',
              isWrite: true,
            ),
            (tx) async {
              await tx.execute(
                'INSERT INTO public.fin_journal_entry '
                '(id, created_at, org_id, sequence, group_count, '
                'classification_version, functional_currency) VALUES '
                "('$entryId', 100, '$org1', 10, 1, 1, 'RUB')",
              );
              await tx.execute(
                'INSERT INTO public.fin_journal_line '
                '(id, created_at, org_id, entry_id, side, amount_minor, '
                'base_amount_minor, direction_id) VALUES '
                "('$line1Id', 100, '$org1', '$entryId', 'debit', 1000, 1000, "
                "'dir-a'), "
                "('$line2Id', 100, '$org1', '$entryId', 'credit', 1000, 1000, "
                "'dir-b')",
              );
              // Restrict caller's visible directions to dir-a ONLY before
              // COMMIT fires deferred `fin_balance`. Caller sees 1 leg, while
              // `axioma_fin_balance` (owned by axioma_ledger_guard) sees BOTH!
              await tx.execute(
                "SELECT set_config('axioma.visible_direction_ids', 'dir-a', "
                'true)',
              );
              final callerVisible = await tx.execute(
                'SELECT id FROM public.fin_journal_line '
                "WHERE entry_id = '$entryId'",
              );
              expect(callerVisible, hasLength(1));
            },
          );

          // Blocker 2 / Major 1: PgTransactionPrologue binds statement_timeout
          // + all 8 GUCs + shared org lock in ONE single network exchange
          // (1-RTT), and sets statement_timeout BEFORE waiting on
          // pg_advisory_xact_lock_shared on BOTH direct and Drift paths.
          await runtime.runTx((tx) async {
            final counting = _CountingTxSession(tx);
            await PgTransactionPrologue.apply(
              counting,
              PgTransactionContext(
                tenantId: org1,
                orgId: org1,
                actorId: actor1,
                activePersona: 'writer',
                isWrite: true,
                statementTimeout: const Duration(milliseconds: 250),
              ),
            );
            expect(
              counting.executeCount,
              1,
              reason: 'Prologue must execute in 1 single network round-trip',
            );
            final st = await tx.execute('SHOW statement_timeout');
            expect(st.single.first, '250ms');
          });
          final lockHeld = Completer<void>();
          final releaseLock = Completer<void>();
          final holder = locker.runTx((tx) async {
            await tx.execute(
              pg.Sql.named(
                "SELECT pg_advisory_xact_lock(hashtextextended('org:' || @org, "
                '0))',
              ),
              parameters: {'org': org1},
            );
            lockHeld.complete();
            await releaseLock.future;
          });
          await lockHeld.future;
          try {
            await expectLater(
              PgTransactionPrologue.runTx(
                runtime,
                PgTransactionContext(
                  tenantId: org1,
                  orgId: org1,
                  actorId: actor1,
                  activePersona: 'writer',
                  isWrite: true,
                  statementTimeout: const Duration(milliseconds: 120),
                ),
                (tx) => tx.execute('SELECT 1'),
              ),
              throwsA(
                isA<pg.ServerException>().having(
                  (e) => e.code,
                  'code',
                  '57014',
                ),
              ),
            );
            // Drift working path also enforces 1-RTT statement_timeout before
            // advisory lock wait!
            await expectLater(
              PgTransactionPrologue.withContext(
                PgTransactionContext(
                  tenantId: org1,
                  orgId: org1,
                  actorId: actor1,
                  activePersona: 'writer',
                  isWrite: true,
                  statementTimeout: const Duration(milliseconds: 120),
                ),
                () => dbPreserved
                    .forOrganization(h.orgA)
                    .transaction(() async {}),
              ),
              throwsA(
                isA<pg.ServerException>().having(
                  (e) => e.code,
                  'code',
                  '57014',
                ),
              ),
            );
          } finally {
            releaseLock.complete();
            await holder;
          }

          // Standard SDK OrgDataAccess.transaction holds shared org:<id> lock
          // so exclusive migration lock cannot acquire until writer finishes.
          final host = dbPreserved.forOrganization(h.orgA);
          await host.transaction(() async {
            final tryExclusive = await locker.execute(
              pg.Sql.named(
                'SELECT pg_try_advisory_xact_lock('
                " hashtextextended('org:' || @org, 0))",
              ),
              parameters: {'org': org1},
            );
            expect(
              tryExclusive.single.first,
              isFalse,
              reason: 'Exclusive org lock must wait for active SDK writer',
            );
          });

          // AuthorizedDataAccess transaction binds axioma.actor_id via 8-GUC
          // prologue (not only axioma.user_id).
          final pdp = authz.Pdp(
            [const authz.Ability('doc.document.read', 'doc.document')],
            clock: () => 100,
            newRef: () => h.id(70).toString(),
          );
          final subject = Subject(actor1, org1, const ['reader']);
          pdp
            ..putRole(authz.Role('reader', {'doc.document.read': []}))
            ..putSubject(subject);
          final authorized = host.authorized(
            RepositoryReadAuthorization(
              authz: pdp,
              subject: subject,
              context: AuthzContext(
                attrs: const {'active_persona': 'auditor_role'},
              ),
              auditRead: (_) async {},
            ),
          );
          await authorized.transaction(() async {
            // Read inside authorized transaction completes with actor_id bound.
            final docs = await authorized.documents.list(
              Pagination(limit: 5),
            );
            expect(docs.isOk, isTrue);
          });
        } finally {
          await locker.close();
          await runtime.close();
          await admin.close();
        }
      } finally {
        await fixture.close();
      }
    },
    tags: const ['pg'],
  );
}
