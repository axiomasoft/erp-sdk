/// Recoverable temporal content or concurrency conflict.
sealed class TemporalWriteError implements Exception {
  /// Describes the rejected operation.
  const TemporalWriteError(this.message);

  /// Context for diagnostics; rejected data is never silently corrected.
  final String message;
  @override
  String toString() => 'TemporalWriteError: $message';
}

/// A target is missing, already retired, or belongs to another key/scope.
final class SupersedeTargetNotActive extends TemporalWriteError {
  /// Creates a target conflict.
  const SupersedeTargetNotActive(super.message);
}

/// A syntactically valid interval is empty or reversed.
final class InvalidInterval extends TemporalWriteError {
  /// Creates an interval conflict.
  const InvalidInterval(super.message);
}

/// An active interval overlaps another active version of the same key.
final class OverlapViolation extends TemporalWriteError {
  /// Preserves the underlying PG guard error when applicable.
  const OverlapViolation(super.message, {this.cause});

  /// Original database exception, if the declarative guard detected the error.
  final Object? cause;
}

/// A write guard failed despite serialization; investigate lock discipline.
final class ConcurrentSupersede extends TemporalWriteError {
  /// Creates a serialization tripwire.
  const ConcurrentSupersede(super.message);
}
