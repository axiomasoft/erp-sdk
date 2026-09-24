import 'dart:io';
import 'dart:math';
import 'package:postgres/postgres.dart';
import 'package:sp12_rls/catalog_diff.dart';
import 'package:sp12_rls/compiler.dart';
import 'package:sp12_rls/corpus.dart';
import 'package:sp12_rls/fixture.dart';
import 'package:sp12_rls/model.dart';
import 'package:test/test.dart';

void main() {
  late Fixture f;
  late Corpus corpus;
  setUpAll(() async {
    corpus = Corpus(0xA210);
    f = await Fixture.open(corpus);
  });
  tearDownAll(() async => f.close());
  test(
    'R1/R2 exact subset and superset property: 40 subjects x 3000 rows',
    () async {
      var exact = 0, superset = 0, extra = 0;
      for (final s in corpus.subjects) {
        for (final t in tables) {
          final visible = await f.asSubject(
            s,
            (tx) async => (await tx.execute(
              'SELECT id FROM actual.${t.name}',
            )).map((r) => r[0]).toSet(),
          );
          final action = '${t.type}.read',
              sources = corpus.access['${s.orgId}/${s.id}']!['${t.type}.read']!;
          final isExact = sources.every(
            (s) => s.conditions.every((c) => exactSql(c.$2) != null),
          );
          for (final row in corpus.rows[t.name]!) {
            final d = decide(
              s,
              Ability(action, t.type),
              row,
              const AuthzContext(),
              sources,
            );
            final pdp = d.effect == Effect.allow,
                rls = visible.contains(row.id);
            final why =
                'seed=${corpus.seed}; subject=${s.orgId}/${s.id}; row=${row.id}:${row.attrs}; PDP=$pdp RLS=$rls; trace=${d.trace.entries}';
            if (row.orgId != s.orgId) expect(rls, isFalse, reason: why);
            expect(!pdp || rls, isTrue, reason: why);
            if (isExact) {
              expect(rls, pdp, reason: why);
              exact++;
            } else {
              superset++;
              if (rls && !pdp) extra++;
            }
          }
        }
      }
      expect(extra, greaterThan(0));
      print(
        'seed=${corpus.seed} exact=$exact superset=$superset intentional extras=$extra',
      );
    },
  );
  test('random seed property exercises new row attributes', () async {
    final seed =
        int.tryParse(Platform.environment['SP12_RANDOM_SEED'] ?? '') ??
        Random.secure().nextInt(1 << 30);
    final random = Random(seed);
    print('random seed=$seed');
    for (var i = 0; i < 80; i++) {
      final s = corpus.subjects[random.nextInt(40)];
      final owner = 'u${random.nextInt(20)}',
          state = random.nextBool() ? 'draft' : 'posted',
          cc = 'c${random.nextInt(3)}',
          org = 'o${random.nextInt(2)}';
      await f.db.execute(
        Sql.named(
          'UPDATE actual.doc_document SET org_id=@org,created_by=@owner,state=@state,cost_center=@cc WHERE id=@id',
        ),
        parameters: {
          'org': org,
          'owner': owner,
          'state': state,
          'cc': cc,
          'id': 'r0',
        },
      );
      final row = ResourceRef('doc.document', 'r0', org, {
        'created_by': owner,
        'state': state,
        'cost_center': cc,
        'amount_minor': 0,
      });
      final allow =
          decide(
            s,
            const Ability('doc.document.read', 'doc.document'),
            row,
            const AuthzContext(),
            corpus.access['${s.orgId}/${s.id}']!['doc.document.read']!,
          ).effect ==
          Effect.allow;
      final visible = await f.asSubject(
        s,
        (tx) async => (await tx.execute(
          "SELECT id FROM actual.doc_document WHERE id='r0'",
        )).isNotEmpty,
      );
      expect(!allow || visible, isTrue, reason: 'seed=$seed iteration=$i');
    }
  });
  test(
    'R3/R4 executable CI gate catches added, removed, altered policies and flags',
    () async {
      Future<int> gate() async => (await Process.run(
        Platform.resolvedExecutable,
        ['run', 'bin/ci_diff.dart', f.name],
      )).exitCode;
      expect(await gate(), 0);
      for (final mutation in [
        'CREATE POLICY hand_made ON actual.doc_document USING (true)',
        'DROP POLICY axg_tenant ON actual.doc_document',
        'ALTER POLICY axg_tenant ON actual.doc_document WITH CHECK (true)',
        'ALTER TABLE actual.doc_document NO FORCE ROW LEVEL SECURITY',
        'ALTER TABLE actual.doc_document DISABLE ROW LEVEL SECURITY',
      ]) {
        await f.db.execute('BEGIN');
        await f.db.execute(mutation);
        expect(
          await matchesCatalog(f.db, 'expected', 'actual'),
          isFalse,
          reason: mutation,
        );
        await f.db.execute('ROLLBACK');
      }
      await f.db.execute(
        'CREATE POLICY hand_made ON actual.doc_document USING (true)',
      );
      expect(await gate(), 1);
      await f.db.execute('DROP POLICY hand_made ON actual.doc_document');
      await f.db.execute('DROP POLICY axg_read ON actual.doc_document');
      expect(await gate(), 1);
      final statement = compileRls('actual', corpus.access).firstWhere(
        (s) =>
            s.startsWith('CREATE POLICY axg_read ON "actual"."doc_document"'),
      );
      await f.db.execute(statement);
      expect(await gate(), 0);
    },
  );
  test('R5 actual non-superuser owner bypass requires FORCE', () async {
    final s = corpus.subjects[7];
    final forced = await f.asSubject(
      s,
      (tx) => tx.execute('SELECT org_id FROM actual.doc_document'),
      asOwner: true,
    );
    expect(forced, isNotEmpty);
    expect(forced.every((r) => r[0] == s.orgId), isTrue);
    await f.db.execute(
      'ALTER TABLE actual.doc_document NO FORCE ROW LEVEL SECURITY',
    );
    try {
      final bypass = await f.asSubject(
        s,
        (tx) => tx.execute('SELECT org_id FROM actual.doc_document'),
        asOwner: true,
      );
      expect(bypass.any((r) => r[0] != s.orgId), isTrue);
    } finally {
      await f.db.execute(
        'ALTER TABLE actual.doc_document FORCE ROW LEVEL SECURITY',
      );
    }
  });
  test(
    'R6 missing, reset and unknown identity fail closed; LOCAL cannot leak',
    () async {
      expect(
        await f.app.execute('SELECT id FROM actual.doc_document'),
        isEmpty,
      );
      await f.asSubject(
        corpus.subjects[7],
        (tx) => tx.execute('SELECT id FROM actual.doc_document'),
      );
      expect(
        await f.app.execute('SELECT id FROM actual.doc_document'),
        isEmpty,
      );
      expect(
        await f.asSubject(
          Subject('unknown', 'o0', []),
          (tx) => tx.execute('SELECT id FROM actual.doc_document'),
        ),
        isEmpty,
      );
    },
  );
  test(
    'R7 tenant and ownership WITH CHECK on INSERT/UPDATE; DELETE filters',
    () async {
      final broad = corpus.subjects[7], narrow = corpus.subjects.first;
      await f.asSubject(
        broad,
        (tx) => tx.execute(
          "INSERT INTO actual.doc_document VALUES ('new','o0','u0','c0','draft',10)",
        ),
      );
      for (final sql in [
        "INSERT INTO actual.doc_document VALUES ('bad','o1','u0','c0','draft',10)",
        "UPDATE actual.doc_document SET org_id='o1' WHERE id='new'",
      ]) {
        await expectLater(
          f.asSubject(broad, (tx) => tx.execute(sql)),
          throwsA(
            isA<ServerException>().having((e) => e.code, 'sqlstate', '42501'),
          ),
        );
      }
      await expectLater(
        f.asSubject(
          narrow,
          (tx) => tx.execute(
            "UPDATE actual.doc_document SET created_by='u5' WHERE id='new'",
          ),
        ),
        throwsA(isA<ServerException>()),
      );
      expect(
        (await f.asSubject(
          Subject('unknown', 'o0', []),
          (tx) => tx.execute("DELETE FROM actual.doc_document WHERE id='new'"),
        )).affectedRows,
        0,
      );
      expect(
        (await f.asSubject(
          narrow,
          (tx) => tx.execute("DELETE FROM actual.doc_document WHERE id='new'"),
        )).affectedRows,
        1,
      );
    },
  );
  test(
    'policy dictionary, total missing operands and unsafe SQL identifiers',
    () {
      expect(
        () => Policy('bad', 'ability', 'a', const Attr('env.deploy')),
        throwsArgumentError,
      );
      final bag = AttrBag(
        Subject('u', 'o', []),
        const ResourceRef('doc.document', 'r', 'o'),
        const AuthzContext(),
      );
      expect(
        const Not(Binary('eq', Attr('resource.state'), Lit('draft'))).eval(bag),
        isNull,
      );
      expect(bag.warnings, isNotEmpty);
      expect(() => identifier('table; DROP TABLE x'), throwsArgumentError);
      expect(widen(const Not(limit)), 'TRUE');
    },
  );
  test(
    'policy targets bind per source and broad sources remain disjunctive',
    () {
      final s = Subject('u', 'o', []);
      const a = Ability('doc.document.read', 'doc.document');
      final policies = [
        Policy('owner', 'role', 'employee', ownership),
        Policy('state', 'resource_type', 'doc.document', draft),
        Policy(
          'audit',
          'ability',
          a.key,
          const Lit(true),
          obligation: 'auditRead',
        ),
      ];
      final sources = [
        SourceEntry('narrow', 'employee', []),
        SourceEntry('broad', 'accountant', []),
      ];
      final compiled = compileSources(s, a, sources, policies);
      final d = decide(
        s,
        a,
        const ResourceRef('doc.document', 'r', 'o', {
          'created_by': 'other',
          'state': 'draft',
        }),
        const AuthzContext(),
        compiled,
      );
      expect(d.effect, Effect.allow);
      expect(d.obligations.map((o) => o.kind), ['auditRead']);
      final reversed = decide(
        s,
        a,
        const ResourceRef('doc.document', 'r', 'o', {
          'created_by': 'other',
          'state': 'draft',
        }),
        const AuthzContext(),
        compileSources(s, a, sources.reversed, policies.reversed),
      );
      expect(reversed.trace.hash, d.trace.hash);
      expect(
        decide(
          s,
          a,
          const ResourceRef('doc.document', 'r', 'o', {'state': 'posted'}),
          const AuthzContext(),
          compiled,
        ).effect,
        Effect.deny,
      );
    },
  );
}
