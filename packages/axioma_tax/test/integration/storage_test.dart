import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:test/test.dart';
import '../../../axioma_data/test/support/harness.dart' as data;
import '../../../axioma_data/test/tax_content/support.dart';
import '../support/storage.dart';

void main() {
  for (final postgres in [false, true]) {
    group('storage ${postgres ? 'postgres' : 'sqlite'}', () {
      test(
        'two basis dates, retroactive rule and coefficient replay',
        () async {
          final f = await TaxFixture.open(postgres: postgres);
          addTearDown(f.close);
          final j = await f.jurisdiction('xx');
          final old = await f.taxRule(j.id, key: 'accrual', to: '2026-01-01');
          await f.taxRule(j.id, key: 'accrual', from: '2026-01-01', value: 20);
          await f.taxRule(j.id, key: 'cash', basis: 'cash', to: '2026-01-01');
          final cash = await f.taxRule(
            j.id,
            key: 'cash',
            basis: 'cash',
            from: '2026-01-01',
            schedule: 'schedule',
          );
          final param = await f.parameter(2026, 400);
          final r = f.resolver();
          const on = FactDates(
            docDate: BusinessDate(2026, 1, 5),
            shipmentDate: BusinessDate(2025, 12, 31),
            paymentDate: BusinessDate(2026, 1, 5),
          );
          final before = await f.resolve(r, j.id, on: on);
          expect(before.rules.map((r) => r.id), [old.id, cash.id]);
          expect(before.rules.last.schedule!.brackets.first.toMinor, 400);
          f.clock.now = DateTime.utc(2026, 7);
          final corrected = await f.taxRule(
            j.id,
            key: 'cash',
            basis: 'cash',
            from: '2026-01-01',
            schedule: 'schedule',
            value: 30,
            supersedes: [cash.id],
          );
          await f.parameter(2026, 500, supersedes: [param.id]);
          final current = await f.resolve(f.resolver(), j.id, on: on);
          expect(current.rules.last.id, corrected.id);
          expect(current.rules.last.schedule!.brackets.last.fromMinor, 500);
          final replay = await f.resolve(
            r,
            j.id,
            on: on,
            knowledgeAt: before.knowledgeAt,
          );
          expect(replay.rules.last.id, cash.id);
          expect(replay.rules.last.schedule!.brackets.last.fromMinor, 400);
          expect(replay.rulesetHash, before.rulesetHash);
        },
      );
      test(
        'version-bound activity items replay independently of rules',
        () async {
          final f = await TaxFixture.open(postgres: postgres);
          addTearDown(f.close);
          final j = await f.jurisdiction('xx');
          await f.taxRule(
            j.id,
            applicability: '{"activity_in_set":"eligible"}',
          );
          final old = await f.insert('ref_activity_set', {
            'set_key': 'eligible',
          });
          await insertSeed(
            f.storage,
            SchemaSeed('ref_activity_set_item', {
              'id': 'i1',
              'created_at': 0,
              'set_id': old.id,
              'scheme': 'scheme',
              'code_prefix': '10.1',
            }),
          );
          final codes = [const IndustryCode(scheme: 'scheme', code: '10.1.2')];
          final before = await f.resolve(f.resolver(), j.id, codes: codes);
          expect(before.rules, hasLength(1));
          f.clock.now = DateTime.utc(2026, 7);
          final newer = await f.insert(
            'ref_activity_set',
            {'set_key': 'eligible'},
            supersedes: [old.id],
          );
          await insertSeed(
            f.storage,
            SchemaSeed('ref_activity_set_item', {
              'id': 'i2',
              'created_at': 0,
              'set_id': newer.id,
              'scheme': 'scheme',
              'code_prefix': '20',
            }),
          );
          expect(
            (await f.resolve(f.resolver(), j.id, codes: codes)).rules,
            isEmpty,
          );
          expect(
            (await f.resolve(
              f.resolver(),
              j.id,
              codes: codes,
              knowledgeAt: before.knowledgeAt,
            )).rulesetHash,
            before.rulesetHash,
          );
        },
      );
      test('special-zone ties fail across real temporal keys', () async {
        final f = await TaxFixture.open(postgres: postgres);
        addTearDown(f.close);
        final j = await f.jurisdiction('xx');
        final a = await f.jurisdiction(
          'xx/a',
          parent: j.id,
          kind: 'special_zone',
        );
        final b = await f.jurisdiction(
          'xx/b',
          parent: j.id,
          kind: 'special_zone',
        );
        await f.taxRule(a.id);
        await f.taxRule(b.id, value: 20);
        await expectLater(
          f.resolve(f.resolver(), j.id, zones: {a.id, b.id}),
          throwsA(isA<TaxResolveTieError>()),
        );
      });
      test(
        'referential legal provenance and temporal overlaps enforced',
        () async {
          final f = await TaxFixture.open(postgres: postgres);
          addTearDown(f.close);
          final j = await f.jurisdiction('xx');
          final a = await f.taxRule(j.id);
          await expectLater(f.taxRule(j.id), throwsA(anything));
          final invalid = {
            ...a.values,
            'rule_key': 'invalid',
            'legal_source_id': null,
          };
          await expectLater(f.insert('tax_rule', invalid), throwsA(anything));
          expect(await f.db.taxContent().schedule('absent'), isNull);
          await expectLater(
            f.db.transaction(
              () => f.db.taxContentSnapshot(Future.value),
            ),
            throwsStateError,
          );
        },
      );
      test(
        'empty legacy ref migration installs temporal schema and tax FK',
        () async {
          final f = await (postgres
              ? data.Fixture.postgres()
              : data.Fixture.sqlite());
          addTearDown(f.close);
          await f.open(schema: schema(legacy: true));
          final db = await f.open(schema: schema(upgrade: 2), version: 2);
          for (final module in schema()) {
            for (final seed in module.seeds) {
              await insertSeed(f, seed);
            }
          }
          final tax = TaxFixture(f, db);
          final j = await tax.jurisdiction('xx');
          await tax.taxRule(j.id);
          expect((await tax.resolve(tax.resolver(), j.id)).rules, hasLength(1));
        },
      );
      test(
        'populated legacy migration rejects before changing stored rows',
        () async {
          final f = await (postgres
              ? data.Fixture.postgres()
              : data.Fixture.sqlite());
          addTearDown(f.close);
          await f.open(schema: schema(legacy: true));
          await insertSeed(
            f,
            SchemaSeed('ref_jurisdiction', {
              'id': 'legacy',
              'created_at': 0,
              'parent_id': null,
              'kind': 'country',
              'code': 'xx',
              'path': 'xx',
              'name_i18n': '{}',
              'valid_from': 0,
              'valid_to': null,
              'recorded_at': 0,
              'superseded_by_id': null,
            }),
          );
          await expectLater(
            f.open(schema: schema(upgrade: 2), version: 2),
            throwsA(anything),
          );
          final restored = await f.open(schema: schema(legacy: true));
          expect(
            await restored.taxContent().jurisdictionVersion('legacy'),
            containsPair('valid_from', 0),
          );
        },
      );
      if (postgres) {
        test(
          'snapshot sees one generation while peer publishes content',
          () async {
            final f = await TaxFixture.open(postgres: true);
            addTearDown(f.close);
            await f.db.taxContentSnapshot(() async {
              expect(await f.db.taxContent().schedule('new'), isNull);
              await insertSeed(
                f.storage,
                SchemaSeed('tax_rate_schedule', {
                  'id': 'new',
                  'created_at': 0,
                  'application': 'marginal',
                  'base_ref': 'base',
                }),
              );
              expect(await f.db.taxContent().schedule('new'), isNull);
            });
            expect(await f.db.taxContent().schedule('new'), isNotNull);
          },
        );
      }
    }, tags: [if (postgres) 'pg' else 'sqlite']);
  }
}
