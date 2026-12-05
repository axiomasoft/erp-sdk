import 'package:axioma_contracts/axioma_contracts.dart';

import 'package:axioma_core/src/commands/command_registry.dart';
import 'package:axioma_core/src/commands/middleware/command_middleware.dart';
import 'package:axioma_core/src/lifecycle/kernel_readiness.dart';

/// Command bus with a fixed externally supplied policy chain.
final class CommandBusImpl extends CommandBus {
  /// Creates the process command bus.
  CommandBusImpl({
    required this._registry,
    required List<CommandMiddleware> chain,
    required this._context,
    required this._readiness,
  }) : _chain = List.unmodifiable(chain);

  final CommandRegistry _registry;
  final List<CommandMiddleware> _chain;
  final AxiomaContext Function() _context;
  final KernelReadiness _readiness;

  /// Looks up the registered [CommandSpec] for [commandKey], if any.
  CommandSpec<Object?, Object?>? specFor(String commandKey) =>
      _registry.spec(commandKey);

  @override
  Future<Result<R>> dispatch<P, R>(CommandEnvelope<P> envelope) {
    if (!_readiness.isReady) throw StateError('kernel not ready');
    final untyped = _registry.spec(envelope.commandKey);
    if (untyped == null) {
      return Future.value(
        Result.failure(
          NotFoundFailure(
            entityType: 'command',
            entityId: envelope.commandKey,
          ),
        ),
      );
    }
    final spec = untyped as CommandSpec<P, R>;
    final context = CommandContext(
      envelope: envelope,
      spec: spec,
      context: _context(),
    );
    var next = () => (context.isRecovery ? spec.recover! : spec.handler)(
      context,
      envelope.payload,
    );
    for (final middleware in _chain.reversed) {
      final inner = next;
      next = () => middleware.invoke<R>(context, inner);
    }
    return _readiness.run(next);
  }
}
