import 'package:mcp_dart/mcp_dart.dart';

enum ToolTier { tier0 }

enum ToolPermission { read }

class SpikeTool {
  const SpikeTool({
    required this.name,
    required this.tier,
    required this.permission,
    required this.argsSchema,
  });

  final String name;
  final ToolTier tier;
  final ToolPermission permission;
  final ToolInputSchema argsSchema;
}

final pingTool = SpikeTool(
  name: 'axioma_ping',
  tier: ToolTier.tier0,
  permission: ToolPermission.read,
  argsSchema: JsonSchema.object(
    properties: {'echo': JsonSchema.string()},
    required: ['echo'],
    additionalProperties: false,
  ),
);

McpServer createServer() {
  final server = McpServer(
    const Implementation(name: 'axioma-sp1', version: '0.1.0'),
    options: const McpServerOptions(
      capabilities: ServerCapabilities(tools: ServerCapabilitiesTools()),
    ),
  );
  registerPingTool(server, pingTool);
  return server;
}

void registerPingTool(McpServer server, SpikeTool tool) {
  if (!RegExp(r'^[a-z0-9_-]+$').hasMatch(tool.name)) {
    throw ArgumentError.value(tool.name, 'name', 'invalid MCP tool name');
  }
  server.registerTool(
    tool.name,
    description: 'Tier 0 read: echoes a string',
    inputSchema: tool.argsSchema,
    callback: (args, extra) async =>
        CallToolResult(content: [TextContent(text: 'pong: ${args['echo']}')]),
  );
}
