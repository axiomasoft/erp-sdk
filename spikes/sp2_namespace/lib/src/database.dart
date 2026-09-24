import 'package:drift/drift.dart';
import 'dialect/tenant_dialect.dart';

part 'database.g.dart';

class Accounts extends Table {
  TextColumn get orgId => text()();
  TextColumn get id => text()();
  TextColumn get name => text()();
  @override
  Set<Column> get primaryKey => {orgId, id};
}

class Documents extends Table {
  TextColumn get orgId => text()();
  TextColumn get id => text()();
  TextColumn get accountId => text()();
  IntColumn get amountMinor => integer()();
  @override
  Set<Column> get primaryKey => {orgId, id};
  @override
  List<String> get customConstraints => [
    'FOREIGN KEY (org_id, account_id) REFERENCES accounts (org_id, id)',
  ];
}

@DriftDatabase(tables: [Accounts, Documents])
class NamespaceDatabase extends _$NamespaceDatabase {
  NamespaceDatabase(super.e);
  @override
  int get schemaVersion => 1;
  @override
  MigrationStrategy get migration =>
      MigrationStrategy(beforeOpen: (_) => TenantDialect(this).beforeOpen());
}
