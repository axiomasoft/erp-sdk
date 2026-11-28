import 'package:axioma_fixture_dep/axioma_fixture_dep.dart';

@Temporal()
class TaxRates {
  const TaxRates();
}

class FakeDb {
  void update(Object table) {}
  void delete(Object table) {}
}

void misuse(FakeDb db) {
  const t = TaxRates();
  // expect_lint: axioma_no_temporal_update
  db.update(t);
  // expect_lint: axioma_no_temporal_update
  db.delete(t);
}
