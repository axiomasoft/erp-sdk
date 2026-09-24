class Invoice {
  // expect_lint: axioma_no_double_money
  final double amount;
  Invoice(this.amount);
}

// expect_lint: axioma_no_double_money
double taxOf(
  // expect_lint: axioma_no_double_money
  double base,
) => base;
