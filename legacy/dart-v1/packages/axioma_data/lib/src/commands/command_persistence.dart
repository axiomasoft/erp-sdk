import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';

/// Internal SQL boundary. Never exported from the package barrel.
abstract interface class CommandPersistence {
  /// Whether the caller is already inside a storage transaction.
  bool get inTransaction;

  /// Owns the tenant transaction and command serialization lock.
  Future<T> transaction<T>(OrgId org, Future<T> Function() body);

  /// Reads exactly one identity within the locked tenant.
  Future<Map<String, Object?>?> receipt(OrgId org, String command, String key);

  /// Reserves or atomically completes a previously absent identity.
  Future<void> insert(Map<String, Object?> receipt);

  /// Atomically inserts a pending receipt or returns the existing receipt via
  /// `INSERT ... ON CONFLICT ("org_id", "command_key", "idempotency_key") ...
  /// RETURNING *` (T14).
  Future<Map<String, Object?>> upsertReceipt(Map<String, Object?> receipt);

  /// Compare-and-set pending to completed; never overwrites an outcome.
  Future<void> complete(OrgId org, String id, String result);

  /// Appends the staged command audit in the completion transaction.
  Future<void> audit(AuditRecord record, String id);
}
