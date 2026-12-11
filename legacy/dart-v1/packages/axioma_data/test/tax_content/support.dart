import 'package:axioma_data/axioma_data.dart';
import '../support/harness.dart';

// Fixture-only DML stays in the data package, including consumer integration.
Future<void> insertSeed(Fixture fixture, SchemaSeed seed) async {
  String identifier(String value) {
    const DdlPolicy().identifier(value);
    return '"$value"';
  }

  String literal(Object? value) => switch (value) {
    null => 'NULL',
    int() => '$value',
    String() => "'${value.replaceAll("'", "''")}'",
    _ => throw ArgumentError.value(value),
  };
  await fixture.raw(
    'INSERT INTO ${identifier(seed.table)} '
    '(${seed.values.keys.map(identifier).join(',')}) '
    'VALUES (${seed.values.values.map(literal).join(',')})',
    null,
  );
}
