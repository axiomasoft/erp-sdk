// Data-owned RLS, dialect parity & crypto-prologue end-to-end tests.
// ignore_for_file: axioma_lints/axioma_no_raw_sql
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
      expect(
        disposable,
        isNotNull,
        reason: 'Local Postgres fixture on 127.0.0.1:55452 must be available',
      );
      final conn = disposable!.connection;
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
        verifySqliteTemporalSemantics(sqlitePath);

        if (disposablePg != null) {
          final pgDb = await AxiomaDatabase.compose(
            connection: disposablePg.connection,
            modules: modules,
          );
          await pgDb.close();
          await verifyPostgresTemporalSemantics(disposablePg.connection);
        }
      } finally {
        await disposablePg?.dispose();
        if (dir.existsSync()) await dir.delete(recursive: true);
      }
    },
  );

  test('4. SqliteMcCipherPrologue fails closed on all 3 barriers', () {
    final key = 'a' * 64;
    final prologue = SqliteMcCipherPrologue(hexKey: key);

    // Invalid key rejected immediately.
    expect(() => SqliteMcCipherPrologue(hexKey: 'short'), throwsArgumentError);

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
}
