import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';

/// Actions resolve registered commands and dispatch through the existing PDP
/// middleware. Session provenance is read at the click boundary, never cached.
final class UiActionDispatcher {
  /// Creates a ui action dispatcher from host inputs.
  const UiActionDispatcher(this.context, this.registry, this.envelopes);

  /// Host-bound application context.
  final AxiomaContext context;

  /// Registered commands or slots owned by the host.
  final CommandRegistry registry;

  /// Sole core builder for authenticated command provenance.
  final CommandEnvelopeFactory envelopes;

  /// Builds authenticated provenance at click time and invokes the command bus.
  Future<Result<R>> dispatch<P, R>(
    String command,
    P payload, {
    required String idempotencyKey,
  }) {
    final session = context.session;
    final org = session.orgId;
    if (!session.isAuthenticated ||
        org == null ||
        session.initiator.actorKind != ActorKind.user ||
        registry.spec(command) == null ||
        idempotencyKey.isEmpty) {
      return Future.value(
        Result.failure(
          PermissionFailure(
            message: 'Action unavailable',
            action: command,
            resource: command,
          ),
        ),
      );
    }
    return context.commands.dispatch<P, R>(
      envelopes.command(
        commandKey: command,
        payload: payload,
        orgId: org,
        initiator: session.initiator,
        idempotencyKey: idempotencyKey,
      ),
    );
  }
}
