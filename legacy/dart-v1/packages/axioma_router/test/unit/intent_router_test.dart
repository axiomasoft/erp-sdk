import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_router/axioma_router.dart';
import 'package:flutter_test/flutter_test.dart';
import '../support/policy.dart';

void main() {
  test(
    'intent resolution rejects ambiguity and rechecks tenant/PDP/capabilities',
    () {
      final registry = IntentRouterRegistry();
      final policy = Policy();
      const intent = NavigationIntent('document', 'open');
      final route = IntentRoute(
        id: 'core.doc',
        intent: intent,
        location: '/document',
        ability: 'read',
        resource: ResourceRef('document', 'd', 'a'),
        requiredCapability: 'reports',
      );
      registry.registerRoute(route);
      expect(() => registry.registerRoute(route), throwsStateError);
      final caps = ShellCapabilities(entitlements: ['reports']);
      NavigationResolution resolve(
        String tenant,
        ShellCapabilities capabilities,
      ) => registry.resolve(
        intent,
        subject: Subject('u', tenant, const []),
        authz: policy,
        context: AuthzContext(),
        capabilities: capabilities,
      );
      expect(resolve('a', caps), isA<NavigationAllowed>());
      expect(resolve('b', caps), isA<NavigationDenied>());
      expect(resolve('a', ShellCapabilities()), isA<NavigationDenied>());
      policy.allowed = false;
      expect(resolve('a', caps), isA<NavigationDenied>());
      policy
        ..allowed = true
        ..auditRead = true;
      expect(resolve('a', caps), isA<NavigationDenied>());
    },
  );
}
