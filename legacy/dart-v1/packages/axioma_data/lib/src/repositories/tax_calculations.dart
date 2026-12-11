part of '../db/axioma_database.dart';

/// Immutable portable readback of one header and its ordered steps.
final class StoredTaxCalculation {
  /// Freezes all row maps; values are storage primitives.
  StoredTaxCalculation(
    Map<String, Object?> header,
    Iterable<Map<String, Object?>> steps,
  ) : header = Map.unmodifiable(header),
      steps = List.unmodifiable(steps.map(Map<String, Object?>.unmodifiable));

  /// Calculation header with its immutable organization identity.
  final Map<String, Object?> header;

  /// Trace rows ordered exclusively by seq.
  final List<Map<String, Object?>> steps;
}

/// Trusted host persistence confined to two tenant tax tables.
/// This is a storage capability, not an end-user authorization endpoint.
final class TaxCalculationStorage {
  TaxCalculationStorage._(this._access);
  final OrgDataAccess _access;
  StorageDatabase get _db => _access.database._db;

  /// Organization permanently bound at construction.
  OrgId get orgId => _access.orgId;

  /// Appends the header and every step in a single tenant transaction.
  Future<void> append(
    Map<String, Object?> header,
    Iterable<Map<String, Object?>> steps,
  ) async {
    final h = Map<String, Object?>.of(header);
    final rows = steps.map(Map<String, Object?>.of).toList();
    final calculation = h['id'];
    if (calculation is! String || calculation.isEmpty) {
      throw ArgumentError('Missing calculation id');
    }
    void validate(String tableName, Map<String, Object?> row) {
      final table = _db._table(tableName);
      if (row.containsKey('org_id') &&
          row['org_id'] != orgId.value.toString()) {
        throw ArgumentError('Foreign calculation organization');
      }
      if (!row.keys.every(table.columnsByName.containsKey)) {
        throw ArgumentError('Unknown calculation field');
      }
      row['org_id'] = orgId.value.toString();
    }

    validate('tax_calculation', h);
    final ids = <String>{};
    for (var seq = 0; seq < rows.length; seq++) {
      final row = rows[seq];
      validate('tax_calc_step', row);
      if (row['calculation_id'] != calculation ||
          row['seq'] != seq ||
          row['id'] is! String ||
          !ids.add(row['id']! as String)) {
        throw ArgumentError('Invalid calculation step identity or order');
      }
    }
    await _access.transaction(() async {
      await _db._dialectAdapter.insert(_db._table('tax_calculation'), h);
      for (final row in rows) {
        await _db._dialectAdapter.insert(_db._table('tax_calc_step'), row);
      }
    });
  }

  /// Reads only this organization; foreign identities are indistinguishable
  /// from absent identities. Header and steps share a transaction.
  Future<StoredTaxCalculation?> read(String id) =>
      _access.transaction(() async {
        Expression<bool> own(_SchemaTable t) =>
            t.columnsByName['org_id']!.equals(orgId.value.toString());
        final h = _db._table('tax_calculation');
        final header =
            await (_db.select(h)
                  ..where((t) => own(t) & t.columnsByName['id']!.equals(id)))
                .getSingleOrNull();
        if (header == null) return null;
        final s = _db._table('tax_calc_step');
        final rows =
            await (_db.select(s)
                  ..where(
                    (t) =>
                        own(t) & t.columnsByName['calculation_id']!.equals(id),
                  )
                  ..orderBy([
                    (t) => OrderingTerm(expression: t.columnsByName['seq']!),
                  ]))
                .get();
        return StoredTaxCalculation(header, rows);
      });
}
