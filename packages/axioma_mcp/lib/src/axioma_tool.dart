import 'human_initiator.dart';
import 'tool_tier.dart';

/// Result of a single tool execution inside the contour registry.
final class AxiomaToolResult {
  const AxiomaToolResult.success(this.value) : errorMessage = null;
  const AxiomaToolResult.failure(this.errorMessage) : value = null;

  final Map<String, dynamic>? value;
  final String? errorMessage;

  bool get isSuccess => value != null;
}

/// Canonical MCP tool definition (see module spec §B–§D).
abstract class AxiomaTool {
  String get name;

  ToolTier get tier;

  String get requiredPermission;

  /// Default-compatible migration: missing schemas fail registration.
  Map<String, Object?> get inputSchema => const {};

  /// Money-excluded / AI-forbidden abilities (INV-ASSIST-3).
  bool get aiForbidden => false;

  AxiomaToolResult execute(
    Map<String, dynamic> arguments,
    HumanInitiator initiator,
  );
}
