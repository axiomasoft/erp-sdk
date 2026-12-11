import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Stored temporal content version; hydration of referenced models is separate.
final class TaxTemporalRecord implements TemporalRow {
  /// Freezes primitive on-disk fields; the temporal repository owns metadata.
  TaxTemporalRecord(Map<String, Object?> values)
    : values = Map.unmodifiable(values);

  /// Portable row values, with ISO dates and UTC microsecond instants.
  final Map<String, Object?> values;
  @override
  String get id => values['id'] as String? ?? '';
  @override
  String get validFrom => values['valid_from']! as String;
  @override
  String? get validTo => values['valid_to'] as String?;
  @override
  int get recordedAt => values['recorded_at'] as int? ?? 0;
  @override
  String? get supersededById => values['superseded_by_id'] as String?;
  @override
  int? get supersededAt => values['superseded_at'] as int?;
}

/// Codec for the finite set of tax-owned temporal tables.
final class TaxTemporalCodec implements TemporalCodec<TaxTemporalRecord> {
  /// Rejects access outside the tax temporal catalog.
  TaxTemporalCodec(this.tableName) {
    if (!const {
      'tax_rule',
      'tax_deadline_rule',
      'ref_jurisdiction',
      'ref_activity_set',
      'ref_index_coefficient',
      'ref_production_calendar',
      'ref_working_week',
    }.contains(tableName)) {
      throw ArgumentError('Not a tax temporal table');
    }
  }
  @override
  final String tableName;
  @override
  Map<String, Object?> encode(TaxTemporalRecord row) => {
    for (final entry in row.values.entries)
      if (!const {
        'id',
        'valid_from',
        'valid_to',
        'recorded_at',
        'superseded_by_id',
        'superseded_at',
      }.contains(entry.key))
        entry.key: entry.value,
  };
  @override
  TaxTemporalRecord decode(Map<String, Object?> values) =>
      TaxTemporalRecord(values);
}

/// Constructs scoped temporal repositories without exposing SQL or Drift.
final class TaxTemporalRepositories {
  /// Binds content storage and the shared clock/identifier generators.
  const TaxTemporalRepositories({
    required this.database,
    required this.clock,
    required this.ids,
  });

  /// Owning data facade.
  final AxiomaDatabase database;

  /// Write timestamp source.
  final Clock clock;

  /// Shared version identity generator.
  final UlidGenerator ids;

  /// Creates a repository restricted to a declared temporal tax table.
  TemporalRepository<TaxTemporalRecord> table(String name) =>
      database.temporal(codec: TaxTemporalCodec(name), clock: clock, ids: ids);
}
