import 'package:axioma_contracts/axioma_contracts.dart';

import 'package:axioma_utils/src/time/clock.dart';

/// Mutable, explicit time source for deterministic tests.
final class FixedClock implements Clock {
  /// Requires UTC; local instants must be converted at the input boundary.
  FixedClock(DateTime utc) : _now = utc {
    now = utc;
  }

  DateTime _now;

  /// Replaces the current UTC instant.
  // The blueprint exposes nowUtc() as the read operation.
  // ignore: avoid_setters_without_getters
  set now(DateTime utc) {
    if (!utc.isUtc) throw ArgumentError.value(utc, 'utc', 'Must be UTC');
    _now = utc;
  }

  /// Moves the clock by the supplied duration.
  void advance(Duration d) => _now = _now.add(d);

  @override
  DateTime nowUtc() => _now;

  @override
  BusinessDate todayInOffset(Duration utcOffset) =>
      BusinessDate.ofUtc(_now.add(utcOffset));
}
