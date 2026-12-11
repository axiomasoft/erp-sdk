import 'dart:convert';

import 'package:axioma_core/axioma_core.dart';
import 'package:axioma_mcp/axioma_mcp.dart';
import 'package:test/test.dart';

final class _TestAxiomaTool extends AxiomaTool {
  @override
  String get name => 'list_journal_entries';

  @override
  bool get aiForbidden => false;

  @override
  String get requiredPermission => 'fin.read';

  @override
  ToolTier get tier => ToolTier.readOnly;

  @override
  Map<String, Object?> get inputSchema => const {
    'type': 'object',
    'additionalProperties': false,
    'properties': {
      'limit': {'type': 'integer'},
    },
  };

  @override
  AxiomaToolResult execute(
    Map<String, Object?> arguments,
    HumanInitiator initiator,
  ) => AxiomaToolResult.success(arguments);
}

void main() {
  test(
    'AxiomaMcpServer POST /mcp/v1 delegates to StatelessMcpServerProfile',
    () async {
      final server = AxiomaMcpServer()..registerTool(_TestAxiomaTool());

      final profile = server.buildStatelessProfile();
      expect(profile.activeSessionCount, 0);
      expect(profile.catalogMerkleRoot, startsWith('sha256:'));

      // Rejects stateful Mcp-Session-Id per stateless 2026-07-28 contract.
      final badSession = await server.handleHttpPost(
        headers: const {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/list',
          'Mcp-Name': '-',
          'Mcp-Session-Id': 'forbidden-session',
        },
        bodyJson: jsonEncode({
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'tools/list',
        }),
      );
      expect(badSession.statusCode, greaterThanOrEqualTo(400));

      // Rejects forbidden context argument (orgId) via
      // ForbiddenContextArgumentGuard.
      final badContextArg = await server.handleHttpPost(
        headers: const {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'list_journal_entries',
        },
        bodyJson: jsonEncode({
          'jsonrpc': '2.0',
          'id': 2,
          'method': 'tools/call',
          'params': {
            'name': 'list_journal_entries',
            'arguments': {'orgId': 'tenant-spoof', 'limit': 10},
          },
        }),
      );
      expect(badContextArg.statusCode, greaterThanOrEqualTo(400));

      // Valid stateless POST call succeeds with zero server sessions.
      final ok = await server.handleHttpPost(
        headers: const {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'list_journal_entries',
        },
        bodyJson: jsonEncode({
          'jsonrpc': '2.0',
          'id': 3,
          'method': 'tools/call',
          'params': {
            'name': 'list_journal_entries',
            'arguments': {'limit': 5},
          },
        }),
        onToolCall: (name, args) async => {
          'content': [
            {'type': 'text', 'text': '$name:${args['limit']}'},
          ],
        },
      );
      expect(ok.statusCode, 200);
      expect(ok.headers.containsKey('mcp-session-id'), isFalse);
    },
  );

  test(
    'AxiomaMcpServer hides aiForbidden (even dot-normalized) & unauthorized '
    'tools and enforces KillSwitchGatePort 503 edge cutoff',
    () async {
      final killSwitch = _StubKillSwitchGate();
      final server = AxiomaMcpServer(killSwitch: killSwitch)
        ..registerTool(_TestAxiomaTool())
        ..registerTool(_ForbiddenDottedTool())
        ..registerTool(_AdminTool());

      final basicUser = HumanInitiator(
        userId: 'u-1',
        permissions: const {'fin.read'},
      );

      var handlerCalls = 0;

      // tools/list for basicUser only exposes `list_journal_entries` (neither
      // `fin.pay`/`fin_pay` nor `admin_audit`).
      final listed = await server.handleHttpPost(
        headers: const {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/list',
          'Mcp-Name': '-',
        },
        initiator: basicUser,
        bodyJson: jsonEncode({
          'jsonrpc': '2.0',
          'id': 10,
          'method': 'tools/list',
        }),
      );
      expect(listed.statusCode, 200);
      final resultTools =
          ((listed.body['result']! as Map<String, Object?>)['tools']!
                  as List<Object?>)
              .map((t) => (t! as Map<String, Object?>)['name'])
              .toList();
      expect(resultTools, ['list_journal_entries']);

      // Direct call to dot-normalized aiForbidden tool fails closed before
      // handler runs.
      final forbiddenCall = await server.handleHttpPost(
        headers: const {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'fin_pay',
        },
        initiator: HumanInitiator(
          userId: 'root',
          permissions: const {'fin.read', 'fin.pay', 'admin.audit'},
        ),
        bodyJson: jsonEncode({
          'jsonrpc': '2.0',
          'id': 11,
          'method': 'tools/call',
          'params': {
            'name': 'fin_pay',
            'arguments': {'limit': 1},
          },
        }),
        onToolCall: (_, _) async {
          handlerCalls++;
          return const {};
        },
      );
      expect(handlerCalls, 0);
      expect(
        (forbiddenCall.body['result'] as Map<String, Object?>?)?['isError'],
        isTrue,
      );

      // Missing permission fails closed on `tools/call` without reaching handler.
      final deniedCall = await server.handleHttpPost(
        headers: const {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'admin_audit',
        },
        initiator: basicUser,
        bodyJson: jsonEncode({
          'jsonrpc': '2.0',
          'id': 12,
          'method': 'tools/call',
          'params': {
            'name': 'admin_audit',
            'arguments': {'limit': 1},
          },
        }),
        onToolCall: (_, _) async {
          handlerCalls++;
          return const {};
        },
      );
      expect(handlerCalls, 0);
      expect(
        (deniedCall.body['result'] as Map<String, Object?>?)?['isError'],
        isTrue,
      );

      // Kill-switch blocks POST /mcp/v1 at the edge with 503 PluginIncompatible.
      killSwitch.killedModules.add('com.axioma.core');
      final killedResp = await server.handleHttpPost(
        headers: const {
          'MCP-Protocol-Version': '2026-07-28',
          'Mcp-Method': 'tools/call',
          'Mcp-Name': 'list_journal_entries',
        },
        bodyJson: jsonEncode({
          'jsonrpc': '2.0',
          'id': 13,
          'method': 'tools/call',
          'params': {
            'name': 'list_journal_entries',
            'arguments': {'limit': 1},
          },
        }),
        onToolCall: (_, _) async {
          handlerCalls++;
          return const {};
        },
      );
      expect(handlerCalls, 0);
      expect(killedResp.statusCode, 503);
      expect(killedResp.body['error'], 'PluginIncompatible');
      expect(killedResp.body['retryable'], isFalse);

      // Non-string params.name (int or object) returns structured JSON-RPC
      // error instead of throwing an unhandled TypeError.
      for (final invalidName in <Object?>[123, const {'bad': true}]) {
        final invalidResp = await server.handleHttpPost(
          headers: const {
            'MCP-Protocol-Version': '2026-07-28',
            'Mcp-Method': 'tools/call',
            'Mcp-Name': 'list_journal_entries',
          },
          bodyJson: jsonEncode({
            'jsonrpc': '2.0',
            'id': 14,
            'method': 'tools/call',
            'params': {
              'name': invalidName,
              'arguments': {'limit': 1},
            },
          }),
        );
        expect(invalidResp.statusCode, greaterThanOrEqualTo(400));
        expect(invalidResp.body['error'], isNotNull);
      }
    },
  );
}

final class _StubKillSwitchGate implements KillSwitchGatePort {
  final Set<String> killedModules = {};

  @override
  void assertMcpToolAllowed(String mcpToolName) {
    if (killedModules.contains(mcpToolName)) {
      throw StateError('KillSwitch active for $mcpToolName');
    }
  }

  @override
  bool isModuleKilled(String moduleKey) => killedModules.contains(moduleKey);
}

final class _ForbiddenDottedTool extends AxiomaTool {
  @override
  String get name => 'fin.pay';

  @override
  bool get aiForbidden => true;

  @override
  String get requiredPermission => 'fin.pay';

  @override
  ToolTier get tier => ToolTier.operational;

  @override
  Map<String, Object?> get inputSchema => const {
    'type': 'object',
    'additionalProperties': false,
    'properties': {
      'limit': {'type': 'integer'},
    },
  };

  @override
  AxiomaToolResult execute(
    Map<String, Object?> arguments,
    HumanInitiator initiator,
  ) => AxiomaToolResult.success(arguments);
}

final class _AdminTool extends AxiomaTool {
  @override
  String get name => 'admin_audit';

  @override
  bool get aiForbidden => false;

  @override
  String get requiredPermission => 'admin.audit';

  @override
  ToolTier get tier => ToolTier.readOnly;

  @override
  Map<String, Object?> get inputSchema => const {
    'type': 'object',
    'additionalProperties': false,
    'properties': {
      'limit': {'type': 'integer'},
    },
  };

  @override
  AxiomaToolResult execute(
    Map<String, Object?> arguments,
    HumanInitiator initiator,
  ) => AxiomaToolResult.success(arguments);
}
