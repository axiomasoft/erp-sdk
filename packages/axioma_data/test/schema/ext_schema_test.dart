import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:postgres/postgres.dart' as pg;
import 'package:sqlite3/sqlite3.dart' as sqlite_native;
import 'package:test/test.dart';

import '../support/harness.dart';

void main() {
  group('ExtSchemaModule & DdlPolicy validation', () {
    test(
      'DdlPolicy accepts ExtSchemaModule with 0 Foreign table errors and '
      'validates ext_identity_link / ext_identity_alias metadata',
      () {
        const policy = DdlPolicy();
        final ext = ExtSchemaModule();
        expect(
          () => policy.validateComposition([
            RefSchemaModule(),
            CoreSchemaModule(),
            ext,
          ]),
          returnsNormally,
        );

        final link = ext.tables.firstWhere(
          (t) => t.name == 'ext_identity_link',
        );
        expect(link.tenant, isTrue);
        expect(
          link.columns.map((c) => c.name),
          containsAll([
            'id',
            'org_id',
            'external_system',
            'entity_kind',
            'external_id',
            'external_bigint_id',
            'internal_ulid',
            'valid_to',
            'superseded_by_link_id',
            'created_at',
          ]),
        );

        final uq = link.indexes.firstWhere(
          (i) => i.name == 'ext_identity_link_uq',
        );
        expect(uq.unique, isTrue);
        expect(uq.columns, [
          'org_id',
          'external_system',
          'entity_kind',
          'external_id',
        ]);
        expect(uq.whereIsNull, 'superseded_by_link_id');

        final successorFk = link.references.firstWhere(
          (r) => r.table == 'ext_identity_link',
        );
        expect(successorFk.columns, ['org_id', 'superseded_by_link_id']);
        expect(successorFk.targetColumns, ['org_id', 'id']);
        expect(successorFk.deferrableInitiallyDeferred, isTrue);

        final alias = ext.tables.firstWhere(
          (t) => t.name == 'ext_identity_alias',
        );
        expect(alias.tenant, isTrue);
        expect(
          alias.columns.map((c) => c.name),
          containsAll([
            'id',
            'org_id',
            'external_system',
            'entity_kind',
            'absorbed_external_id',
            'survivor_external_id',
            'effective_from',
            'created_at',
          ]),
        );

        // Rejects unknown or unsafe whereIsNull column in DdlPolicy.
        expect(
          () => policy.validateTable(
            SchemaTable(
              name: 'ext_bad_idx',
              columns: [const SchemaColumn('id', StorageType.text)],
              indexes: [
                SchemaIndex(
                  'ext_bad_idx_uq',
                  ['id'],
                  unique: true,
                  whereIsNull: 'missing_col',
                ),
              ],
            ),
            {'ext_'},
          ),
          throwsStateError,
        );
        expect(
          () => policy.validateTable(
            SchemaTable(
              name: 'ext_bad_ident',
              columns: [const SchemaColumn('id', StorageType.text)],
              indexes: [
                SchemaIndex(
                  'ext_bad_ident_uq',
                  ['id'],
                  unique: true,
                  whereIsNull: 'bad; DROP TABLE x',
                ),
              ],
            ),
            {'ext_'},
          ),
          throwsArgumentError,
        );
      },
    );
  });

  for (final entry in {
    'sqlite': Fixture.sqlite,
    'postgres': Fixture.postgres,
  }.entries) {
    group('ext_identity_link & ext_identity_alias [${entry.key}]', () {
      late Fixture fixture;
      setUp(() async {
        fixture = await entry.value();
        await fixture.open();
      });
      tearDown(() => fixture.close());

      test(
        'enforces active uniqueness, deferred same-tx supersede, cross-org '
        'COMMIT rejection, history, and tenant isolation',
        () async {
          const sharedUuidV7 = '01938f1c-4a2b-7c3d-8e9f-0123456789ab';
          final sharedBigintId = int.parse('9007199254740999');
          final ulidA1 = id(101).toString();
          final ulidA2 = id(102).toString();
          final ulidB1 = id(103).toString();

          final linkA1 = id(201).toString();
          final linkA2 = id(202).toString();
          final linkA3 = id(203).toString();
          final linkB1 = id(204).toString();
          final aliasA1 = id(301).toString();
          final aliasB1 = id(302).toString();

          final runner = _SqlTestRunner(fixture);

          // 1. Insert active link in orgA; duplicate active row must fail.
          await runner.runTx(orgA, (exec) async {
            await exec(
              'INSERT INTO ext_identity_link '
              '(id, org_id, external_system, entity_kind, external_id, '
              'external_bigint_id, internal_ulid, valid_to, '
              'superseded_by_link_id, created_at) '
              'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
              [
                linkA1,
                orgA.value.toString(),
                'CRM_EXTERNAL',
                'counterparty',
                sharedUuidV7,
                sharedBigintId,
                ulidA1,
                null,
                null,
                1000,
              ],
            );
          });

          await expectLater(
            runner.runTx(orgA, (exec) async {
              await exec(
                'INSERT INTO ext_identity_link '
                '(id, org_id, external_system, entity_kind, external_id, '
                'external_bigint_id, internal_ulid, valid_to, '
                'superseded_by_link_id, created_at) '
                'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
                [
                  linkA2,
                  orgA.value.toString(),
                  'CRM_EXTERNAL',
                  'counterparty',
                  sharedUuidV7,
                  sharedBigintId,
                  ulidA2,
                  null,
                  null,
                  1001,
                ],
              );
            }),
            throwsA(anything),
          );

          // 2. Replace binding in ONE transaction: first set
          // superseded_by_link_id on old row, then insert new row.
          await runner.runTx(orgA, (exec) async {
            await exec(
              'UPDATE ext_identity_link '
              'SET superseded_by_link_id = ?, valid_to = ? '
              'WHERE id = ? AND org_id = ?',
              [linkA2, 2000, linkA1, orgA.value.toString()],
            );
            await exec(
              'INSERT INTO ext_identity_link '
              '(id, org_id, external_system, entity_kind, external_id, '
              'external_bigint_id, internal_ulid, valid_to, '
              'superseded_by_link_id, created_at) '
              'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
              [
                linkA2,
                orgA.value.toString(),
                'CRM_EXTERNAL',
                'counterparty',
                sharedUuidV7,
                sharedBigintId,
                ulidA2,
                null,
                null,
                2000,
              ],
            );
          });

          // 3. Independent active row in orgB with identical UUIDv7 & bigint.
          await runner.runTx(orgB, (exec) async {
            await exec(
              'INSERT INTO ext_identity_link '
              '(id, org_id, external_system, entity_kind, external_id, '
              'external_bigint_id, internal_ulid, valid_to, '
              'superseded_by_link_id, created_at) '
              'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
              [
                linkB1,
                orgB.value.toString(),
                'CRM_EXTERNAL',
                'counterparty',
                sharedUuidV7,
                sharedBigintId,
                ulidB1,
                null,
                null,
                2001,
              ],
            );
          });

          // 4. Cross-org successor reference (orgA row pointing to orgB link)
          // must be rejected at COMMIT.
          await expectLater(
            runner.runTx(orgA, (exec) async {
              await exec(
                'INSERT INTO ext_identity_link '
                '(id, org_id, external_system, entity_kind, external_id, '
                'external_bigint_id, internal_ulid, valid_to, '
                'superseded_by_link_id, created_at) '
                'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
                [
                  linkA3,
                  orgA.value.toString(),
                  'CRM_EXTERNAL',
                  'counterparty',
                  '01938f1c-4a2b-7c3d-8e9f-000000000003',
                  null,
                  ulidA1,
                  2002,
                  linkB1,
                  2002,
                ],
              );
            }),
            throwsA(anything),
          );

          // 5. History (superseded + active) and orgB isolation remain intact.
          final orgARows = await fixture.raw(
            'SELECT id, internal_ulid, superseded_by_link_id '
            'FROM ext_identity_link ORDER BY created_at',
            orgA,
          );
          expect(
            orgARows
                .where((r) => r['id'] == linkA1)
                .single['superseded_by_link_id'],
            linkA2,
          );
          expect(
            orgARows
                .where((r) => r['id'] == linkA2)
                .single['superseded_by_link_id'],
            isNull,
          );
          expect(orgARows.where((r) => r['id'] == linkA3), isEmpty);

          final orgBRows = await fixture.raw(
            'SELECT id, org_id, external_id, external_bigint_id, internal_ulid '
            'FROM ext_identity_link '
            "WHERE external_id = '$sharedUuidV7'",
            orgB,
          );
          if (entry.key == 'postgres') {
            expect(orgBRows, hasLength(1));
            expect(orgBRows.single['id'], linkB1);
          } else {
            // SQLite has no RLS; both orgA (2 rows) and orgB (1 row) exist.
            expect(orgBRows, hasLength(3));
          }

          // 6. ext_identity_alias stores merge alias per org cleanly.
          await runner.runTx(orgA, (exec) async {
            await exec(
              'INSERT INTO ext_identity_alias '
              '(id, org_id, external_system, entity_kind, '
              'absorbed_external_id, survivor_external_id, effective_from, '
              'created_at) '
              'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
              [
                aliasA1,
                orgA.value.toString(),
                'CRM_EXTERNAL',
                'counterparty',
                '01938f1c-4a2b-7c3d-8e9f-999999999999',
                sharedUuidV7,
                2500,
                2500,
              ],
            );
          });
          await runner.runTx(orgB, (exec) async {
            await exec(
              'INSERT INTO ext_identity_alias '
              '(id, org_id, external_system, entity_kind, '
              'absorbed_external_id, survivor_external_id, effective_from, '
              'created_at) '
              'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
              [
                aliasB1,
                orgB.value.toString(),
                'CRM_EXTERNAL',
                'counterparty',
                '01938f1c-4a2b-7c3d-8e9f-999999999999',
                sharedUuidV7,
                2500,
                2500,
              ],
            );
          });
        },
        tags: [if (entry.key == 'postgres') 'pg' else 'sqlite'],
      );
    });
  }
}

final class _SqlTestRunner {
  _SqlTestRunner(this.fixture);
  final Fixture fixture;

  Future<void> runTx(
    OrgId org,
    Future<void> Function(
      Future<void> Function(String sqlWithQuestionMarks, List<Object?> args)
      exec,
    )
    body,
  ) async {
    final conn = fixture.connection;
    if (conn is SqliteFileConnection) {
      final db = sqlite_native.sqlite3.open(conn.path)
        ..execute('PRAGMA foreign_keys = ON')
        ..execute('BEGIN');
      try {
        await body((sql, args) async {
          db.execute(sql, args);
        });
        db.execute('COMMIT');
      } on Object {
        try {
          db.execute('ROLLBACK');
        } on Object {
          // Ignore rollback errors after failed statement/commit.
        }
        rethrow;
      } finally {
        db.close();
      }
      return;
    }

    final pgConn = conn as PostgresConnection;
    final client = await pg.Connection.open(
      pg.Endpoint(
        host: pgConn.host,
        port: pgConn.port,
        database: pgConn.database,
        username: pgConn.username,
        password: pgConn.password,
      ),
      settings: const pg.ConnectionSettings(sslMode: pg.SslMode.disable),
    );
    try {
      if (pgConn.runtimeRole != null) {
        await client.execute('SET ROLE "${pgConn.runtimeRole}"');
      }
      await client.runTx((tx) async {
        await tx.execute(
          pg.Sql.named("SELECT set_config('axioma.org_id', @org, true)"),
          parameters: {'org': org.value.toString()},
        );
        await body((sql, args) async {
          var index = 0;
          final pgSql = sql.replaceAllMapped(
            RegExp(r'\?'),
            (_) => '\$${++index}',
          );
          await tx.execute(pgSql, parameters: args);
        });
      });
    } finally {
      await client.close();
    }
  }
}
