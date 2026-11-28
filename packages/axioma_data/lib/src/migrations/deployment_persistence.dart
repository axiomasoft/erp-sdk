import 'package:axioma_data/src/schema/schema_module.dart';

/// Internal privileged deployment boundary, never installed in a request facet.
/// Protocol code operates on schema metadata and rows without Drift internals.
abstract interface class DeploymentPersistence {
  /// Current validated composed catalog, detached from mutable executor state.
  Map<String, SchemaTable> get tables;

  /// Host's forward-only deployment lane.
  int get schemaVersion;

  /// Requires dedicated deployment credentials and installed mode schema.
  void assertModeHost();

  /// Atomic migration step; nested operations share this transaction.
  Future<T> transaction<T>(Future<T> Function() body);

  /// Locks the supplied known tables before the installation fence changes.
  Future<void> lockTables(Iterable<String> tables);

  /// Reads a known table for migration validation/staging only.
  Future<List<Map<String, Object?>>> rows(String table);

  /// Reads own-tenant plus shared rows; core_organization is scoped by ID.
  Future<List<Map<String, Object?>>> exportRows(String table, String org);

  /// Preserves historical identities while copying an admitted snapshot.
  Future<void> insert(String table, Map<String, Object?> row);

  /// Advances only the mode migration control row.
  Future<void> writeControl(Map<String, Object?> row, {required bool exists});

  /// Temporarily defers references, or validates and restores them after copy.
  Future<void> copyConstraints(
    Iterable<SchemaTable> tables, {
    required bool deferred,
  });

  /// Changes installation write fences inside the deployment transaction.
  Future<void> fences({required bool enabled});

  /// Serializes one installed plugin's independent version lane.
  Future<void> lockPlugin(String key);

  /// Reads version history in ascending order for replay/hash validation.
  Future<List<Map<String, Object?>>> pluginVersions(String key);

  /// Applies a previously validated declarative DDL operation.
  Future<void> change(SchemaChange change);
}
