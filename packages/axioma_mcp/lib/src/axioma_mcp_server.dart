import 'dart:convert';

import 'package:axioma_agentools/axioma_agentools.dart';
import 'package:axioma_core/axioma_core.dart';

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
  /// Creates an MCP server with an optional [KillSwitchGatePort] enforcing
  /// fail-closed plugin/tool cutoff at the HTTP & `tools/list`/`tools/call`
  /// edge.
  AxiomaMcpServer({this.killSwitch});

  /// Optional synchronous kill-switch gate (`axioma_core`).
  final KillSwitchGatePort? killSwitch;

  final Map<String, AxiomaTool> _tools = {};
  final Map<String, AxiomaTool> _toolsByWireName = {};
  final List<Map<String, Object?>> _descriptors = [];
  final Map<String, String> _wireRequiredPermission = {};
  final Map<String, String> _wireModuleId = {};

  /// Registers a legacy [AxiomaTool] definition.
  ///
  /// Tools marked `aiForbidden == true` are tracked internally so direct or
  /// normalized (`dot -> _`) invocations fail closed with `ai_forbidden`, and
  /// are excluded from public MCP descriptors (`tools/list`).
  void registerTool(AxiomaTool tool) {
    if (tool.name.isEmpty ||
        tool.requiredPermission.isEmpty ||
        tool.inputSchema.isEmpty) {
      throw ArgumentError('Tool requires name, permission and schema');
    }
    if (_tools.containsKey(tool.name)) throw StateError('Duplicate tool');
    final normalizedName = tool.name.replaceAll('.', '_');
    _tools[tool.name] = tool;
    _toolsByWireName[normalizedName] = tool;
    _wireRequiredPermission[normalizedName] = tool.requiredPermission;

    if (tool.aiForbidden) {
      return;
    }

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
          idempotentCommit: true,
        ),
        annotations: ToolAnnotations(
          readOnlyHint: tool.tier == ToolTier.readOnly,
          destructiveHint: tool.tier == ToolTier.standingPreAuth,
          idempotentHint: true,
          openWorldHint: false,
        ),
        moduleId: 'com.axioma.core',
        moduleVersion: '0.1.0',
        requiredAbility: tool.requiredPermission,
      );
      _descriptors.add(synthesized.descriptor);
      _wireModuleId[synthesized.wireName] = 'com.axioma.core';
    }
  }

  /// Registers a pre-synthesized canonical MCP descriptor record.
  void registerDescriptor(
    AxiomaMcpToolRecord record, {
    String? requiredPermission,
    String? moduleId,
  }) {
    final meta = record.descriptor['_meta'];
    if (meta is Map) {
      final security = meta['com.axioma/security'];
      if (security is Map && security['aiForbidden'] == true) {
        throw ArgumentError(
          'aiForbidden tools must never be registered in MCP descriptors: '
          '${record.wireName}',
        );
      }
      if (security is Map && security['requiredAbility'] is String) {
        _wireRequiredPermission[record.wireName] =
            security['requiredAbility']! as String;
      }
    }
    if (requiredPermission != null) {
      _wireRequiredPermission[record.wireName] = requiredPermission;
    }
    if (moduleId != null) {
      _wireModuleId[record.wireName] = moduleId;
    }
    if (_descriptors.any((d) => d['name'] == record.wireName)) {
      throw StateError('Duplicate tool descriptor: ${record.wireName}');
    }
    _descriptors.add(record.descriptor);
  }

  /// Unloads all tools/descriptors associated with [moduleKey].
  void unregisterModule(String moduleKey) {
    _descriptors.removeWhere((d) {
      final wireName = d['name']! as String;
      return _isDescriptorForModule(wireName, moduleKey);
    });
    _tools.removeWhere(
      (name, _) => _isDescriptorForModule(name.replaceAll('.', '_'), moduleKey),
    );
    _toolsByWireName.removeWhere(
      (wireName, _) => _isDescriptorForModule(wireName, moduleKey),
    );
  }

  bool _isDescriptorForModule(String wireName, String moduleKey) {
    if (_wireModuleId[wireName] == moduleKey) return true;
    if (wireName.startsWith('${moduleKey}__')) return true;
    if (wireName.startsWith('plg_') && moduleKey.startsWith('plg_')) {
      final parts = wireName.split('__');
      if (parts.length >= 2) {
        final hyphenKey = '${parts[0]}_${parts[1]}';
        final dblKey = '${parts[0]}__${parts[1]}';
        final stripped = '${parts[0].substring(4)}.${parts[1]}';
        final plgFromUnder = 'plg_${parts[0].substring(4)}_${parts[1]}';
        return moduleKey == hyphenKey ||
            moduleKey == dblKey ||
            moduleKey == stripped ||
            moduleKey == plgFromUnder;
      }
    }
    return false;
  }

  bool _isBlockedByKillSwitch(String toolName) {
    final gate = killSwitch;
    if (gate == null) return false;
    final moduleId = _wireModuleId[toolName];
    if (moduleId != null && gate.isModuleKilled(moduleId)) {
      return true;
    }
    try {
      gate.assertMcpToolAllowed(toolName);
      return false;
    } on Object {
      return true;
    }
  }

  /// Catalog gate: money-excluded, kill-switched, and permission-denied tools
  /// are absent.
  List<ToolCatalogEntry> catalogFor(HumanInitiator initiator) {
    return _tools.values
        .where((tool) => !tool.aiForbidden)
        .where((tool) => !_isBlockedByKillSwitch(tool.name.replaceAll('.', '_')))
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

  List<Map<String, Object?>> _visibleDescriptors({HumanInitiator? initiator}) {
    final visible = <Map<String, Object?>>[];
    for (final descriptor in _descriptors) {
      final wireName = descriptor['name']! as String;
      final legacy = _toolsByWireName[wireName] ?? _tools[wireName];
      if (legacy != null && legacy.aiForbidden) continue;
      if (_isBlockedByKillSwitch(wireName)) continue;
      if (initiator != null) {
        final perm =
            legacy?.requiredPermission ?? _wireRequiredPermission[wireName];
        if (perm != null && !initiator.hasPermission(perm)) continue;
      }
      visible.add(descriptor);
    }
    return visible;
  }

  /// Builds a fresh [StatelessMcpServerProfile] (`2026-07-28`) over registered
  /// descriptors with Merkle catalog pinning and optional caller filtering.
  StatelessMcpServerProfile buildStatelessProfile({
    HumanInitiator? initiator,
    String serverName = 'axioma-mcp',
    String serverVersion = '0.1.0',
  }) => StatelessMcpServerProfile(
    serverName: serverName,
    serverVersion: serverVersion,
    toolDescriptors: _visibleDescriptors(initiator: initiator),
  );

  /// Handles `POST /mcp/v1` via [StatelessMcpServerProfile] (`agentools_mcp_dart`),
  /// enforcing `MCP-Protocol-Version`, `Mcp-Name`, forbidding `Mcp-Session-Id`,
  /// checking [KillSwitchGatePort] (`503 PluginIncompatible`), filtering
  /// `aiForbidden` & unauthorized tools, and running
  /// [ForbiddenContextArgumentGuard] before dispatching.
  Future<StatelessHttpResponse> handleHttpPost({
    required Map<String, String> headers,
    required String bodyJson,
    StatelessToolCallHandler? onToolCall,
    HumanInitiator? initiator,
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

    final headerTool =
        headers['Mcp-Name'] ?? headers['mcp-name'];
    final paramsRaw = decoded['params'];
    final paramToolRaw = paramsRaw is Map ? paramsRaw['name'] : null;
    final paramTool = paramToolRaw is String ? paramToolRaw : null;
    final targetTool = paramTool ?? headerTool;
    if (targetTool != null &&
        targetTool != '-' &&
        _isBlockedByKillSwitch(targetTool)) {
      return StatelessHttpResponse(
        statusCode: 503,
        headers: const {'content-type': 'application/json'},
        body: const {
          'error': 'PluginIncompatible',
          'retryable': false,
        },
      );
    }

    final profile = buildStatelessProfile(
      initiator: initiator,
      serverName: serverName,
      serverVersion: serverVersion,
    );
    return profile.handleHttpRequest(
      httpMethod: 'POST',
      headers: headers,
      jsonRpcBody: decoded,
      dispatcher: (method, params, _) async {
        if (method == 'tools/call') {
          final rawName = params['name'];
          if (rawName is! String) {
            return {
              'isError': true,
              'content': const [
                {'type': 'text', 'text': 'Invalid params: name must be string'},
              ],
            };
          }
          final name = rawName;
          final rawArgs = params['arguments'];
          final args = rawArgs is Map
              ? Map<String, Object?>.from(rawArgs)
              : const <String, Object?>{};
          if (_isBlockedByKillSwitch(name)) {
            return {
              'isError': true,
              'content': const [
                {'type': 'text', 'text': 'PluginIncompatible'},
              ],
            };
          }
          final tool = _tools[name] ?? _toolsByWireName[name];
          if (tool != null && tool.aiForbidden) {
            return {
              'isError': true,
              'content': const [
                {'type': 'text', 'text': 'ai_forbidden'},
              ],
            };
          }
          final registeredInDescriptors = _descriptors.any(
            (d) => d['name'] == name,
          );
          if (tool == null && !registeredInDescriptors) {
            return {
              'isError': true,
              'content': const [
                {'type': 'text', 'text': 'tool_not_registered'},
              ],
            };
          }
          if (initiator != null) {
            final requiredPerm =
                tool?.requiredPermission ?? _wireRequiredPermission[name];
            if (requiredPerm != null &&
                !initiator.hasPermission(requiredPerm)) {
              return {
                'isError': true,
                'content': const [
                  {'type': 'text', 'text': 'permission_denied'},
                ],
              };
            }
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

  /// Invoke gate: repeats catalog & kill-switch rules before execution.
  AxiomaToolResult invoke(
    String toolName,
    Map<String, Object?> arguments,
    HumanInitiator initiator,
  ) {
    final normalized = toolName.replaceAll('.', '_');
    if (_isBlockedByKillSwitch(normalized) || _isBlockedByKillSwitch(toolName)) {
      return const AxiomaToolResult.failure('PluginIncompatible');
    }
    final tool = _tools[toolName] ?? _toolsByWireName[toolName];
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
