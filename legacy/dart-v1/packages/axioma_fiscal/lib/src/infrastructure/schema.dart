import 'package:axioma_data/axioma_data.dart';

/// Fiscal queue/journal declarations; all SQL lowering/storage lives in data.
final class FiscalSchemaModule extends SchemaModule {
  @override
  String get key => 'fiscal';
  @override
  List<String> get dependencies => ['core'];
  @override
  Set<String> get prefixes => {'fiscal_'};
  @override
  List<SchemaTable> get tables => durableQueueTables(DurableQueueKind.fiscal);
}
