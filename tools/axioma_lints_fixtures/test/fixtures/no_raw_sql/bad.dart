import 'package:drift/drift.dart';

Future<void> misuse(GeneratedDatabase db) async {
  // expect_lint: axioma_no_raw_sql
  await db.customStatement('PRAGMA journal_mode=WAL');
  // expect_lint: axioma_no_raw_sql
  db.customSelect('SELECT 1');
}
