import 'package:axioma_contracts/axioma_contracts.dart';

/// Injected time source for UTC timestamps and organization calendar dates.
abstract interface class Clock {
  /// Current instant, always UTC.
  DateTime nowUtc();

  /// Current organization date using the MVP fixed offset.
  BusinessDate todayInOffset(Duration utcOffset);
}

/// The sole system-time boundary (ERP-IMPL D45).
final class SystemClock implements Clock {
  /// Creates a stateless system time source.
  const SystemClock();

  @override
  DateTime nowUtc() => DateTime.now().toUtc();

  @override
  BusinessDate todayInOffset(Duration utcOffset) =>
      BusinessDate.ofUtc(nowUtc().add(utcOffset));
}
