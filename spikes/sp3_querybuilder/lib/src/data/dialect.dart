import 'package:drift/drift.dart';

Future<void> beforeOpen(GeneratedDatabase db) async {
  if (db.executor.dialect == SqlDialect.sqlite) {
    await db.customStatement('PRAGMA foreign_keys = ON');
  }
}
