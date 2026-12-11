// Keep independently inspectable setup and mutation steps in security tests.
@Tags(['pg'])
library;

import 'dart:io';
import 'package:axioma_authz/axioma_authz.dart';
import 'package:axioma_authz/src/pdp/decision.dart';
import 'package:axioma_data/rls_tools.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'corpus.dart';
import 'fixture.dart';

void main() {
  late Fixture fixture;
  late Corpus corpus;
  setUpAll(() async {
    corpus = Corpus(0xA210);
    fixture = await Fixture.open(corpus);
  });
  tearDownAll(() async => fixture.close());
  test(
    'R1/R2/R8 E1–E3/E5: 40 subjects x 3000 rows, org-wide superset',
    () async {
      var comparisons = 0;
      var extras = 0;
      for (final subject in corpus.subjects) {
        for (final table in tables) {
          final visible = await fixture.asSubject(
            subject,
            (tx) async => (await tx.execute(
              'SELECT id FROM actual.${table.name}',
            )).map((r) => r[0]).toSet(),
          );
          final action = '${table.type}.read';
          for (final row in corpus.rows[table.name]!) {
            final d = decide(
              subject,
              Ability(action, table.type),
              row,
              AuthzContext(),
              corpus.access['${subject.orgId}/${subject.id}']![action]!,
              action: action,
              ref: 'test',
            );
            final allowed = d.effect == Effect.allow;
            final seen = visible.contains(row.id);
            final why =
                'seed=${corpus.seed} '
                'subject=${subject.id}/${subject.orgId} row=${row.id} '
                'reason=${d.reason}';
            expect(!allowed || seen, isTrue, reason: why);
            if (row.orgId != subject.orgId) expect(seen, isFalse, reason: why);
            if (seen && !allowed) extras++;
            comparisons++;
          }
        }
      }
      expect(comparisons, 120000);
      expect(extras, greaterThan(0));
      stdout.writeln(
        'seed=${corpus.seed}; comparisons=$comparisons; intentional '
        'supersets=$extras',
      );
    },
  );
  test(
    'R3/R4 M7/M8 executable CI-diff and M3 omitted-check metadata',
    () async {
      Future<int> gate() async => (await Process.run(
        Platform.resolvedExecutable,
        ['run', 'bin/rls_ci_diff.dart', fixture.name],
      )).exitCode;
      expect(await gate(), 0);
      await fixture.db.execute(
        'CREATE POLICY hand_made ON actual.doc_document USING (true)',
      );
      expect(await gate(), 1);
      await fixture.db.execute('DROP POLICY hand_made ON actual.doc_document');
      await fixture.db.execute(
        'DROP POLICY axg_scope_select ON actual.doc_document',
      );
      expect(await gate(), 1);
      await fixture.db.execute(
        compileRls(
          'actual',
          corpus.access,
          appRole: fixture.appRole,
        ).firstWhere(
          (s) => s.startsWith(
            'CREATE POLICY axg_scope_select ON "actual"."doc_document"',
          ),
        ),
      );
      expect(await gate(), 0);
      for (final mutation in [
        'ALTER POLICY axg_tenant ON actual.doc_document WITH CHECK (true)',
        'ALTER TABLE actual.doc_document NO FORCE ROW LEVEL SECURITY',
        'ALTER TABLE actual.doc_document DISABLE ROW LEVEL SECURITY',
      ]) {
        await fixture.db.execute('BEGIN');
        try {
          await fixture.db.execute(mutation);
          expect(
            await matchesCatalog(fixture.db, 'expected', 'actual'),
            isFalse,
            reason: mutation,
          );
        } finally {
          await fixture.db.execute('ROLLBACK');
        }
      }
    },
  );
  test('R5 M1 actual owner requires FORCE', () async {
    final subject = corpus.subjects[7];
    final forced = await fixture.asSubject(
      subject,
      (tx) => tx.execute('SELECT org_id FROM actual.doc_document'),
      asOwner: true,
    );
    expect(forced, isNotEmpty);
    expect(forced.every((r) => r[0] == subject.orgId), isTrue);
    await fixture.db.execute(
      'ALTER TABLE actual.doc_document NO FORCE ROW LEVEL SECURITY',
    );
    try {
      final leaked = await fixture.asSubject(
        subject,
        (tx) => tx.execute('SELECT org_id FROM actual.doc_document'),
        asOwner: true,
      );
      expect(leaked.any((r) => r[0] != subject.orgId), isTrue);
    } finally {
      await fixture.db.execute(
        'ALTER TABLE actual.doc_document FORCE ROW LEVEL SECURITY',
      );
    }
  });
  test('R6 M12 transaction-local GUC, empty and missing context', () async {
    expect(
      await fixture.app.execute('SELECT id FROM actual.doc_document'),
      isEmpty,
    );
    expect(
      await fixture.asSubject(
        corpus.subjects[7],
        (tx) => tx.execute('SELECT id FROM actual.doc_document'),
      ),
      isNotEmpty,
    );
    expect(
      await fixture.app.execute('SELECT id FROM actual.doc_document'),
      isEmpty,
    );
    await fixture.app.runTx((tx) async {
      await tx.execute("SELECT set_config('axioma.org_id','',true)");
      expect(await tx.execute('SELECT id FROM actual.doc_document'), isEmpty);
    });
    await fixture.app.runTx((tx) async {
      await tx.execute(
        "SELECT set_config('app.org_id','o0',true), "
        "set_config('app.user_id','u7',true)",
      );
      expect(await tx.execute('SELECT id FROM actual.doc_document'), isEmpty);
    });
  });
  test(
    'R7 E4 writes reject cross-org, M3 semantic weakening changes result',
    () async {
      final subject = corpus.subjects[7];
      await fixture.asSubject(
        subject,
        (tx) => tx.execute(
          'INSERT INTO actual.doc_document VALUES '
          "('new','o0','u7','c0','draft',10)",
        ),
      );
      const badInsert =
          'INSERT INTO actual.doc_document VALUES '
          "('bad','o1','u7','c0','draft',10)";
      for (final sql in [
        badInsert,
        "UPDATE actual.doc_document SET org_id='o1' WHERE id='new'",
      ]) {
        await expectLater(
          fixture.asSubject(subject, (tx) => tx.execute(sql)),
          throwsA(
            isA<ServerException>().having((e) => e.code, 'sqlstate', '42501'),
          ),
        );
      }
      // Tenant WITH CHECK alone is weakened; org-conditioned scope still
      // protects
      // this corpus. The dedicated M3 probe uses an unconditional TRUE source.
      expect(await matchesCatalog(fixture.db, 'expected', 'actual'), isTrue);
    },
  );
  test('R7 homogeneous exact scope enforces both write row images', () async {
    // Fully representable state-only fixture; tenant and scope are independent.
    await fixture.db.execute('BEGIN');
    try {
      for (final command in ['select', 'insert', 'update']) {
        await fixture.db.execute(
          'DROP POLICY axg_scope_$command ON actual.doc_document',
        );
      }
      for (final sql
          in compileRls('actual', {
            'o0/u7': {
              for (final action in ['read', 'create', 'update'])
                'doc.document.$action': compileSources(
                  Subject('u7', 'o0', const []),
                  Ability('doc.document.$action', 'doc.document'),
                  [
                    SourceEntry('state', 'state', [
                      const Binary('eq', Attr('resource.state'), Lit('draft')),
                    ]),
                  ],
                  [],
                ),
            },
          }, appRole: fixture.appRole).where(
            (s) =>
                s.startsWith('CREATE POLICY axg_scope_') &&
                s.contains('"doc_document"') &&
                !s.contains('scope_delete'),
          )) {
        await fixture.db.execute(sql);
      }
      await fixture.db.execute('COMMIT');
      final subject = corpus.subjects[7];
      await fixture.asSubject(
        subject,
        (tx) => tx.execute(
          'INSERT INTO actual.doc_document VALUES '
          "('exact','o0','u7','c0','draft',10)",
        ),
      );
      await expectLater(
        fixture.asSubject(
          subject,
          (tx) => tx.execute(
            "UPDATE actual.doc_document SET state='posted' WHERE id='exact'",
          ),
        ),
        throwsA(isA<ServerException>()),
      );
      await expectLater(
        fixture.asSubject(
          subject,
          (tx) => tx.execute(
            'INSERT INTO actual.doc_document VALUES '
            "('exactbad','o0','u7','c0','posted',10)",
          ),
        ),
        throwsA(isA<ServerException>()),
      );
    } finally {
      // Restore every compiler-generated scope after the isolated fixture.
      for (final command in ['select', 'insert', 'update']) {
        await fixture.db.execute(
          'DROP POLICY IF EXISTS axg_scope_$command ON actual.doc_document',
        );
      }
      for (final sql
          in compileRls(
            'actual',
            corpus.access,
            appRole: fixture.appRole,
          ).where(
            (s) =>
                s.startsWith('CREATE POLICY axg_scope_') &&
                s.contains('"doc_document"') &&
                !s.contains('scope_delete'),
          )) {
        await fixture.db.execute(sql);
      }
    }
  });
  test(
    'SQL lowering is deterministic and never negates a widened predicate',
    () {
      final normal = compileRls(
        'actual',
        corpus.access,
        appRole: fixture.appRole,
      );
      final reversed = compileRls(
        'actual',
        Map.fromEntries(corpus.access.entries.toList().reversed),
        appRole: fixture.appRole,
      );
      expect(normal, reversed);
      expect(normal.join(), isNot(contains('axioma.cost_center')));
      expect(widen(const Not(limit)), 'TRUE');
      expect(() => identifier('x;DROP TABLE x'), throwsArgumentError);
    },
  );
}
