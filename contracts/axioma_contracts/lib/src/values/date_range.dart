import 'package:axioma_contracts/src/values/business_date.dart';
import 'package:meta/meta.dart';

/// Half-open calendar interval [from, to); a null end means infinity.
@immutable
final class DateRange {
  /// Rejects empty and reversed intervals.
  DateRange(this.from, this.to) {
    if (to != null && to!.compareTo(from) <= 0) {
      throw ArgumentError('required: from < to');
    }
  }

  /// Inclusive start.
  final BusinessDate from;

  /// Exclusive end, or infinity.
  final BusinessDate? to;

  /// Whether the end is unbounded.
  bool get isOpenEnded => to == null;

  /// Tests the inclusive start and exclusive end.
  bool contains(BusinessDate d) =>
      from.compareTo(d) <= 0 && (to == null || d.compareTo(to!) < 0);

  /// Adjacent intervals do not overlap.
  bool overlaps(DateRange other) =>
      (to == null || other.from.compareTo(to!) < 0) &&
      (other.to == null || from.compareTo(other.to!) < 0);

  /// Returns the common interval, or null when disjoint.
  DateRange? intersect(DateRange other) {
    if (!overlaps(other)) return null;
    final start = from.compareTo(other.from) >= 0 ? from : other.from;
    final end = to == null
        ? other.to
        : other.to == null
        ? to
        : to!.compareTo(other.to!) <= 0
        ? to
        : other.to;
    return DateRange(start, end);
  }

  @override
  bool operator ==(Object other) =>
      other is DateRange && from == other.from && to == other.to;

  @override
  int get hashCode => Object.hash(from, to);
}
