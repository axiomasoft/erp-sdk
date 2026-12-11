import 'package:agentools/agentools.dart' as agt;
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:meta/meta.dart';

/// Commit policy entry binding an AI tool name to its host permission and
/// static AI prohibition flag (`aiForbidden`).
@immutable
final class AxiomaCommitToolPolicy {
  /// Creates a commit authorization policy descriptor for a single tool.
  const AxiomaCommitToolPolicy({
    required this.toolName,
    required this.permission,
    required this.resourceType,
    this.commandKey,
    this.aiForbidden = false,
  });

  /// Canonical MCP tool identifier.
  final String toolName;

  /// Permission key evaluated by [Authz].
  final String permission;

  /// Target resource type for [ResourceRef].
  final String resourceType;

  /// Expected [CommandEnvelope.commandKey] bound to this tool when dispatched
  /// through [CommandBus].
  final String? commandKey;

  /// Hard static barrier: privileged operations MUST never execute
  /// autonomously.
  final bool aiForbidden;
}

/// Typed PDP authorization decision emitted by [AxiomaPdpCommitAuthorizer].
@immutable
final class PdpCommitDecision {
  /// Creates a decision outcome with human/audit reason.
  const PdpCommitDecision({
    required this.allowed,
    required this.reason,
    this.decision,
  });

  /// True only when `aiForbidden == false` and [Authz] returns [Effect.allow].
  final bool allowed;

  /// Structured deny or allow reason.
  final String reason;

  /// Underlying [Decision] trace from [Authz] (`Pdp`), when evaluated.
  final Decision? decision;
}

/// Enforces `aiForbidden == false` plus real `Pdp` ([Authz]) authorization at
/// tool propose/commit boundaries.
final class AxiomaPdpCommitAuthorizer implements agt.CommitAuthorizer {
  /// Creates an authorizer evaluating [policies] via [Authz] for [Subject].
  AxiomaPdpCommitAuthorizer({
    required this._authz,
    required this._subject,
    required this._defaultResource,
    required Map<String, AxiomaCommitToolPolicy> policies,
    AuthzContext? context,
  }) : _policies = Map.unmodifiable(policies),
       _context = context ?? AuthzContext();

  final Authz _authz;
  final Subject _subject;
  final ResourceRef _defaultResource;
  final Map<String, AxiomaCommitToolPolicy> _policies;
  final AuthzContext _context;

  /// Authenticated [Subject] bound to this authorizer.
  Subject get subject => _subject;

  /// Returns registered commit policy for [toolName], if present.
  AxiomaCommitToolPolicy? policyFor(String toolName) => _policies[toolName];

  /// Evaluates rich PDP decision for [toolName] on optional [targetResource].
  PdpCommitDecision evaluate(
    String toolName, {
    Subject? overrideSubject,
    ResourceRef? targetResource,
    AuthzContext? context,
  }) {
    final policy = _policies[toolName];
    if (policy == null) {
      return PdpCommitDecision(
        allowed: false,
        reason: 'tool_not_registered:$toolName',
      );
    }
    if (policy.aiForbidden) {
      return PdpCommitDecision(
        allowed: false,
        reason: 'ai_forbidden:$toolName',
      );
    }
    final activeSubject = overrideSubject ?? _subject;
    final resource = targetResource ?? _defaultResource;
    final decision = _authz.can(
      activeSubject,
      policy.permission,
      resource,
      context ?? _context,
    );
    return PdpCommitDecision(
      allowed: decision.effect == Effect.allow,
      reason: decision.reason,
      decision: decision,
    );
  }

  @override
  Future<bool> isAllowed(String principal, String toolName) async {
    if (principal != _subject.id) {
      return false;
    }
    return evaluate(toolName).allowed;
  }
}
