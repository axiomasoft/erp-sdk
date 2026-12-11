import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('structural capabilities cannot be granted by an entitlement name', () {
    final source = <String>{'reports', 'instanceAdmin'};
    final caps = ShellCapabilities(entitlements: source);
    source.add('billing');
    expect(caps.allows('reports'), true);
    expect(caps.allows('instanceAdmin'), false);
    expect(caps.allows('billing'), false);
    expect(caps.allows('unknown'), false);
    expect(() => caps.entitlements.add('other'), throwsUnsupportedError);
    expect(
      () => ShellRuntimeState(connected: true, syncBacklog: -1),
      throwsArgumentError,
    );
  });
}
