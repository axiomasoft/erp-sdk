// Data-owned benchmark fixture; never reachable from the shipped library.
import 'harness.dart';

/// Append synthetic unrelated-lane history based on one accepted fixture row.
Future<void> seedRegcontentHistory(
  Fixture fixture,
  int rows, {
  required bool pg,
}) async {
  if (rows < 1 || rows > 100000) throw ArgumentError.value(rows);
  final series = pg ? 'generate_series(1, $rows) AS seq(n)' : 'seq';
  final prefix = pg
      ? ''
      : 'WITH RECURSIVE seq(n) AS (VALUES(1) UNION ALL '
            'SELECT n+1 FROM seq WHERE n<$rows) ';
  await fixture.raw(
    '${prefix}INSERT INTO regc_apply_log '
    '(id, created_at, package_id, applied_at, sdk_version, items_applied, '
    'golden_passed, status, accepted_metadata) '
    "SELECT 'volume-' || CAST(n AS TEXT), r.created_at, r.package_id, "
    "r.applied_at, r.sdk_version, 0, r.golden_passed, 'applied', "
    "'{\"jurisdiction\":\"KZ\",\"channel\":\"stable\",\"roles\":{}}' "
    'FROM $series CROSS JOIN (SELECT * FROM regc_apply_log LIMIT 1) r',
    null,
  );
}

/// Diagnostic plan only: storage selection has no planner-specific contract.
Future<List<Map<String, Object?>>> explainRegcontent(
  Fixture fixture, {
  required bool pg,
}) => fixture.raw(
  pg
      ? "EXPLAIN SELECT * FROM regc_apply_log WHERE status='applied' "
            "AND accepted_metadata::jsonb ->> 'jurisdiction' = 'RU' "
            "AND accepted_metadata::jsonb ->> 'channel' = 'stable'"
      : 'EXPLAIN QUERY PLAN SELECT * FROM regc_apply_log '
            "WHERE status='applied' "
            r"AND json_extract(accepted_metadata, '$.jurisdiction') = 'RU' "
            r"AND json_extract(accepted_metadata, '$.channel') = 'stable'",
  null,
);
