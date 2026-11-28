part of 'axioma_database.dart';

/// Shared tenant writer primitive. Each owning protocol chooses its lock key.
Future<T> _tenantWrite<T>(
  StorageDatabase db,
  OrgId org,
  String lock,
  Future<T> Function() body,
) => db.transaction(() async {
  await db._dialectAdapter.bindOrg(org);
  if (db.executor.dialect == SqlDialect.sqlite) {
    await db.customStatement(
      'UPDATE core_organization '
      'SET period_locked_until=period_locked_until WHERE id=?',
      [org.value.toString()],
    );
  } else {
    await db._dialectAdapter.lockPlugin(lock);
  }
  return body();
});
