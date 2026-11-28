part of '../db/axioma_database.dart';

/// Trusted host storage for disposable tax accumulators only.
/// Projection checkpoints and these rows are committed by one outer
/// transaction.
final class TaxPayerStateStorage {
  TaxPayerStateStorage._(this._access);
  final OrgDataAccess _access;
  StorageDatabase get _db => _access.database._db;

  /// Fixed tenant identity; payloads cannot change it.
  OrgId get orgId => _access.orgId;

  /// Composes projection catch-up and row replacement atomically.
  /// Serializes writers with the same lock as the payer-state projection.
  Future<T> transaction<T>(Future<T> Function() body) =>
      _access.transaction(() async {
        await _db._dialectAdapter.lockPlugin(
          'projection:${orgId.value}:$projectionKey',
        );
        return body();
      });

  /// Stable key shared with the generic projection checkpoint.
  static const projectionKey = 'tax_payer_state';

  /// Reads only this tenant, in deterministic bucket order.
  Future<List<Map<String, Object?>>> read() => _access.transaction(() async {
    final table = _db._table('tax_payer_state');
    final rows =
        await (_db.select(table)..where(
              (t) => t.columnsByName['org_id']!.equals(orgId.value.toString()),
            ))
            .get();
    rows.sort((a, b) => _key(a).compareTo(_key(b)));
    return List.unmodifiable(rows.map(Map<String, Object?>.unmodifiable));
  });

  static String _key(Map<String, Object?> row) => CanonicalJson.canonicalize([
    row['period_year'],
    row['party_id'],
    row['metric_key'],
  ]);

  /// Replaces this tenant's disposable rows, never journal or calculation data.
  /// Unknown columns, duplicate buckets and foreign tenant payloads fail
  /// closed.
  Future<void> replace(Iterable<Map<String, Object?>> values) async {
    final table = _db._table('tax_payer_state');
    final rows = values.map(Map<String, Object?>.of).toList();
    final keys = <String>{};
    final ids = <String>{};
    final decimal = RegExp(r'^-?(?:0|[1-9][0-9]*)(?:\.[0-9]*[1-9])?$');
    for (final row in rows) {
      final metric = row['metric_key'];
      final raw = row['raw_decimal'];
      final watermark = row['source_watermark'];
      if (!row.keys.every(table.columnsByName.containsKey) ||
          (row.containsKey('org_id') &&
              row['org_id'] != orgId.value.toString()) ||
          metric is! String ||
          metric.isEmpty ||
          metric.contains('::') ||
          row['period_year'] is! int ||
          row['as_of'] is! String ||
          watermark is! int ||
          watermark < 0 ||
          row['id'] is! String ||
          (row['id']! as String).isEmpty ||
          !ids.add(row['id']! as String) ||
          !keys.add(_key(row)) ||
          row['value_nano'] != null) {
        throw ArgumentError('Invalid payer-state identity or fields');
      }
      if (BusinessDate.parse(row['as_of']! as String).year !=
          row['period_year']) {
        throw ArgumentError(
          'Payer-state year disagrees with its effective date',
        );
      }
      if (metric.endsWith('.raw_ytd')) {
        if (raw is! String ||
            decimal.stringMatch(raw) != raw ||
            raw == '-0' ||
            row['value_minor'] != null) {
          throw ArgumentError(
            'Raw accumulator requires an exact canonical decimal',
          );
        }
      } else if (raw != null || row['value_minor'] is! int) {
        throw ArgumentError(
          'Monetary accumulator requires integer minor units',
        );
      }
      row['org_id'] = orgId.value.toString();
    }
    await transaction(() async {
      await (_db.delete(table)..where(
            (t) => t.columnsByName['org_id']!.equals(orgId.value.toString()),
          ))
          .go();
      for (final row in rows) {
        await _db._dialectAdapter.insert(table, row);
      }
    });
  }
}
