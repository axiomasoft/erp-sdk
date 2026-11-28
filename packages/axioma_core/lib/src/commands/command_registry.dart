import 'package:axioma_contracts/axioma_contracts.dart';

import 'package:axioma_core/src/commands/middleware/command_middleware.dart';

/// Executes one typed command payload.
typedef CommandHandler<P, R> =
    Future<Result<R>> Function(CommandContext context, P payload);

/// Which boundary owns the command effect (ADR-109).
enum CommandCompletion {
  /// Handler, audit and receipt share the data transaction. No external I/O.
  atomic,

  /// Handler owns its transaction and durable idempotency. It must accept the
  /// same key on every retry, including concurrent requests from another node.
  idempotentHandler,

  /// Effect may leave the process. Pending invokes only [CommandSpec.recover].
  external,
}

/// Explicit portable representation of a typed successful receipt.
final class CommandResultCodec<R> {
  /// Both functions must preserve the result across process/version boundaries.
  const CommandResultCodec({required this.encode, required this.decode});

  /// Encodes a result to canonical JSON primitives.
  final Object? Function(R value) encode;

  /// Decodes the version declared by [CommandSpec.receiptVersion].
  final R Function(Object? json) decode;
}

/// Optional MCP projection of a command specification.
final class McpToolBinding {
  /// Creates an MCP tool binding.
  const McpToolBinding({required this.toolName, required this.description});

  /// Externally visible tool name.
  final String toolName;

  /// Human-readable tool description.
  final String description;
}

/// Optional AXF projection of a command specification.
final class AxfActionBinding {
  /// Creates an AXF action binding.
  const AxfActionBinding({required this.actionId});

  /// Stable declarative action identifier.
  final String actionId;
}

/// One command's handler, permission and shared input schema.
final class CommandSpec<P, R> {
  /// Creates a typed command specification.
  const CommandSpec({
    required this.key,
    required this.handler,
    required this.requiredAbility,
    required this.payloadJsonSchema,
    this.mcpTool,
    this.axfAction,
    this.completion = CommandCompletion.atomic,
    this.receiptVersion = 1,
    this.encodePayload,
    this.resultCodec,
    this.recover,
  });

  /// Stable command key.
  final String key;

  /// Typed application handler.
  final CommandHandler<P, R> handler;

  /// Effect ownership; never wrap a financial ledger or network call in atomic.
  final CommandCompletion completion;

  /// Bump when payload semantics or the persisted result format changes.
  final int receiptVersion;

  /// Required for non-JSON payloads. Must include every effect-bearing field.
  final Object? Function(P payload)? encodePayload;

  /// Required for results other than portable JSON primitives/collections.
  final CommandResultCodec<R>? resultCodec;

  /// External recovery reads an existing durable intent/provider outcome; it
  /// must never resubmit the effect. A failure retains the pending receipt.
  final CommandHandler<P, R>? recover;

  /// Whether a recovery entry point is registered, without erasing its type.
  bool get hasRecovery => recover != null;

  /// Type-erased serialization at the registry boundary, without dynamic API.
  Object? payloadJson(Object? payload) =>
      encodePayload == null ? payload : encodePayload!(payload as P);

  /// Converts a successful result for durable storage.
  Object? resultJson(Object? result) =>
      resultCodec == null ? result : resultCodec!.encode(result as R);

  /// Reconstructs one durable successful result.
  Object? resultFromJson(Object? json) =>
      resultCodec == null ? json : resultCodec!.decode(json);

  /// Ability checked by the PEP before execution.
  final String requiredAbility;

  /// Single schema reused by validation, MCP and AXF.
  final Map<String, Object?> payloadJsonSchema;

  /// MCP exposure, when present.
  final McpToolBinding? mcpTool;

  /// AXF exposure, when present.
  final AxfActionBinding? axfAction;
}

/// Process-local single catalog of commands and their projections.
final class CommandRegistry {
  final Map<String, _OwnedCommand> _commands = {};

  /// Registers a unique command, associating it with an unload owner.
  void register<P, R>(CommandSpec<P, R> spec, {Object? owner}) {
    if (spec.key.isEmpty) {
      throw ArgumentError.value(spec.key, 'spec.key', 'Must not be empty');
    }
    if (spec.receiptVersion < 1 ||
        (spec.recover != null &&
            spec.completion != CommandCompletion.external)) {
      throw ArgumentError('Invalid command completion contract');
    }
    if (_commands.containsKey(spec.key)) {
      throw StateError('Command already registered: ${spec.key}');
    }
    _commands[spec.key] = _OwnedCommand(spec, owner ?? spec);
  }

  /// Looks up one command by key.
  CommandSpec<Object?, Object?>? spec(String key) => _commands[key]?.spec;

  /// Read-only snapshot in registration order.
  Iterable<CommandSpec<Object?, Object?>> get all =>
      List.unmodifiable(_commands.values.map((entry) => entry.spec));

  /// Commands exposed as MCP tools.
  Iterable<CommandSpec<Object?, Object?>> get mcpTools =>
      all.where((spec) => spec.mcpTool != null);

  /// Commands exposed as AXF actions.
  Iterable<CommandSpec<Object?, Object?>> get axfActions =>
      all.where((spec) => spec.axfAction != null);

  /// Removes every contribution registered by [owner].
  void unregisterOwner(Object owner) {
    _commands.removeWhere(
      (_, entry) => identical(entry.owner, owner) || entry.owner == owner,
    );
  }
}

final class _OwnedCommand {
  const _OwnedCommand(this.spec, this.owner);

  final CommandSpec<Object?, Object?> spec;
  final Object owner;
}
