import 'package:drift/drift.dart';
import 'dialect.dart';

part 'database.g.dart';

class Accounts extends Table {
  TextColumn get orgId => text()();
  TextColumn get id => text()();
  TextColumn get label => text()();
  @override
  Set<Column> get primaryKey => {orgId, id};
}

class Orders extends Table {
  TextColumn get orgId => text()();
  TextColumn get id => text()();
  TextColumn get accountId => text()();
  TextColumn get name => text()();
  TextColumn get nameNorm => text()();
  IntColumn get amountMinor => integer()();
  IntColumn get createdAtEpoch => integer()();
  IntColumn get priority => integer().nullable()();
  BoolColumn get active => boolean()();
  @override
  Set<Column> get primaryKey => {orgId, id};
  @override
  List<String> get customConstraints => [
    'FOREIGN KEY (org_id, account_id) REFERENCES accounts (org_id, id)',
  ];
}

@DriftDatabase(tables: [Accounts, Orders])
class QueryDatabase extends _$QueryDatabase {
  QueryDatabase(super.e);
  @override
  int get schemaVersion => 1;
  @override
  MigrationStrategy get migration =>
      MigrationStrategy(beforeOpen: (_) => beforeOpen(this));
}
