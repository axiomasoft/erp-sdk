import 'package:axioma_contracts/src/values/ulid.dart';

/// Authenticated source of an operation (12 §3.1).
enum ActorKind {
  /// Human acting through the application.
  user,

  /// Scheduler or other trusted system job.
  system,

  /// Authorized assistant executor.
  ai,

  /// Loaded module.
  plugin,

  /// External integration.
  integration,
}

/// Provenance supplied by the authenticated entry point (INV-ASSIST-5).
final class Initiator {
  /// Creates immutable operation provenance.
  const Initiator({
    required this.actorKind,
    this.userId,
    this.sessionId,
    this.pluginKey,
  });

  /// Kind of initiating actor.
  final ActorKind actorKind;

  /// Authenticated user, when present.
  final Ulid? userId;

  /// Session identifier from the entry point.
  final String? sessionId;

  /// Owning plugin key, when initiated by a module.
  final String? pluginKey;
}
