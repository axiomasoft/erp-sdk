import 'package:axioma_contracts/axioma_contracts.dart';

import 'package:axioma_core/src/commands/middleware/command_middleware.dart';

/// Executes one typed command payload.
typedef CommandHandler<P, R> =
    Future<Result<R>> Function(CommandContext context, P payload);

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
  });

  /// Stable command key.
  final String key;

  /// Typed application handler.
  final CommandHandler<P, R> handler;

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
    if (_commands.containsKey(spec.key)) {
      throw StateError('Command already registered: ${spec.key}');
    }
    _commands[spec.key] = _OwnedCommand(spec, owner ?? spec);
  }

  /// Looks up one command by key.
  CommandSpec<dynamic, dynamic>? spec(String key) => _commands[key]?.spec;

  /// Read-only snapshot in registration order.
  Iterable<CommandSpec<dynamic, dynamic>> get all =>
      List.unmodifiable(_commands.values.map((entry) => entry.spec));

  /// Commands exposed as MCP tools.
  Iterable<CommandSpec<dynamic, dynamic>> get mcpTools =>
      all.where((spec) => spec.mcpTool != null);

  /// Commands exposed as AXF actions.
  Iterable<CommandSpec<dynamic, dynamic>> get axfActions =>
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

  final CommandSpec<dynamic, dynamic> spec;
  final Object owner;
}
