import 'package:axioma_authz/src/pdp/decision.dart';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Persisted write traces, hydrated outside the synchronous PDP hot path.
final class AuthzAudit implements TraceStore {
  /// Binds the audit store to one organization.
  AuthzAudit(this.storage, {required this.clock, required this.ids});

  /// Tenant-scoped durable storage.
  final AuthzStorage storage;

  /// Injected UTC clock.
  final Clock clock;

  /// Audit identities.
  final UlidGenerator ids;
  final _traces = <String, DecisionTrace>{};
  @override
  DecisionTrace? find(DecisionRef ref) => _traces[ref];

  /// Writes every command decision; reads never enter the write-trace cache.
  Future<void> recordWrite(
    Decision decision, {
    required Subject subject,
    required AuthzContext context,
    required String action,
    required ResourceRef resource,
    required String correlation,
  }) async {
    final trace = decision.trace;
    await storage.transaction(
      () => storage.recordWriteTrace(
        id: trace.ref,
        at: clock.nowUtc().millisecondsSinceEpoch,
        actor: subject.id,
        actorKind: context.actorKind,
        action: action,
        resourceType: resource.type,
        resourceId: resource.id ?? '',
        correlation: correlation,
        payload: {
          'authz_trace_ref': trace.ref,
          'subject_id': subject.id,
          'subject_org': subject.orgId,
          'action': action,
          'resource_type': resource.type,
          'resource_id': resource.id,
          'resource_org': resource.orgId,
          'effect': decision.effect.name,
          'reason': decision.reason,
          'obligations': decision.obligations.map((o) => o.kind).toList(),
          'lines': trace.lines.map((l) => l.toJson()).toList(),
          'warnings': trace.warnings,
        },
      ),
    );
    _traces[trace.ref] = trace;
  }

  /// Hydrates a trace from the existing command audit after a process restart.
  Future<void> load(DecisionRef ref) async {
    final data = await storage.transaction(() => storage.writeTrace(ref));
    if (data == null) return;
    final lines = (data['lines']! as List).map((raw) {
      final l = raw as Map;
      return TraceLine(
        step: l['step'] as String,
        kind: l['kind'] as String,
        refId: l['refId'] as String,
        recordVersion: l['recordVersion'] as int,
        priority: l['priority'] as int,
        outcome: l['outcome'] as bool?,
      );
    });
    final input = Map<String, Object?>.of(data)
      ..remove('authz_trace_ref')
      ..remove('lines')
      ..remove('warnings');
    _traces[ref] = CanonicalDecisionTrace(
      ref,
      lines,
      List<String>.from(data['warnings']! as List),
      input,
    );
  }

  /// Completes sensitive-read evidence before the caller can release rows.
  Future<void> read({
    required Subject subject,
    required AuthzContext context,
    required ResourceRef resource,
    int count = 1,
  }) async {
    if (subject.orgId != storage.orgId.value.toString() || count < 1) {
      throw ArgumentError('Invalid read audit scope/count');
    }
    await storage.transaction(
      () => storage.save('authz_read_audit', {
        'id': ids.next().toString(),
        'created_at': clock.nowUtc().millisecondsSinceEpoch,
        'version': 1,
        'org_id': subject.orgId,
        'user_id': subject.id,
        'actor_kind': context.actorKind,
        'initiator_user_id': context.actorKind == 'ai' ? subject.id : null,
        'resource_type': resource.type,
        'resource_id': resource.id ?? '*',
        'sensitivity': resource.attrs['sensitivity'] as String? ?? 'sensitive',
        'occurred_at': clock.nowUtc().millisecondsSinceEpoch,
        'channel': context.channel,
        'count': count,
      }),
    );
  }
}

/// A read PEP executes auditRead before returning an already scoped repository
/// result.
final class AuthorizedRead {
  /// Uses the sole PDP and its durable read-audit implementation.
  const AuthorizedRead(this.authz, this.audit);

  /// Shared policy boundary.
  final Authz authz;

  /// Durable read evidence.
  final AuthzAudit audit;

  /// Rejects unknown obligations and storage failures before data is released.
  Future<T> run<T>({
    required Subject subject,
    required String action,
    required ResourceRef resource,
    required AuthzContext context,
    required Future<T> Function() read,
    int count = 1,
  }) async {
    final decision = authz.can(subject, action, resource, context);
    if (decision.effect == Effect.deny ||
        decision.obligations.any((o) => o is! AuditReadObligation)) {
      throw StateError('Read authorization denied');
    }
    final result = await read();
    if (decision.obligations.any((o) => o is AuditReadObligation)) {
      await audit.read(
        subject: subject,
        context: context,
        resource: resource,
        count: count,
      );
    }
    return result;
  }
}
