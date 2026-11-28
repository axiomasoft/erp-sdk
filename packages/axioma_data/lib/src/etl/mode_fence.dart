part of '../db/axioma_database.dart';

final class _ModeFence {
  static Future<void> protect(StorageDatabase db) async {
    if (!db._catalog.containsKey('mode_migration_run')) return;
    await guards(db, enabled: true);
    if (db.executor.dialect == SqlDialect.postgres && db.runtimeRole != null) {
      await db.customStatement(
        'REVOKE INSERT, UPDATE, DELETE ON mode_migration_run FROM '
        '"${db.runtimeRole}"',
      );
    }
  }

  static Future<void> guards(
    StorageDatabase db, {
    required bool enabled,
  }) async {
    if (db.executor.dialect == SqlDialect.postgres && enabled) {
      await db.customStatement(
        r"""
CREATE OR REPLACE FUNCTION axioma_mode_fence() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN IF EXISTS(SELECT 1 FROM mode_migration_run WHERE state <> 'ready') THEN
RAISE EXCEPTION 'Installation is migration fenced'; END IF; IF TG_OP = 'DELETE' THEN RETURN OLD; END IF; RETURN NEW; END $$""",
      );
    }
    for (final table in db._catalog.values.where(
      (t) => !t.actualTableName.startsWith('mode_'),
    )) {
      final name = table.actualTableName;
      for (final op in ['INSERT', 'UPDATE', 'DELETE']) {
        final trigger = '${name}_mode_${op.toLowerCase()}';
        if (db.executor.dialect == SqlDialect.sqlite) {
          if (enabled) {
            await db.customStatement(
              'CREATE TRIGGER IF NOT EXISTS "$trigger" BEFORE $op ON "$name" '
              'WHEN EXISTS(SELECT 1 FROM mode_migration_run WHERE '
              "state <> 'ready') "
              "BEGIN SELECT RAISE(ABORT, 'Installation is "
              "migration fenced'); END",
            );
          } else {
            await db.customStatement('DROP TRIGGER IF EXISTS "$trigger"');
          }
        } else {
          await db.customStatement(
            'DROP TRIGGER IF EXISTS "$trigger" ON "$name"',
          );
          if (enabled) {
            await db.customStatement(
              'CREATE TRIGGER "$trigger" BEFORE $op ON "$name" '
              'FOR EACH ROW EXECUTE FUNCTION axioma_mode_fence()',
            );
          }
        }
      }
    }
  }
}
