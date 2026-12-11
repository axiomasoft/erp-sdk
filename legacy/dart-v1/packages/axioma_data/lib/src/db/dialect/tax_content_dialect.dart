part of '../axioma_database.dart';

final class _TaxContentDialect {
  _TaxContentDialect(this.db);
  final StorageDatabase db;
  Future<void> beginSnapshot() async {
    if (db.executor.dialect == SqlDialect.postgres) {
      await db.customStatement(
        'SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY',
      );
    }
  }

  Future<void> upgradeReferences() async {
    const targets = UpgradeTaxReferences.tables;
    // Qualify every preimage before the first DDL statement.
    for (final name in targets) {
      if ((await db.customSelect('SELECT 1 FROM "$name" LIMIT 1').get())
          .isNotEmpty) {
        throw StateError(
          'Populated legacy tax references require an explicit '
          'historical migration: $name',
        );
      }
    }
    final sql = db._dialectAdapter;
    if (db.executor.dialect == SqlDialect.postgres) {
      // Detach only FKs pointing into the empty replaced catalog. No CASCADE.
      // Legacy ref tables can have references absent from their replacements.
      for (final table in [
        ...RefSchemaModule().tables.where((t) => targets.contains(t.name)),
        ...db._catalog.values.map((t) => t.definition),
      ]) {
        for (final (i, ref) in table.references.indexed) {
          if (targets.contains(ref.table)) {
            await db.customStatement(
              'ALTER TABLE IF EXISTS ${sql.quote(table.name)} '
              'DROP CONSTRAINT IF EXISTS '
              '${sql.quote('${table.name}_fk_$i')}',
            );
          }
        }
      }
    }
    for (final name in targets) {
      await db.customStatement('DROP TABLE ${sql.quote(name)}');
    }
    // PostgreSQL references are installed after all replacements exist.
    final previous = sql._deferReferences;
    sql._deferReferences = db.executor.dialect == SqlDialect.postgres;
    try {
      for (final name in targets) {
        await sql.change(CreateTable(db._table(name).definition));
      }
    } finally {
      sql._deferReferences = previous;
    }
  }
}
