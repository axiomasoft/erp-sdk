import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/src/projections/projection_source.dart';
import 'package:axioma_data/src/schema/schema_module.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Internal reporting storage boundary. No Drift/executor enters the reporting
/// compiler, registry or authorization orchestration library.
abstract interface class ReportingPersistence {
  /// Opaque identity used to reject materialization through another database.
  Object get identity;

  /// SQL lowering target; SQL remains inside axioma_data.
  bool get postgres;

  /// Read-only validated table declarations for definition/type validation.
  SchemaTable schema(String name);

  /// Returns the validated table declaration if present in this database.
  SchemaTable? schemaOrNull(String name);

  /// Captures the caller's transaction for query/audit/materialization.
  Future<T> transaction<T>(Future<T> Function() body);

  /// Sets repeatable-read before any query in the transaction.
  Future<void> snapshot();

  /// Binds verified tenant and optional user to database RLS.
  Future<void> bind(OrgId org, {String? user});

  /// Serializes registry revisions across nodes.
  Future<void> lockRegistry();

  /// Reads only reporting definition tables.
  Future<List<Map<String, Object?>>> definitions(String table);

  /// Appends a reporting-owned definition/dependency/run record.
  Future<void> insert(String table, Map<String, Object?> row);

  /// Links the immutable predecessor to its new reviewed version.
  Future<void> supersedeDefinition(
    String table,
    String old,
    String replacement,
  );

  /// Reads one own-tenant materialization.
  Future<Map<String, Object?>?> rollup(OrgId org, String key);

  /// Writes only the supplied tenant's disposable materialization.
  Future<void> saveRollup(
    OrgId org,
    Map<String, Object?> row, {
    required bool exists,
  });

  /// Executes a statement produced by this package's closed reporting compiler.
  Future<List<Map<String, Object?>>> execute(String sql, List<Object> params);

  /// Catches up the bound source using the existing projection protocol.
  Future<int> projectionWatermark({
    required OrgId org,
    required String key,
    required ProjectionSource source,
    required Clock clock,
    required UlidGenerator ids,
    required bool rebuild,
  });

  /// Non-secret database properties for reproducible benchmarks.
  Future<Map<String, Object?>> environment();
}
