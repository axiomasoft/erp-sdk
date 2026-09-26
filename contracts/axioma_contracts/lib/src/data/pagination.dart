/// Bounded list request shared by every repository contract.
final class Pagination {
  /// Creates an offset page in a deterministic ordering with an id tie-breaker.
  Pagination({this.limit = 100, this.offset = 0}) {
    if (limit < 1 || limit > 1000 || offset < 0) {
      throw ArgumentError('Pagination requires limit 1..1000 and offset >= 0');
    }
  }

  /// Maximum rows returned.
  final int limit;

  /// Number of rows skipped in the same stable ordering.
  final int offset;
}
