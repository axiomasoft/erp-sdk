import 'package:axioma_authz/axioma_authz.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Durable two-person approval, executed by the command obligation port.
final class ApprovalRepository {
  /// Binds approval state to a tenant and the shared PDP.
  const ApprovalRepository(
    this.storage, {
    required this.authz,
    required this.clock,
    required this.ids,
  });

  /// Tenant-bound control-plane storage.
  final AuthzStorage storage;

  /// The sole policy decision point.
  final Authz authz;

  /// Trusted clock for immutable approval facts.
  final Clock clock;

  /// Fresh approval identities.
  final UlidGenerator ids;

  /// First authorized approver creates a pending request. A distinct authorized
  /// second approver consumes it once; retries cannot reuse satisfied
  /// approvals.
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
          'first_approver_id': subject.id,
          'first_approved_at': now,
          'required_count': 2,
          'status': 'pending',
          'reason': reason,
        });
        return false;
      }
      if (pending['first_approver_id'] == subject.id ||
          pending['required_count'] != 2) {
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
