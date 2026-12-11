import 'dart:convert';
import 'package:sp2_namespace/src/database.dart';
import 'package:sp2_namespace/src/namespace_isolator.dart';
import 'package:test/test.dart';
import 'support/databases.dart';

Future<void> seed(NamespaceIsolator scope) async {
  for (final org in ['a', 'b']) {
    await scope.inOrg(org, (s) async {
      await s.addAccount('$org-account', '$org name');
      await s.addDocument('$org-document', '$org-account', 100);
      await s.addDocument('shared-id', '$org-account', 9007199254740993);
    });
  }
}

Future<String> transcript(NamespaceIsolator scope) async {
  await seed(scope);
  final result = <Object>[];
  for (final org in ['a', 'b', 'a']) {
    await scope.inOrg(org, (s) async {
      result.add(await s.changeAmount('$org-document', -57));
      result.add((await s.documents()).map((d) => d.toJson()).toList());
    });
  }
  return jsonEncode(result);
}

void main() {
  for (final dialect in ['sqlite', 'postgres']) {
    group(dialect, () {
      late TestDatabase fixture;
      late NamespaceIsolator scope;
      setUp(() async {
        fixture = await (dialect == 'sqlite'
            ? TestDatabase.sqlite()
            : TestDatabase.postgres());
        scope = NamespaceIsolator(fixture.db);
        await seed(scope);
      });
      tearDown(() => fixture.close());

      test(
        'cross-org reads, updates and deletes cannot reach foreign rows',
        () async {
          await scope.inOrg('a', (s) async {
            expect(await s.documents(id: 'b-document'), isEmpty);
            expect(await s.changeAmount('b-document', 0), 0);
            expect(await s.removeDocument('b-document'), 0);
            expect(await s.changeAmount('shared-id', 7), 1);
          });
          await scope.inOrg('b', (s) async {
            expect(
              (await s.documents(id: 'shared-id')).single.amountMinor,
              9007199254740993,
            );
            expect(
              (await s.documents(id: 'b-document')).single.amountMinor,
              100,
            );
          });
        },
      );

      test('cross-org reference rejected by composite FK', () async {
        await expectLater(
          scope.inOrg('a', (s) => s.addDocument('bad', 'b-account', 1)),
          throwsA(isA<Exception>()),
        );
        await scope.inOrg(
          'a',
          (s) async => expect(await s.documents(id: 'bad'), isEmpty),
        );
      });

      test('org_id is required at database boundary', () async {
        await expectLater(
          scope.inOrg(
            'a',
            (_) => fixture.db.customStatement(
              "INSERT INTO accounts (org_id, id, name) VALUES (NULL, 'bad', 'bad')",
            ),
          ),
          throwsA(isA<Exception>()),
        );
      });

      test('rollback, scope lifetime and empty identity', () async {
        TenantStore? escaped;
        await expectLater(
          scope.inOrg('a', (s) async {
            escaped = s;
            await s.addDocument('rollback', 'a-account', 9);
            throw StateError('abort');
          }),
          throwsStateError,
        );
        expect(() => escaped!.documents(), throwsStateError);
        expect(
          () => scope.inOrg(' ', (s) => s.documents()),
          throwsArgumentError,
        );
        await scope.inOrg(
          'a',
          (s) async => expect(await s.documents(id: 'rollback'), isEmpty),
        );
      });

      test('overlapping org tasks keep separate scopes', () async {
        final results = await Future.wait(
          List.generate(12, (i) {
            final org = i.isEven ? 'a' : 'b';
            return scope.inOrg(org, (s) async {
              await Future<void>.delayed(Duration.zero);
              return (await s.documents()).every((d) => d.orgId == org);
            });
          }),
        );
        expect(results, everyElement(isTrue));
      });

      test('nested scope cannot replace transaction-local org', () async {
        await scope.inOrg('a', (s) async {
          expect(
            () => scope.inOrg('b', (other) => other.documents()),
            throwsStateError,
          );
          expect((await s.documents()).every((d) => d.orgId == 'a'), isTrue);
        });
      });

      if (dialect == 'postgres') {
        test(
          'RLS protects unscoped reads/writes and clears GUC on commit/rollback',
          () async {
            final db = fixture.db;
            final roles = await db
                .customSelect(
                  'SELECT rolsuper, rolbypassrls FROM pg_roles WHERE rolname = current_user',
                )
                .getSingle();
            expect(roles.read<bool>('rolsuper'), isFalse);
            expect(roles.read<bool>('rolbypassrls'), isFalse);
            expect(await db.select(db.documents).get(), isEmpty);
            await scope.inOrg('a', (_) async {
              final rows = await db.select(db.documents).get();
              expect(rows, hasLength(2));
              expect(rows.every((r) => r.orgId == 'a'), isTrue);
            });
            expect(await db.select(db.documents).get(), isEmpty);
            await expectLater(
              scope.inOrg(
                'a',
                (_) => db
                    .into(db.accounts)
                    .insert(
                      AccountsCompanion.insert(
                        orgId: 'b',
                        id: 'injected',
                        name: 'bad',
                      ),
                    ),
              ),
              throwsA(isA<Exception>()),
            );
            expect(await db.select(db.documents).get(), isEmpty);
            await expectLater(
              db
                  .into(db.accounts)
                  .insert(
                    AccountsCompanion.insert(
                      orgId: 'a',
                      id: 'no-scope',
                      name: 'bad',
                    ),
                  ),
              throwsA(isA<Exception>()),
            );
          },
        );
      }
    });
  }

  test(
    'identical operation transcript, byte-for-byte across dialects',
    () async {
      final sqlite = await TestDatabase.sqlite();
      late String sqliteResult;
      try {
        sqliteResult = await transcript(NamespaceIsolator(sqlite.db));
      } finally {
        await sqlite.close();
      }
      final postgres = await TestDatabase.postgres();
      addTearDown(postgres.close);
      expect(sqliteResult, await transcript(NamespaceIsolator(postgres.db)));
    },
  );
}
