import 'axioma_tool.dart';
import 'human_initiator.dart';
import 'tool_tier.dart';

final class ToolCatalogEntry {
  const ToolCatalogEntry({
    required this.name,
    required this.tier,
    required this.requiredPermission,
  });

  final String name;
  final ToolTier tier;
  final String requiredPermission;
}

/// Single registry for MCP tools with catalog + invoke gates (axioma_mcp §D).
final class AxiomaMcpServer {
  final Map<String, AxiomaTool> _tools = {};

  void registerTool(AxiomaTool tool) {
    _tools[tool.name] = tool;
  }

  /// Catalog gate: money-excluded and permission-denied tools are absent.
  List<ToolCatalogEntry> catalogFor(HumanInitiator initiator) {
    return _tools.values
        .where((tool) => !tool.aiForbidden)
        .where((tool) => initiator.hasPermission(tool.requiredPermission))
        .map(
          (tool) => ToolCatalogEntry(
            name: tool.name,
            tier: tool.tier,
            requiredPermission: tool.requiredPermission,
          ),
        )
        .toList();
  }

  /// Invoke gate: repeats catalog rules before execution.
  AxiomaToolResult invoke(
    String toolName,
    Map<String, dynamic> arguments,
    HumanInitiator initiator,
  ) {
    final tool = _tools[toolName];
    if (tool == null) {
      return const AxiomaToolResult.failure('tool_not_registered');
    }
    if (tool.aiForbidden) {
      return const AxiomaToolResult.failure('ai_forbidden');
    }
    if (!initiator.hasPermission(tool.requiredPermission)) {
      return const AxiomaToolResult.failure('permission_denied');
    }
    return tool.execute(arguments, initiator);
  }
}
