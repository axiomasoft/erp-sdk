import 'package:axioma_contracts/axioma_contracts.dart';

import 'package:axioma_utils/src/ids/ulid_generator.dart';

/// Deterministic sequence; exhaustion is a test setup error.
final class FixedUlidGenerator implements UlidGenerator {
  /// Copies the sequence so external mutations cannot change generated IDs.
  FixedUlidGenerator(Iterable<Ulid> sequence)
    : _sequence = List<Ulid>.of(sequence).iterator;

  final Iterator<Ulid> _sequence;

  @override
  Ulid next() {
    if (!_sequence.moveNext()) throw StateError('ULID sequence exhausted');
    return _sequence.current;
  }
}
