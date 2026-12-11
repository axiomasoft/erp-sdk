import 'package:axioma_contracts/axioma_contracts.dart';

/// Semantic object and action, independent of route paths.
final class NavigationIntent {
  /// Creates a navigation intent from host inputs.
  const NavigationIntent(this.object, this.action);

  /// Semantic object, independent of URL structure.
  final String object;

  /// Semantic operation on the object.
  final String action;

  /// Stable lookup key.
  String get key => '$object#$action';
}

/// Host-owned mapping; no module supplied widget or deployment profile.
final class IntentRoute {
  /// Creates a intent route from host inputs.
  const IntentRoute({
    required this.id,
    required this.intent,
    required this.location,
    required this.ability,
    required this.resource,
    this.requiredCapability,
  });

  /// Stable identifier used for registration and deterministic ordering.
  final String id;

  /// Inter-module semantic destination.
  final NavigationIntent intent;

  /// Host-owned local route location.
  final String location;

  /// PDP ability required for this action.
  final String ability;

  /// Authoritative tenant-scoped authorization target.
  final ResourceRef resource;

  /// Optional structural capability or organization entitlement.
  final String? requiredCapability;
}

/// An explicit route verdict; a denial never becomes an empty route.
sealed class NavigationResolution {
  const NavigationResolution();
}

/// Resolved destination with fresh authorization evidence.
final class NavigationAllowed extends NavigationResolution {
  /// Creates a navigation allowed from host inputs.
  const NavigationAllowed(this.route, this.decision);

  /// Resolved host route.
  final IntentRoute route;

  /// PDP evidence associated with the result.
  final Decision decision;
}

/// Explicit route denial, distinguishable from a missing destination.
final class NavigationDenied extends NavigationResolution {
  /// Creates a navigation denied from host inputs.
  const NavigationDenied(this.reason, [this.decision]);

  /// Explicit machine-readable denial or stop reason.
  final String reason;

  /// PDP evidence associated with the result.
  final Decision? decision;
}

/// Intent resolver rechecks the current tenant, capabilities and PDP per
/// action.
final class IntentRouterRegistry extends RouterRegistry {
  final Map<String, IntentRoute> _routes = {};

  /// Idempotently removes an unloaded owner's intent mapping.
  void removeRoute(NavigationIntent intent) => _routes.remove(intent.key);

  @override
  void registerRoute(Object route) {
    if (route is! IntentRoute ||
        route.id.isEmpty ||
        route.ability.isEmpty ||
        route.intent.object.isEmpty ||
        route.intent.action.isEmpty ||
        !route.location.startsWith('/') ||
        route.location.startsWith('//')) {
      throw ArgumentError('Invalid intent route');
    }
    if (_routes.containsKey(route.intent.key) ||
        _routes.values.any((r) => r.id == route.id)) {
      throw StateError('Ambiguous navigation intent');
    }
    _routes[route.intent.key] = route;
  }

  /// Rechecks tenant, capabilities and PDP before resolving a navigation
  /// intent.
  NavigationResolution resolve(
    NavigationIntent intent, {
    required Subject subject,
    required Authz authz,
    required AuthzContext context,
    required ShellCapabilities capabilities,
  }) {
    final route = _routes[intent.key];
    if (route == null) return const NavigationDenied('unknown_intent');
    if (route.resource.orgId != null && route.resource.orgId != subject.orgId) {
      return const NavigationDenied('cross_org');
    }
    final required = route.requiredCapability;
    if (required != null && !capabilities.allows(required)) {
      return const NavigationDenied('capability_denied');
    }
    final decision = authz.can(subject, route.ability, route.resource, context);
    if (decision.effect != Effect.allow) {
      return NavigationDenied(decision.reason, decision);
    }
    // Router cannot satisfy audit/confirm obligations; consumers must discharge
    // them through the action PEP before navigation can reveal protected data.
    if (decision.obligations.isNotEmpty) {
      return NavigationDenied('obligations_required', decision);
    }
    return NavigationAllowed(route, decision);
  }
}
