import 'dart:io';

import 'package:mcp_dart/mcp_dart.dart';
import 'package:sp1_mcp_dart/sp1_mcp_dart.dart';
import 'package:test/test.dart';

void main() {
  test(
    'client discovers and calls the Tier 0 tool; schema rejects bad args',
    () async {
      final client = McpClient(
        const Implementation(name: 'sp1-test-client', version: '0.1.0'),
      );
      final transport = StdioClientTransport(
        StdioServerParameters(
          command: Platform.resolvedExecutable,
          args: ['bin/server.dart'],
          workingDirectory: Directory.current.path,
        ),
      );
      addTearDown(transport.close);

      await client.connect(transport);
      final listed = await client.listTools();
      final tool = listed.tools.single;
      expect(tool.name, pingTool.name);
      expect(tool.inputSchema.toJson(), pingTool.argsSchema.toJson());

      final valid = await client.callTool(
        const CallToolRequest(name: 'axioma_ping', arguments: {'echo': 'hi'}),
      );
      expect(valid.isError, isFalse);
      expect((valid.content.single as TextContent).text, 'pong: hi');

      final invalid = CallToolRequest(name: 'axioma_ping', arguments: {});
      try {
        final rejected = await client.callTool(invalid);
        expect(rejected.isError, isTrue);
        expect(
          (rejected.content.single as TextContent).text,
          contains('Invalid arguments'),
        );
      } on McpError catch (error) {
        expect(error.code, ErrorCode.invalidParams.value);
      }
    },
  );

  test('duplicate tool name fails at registration', () {
    final server = createServer();
    expect(() => registerPingTool(server, pingTool), throwsArgumentError);
  });
}
