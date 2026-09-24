import 'package:drift/drift.dart';

class BadItems extends Table {
  // expect_lint: axioma_no_autoincrement
  IntColumn get id => integer().autoIncrement()();
}
