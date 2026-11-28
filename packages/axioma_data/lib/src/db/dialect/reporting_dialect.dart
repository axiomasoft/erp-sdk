part of '../axioma_database.dart';

final class _ReportingDdl {
  _ReportingDdl(this.db);
  final StorageDatabase db;
  String quote(String name) => db._dialectAdapter.quote(name);
  bool get postgres => db.executor.dialect == SqlDialect.postgres;
  Iterable<String> constraints(SchemaTable table) sync* {
    if (table.name == 'rpt_metric') {
      yield "CHECK (currency_role IN ('functional','transaction'))";
      yield "CHECK (type IN ('simple','cumulative','ratio','derived'))";
      yield "CHECK (scope_semantics IN ('org_wide','row_scoped'))";
      yield 'CHECK (version > 0)';
    }
  }

  Future<void> protect() async {
    for (final table in db._catalog.values.where(
      (t) => const {
        'rpt_semantic_model',
        'rpt_metric',
        'rpt_dimension',
        'rpt_definition',
        'rpt_metric_dependency',
        'rpt_definition_line',
        'rpt_definition_mapping',
      }.contains(t.actualTableName),
    )) {
      final name = table.actualTableName;
      final target = quote(name);
      final versioned = table.columnsByName.containsKey('superseded_by_id');
      final equality = table.columnsByName.keys
          .where((k) => k != 'superseded_by_id')
          .map(
            (k) => postgres
                ? 'NEW.${quote(k)} IS NOT DISTINCT FROM OLD.${quote(k)}'
                : 'NEW.${quote(k)} IS OLD.${quote(k)}',
          )
          .join(' AND ');
      final update = versioned
          ? 'OLD.superseded_by_id IS NULL '
                'AND NEW.superseded_by_id IS NOT NULL AND $equality'
          : 'FALSE';
      if (postgres) {
        final body =
            "BEGIN IF TG_OP = 'UPDATE' AND ($update) THEN RETURN NEW; "
            "END IF; RAISE EXCEPTION 'Reporting content is immutable'; END";
        await db.customStatement(
          'CREATE OR REPLACE FUNCTION ${name}_immutable() '
          'RETURNS trigger LANGUAGE plpgsql AS '
          "'${body.replaceAll("'", "''")}'",
        );
        await db.customStatement(
          'DROP TRIGGER IF EXISTS rpt_immutable ON $target',
        );
        await db.customStatement(
          'CREATE TRIGGER rpt_immutable BEFORE UPDATE OR DELETE ON $target '
          'FOR EACH ROW EXECUTE FUNCTION ${name}_immutable()',
        );
      } else {
        await db.customStatement(
          'CREATE TRIGGER IF NOT EXISTS ${name}_immutable_update '
          'BEFORE UPDATE ON $target WHEN NOT ($update) BEGIN '
          "SELECT RAISE(ABORT, 'Reporting content is immutable'); END",
        );
        await db.customStatement(
          'CREATE TRIGGER IF NOT EXISTS ${name}_immutable_delete '
          'BEFORE DELETE ON $target BEGIN '
          "SELECT RAISE(ABORT, 'Reporting content is immutable'); END",
        );
      }
    }
  }
}
