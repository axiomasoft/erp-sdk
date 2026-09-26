import 'package:axioma_data/axioma_data.dart';
import 'package:test/test.dart';
import '../support/harness.dart' as h;
import '../temporal/support.dart' show TestClock, TestIds;

void main() {
  for (final postgres in [false, true]) {
    test(
      'typed indexed bool/text/date/enum with required values ${postgres ? 'PG' : 'SQLite'}',
      () async {
        final fixture = await (postgres
            ? h.Fixture.postgres()
            : h.Fixture.sqlite());
        addTearDown(fixture.close);
        final types = {
          'flag': ExtValueType.bool,
          'label': ExtValueType.text,
          'day': ExtValueType.date,
          'mode': ExtValueType.enumeration,
        };
        final indexes = [
          for (final field in types.entries)
            ExtIndex(
              entity: 'party_party',
              owner: 'plg_demo',
              fieldKey: field.key,
              type: field.value,
            ),
        ];
        final db = await fixture.open(
          schema: [
            for (final m in h.modules())
              if (m.key == 'core')
                const ExtIndexGenerator().apply(m, indexes)
              else
                m,
          ],
        );
        final ids = TestIds();
        final global = db.extFields(clock: TestClock(), ids: ids);
        for (final field in types.entries) {
          await global.declare(
            ExtFieldDefinition(
              entity: 'party_party',
              owner: 'plg_demo',
              fieldKey: field.key,
              type: field.value,
              indexed: true,
              required: true,
              labels: {'ru': field.key},
              enumValues: field.value == ExtValueType.enumeration
                  ? ['a', 'b']
                  : [],
            ),
          );
        }
        final registry = db.extFields(
          clock: TestClock(),
          ids: ids,
          orgId: h.orgA,
        );
        final date = DateTime.utc(2026, 9, 26);
        final values = <String, Object?>{
          'flag': false,
          'label': 'Тест',
          'day': '2026-09-26',
          'mode': 'b',
        };
        final party = h.id(80);
        await db
            .forOrganization(h.orgA)
            .parties
            .create(
              id: party,
              kind: 'company',
              name: 'Party',
              createdAtEpoch: 0,
            );
        await registry.write(
          entity: 'party_party',
          id: party,
          values: {'plg_demo': values},
          date: date,
        );
        for (final field in values.entries) {
          expect(
            await registry.matching(
              entity: 'party_party',
              owner: 'plg_demo',
              fieldKey: field.key,
              value: field.value!,
              date: date,
              pagination: Pagination(),
            ),
            [party.toString()],
          );
        }
        await expectLater(
          registry.validate('party_party', {}, date),
          throwsArgumentError,
        );
        for (final change in [
          {'day': '2026-02-30'},
          {'flag': 0},
          {'mode': 'z'},
          {'day': '0000-01-01'},
        ]) {
          await expectLater(
            registry.validate('party_party', {
              'plg_demo': {...values, ...change},
            }, date),
            throwsArgumentError,
          );
        }
        expect((await global.asOf(date)).every((f) => f.createdAt > 0), true);
        final reference = ExtFieldDefinition(
          entity: 'party_party',
          owner: 'plg_demo',
          fieldKey: 'ref',
          type: ExtValueType.ref,
          labels: {'ru': 'Ссылка'},
        );
        expect(
          () => reference.validate('ZZZZZZZZZZZZZZZZZZZZZZZZZZ'),
          throwsArgumentError,
        );
      },
    );
  }
}
