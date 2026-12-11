import 'package:axioma_contracts/src/commands/command_envelope.dart';
import 'package:axioma_contracts/src/result/result.dart';

/// The single write surface shared by UI, API, AXF and MCP callers.
// A port object keeps future compatible methods on one evolvable boundary.
// ignore: one_member_abstracts
abstract base class CommandBus {
  /// Creates a command dispatch boundary.
  const CommandBus();

  /// Dispatches an envelope through the normative middleware chain.
  Future<Result<R>> dispatch<P, R>(CommandEnvelope<P> envelope);
}
