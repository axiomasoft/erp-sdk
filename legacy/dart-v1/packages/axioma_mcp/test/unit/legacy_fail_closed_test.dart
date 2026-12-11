import 'package:axioma_mcp/axioma_mcp.dart';
import 'package:test/test.dart';

final class _Tool extends AxiomaTool {
  _Tool(this.name, {this.aiForbidden = false});
  @override
  final String name;
  @override
  final bool aiForbidden;
  @override
  String get requiredPermission => 'document.read';
  @override
  Map<String, Object?> get inputSchema => const {'type': 'object'};
  @override
  ToolTier get tier => ToolTier.readOnly;
  int calls = 0;
  @override
  AxiomaToolResult execute(
    Map<String, Object?> arguments,
    HumanInitiator initiator,
  ) {
    calls++;
    return AxiomaToolResult.success(arguments);
  }
}

void main() {
  test(
    'legacy catalog cannot authorize execution or expose forbidden tools',
    () {
      final read = _Tool('read');
      final money = _Tool('money', aiForbidden: true);
      final server = AxiomaMcpServer()
        ..registerTool(read)
        ..registerTool(money);
      final allowed = HumanInitiator(
        userId: 'user',
        permissions: {'document.read'},
      );
      final denied = HumanInitiator(userId: 'user', permissions: {});
      final catalog = server.catalogFor(allowed);
      expect(catalog.map((e) => e.name), ['read']);
      expect(catalog.single.tier, ToolTier.readOnly);
      expect(catalog.single.requiredPermission, 'document.read');
      expect(server.catalogFor(denied), isEmpty);
      expect(
        server.invoke('missing', {}, allowed).errorMessage,
        'tool_not_registered',
      );
      expect(server.invoke('money', {}, allowed).errorMessage, 'ai_forbidden');
      expect(
        server.invoke('read', {}, denied).errorMessage,
        'permission_denied',
      );
      final result = server.invoke('read', {}, allowed);
      expect(result.isSuccess, isFalse);
      expect(result.errorMessage, 'host_authorization_required');
      expect(read.calls + money.calls, 0);
      expect(() => server.registerTool(read), throwsStateError);
      expect(() => server.registerTool(_Tool('')), throwsArgumentError);
    },
  );
}
