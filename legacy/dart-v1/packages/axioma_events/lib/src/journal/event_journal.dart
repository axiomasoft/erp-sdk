import 'package:axioma_contracts/axioma_contracts.dart';

/// Append-only event persistence port; durable storage belongs to P7.
// ignore: one_member_abstracts
abstract base class EventJournal {
  /// Persists an already-correlated domain event.
  Future<void> append(EventEnvelope envelope);
}

/// Journal used when durable persistence is disabled.
final class NoopEventJournal extends EventJournal {
  @override
  Future<void> append(EventEnvelope envelope) async {}
}
