import 'package:axioma_contracts/src/events/initiator.dart';
import 'package:axioma_contracts/src/values/org_id.dart';

/// PDP port consumed by the command-bus policy-enforcement point.
// A port object keeps future compatible methods on one evolvable boundary.
// ignore: one_member_abstracts
abstract base class Authz {
  /// Creates an authorization boundary implementation.
  const Authz();

  /// Returns one total allow/deny decision for a command invocation.
  Future<AuthzDecision> can({
    required Initiator initiator,
    required String ability,
    required OrgId orgId,
    required Object? resource,
  });
}

/// Total authorization decision with an optional trace reference.
final class AuthzDecision {
  const AuthzDecision._({
    required this.allowed,
    this.reasonCode,
    this.traceRef,
  });

  /// Creates an allow decision.
  const AuthzDecision.allow({String? traceRef})
    : this._(allowed: true, traceRef: traceRef);

  /// Creates a deny decision.
  const AuthzDecision.deny({required String reasonCode, String? traceRef})
    : this._(
        allowed: false,
        reasonCode: reasonCode,
        traceRef: traceRef,
      );

  /// Whether the invocation may proceed.
  final bool allowed;

  /// Stable PDP reason for a denial.
  final String? reasonCode;

  /// Link to the detailed PDP explanation.
  final String? traceRef;
}
