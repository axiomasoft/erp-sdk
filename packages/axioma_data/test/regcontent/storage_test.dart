import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:test/test.dart';
// Integration schema only; no production data -> regcontent dependency.
// ignore: avoid_relative_lib_imports
import '../../../axioma_regcontent/lib/axioma_regcontent.dart';
import '../support/harness.dart';

void main() {
  for (final pg in [false, true]) {
    test(
      '${pg ? 'PG' : 'SQLite'} subscription NULL scope uniqueness '
      'and tenant identity',
      () async {
        final f = await (pg ? Fixture.postgres() : Fixture.sqlite());
        addTearDown(f.close);
        final db = await f.open(schema: modules(extra: [RegcSchemaModule()]));
        Map<String, Object?> row(String id, OrgId org) => {
          'id': id,
          'created_at': 0,
          'org_id': org.value.toString(),
          'jurisdiction': 'RU',
          'channel': 'stable',
          'region_scope': null,
          'scope_key': '*',
          'entitlement_until': null,
          'last_package_id': null,
        };
        await db.regcontent.put(
          'regc_channel_subscription',
          row('a', orgA),
          orgId: orgA,
        );
        await db.regcontent.put(
          'regc_channel_subscription',
          row('b', orgB),
          orgId: orgB,
        );
        expect(
          (await db.regcontent.rows(
            'regc_channel_subscription',
            orgId: orgA,
          )).single['id'],
          'a',
        );
        await expectLater(
          db.regcontent.put(
            'regc_channel_subscription',
            row('dup', orgA),
            orgId: orgA,
          ),
          throwsA(anything),
        );
        await expectLater(
          db.regcontent.put(
            'regc_channel_subscription',
            row('foreign', orgB),
            orgId: orgA,
          ),
          throwsArgumentError,
        );
      },
    );
  }
}
