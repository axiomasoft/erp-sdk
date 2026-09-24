import 'package:axioma_fixture_dep/axioma_fixture_dep.dart';
import 'package:drift/drift.dart';

@Temporal()
class Marked extends Table {
  IntColumn get validFrom => integer()();
  IntColumn get validTo => integer()();
}

class GeneratedTable extends Marked {}

// expect_lint: axioma_no_temporal_update
class Unmarked extends Table {
  IntColumn get validFrom => integer()();
  IntColumn get validTo => integer()();
}

class FakeDb {
  void update(Object table) {}
  void delete(Object table) {}
}

void misuse(FakeDb db) {
  // expect_lint: axioma_no_temporal_update
  db.update(GeneratedTable());
  // expect_lint: axioma_no_temporal_update
  db.delete(Unmarked());
}
