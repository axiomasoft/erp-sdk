/// Internal persistence contract for durable work and fencing, independent of
/// sync delivery. Implementations bind a tenant and accept only work tables.
abstract interface class WorkPersistence {
  /// Immutable organization; every query and mutation includes it.
  String get orgId;

  /// Reserves the writer before reads, including nested CAS/journal operations.
  Future<T> transaction<T>(Future<T> Function() body);

  /// Reads a finite owned work table with an optional equality predicate.
  Future<List<Map<String, Object?>>> rows(
    String table, {
    String? field,
    Object? value,
  });

  /// Inserts an intent, journal or authority inside the writer transaction.
  Future<void> insert(String table, Map<String, Object?> row);

  /// Updates a job selected by bound org + ID under the writer lock.
  Future<void> update(String table, String id, Map<String, Object?> values);

  /// Bounded, ordered due-job scan; no full history scan in workers.
  Future<List<Map<String, Object?>>> pending(
    String table,
    Set<String> states,
    DateTime now, {
    required int limit,
    String? deviceId,
  });

  /// Deletes only the exact verified authority token in the bound organization.
  Future<void> releaseAuthority(String resource, String token);
}
