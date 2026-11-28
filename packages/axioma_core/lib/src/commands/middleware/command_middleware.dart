import 'package:axioma_contracts/axioma_contracts.dart';

import 'package:axioma_core/src/commands/command_registry.dart';

/// Invocation state shared by the normative command middleware chain.
final class CommandContext {
  /// Creates middleware state for one dispatch.
  CommandContext({
    required this.envelope,
    required this.spec,
    required this.context,
  });

  /// Immutable invocation envelope.
  final CommandEnvelope<Object?> envelope;

  /// Registry metadata for the selected handler.
  final CommandSpec<Object?, Object?> spec;

  /// Facets available to policy and application code.
  final AxiomaContext context;

  /// Decision bound by the PEP for subsequent durable audit.
  Decision? authzDecision;

  /// Set by storage when an external attempt is already pending.
  /// The bus selects the read-only recovery handler after normal PEP checks.
  bool isRecovery = false;
}

/// Remaining command chain.
typedef CommandNext<R> = Future<Result<R>> Function();

/// One composable command policy stage.
// Middleware is intentionally an evolvable object boundary.
// ignore: one_member_abstracts
abstract base class CommandMiddleware {
  /// Creates a middleware implementation.
  const CommandMiddleware();

  /// Applies this policy before or around [next].
  Future<Result<R>> invoke<R>(CommandContext context, CommandNext<R> next);
}
