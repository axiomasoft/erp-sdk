import 'package:drift/drift.dart';

class Canary extends Table {
  // expect_lint: axioma_no_autoincrement
  IntColumn get id => integer().autoIncrement()();
}
