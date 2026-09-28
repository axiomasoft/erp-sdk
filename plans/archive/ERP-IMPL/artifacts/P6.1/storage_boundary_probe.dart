// Diagnostic only: existing schema/API compatibility, not P6.1 acceptance.
// The plan harness imports the workspace package, catches its guard errors,
// and writes a machine-readable diagnostic to stdout.
// ignore_for_file: depend_on_referenced_packages, avoid_catching_errors
// ignore_for_file: avoid_print
import 'dart:convert';

import 'package:axioma_data/axioma_data.dart';

final class _AdditionalTaxRef extends SchemaModule {
  _AdditionalTaxRef(this.table);
  final SchemaTable table;
  @override
  String get key => 'tax_ref_probe';
  @override
  Set<String> get prefixes => {'ref_'};
  @override
  List<SchemaTable> get tables => [table];
}

String reject(void Function() action) {
  try {
    action();
  } on StateError catch (error) {
    return error.message;
  }
  throw StateError('Expected a rejection from the existing data API');
}

void main() {
  final ref = RefSchemaModule();
  final jurisdiction = ref.tables.singleWhere(
    (table) => table.name == 'ref_jurisdiction',
  );
  final duplicate = reject(
    () => const DdlPolicy().validateComposition([
      ref,
      _AdditionalTaxRef(jurisdiction),
    ]),
  );
  final temporal = reject(
    () => const DdlPolicy().validateTable(
      SchemaTable(
        name: jurisdiction.name,
        columns: jurisdiction.columns,
        temporalKey: ['code'],
        references: jurisdiction.references,
      ),
      {'ref_'},
    ),
  );
  if (duplicate != 'Duplicate table ref_jurisdiction' ||
      temporal != 'Invalid temporal column valid_from') {
    throw StateError('Unexpected diagnostic: $duplicate / $temporal');
  }
  const affected = {
    'ref_jurisdiction',
    'ref_activity_set',
    'ref_activity_set_item',
    'ref_index_coefficient',
    'ref_legal_source',
    'ref_production_calendar',
    'ref_working_week',
  };
  print(
    const JsonEncoder.withIndent('  ').convert({
      'purpose': 'P6.1 dependency boundary diagnostic; not product validation',
      'duplicate_composition': duplicate,
      'legacy_temporal_upgrade': temporal,
      'existing_tables': [
        for (final table in ref.tables.where((t) => affected.contains(t.name)))
          {
            'name': table.name,
            'temporal_key': table.temporalKey,
            'columns': {
              for (final column in table.columns)
                column.name: '${column.type.name}${column.nullable ? '?' : ''}',
            },
          },
      ],
      'passed': true,
    }),
  );
}
