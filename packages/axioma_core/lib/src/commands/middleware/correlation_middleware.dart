import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/src/commands/middleware/command_middleware.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Rejects uncorrelated writes and binds valid IDs to the current Zone.
final class CorrelationMiddleware extends CommandMiddleware {
  /// Creates the correlation gate.
  const CorrelationMiddleware();

  @override
  Future<Result<R>> invoke<R>(
    CommandContext context,
    CommandNext<R> next,
  ) {
    final correlation = context.envelope.correlationId;
    if (correlation == null) {
      return Future.value(
        Result.failure(
          ValidationFailure(code: 'OBS_CORRELATION_MISSING'),
        ),
      );
    }
    return Observability.runWithContext(
      TelemetryContext(
        correlationId: correlation.toUlid(),
        causationId: context.envelope.causationId,
      ),
      next,
    );
  }
}
