import 'dart:convert';

import 'package:axioma_agentools/axioma_agentools.dart';

import 'axioma_tool.dart';
import 'human_initiator.dart';
import 'tool_tier.dart';

/// Catalog entry exposed by [AxiomaMcpServer].
final class ToolCatalogEntry {
  /// Creates a catalog summary entry.
  const ToolCatalogEntry({
    required this.name,
    required this.tier,
    required this.requiredPermission,
  });

  /// Registered canonical tool name.
  final String name;

  /// Risk tier classification.
  final ToolTier tier;

  /// Required host permission identifier.
  final String requiredPermission;
}

/// Callback executing an authorized stateless `tools/call` invocation on
/// `POST /mcp/v1`.
typedef StatelessToolCallHandler = Future<Map<String, Object?>> Function(
  String toolName,
  Map<String, Object?> arguments,
);

/// Single registry for MCP tools and stateless MCP `2026-07-28` HTTP
/// transport (`POST /mcp/v1`) delegated to [StatelessMcpServerProfile] from
/// `axioma_agentools` (`agentools_mcp_dart`).
final class AxiomaMcpServer {
  final Map<String, AxiomaTool> _tools = {};
  final List<Map<String, Object?>> _descriptors = [];

  /// Registers a legacy [AxiomaTool] definition.
  void registerTool(AxiomaTool tool) {
    if (tool.name.isEmpty ||
        tool.requiredPermission.isEmpty ||
        tool.inputSchema.isEmpty) {
      throw ArgumentError('Tool requires name, permission and schema');
    }
    if (_tools.containsKey(tool.name)) throw StateError('Duplicate tool');
    _tools[tool.name] = tool;

    final normalizedName = tool.name.replaceAll('.', '_');
    if (RegExp(r'^[a-z][a-z0-9]*(_[a-z0-9]+)+$').hasMatch(normalizedName) &&
        tool.inputSchema['type'] == 'object' &&
        tool.inputSchema['additionalProperties'] == false) {
      final sideEffect = switch (tool.tier) {
        ToolTier.readOnly => 'read',
        ToolTier.draft => 'draft',
        ToolTier.operational => 'write',
        ToolTier.standingPreAuth => 'irreversible',
      };
      final synthesized = const AxiomaDescriptorSynthesizer().synthesize(
        canonicalName: normalizedName,
        purpose: 'Execute ${tool.name} under host authorization.',
        callWhen: 'Authenticated operator requires ${tool.name}.',
        requiredArguments: 'See schema properties.',
        example: '{}',
        inputSchema: tool.inputSchema,
        actionProfile: ActionProfile(
          sideEffect: sideEffect,
          confirmation: tool.tier.level >= 2 ? 'confirm' : 'none',
          idempotentCommit: tool.tier.level >= 1,
        ),
        annotations: ToolAnnotations(
          readOnlyHint: tool.tier == ToolTier.readOnly,
          destructiveHint: tool.tier == ToolTier.standingPreAuth,
          idempotentHint: tool.tier.level >= 1,
          openWorldHint: false,
        ),
        moduleId: 'com.axioma.core',
        moduleVersion: '0.1.0',
      );
      _descriptors.add(synthesized.descriptor);
    }
  }

  /// Registers a pre-synthesized canonical MCP descriptor record.
  void registerDescriptor(AxiomaMcpToolRecord record) {
    if (_descriptors.any((d) => d['name'] == record.wireName)) {
      throw StateError('Duplicate tool descriptor: ${record.wireName}');
    }
    _descriptors.add(record.descriptor);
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

  /// Builds a fresh [StatelessMcpServerProfile] (`2026-07-28`) over registered
  /// descriptors with Merkle catalog pinning.
  StatelessMcpServerProfile buildStatelessProfile({
    String serverName = 'axioma-mcp',
    String serverVersion = '0.1.0',
  }) => StatelessMcpServerProfile(
    serverName: serverName,
    serverVersion: serverVersion,
    toolDescriptors: _descriptors,
  );

  /// Handles `POST /mcp/v1` via [StatelessMcpServerProfile] (`agentools_mcp_dart`),
  /// enforcing `MCP-Protocol-Version`, `Mcp-Name`, forbidding `Mcp-Session-Id`,
  /// and running [ForbiddenContextArgumentGuard] before dispatching.
  Future<StatelessHttpResponse> handleHttpPost({
    required Map<String, String> headers,
    required String bodyJson,
    StatelessToolCallHandler? onToolCall,
    String serverName = 'axioma-mcp',
    String serverVersion = '0.1.0',
  }) async {
    final decoded = jsonDecode(bodyJson);
    if (decoded is! Map<String, Object?>) {
      return StatelessHttpResponse(
        statusCode: 400,
        headers: const {'content-type': 'application/json'},
        body: const {
          'jsonrpc': '2.0',
          'id': null,
          'error': {
            'code': StatelessMcpProtocol.errorInvalidRequest,
            'message': 'Request body must be a JSON-RPC object.',
          },
        },
      );
    }
    final profile = buildStatelessProfile(
      serverName: serverName,
      serverVersion: serverVersion,
    );
    return profile.handleHttpRequest(
      httpMethod: 'POST',
      headers: headers,
      jsonRpcBody: decoded,
      dispatcher: (method, params, _) async {
        if (method == 'tools/call') {
          final name = params['name']! as String;
          final args = Map<String, Object?>.from(
            params['arguments'] as Map<String, Object?>? ?? const {},
          );
          if (_tools[name]?.aiForbidden ?? false) {
            return {
              'isError': true,
              'content': const [
                {'type': 'text', 'text': 'ai_forbidden'},
              ],
            };
          }
          if (onToolCall != null) {
            return onToolCall(name, args);
          }
          return {
            'isError': true,
            'content': const [
              {'type': 'text', 'text': 'host_authorization_required'},
            ],
          };
        }
        if (method == 'tools/list') {
          return {'tools': profile.toolDescriptors};
        }
        return const <String, Object?>{};
      },
    );
  }

  /// Invoke gate: repeats catalog rules before execution.
  AxiomaToolResult invoke(
    String toolName,
    Map<String, Object?> arguments,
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
    // Legacy prototype lacks a host-bound tenant/PDP/command bus. Fail closed;
    // production callers migrate to HostMcpRegistry.invoke or handleHttpPost.
    return const AxiomaToolResult.failure('host_authorization_required');
  }
}
