typedef Amount = double;

// expect_lint: axioma_no_double_money
final inferred = 1.25;
// expect_lint: axioma_no_double_money
Amount? nullable;

class Rate {
  // expect_lint: axioma_no_double_money
  double get value => 0.1;
}
