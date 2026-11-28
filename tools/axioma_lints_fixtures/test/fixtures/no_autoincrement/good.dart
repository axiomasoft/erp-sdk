import 'package:drift/drift.dart';

class GoodItems extends Table {
  TextColumn get id => text()(); // ULID TEXT PK — линта нет
  IntColumn get qty => integer()();
}
