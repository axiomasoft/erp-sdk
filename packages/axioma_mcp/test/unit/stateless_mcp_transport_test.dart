import 'dart:convert';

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
}
