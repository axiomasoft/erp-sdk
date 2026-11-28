import 'package:drift/drift.dart';

/// Only this layer knows the SQL dialect; table names are fixed PoC schema.
class TenantDialect {
  TenantDialect(this.db);
  final GeneratedDatabase db;

  Future<void> beforeOpen() async {
    if (db.executor.dialect == SqlDialect.sqlite) {
      await db.customStatement('PRAGMA foreign_keys = ON');
    }
  }

  Future<void> setLocalOrg(String orgId) async {
    if (db.executor.dialect == SqlDialect.postgres) {
      await db
          .customSelect(
            "SELECT set_config('axioma.org_id', \$1, true)",
            variables: [Variable<String>(orgId)],
          )
          .get();
    }
  }

  Future<void> installRls() async {
    if (db.executor.dialect != SqlDialect.postgres) return;
    for (final table in ['accounts', 'documents']) {
      await db.customStatement('ALTER TABLE $table ENABLE ROW LEVEL SECURITY');
      await db.customStatement('ALTER TABLE $table FORCE ROW LEVEL SECURITY');
      const predicate =
          "org_id = NULLIF(current_setting('axioma.org_id', true), '')";
      await db.customStatement(
        'CREATE POLICY tenant_scope ON $table '
        'USING ($predicate) WITH CHECK ($predicate)',
      );
    }
  }
}
