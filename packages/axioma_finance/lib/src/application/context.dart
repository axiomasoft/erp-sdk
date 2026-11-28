import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Internal failure transport ensures transaction rollback before Result
/// mapping.
final class FinanceRefusal implements Exception {
  /// Preserves the typed domain diagnostic.
  const FinanceRefusal(this.failure);

  /// Typed recoverable refusal.
  final Failure failure;
}

/// Host-bound PEP inputs; never deserialized from a user command.
final class FinanceContext {
  /// The host installs the authenticated principal and existing PDP.
  FinanceContext({
    required this.access,
    required this.subject,
    required this.authz,
    required this.authzContext,
    required this.clock,
    required this.ids,
    required this.correlationId,
    this.fulfill,
  }) {
    if (subject.orgId != access.orgId.value.toString()) {
      throw ArgumentError('Foreign finance principal');
    }
    // Verify this is a trusted capability at composition, not on first write.
    access.finance;
  }

  /// Trusted fixed tenant facet, never handed to a plugin.
  final OrgDataAccess access;

  /// Authenticated rights-bearing principal.
  final Subject subject;

  /// Existing shared policy decision point.
  final Authz authz;

  /// Verified command-entry attributes.
  final AuthzContext authzContext;

  /// Timestamp source.
  final Clock clock;

  /// Existing identity source.
  final UlidGenerator ids;

  /// Root request identity supplied by the command or trusted system entry.
  /// It is independent of every business object affected by this operation.
  final CorrelationId correlationId;

  /// Host-local fulfillment for confirmation/dual-control/read audit
  /// obligations.
  final bool Function(Decision decision, ResourceRef resource)? fulfill;

  /// Rechecks the exact action/resource and obligations; unknown fulfillment
  /// fails.
  Decision authorize(
    String action, {
    String? id,
    Map<String, Object?> attrs = const {},
    String? reason,
  }) {
    final resource = ResourceRef(
      action.substring(0, action.lastIndexOf('.')),
      id,
      subject.orgId,
      attrs,
    );
    final d = authz.can(subject, action, resource, authzContext);
    if (d.effect != Effect.allow ||
        d.obligations.any(
          (o) => o is ReasonRequiredObligation
              ? reason == null || reason.trim().isEmpty
              : fulfill?.call(d, resource) != true,
        )) {
      throw FinanceRefusal(
        PermissionFailure(
          message: 'Finance action denied or obligations unfulfilled',
          action: action,
        ),
      );
    }
    return d;
  }

  /// Records write trace and reason durably in the same financial transaction.
  Future<void> audit(
    String action,
    String objectId, {
    required Map<String, Object?> payload,
    String? reason,
  }) => access.finance.appendAudit({
    'id': ids.next().toString(),
    'created_at': clock.nowUtc().microsecondsSinceEpoch,
    'actor_kind': authzContext.actorKind,
    'actor_id': subject.id,
    'initiator_user_id': authzContext.actorKind == 'ai' ? subject.id : null,
    'action': action,
    'object_type': action.substring(0, action.lastIndexOf('.')),
    'object_id': objectId,
    'old_json': null,
    'new_json': CanonicalJson.canonicalize(payload),
    'reason': reason,
    'correlation_id': correlationId.toOtlpTraceId(),
  });
}

/// Maps expected refusals only after rollback; infrastructure is not disguised.
Future<Result<T>> financeResult<T>(Future<T> Function() body) async {
  try {
    return Result.ok(await body());
  } on FinanceRefusal catch (e) {
    return Result.failure(e.failure);
  } on StaleAccumulatorError catch (e) {
    return Result.failure(ConflictFailure(message: e.toString()));
  } on TaxCalculationException catch (e) {
    return Result.failure(ValidationFailure(message: e.toString()));
  } on MissingTaxFact catch (e) {
    return Result.failure(ValidationFailure(message: e.toString()));
  } on RulesetBuildError catch (e) {
    return Result.failure(ValidationFailure(message: e.message));
  } on TaxResolveTieError catch (e) {
    return Result.failure(ConflictFailure(message: e.toString()));
    // The shared checked money and value-object APIs use typed Errors for
    // expected invalid commands. Only these types cross the Result boundary.
    // ignore: avoid_catching_errors
  } on ArgumentError catch (e) {
    return Result.failure(ValidationFailure(message: e.message.toString()));
    // Checked arithmetic deliberately reports representational overflow.
    // ignore: avoid_catching_errors
  } on MoneyOverflowError catch (e) {
    return Result.failure(
      ValidationFailure(
        message: 'Money overflow',
        details: {'diagnostic': e.toString()},
      ),
    );
  } on Exception catch (e) {
    return Result.failure(
      InfraFailure(
        message: 'Financial storage failed',
        retryable: true,
        cause: e,
      ),
    );
  }
}
