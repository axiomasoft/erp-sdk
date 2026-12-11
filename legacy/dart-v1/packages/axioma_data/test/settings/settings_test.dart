import 'package:axioma_data/axioma_data.dart';
import 'package:test/test.dart';
import '../support/harness.dart' as h;
import '../temporal/support.dart' show TestClock, TestIds;

void main() {
  for (final postgres in [false, true]) {
    group(postgres ? 'settings PG' : 'settings SQLite', () {
      late h.Fixture fixture;
      late AxiomaDatabase db;
      late SettingsRepository system;
      late SettingsRepository org;
      late TestIds ids;
      List<SettingDefinition> definitions({int version = 1}) => [
        SettingDefinition(
          key: 'telemetry_opt_in',
          type: SettingType.boolean,
          defaultValue: false,
          version: version,
        ),
        SettingDefinition(
          key: 'ai_tier3_enabled',
          type: SettingType.boolean,
          defaultValue: false,
        ),
        SettingDefinition(
          key: 'ai_max_tier',
          type: SettingType.integerMap,
          defaultValue: <String, int>{},
          validate: (value) =>
              (value as Map).values.every((v) => v is int && v >= 0 && v <= 3),
        ),
      ];
      setUp(() async {
        fixture = await (postgres ? h.Fixture.postgres() : h.Fixture.sqlite());
        db = await fixture.open();
        ids = TestIds();
        system = db.settings(
          definitions: definitions(),
          clock: TestClock(),
          ids: ids,
        );
        org = db.settings(
          definitions: definitions(),
          clock: TestClock(),
          ids: ids,
          orgId: h.orgA,
        );
      });
      tearDown(() => fixture.close());
      test('org > sys > default, reset and tenant isolation', () async {
        expect(await org.get('telemetry_opt_in'), false);
        await system.set('telemetry_opt_in', true);
        expect(await org.get('telemetry_opt_in'), true);
        await org.set('telemetry_opt_in', false);
        expect(await org.get('telemetry_opt_in'), false);
        final other = db.settings(
          definitions: definitions(),
          clock: TestClock(),
          ids: ids,
          orgId: h.orgB,
        );
        expect(await other.get('telemetry_opt_in'), true);
        await org.reset('telemetry_opt_in');
        expect(await org.get('telemetry_opt_in'), true);
        await system.reset('telemetry_opt_in');
        expect(await org.get('telemetry_opt_in'), false);
      });
      test(
        'typing, domain validation, unknown key and frozen values',
        () async {
          expect(() => org.set('unknown', true), throwsArgumentError);
          expect(() => org.get('unknown'), throwsArgumentError);
          expect(
            () => org.set('telemetry_opt_in', 'true'),
            throwsArgumentError,
          );
          expect(
            () => org.set('ai_max_tier', {'post': 4}),
            throwsArgumentError,
          );
          final value = {'read': 1, 'draft': 2};
          final write = org.set('ai_max_tier', value);
          value['draft'] = 3;
          await write;
          expect(await org.get('ai_max_tier'), {'read': 1, 'draft': 2});
          expect(await org.get('ai_tier3_enabled'), false);
        },
      );
      test(
        'declaration version mismatch fails without migrating values',
        () async {
          await org.set('telemetry_opt_in', true);
          final next = db.settings(
            definitions: definitions(version: 2),
            clock: TestClock(),
            ids: ids,
            orgId: h.orgA,
          );
          await expectLater(next.get('telemetry_opt_in'), throwsStateError);
          await expectLater(
            next.set('telemetry_opt_in', false),
            throwsStateError,
          );
          expect(await org.get('telemetry_opt_in'), true);
        },
      );
    });
  }
}
