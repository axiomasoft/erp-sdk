// Read-only prerequisite diagnostic; not acceptance evidence for P6.3.
import 'dart:convert';
import 'dart:io';

import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:decimal/decimal.dart';

void main() {
  final table = TaxSchemaModule().tables.singleWhere(
    (table) => table.name == 'tax_payer_state',
  );
  final columns = {for (final c in table.columns) c.name: c.type.name};
  final access = File(
    'packages/axioma_data/lib/src/tenancy/org_data_access.dart',
  ).readAsStringSync();
  final database = File(
    'packages/axioma_data/lib/src/db/axioma_database.dart',
  ).readAsStringSync();
  final projection = File(
    'packages/axioma_data/lib/src/projections/projection_builder.dart',
  ).readAsStringSync();
  const rounding = Rounding(
    unit: RoundingUnit.minor,
    mode: TaxRoundingMode.halfUp,
    scope: RoundingScope.perPayerPeriod,
  );
  final catchUp = rounding.applyCumulative(
    Decimal.parse('10.4'),
    rawYtdPrev: Decimal.parse('25.8'),
    emittedYtdPrev: Money(21, 'XXX'),
    minorPerMajor: 100,
    currencyCode: 'XXX',
  );
  final writesPayerState = projection.contains("_table('tax_payer_state')");
  final hasPayerPort = RegExp(r'\bTaxPayerStateStorage\b').hasMatch(access);
  if (catchUp.amountMinor != 15 ||
      columns.containsKey('raw_decimal') ||
      hasPayerPort ||
      writesPayerState) {
    throw StateError('Prerequisite changed; reassess the storage proposal');
  }
  print(
    const JsonEncoder.withIndent('  ').convert({
      'purpose': 'P6.3 prerequisite diagnostic only; not GREEN evidence',
      'existingRoundingRetroCatchUpMinor': catchUp.amountMinor,
      'payerStateColumns': columns,
      'existingProjectionFactory': database.contains(
        'ProjectionBuilder projection(',
      ),
      'existingProjectionStores': 'sys_projection_state.state (canonical JSON)',
      'existingProjectionWritesPayerState': writesPayerState,
      'existingTenantPayerStatePort': hasPayerPort,
      'existingTenantTaxPort':
          'taxCalculations: append/read headers and steps only',
      'authorizedByD54':
          'exact rawDecimal representation in projection/storage',
      'additionalBoundary':
          'new public tenant storage port for tax_payer_state',
    }),
  );
}
