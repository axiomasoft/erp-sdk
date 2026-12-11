import 'package:axioma_contracts/axioma_contracts.dart';

/// Long-lived process, organization or session scope identity.
final class ContextScope {
  /// Creates the process-level system scope.
  const ContextScope.system() : orgId = null, sessionId = null;

  /// Creates a tenant scope with an optional session identity.
  const ContextScope.org(this.orgId, {this.sessionId});

  /// Tenant selected for this scope.
  final OrgId? orgId;

  /// Session selected within the tenant.
  final String? sessionId;
}
