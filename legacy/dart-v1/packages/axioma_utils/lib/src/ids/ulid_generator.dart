import 'dart:typed_data';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_utils/src/time/clock.dart';
import 'package:uuid/data.dart';
import 'package:uuid/uuid.dart';

/// Source of fresh sortable identifiers.
// Frozen injection port prescribed by the P4.1 blueprint.
// ignore: one_member_abstracts
abstract interface class UlidGenerator {
  /// Creates the next identifier.
  Ulid next();
}

/// Encodes uuid v7 bytes with the contracts Crockford codec (D29 fallback).
///
/// Time comes exclusively from Clock. Strict ordering within one millisecond
/// is not promised by the pinned uuid. Ordering across milliseconds
/// is preserved.
final class UuidV7UlidGenerator implements UlidGenerator {
  /// Uses the injected time source and uuid's secure entropy generator.
  UuidV7UlidGenerator(this._clock);

  final Clock _clock;
  final Uuid _uuid = const Uuid();

  @override
  Ulid next() {
    final utc = _clock.nowUtc();
    if (!utc.isUtc) throw ArgumentError.value(utc, 'clock', 'Must return UTC');
    final ms = utc.millisecondsSinceEpoch;
    if (ms < 0 || ms >= (1 << 48)) {
      throw RangeError.range(ms, 0, (1 << 48) - 1, 'millisecondsSinceEpoch');
    }
    final bytes = Uint8List(16);
    _uuid.v7buffer(bytes, config: V7Options(ms, null));
    return Ulid.fromBytes(bytes);
  }
}
