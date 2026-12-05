import 'package:axioma_authz/axioma_authz.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Resolves the physical human principal for dynamic SoD / dual-control checks,
/// preventing bypass via persona switching or AI delegation.
String resolveApprovalPrincipal(Subject subject, AuthzContext context) {
  for (final candidate in [
    context.attrs['on_behalf_of'],
    context.attrs['initiator_user_id'],
    subject.attrs['on_behalf_of'],
    subject.attrs['initiator_user_id'],
  ]) {
    if (candidate is String && candidate.trim().isNotEmpty) {
      return candidate.trim();
    }
  }
  return subject.id;
}

/// Durable two-person approval, executed by the command obligation port.
final class ApprovalRepository {
  /// Binds approval state to a tenant and the shared PDP.
  const ApprovalRepository(
    this.storage, {
    required this.authz,
    required this.clock,
    required this.ids,
    this.isApproverActive,
  });

  /// Tenant-bound control-plane storage.
  final AuthzStorage storage;

  /// The sole policy decision point.
  final Authz authz;

  /// Trusted clock for immutable approval facts.
  final Clock clock;

  /// Fresh approval identities.
  final UlidGenerator ids;

  /// Optional liveness probe rejecting revoked first approvers on second sign.
  final bool Function(String approverId)? isApproverActive;

  /// First authorized approver creates a pending request. A distinct authorized
  /// human principal consumes it once; retries or delegated self-approvals
  /// cannot reuse satisfied or same-principal approvals.
  Future<bool> approve({
    required Subject subject,
    required String action,
    required ResourceRef resource,
    required AuthzContext context,
    required String reason,
  }) async {
    if (resource.id == null ||
        subject.orgId != storage.orgId.value.toString() ||
        resource.orgId != subject.orgId ||
        reason.trim().isEmpty ||
        authz.can(subject, action, resource, context).effect != Effect.allow) {
      return false;
    }
    final principal = resolveApprovalPrincipal(subject, context);
    return storage.transaction(() async {
      final ability = (await storage.rows('authz_ability'))
          .where((a) => a['key'] == action && a['status'] == 'active')
          .firstOrNull;
      if (ability == null) return false;
      final pending = (await storage.rows('authz_approval'))
          .where(
            (a) =>
                a['resource_type'] == resource.type &&
                a['resource_id'] == resource.id &&
                a['ability_id'] == ability['id'] &&
                a['status'] == 'pending',
          )
          .firstOrNull;
      final now = clock.nowUtc().millisecondsSinceEpoch;
      if (pending == null) {
        await storage.save('authz_approval', {
          'id': ids.next().toString(),
          'created_at': now,
          'version': 1,
          'org_id': subject.orgId,
          'resource_type': resource.type,
          'resource_id': resource.id,
          'ability_id': ability['id'],
          'first_approver_id': principal,
          'first_approved_at': now,
          'required_count': 2,
          'status': 'pending',
          'reason': reason,
        });
        return false;
      }
      final firstApprover = pending['first_approver_id']! as String;
      if (firstApprover == principal ||
          pending['required_count'] != 2 ||
          (isApproverActive != null && !isApproverActive!(firstApprover))) {
        return false;
      }
      await storage.save('authz_approval', {
        ...pending,
        'status': 'satisfied',
        'version': (pending['version']! as int) + 1,
      });
      return true;
    });
  }
}

/// Fail-closed synchronous executor for `AuditReadObligation` (`Δ1`).
///
/// Writes directly into `authz_read_audit` inside the caller's active storage
/// transaction so any write failure rolls back the transaction before any
/// sensitive row escapes.
Future<void> writeAuditReadObligation({
  required AuthzStorage storage,
  required Subject subject,
  required AuthzContext context,
  required ResourceRef resource,
  required Clock clock,
  required UlidGenerator ids,
  int count = 1,
}) async {
  if (subject.orgId != storage.orgId.value.toString() || count < 1) {
    throw ArgumentError('Invalid read audit scope/count');
  }
  final now = clock.nowUtc().millisecondsSinceEpoch;
  await storage.save('authz_read_audit', {
    'id': ids.next().toString(),
    'created_at': now,
    'version': 1,
    'org_id': subject.orgId,
    'user_id': subject.id,
    'actor_kind': context.actorKind,
    'initiator_user_id': context.actorKind == 'ai' ? subject.id : null,
    'resource_type': resource.type,
    'resource_id': resource.id ?? '*',
    'sensitivity': resource.attrs['sensitivity'] as String? ?? 'sensitive',
    'occurred_at': now,
    'channel': context.channel,
    'count': count,
  });
}
