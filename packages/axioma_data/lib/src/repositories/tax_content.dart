part of '../db/axioma_database.dart';

/// Narrow read access to immutable global tax content and exact FK versions.
final class TaxContentReader {
  TaxContentReader._(this._db);
  final StorageDatabase _db;
  Future<List<Map<String, Object?>>> _rows(
    String name,
    String column,
    String value, {
    String order = 'id',
  }) async {
    final table = _db._table(name);
    if (table.definition.tenant) throw StateError('Tax content must be global');
    final query = _db.select(table)
      ..where((t) => t.columnsByName[column]!.equals(value))
      ..orderBy([(t) => OrderingTerm(expression: t.columnsByName[order]!)]);
    return List.unmodifiable(
      (await query.get()).map(Map<String, Object?>.unmodifiable),
    );
  }

  Future<Map<String, Object?>?> _one(String table, String id) async {
    final rows = await _rows(table, 'id', id);
    return rows.isEmpty ? null : rows.single;
  }

  /// Schedule version named by a rule FK.
  Future<Map<String, Object?>?> schedule(String id) =>
      _one('tax_rate_schedule', id);

  /// Schedule children in declared bracket order.
  Future<List<Map<String, Object?>>> brackets(String scheduleId) =>
      _rows('tax_bracket', 'schedule_id', scheduleId, order: 'seq');

  /// Prefix children of a particular activity-set version.
  Future<List<Map<String, Object?>>> activityItems(String setVersionId) =>
      _rows('ref_activity_set_item', 'set_id', setVersionId);

  /// Required legal anchor, never the latest substitute.
  Future<Map<String, Object?>?> legalSource(String id) =>
      _one('ref_legal_source', id);

  /// Exact jurisdiction version referenced by persisted rules.
  /// This FK lookup does not replace temporal selection of the active
  /// hierarchy.
  Future<Map<String, Object?>?> jurisdictionVersion(String id) =>
      _one('ref_jurisdiction', id);
}
