import 'package:axioma_data/src/temporal/temporal_row.dart';

/// The sole write path for temporal versions (I3/I4).
abstract interface class TemporalRepository<T extends TemporalRow> {
  /// Appends a fresh version and retires the named active versions atomically.
  /// Historical validTo is preserved. Closing an interval with a bounded copy
  /// and an adjacent successor requires both calls in one database transaction.
  Future<T> supersede(T newVersion, {List<String> supersedes = const []});

  /// Returns the complete scoped slice, ordered by key, validFrom and id.
  /// validAt uses calendar components as supplied (prefer DateTime(y, m, d));
  /// knowledgeAt is an instant converted to UTC, with microsecond precision.
  Future<List<T>> asOf(DateTime validAt, {DateTime? knowledgeAt});
}
