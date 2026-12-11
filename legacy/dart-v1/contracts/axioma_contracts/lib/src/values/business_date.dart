import 'package:meta/meta.dart';

/// Calendar date without a time or timezone; UTC is used for day arithmetic.
@immutable
final class BusinessDate implements Comparable<BusinessDate> {
  /// Constructs a calendar date; input parsers validate external dates.
  const BusinessDate(this.year, this.month, this.day);

  /// Parses and validates exactly YYYY-MM-DD, without date normalization.
  factory BusinessDate.parse(String yyyyMmDd) {
    if (!RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$').hasMatch(yyyyMmDd)) {
      throw FormatException('Expected YYYY-MM-DD', yyyyMmDd);
    }
    final year = int.parse(yyyyMmDd.substring(0, 4));
    final month = int.parse(yyyyMmDd.substring(5, 7));
    final day = int.parse(yyyyMmDd.substring(8, 10));
    final normalized = DateTime.utc(year, month, day);
    if (normalized.year != year ||
        normalized.month != month ||
        normalized.day != day) {
      throw FormatException('Invalid calendar date', yyyyMmDd);
    }
    return BusinessDate(year, month, day);
  }

  /// Takes the calendar components of a UTC instant.
  factory BusinessDate.ofUtc(DateTime utc) {
    if (!utc.isUtc) throw ArgumentError.value(utc, 'utc', 'Must be UTC');
    return BusinessDate(utc.year, utc.month, utc.day);
  }

  /// Year component.
  final int year;

  /// Month component.
  final int month;

  /// Day component.
  final int day;

  /// Adds calendar days without daylight-saving transitions.
  BusinessDate addDays(int days) => BusinessDate.ofUtc(
    DateTime.utc(year, month, day).add(Duration(days: days)),
  );

  /// Whole days since 1970-01-01 UTC.
  int get daysSinceEpoch =>
      DateTime.utc(year, month, day).difference(DateTime.utc(1970)).inDays;

  /// Whether this date precedes the other date.
  bool isBefore(BusinessDate other) => compareTo(other) < 0;

  /// Whether this date follows the other date.
  bool isAfter(BusinessDate other) => compareTo(other) > 0;

  @override
  int compareTo(BusinessDate other) {
    final y = year.compareTo(other.year);
    if (y != 0) return y;
    final m = month.compareTo(other.month);
    return m != 0 ? m : day.compareTo(other.day);
  }

  @override
  bool operator ==(Object other) =>
      other is BusinessDate &&
      year == other.year &&
      month == other.month &&
      day == other.day;

  @override
  int get hashCode => Object.hash(year, month, day);

  @override
  String toString() =>
      '${year.toString().padLeft(4, '0')}-'
      '${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
}
