import 'dart:convert';

import 'package:axioma_contracts/axioma_contracts.dart' show OrgId;

import '../support/harness.dart';

String _literal(String text) => "'${text.replaceAll("'", "''")}'";

Future<Map<String, Object?>> payerCheckpoint(
  Fixture fixture,
  OrgId org,
) async => (await fixture.raw(
  'SELECT * FROM sys_projection_state '
  'WHERE org_id = ${_literal(org.value.toString())} '
  "AND projection_key = 'tax_payer_state'",
  org,
)).single;

Future<void> corruptPayerState(Fixture fixture, OrgId org) async {
  final checkpoint = await payerCheckpoint(fixture, org);
  final state =
      jsonDecode(checkpoint['state']! as String) as Map<String, Object?>;
  final metric = (state['metrics']! as List)
      .cast<Map<String, Object?>>()
      .firstWhere(
        (m) => m['rawDecimal'] != null,
      );
  metric['rawDecimal'] = '999999.123';
  await fixture.raw(
    'UPDATE sys_projection_state SET state = ${_literal(jsonEncode(state))} '
    'WHERE org_id = ${_literal(org.value.toString())} '
    "AND projection_key = 'tax_payer_state'",
    org,
  );
  await fixture.raw(
    "UPDATE tax_payer_state SET raw_decimal = '999999.123' "
    'WHERE raw_decimal IS NOT NULL '
    'AND org_id = ${_literal(org.value.toString())}',
    org,
  );
}
